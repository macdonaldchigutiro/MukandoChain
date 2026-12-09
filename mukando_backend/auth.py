"""Small local-account auth layer for the MukandoChain prototype.

No built-in credentials: create users explicitly using provision_user.py.
Tokens expire and are only stored as SHA-256 digests in SQLite.
"""
import hashlib
import hmac
import os
import secrets
import sqlite3
import time
from datetime import datetime, timezone

from fastapi import Depends, HTTPException
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

import storage

ROLES = {"member", "treasurer", "admin"}
bearer = HTTPBearer(auto_error=False)
SESSION_SECONDS = 8 * 60 * 60


def db_connection():
    db = storage.connect()
    db.execute("""CREATE TABLE IF NOT EXISTS users (
        username TEXT PRIMARY KEY,
        password_salt TEXT NOT NULL,
        password_hash TEXT NOT NULL,
        role TEXT NOT NULL,
        member_id TEXT
    )""")
    db.execute("""CREATE TABLE IF NOT EXISTS sessions (
        token_hash TEXT PRIMARY KEY,
        username TEXT NOT NULL,
        expires_at INTEGER NOT NULL
    )""")
    return db


def password_digest(password, salt):
    return hashlib.pbkdf2_hmac("sha256", password.encode(), bytes.fromhex(salt), 600_000).hex()


def provision(username, password, role, member_id=None):
    username = username.strip().lower()
    if not username or len(username) > 64 or role not in ROLES:
        raise ValueError("Invalid username or role")
    if len(password) < 12:
        raise ValueError("Use a password of at least 12 characters")
    if role == "member" and not member_id:
        raise ValueError("Member accounts need a member ID")
    if role != "member" and member_id:
        raise ValueError("Member ID only applies to member accounts")
    salt = secrets.token_hex(16)
    with db_connection() as db:
        db.execute(
            "INSERT INTO users VALUES (?, ?, ?, ?, ?)",
            (username, salt, password_digest(password, salt), role, member_id),
        )


def reset_password(username, new_password):
    """Local operator-only password reset. Revoke all existing login sessions."""
    username = username.strip().lower()
    if len(new_password) < 12:
        raise ValueError("Use a password of at least 12 characters")
    salt = secrets.token_hex(16)
    with db_connection() as db:
        result = db.execute(
            "UPDATE users SET password_salt=?, password_hash=? WHERE username=?",
            (salt, password_digest(new_password, salt), username),
        )
        if result.rowcount != 1:
            raise ValueError("Account does not exist; create it using provision_user.py")
        db.execute("DELETE FROM sessions WHERE username=?", (username,))
    return True


def change_password(username, existing_password, new_password):
    """Authenticated password change; requires the current secret."""
    if len(new_password) < 12:
        raise HTTPException(422, "New password must have at least 12 characters")
    with db_connection() as db:
        row = db.execute(
            "SELECT password_salt, password_hash FROM users WHERE username=?",
            (username,),
        ).fetchone()
        if not row or not hmac.compare_digest(
            password_digest(existing_password, row[0]), row[1]
        ):
            raise HTTPException(403, "Current password is incorrect")
        salt = secrets.token_hex(16)
        db.execute(
            "UPDATE users SET password_salt=?, password_hash=? WHERE username=?",
            (salt, password_digest(new_password, salt), username),
        )
        db.execute("DELETE FROM sessions WHERE username=?", (username,))
    return {"ok": True, "message": "Password changed. Sign in again."}


def authenticate(username, password):
    with db_connection() as db:
        row = db.execute(
            "SELECT password_salt,password_hash,role,member_id FROM users WHERE username=?",
            (username.strip().lower(),),
        ).fetchone()
        if not row or not hmac.compare_digest(password_digest(password, row[0]), row[1]):
            raise HTTPException(401, "Incorrect username or password")
        token = secrets.token_urlsafe(32)
        expires = int(time.time()) + SESSION_SECONDS
        db.execute(
            "INSERT INTO sessions VALUES (?, ?, ?)",
            (hashlib.sha256(token.encode()).hexdigest(), username.strip().lower(), expires),
        )
    return {"access_token": token, "token_type": "bearer", "expires_at": expires}


def current_user(creds: HTTPAuthorizationCredentials | None = Depends(bearer)):
    if creds is None or creds.scheme.lower() != "bearer":
        raise HTTPException(401, "Please log in", headers={"WWW-Authenticate": "Bearer"})
    token_hash = hashlib.sha256(creds.credentials.encode()).hexdigest()
    with db_connection() as db:
        row = db.execute(
            """SELECT u.username, u.role, u.member_id, s.expires_at
            FROM sessions s JOIN users u ON u.username=s.username
            WHERE s.token_hash=?""", (token_hash,),
        ).fetchone()
    if not row or row[3] <= time.time():
        raise HTTPException(401, "Session expired; please log in")
    return {"username": row[0], "role": row[1], "member_id": row[2]}


def require_role(*roles):
    def check(user=Depends(current_user)):
        if user["role"] not in roles:
            raise HTTPException(403, "Your role cannot perform this action")
        return user
    return check


def logout(creds: HTTPAuthorizationCredentials | None = Depends(bearer),
           user=Depends(current_user)):
    with db_connection() as db:
        db.execute(
            "DELETE FROM sessions WHERE token_hash=?",
            (hashlib.sha256(creds.credentials.encode()).hexdigest(),),
        )
    return {"ok": True}
