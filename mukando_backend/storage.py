"""SQLite persistence for MukandoChain demo ledger.

Each block is committed before its API request returns. The file is local to
the server; this is not a distributed blockchain or a payment system.
"""
import json
import os
import sqlite3
from pathlib import Path

DB_PATH = Path(os.environ.get("MUKANDO_DB_PATH", str(Path(__file__).with_name("mukando.sqlite3"))))

def connect():
    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(str(DB_PATH), timeout=10)
    db.execute("PRAGMA busy_timeout=10000")
    db.execute("""CREATE TABLE IF NOT EXISTS ledger (
        idx INTEGER PRIMARY KEY, payload TEXT NOT NULL
    )""")
    return db

def load():
    with connect() as db:
        rows = db.execute("SELECT idx, payload FROM ledger ORDER BY idx").fetchall()
    blocks = [json.loads(payload) for _, payload in rows]
    if any(index != block.get("index") for (index, _), block in zip(rows, blocks)):
        raise RuntimeError("Ledger database index does not match block index")
    return blocks

def append(block):
    with connect() as db:
        db.execute(
            "INSERT INTO ledger (idx, payload) VALUES (?, ?)",
            (block["index"], json.dumps(block, sort_keys=True)),
        )

def replace(block):
    """Only for the deliberately unsafe tamper demonstration."""
    with connect() as db:
        db.execute(
            "UPDATE ledger SET payload = ? WHERE idx = ?",
            (json.dumps(block, sort_keys=True), block["index"]),
        )

def clear():
    with connect() as db:
        db.execute("DELETE FROM ledger")
