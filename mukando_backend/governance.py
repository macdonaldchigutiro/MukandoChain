"""Two-person payout workflow, using the same local SQLite database."""
import sqlite3
import time
import uuid
from fastapi import HTTPException
import storage


def connection():
    db = storage.connect()
    db.execute("""CREATE TABLE IF NOT EXISTS payout_requests (
        id TEXT PRIMARY KEY,
        cycle INTEGER NOT NULL UNIQUE,
        member_id TEXT NOT NULL,
        amount INTEGER NOT NULL,
        requested_by TEXT NOT NULL,
        approved_by TEXT,
        status TEXT NOT NULL,
        created_at INTEGER NOT NULL
    )""")
    return db


def active(cycle):
    with connection() as db:
        row = db.execute(
            """SELECT id,cycle,member_id,amount,requested_by,approved_by,status,created_at
            FROM payout_requests WHERE cycle=?""", (cycle,),
        ).fetchone()
    if not row:
        return None
    return dict(zip(
        ("id","cycle","member_id","amount","requested_by","approved_by","status","created_at"), row
    ))


def request(cycle, member_id, amount, username):
    if active(cycle):
        raise HTTPException(409, "A payout request already exists for this cycle")
    id_ = str(uuid.uuid4())
    try:
        with connection() as db:
            db.execute(
                """INSERT INTO payout_requests
                (id,cycle,member_id,amount,requested_by,status,created_at)
                VALUES (?,?,?,?,?,'pending',?)""",
                (id_, cycle, member_id, amount, username, int(time.time())),
            )
    except sqlite3.IntegrityError:
        raise HTTPException(409, "Payout request already exists")
    return active(cycle)


def approve(cycle, username):
    with connection() as db:
        db.execute(
            """UPDATE payout_requests SET approved_by=?, status='approved'
            WHERE cycle=? AND status='pending' AND requested_by<>?""",
            (username, cycle, username),
        )
        if db.total_changes != 1:
            raise HTTPException(409, "No eligible pending request or self-approval attempted")
    return active(cycle)


def complete(cycle):
    with connection() as db:
        db.execute(
            "UPDATE payout_requests SET status='completed' WHERE cycle=? AND status='approved'",
            (cycle,),
        )


def reset():
    with connection() as db:
        db.execute("DELETE FROM payout_requests")
