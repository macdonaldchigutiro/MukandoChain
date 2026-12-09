"""Admin-issued single-use invitations for existing member slots.

Invitations are stored as SHA-256 token hashes; the bearer invitation secret
is shown exactly once to an authenticated administrator.
"""
import hashlib
import secrets
import sqlite3
import time
from fastapi import HTTPException
import auth


def create_invite(member_id, invited_by):
    token = secrets.token_urlsafe(32)
    expires = int(time.time()) + 48 * 3600
    with auth.db_connection() as db:
        db.execute("""CREATE TABLE IF NOT EXISTS invitations (
            token_hash TEXT PRIMARY KEY,
            member_id TEXT NOT NULL,
            created_by TEXT NOT NULL,
            expires_at INTEGER NOT NULL,
            redeemed_at INTEGER
        )""")
        if db.execute("SELECT 1 FROM users WHERE member_id=?", (member_id,)).fetchone():
            raise HTTPException(409, "This member already has an account")
        db.execute(
            "INSERT INTO invitations VALUES (?, ?, ?, ?, NULL)",
            (hashlib.sha256(token.encode()).hexdigest(), member_id, invited_by, expires),
        )
    return {"token": token, "member_id": member_id, "expires_at": expires}


def redeem_invite(token, username, password):
    token_hash = hashlib.sha256(token.encode()).hexdigest()
    username = username.strip().lower()
    if not username or len(username) > 64:
        raise HTTPException(422, "Invalid username")
    if len(password) < 12:
        raise HTTPException(422, "Password must have at least 12 characters")
    with auth.db_connection() as db:
        db.execute("""CREATE TABLE IF NOT EXISTS invitations (
            token_hash TEXT PRIMARY KEY,
            member_id TEXT NOT NULL,
            created_by TEXT NOT NULL,
            expires_at INTEGER NOT NULL,
            redeemed_at INTEGER
        )""")
        row = db.execute(
            "SELECT member_id,expires_at,redeemed_at FROM invitations WHERE token_hash=?",
            (token_hash,),
        ).fetchone()
        if not row or row[1] <= int(time.time()) or row[2] is not None:
            raise HTTPException(400, "Invitation invalid, expired or already used")
        member_id = row[0]
        if db.execute("SELECT 1 FROM users WHERE member_id=?", (member_id,)).fetchone():
            raise HTTPException(409, "Member already has an account")
        salt = secrets.token_hex(16)
        try:
            db.execute(
                "INSERT INTO users VALUES (?, ?, ?, 'member', ?)",
                (username, salt, auth.password_digest(password, salt), member_id),
            )
            changed = db.execute(
                "UPDATE invitations SET redeemed_at=? WHERE token_hash=? AND redeemed_at IS NULL",
                (int(time.time()), token_hash),
            )
            if changed.rowcount != 1:
                raise HTTPException(409, "Invitation already used")
        except sqlite3.IntegrityError as exc:
            raise HTTPException(409, "Username already registered") from exc
    return {"ok": True, "username": username, "member_id": member_id}
