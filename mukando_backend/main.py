"""
MukandoChain backend.

An append-only, hash-chained ledger for a rotating savings group (mukando/round).
Every record stores the hash of the record before it, so changing any old record
breaks the chain and is detected by /api/verify.

This is a demo group with fake members. Real deployments need logins, roles
and a database (see README).
"""
import hashlib
import json
import os
import time
from functools import wraps
from threading import RLock

import storage
import auth
import governance
import invitations
from pydantic import BaseModel
from fastapi import Depends

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware

GROUP = {"name": "Unity Mukando Circle", "contribution": 20, "currency": "USD"}
NAMES = ["Tendai", "Rudo", "Farai", "Chipo", "Tatenda", "Nyasha", "Kudzai", "Tariro"]
MEMBERS = [{"id": f"m{i + 1}", "name": n} for i, n in enumerate(NAMES)]
GENESIS = "0" * 64

LEDGER = storage.load()
LEDGER_LOCK = RLock()
DEMO_MODE = os.environ.get('MUKANDO_DEMO_MODE', '0') == '1'


def synchronized(func):
    @wraps(func)
    def wrapped(*args, **kwargs):
        with LEDGER_LOCK:
            return func(*args, **kwargs)
    return wrapped


def require_demo():
    if not DEMO_MODE:
        raise HTTPException(403, 'Demo controls disabled. Set MUKANDO_DEMO_MODE=1 for local demonstrations.')


# ---------- ledger core ----------

def block_hash(b):
    payload = json.dumps(
        {"index": b["index"], "ts": b["ts"], "type": b["type"],
         "data": b["data"], "prev": b["prev"]},
        sort_keys=True, separators=(",", ":"),
    )
    return hashlib.sha256(payload.encode()).hexdigest()


@synchronized
def add_block(kind, data, ts=None):
    if LEDGER and not verify()['valid']:
        raise HTTPException(409, 'Ledger integrity failure: further writes blocked')
    prev = LEDGER[-1]["hash"] if LEDGER else GENESIS
    b = {"index": len(LEDGER), "ts": ts or time.time(), "type": kind,
         "data": data, "prev": prev}
    b["hash"] = block_hash(b)
    storage.append(b)
    LEDGER.append(b)
    return b


def verify():
    prev = GENESIS
    for position, b in enumerate(LEDGER):
        if b["index"] != position or b["prev"] != prev or block_hash(b) != b["hash"]:
            return {"valid": False, "checked": len(LEDGER),
                    "bad_index": b["index"], "head": LEDGER[-1]["hash"]}
        prev = b["hash"]
    return {"valid": True, "checked": len(LEDGER), "bad_index": None,
            "head": LEDGER[-1]["hash"] if LEDGER else GENESIS}


# ---------- state is always replayed from the ledger ----------

def current_member_names():
    names = {m["id"]: m["name"] for m in MEMBERS}
    for block in LEDGER:
        if block["type"] == "MEMBER_RENAMED":
            names[block["data"]["member_id"]] = block["data"]["new_name"]
    return names


def member_account_status():
    with auth.db_connection() as db:
        return {row[0] for row in db.execute(
            "SELECT member_id FROM users WHERE member_id IS NOT NULL"
        ).fetchall()}



def replay():
    cycle = 1
    paid = {}
    received = {}
    totals = {m["id"]: 0 for m in MEMBERS}
    for b in LEDGER:
        d = b["data"]
        if b["type"] == "CONTRIBUTION":
            paid[d["member_id"]] = d["amount"]
            totals[d["member_id"]] = totals.get(d["member_id"], 0) + d["amount"]
        elif b["type"] == "PAYOUT":
            received[d["member_id"]] = d["cycle"]
            cycle += 1
            paid = {}
    return cycle, paid, received, totals


def member_by_id(mid):
    for m in MEMBERS:
        if m["id"] == mid:
            return {**m, "name": current_member_names().get(mid, m["name"])}
    raise HTTPException(404, "Member not found")


@synchronized
def record_contribution(mid, ts=None, recorded_by="Treasurer"):
    cycle, paid, _, _ = replay()
    n = len(MEMBERS)
    if cycle > n:
        raise HTTPException(409, "Round complete. Start a new round.")
    m = member_by_id(mid)
    if mid in paid:
        raise HTTPException(409, f"{m['name']} has already paid this cycle")
    return add_block("CONTRIBUTION", {
        "member_id": mid, "member_name": m["name"],
        "amount": GROUP["contribution"], "cycle": cycle,
        "recorded_by": recorded_by,
    }, ts)


@synchronized
def record_payout(ts=None, requested_by=None, approved_by=None):
    cycle, paid, _, _ = replay()
    n = len(MEMBERS)
    if cycle > n:
        raise HTTPException(409, "Round complete.")
    if len(paid) < n:
        raise HTTPException(409, "Not everyone has paid yet")
    recipient = member_by_id(MEMBERS[(cycle - 1) % n]["id"])
    return add_block("PAYOUT", {
        "member_id": recipient["id"], "member_name": recipient["name"],
        "amount": sum(paid.values()), "cycle": cycle,
        "requested_by": requested_by, "approved_by": approved_by,
    }, ts)


@synchronized
def seed():
    governance.reset()
    storage.clear()
    LEDGER.clear()
    day = 86400
    start = time.time() - 75 * day
    add_block("GROUP_CREATED", {
        "name": GROUP["name"], "contribution": GROUP["contribution"],
        "members": NAMES,
    }, start)
    for cycle in (1, 2):
        base = start + ((cycle - 1) * 25 + 5) * day
        for k, m in enumerate(MEMBERS):
            record_contribution(m["id"], base + k * 3600 * 5)
        record_payout(base + 10 * day, requested_by='demo-seed', approved_by='demo-seed')
    base = start + 55 * day
    for k, mid in enumerate(["m1", "m2", "m3", "m5", "m7"]):
        record_contribution(mid, base + k * day)


# ---------- API ----------

app = FastAPI(title="MukandoChain API")
app.add_middleware(
    CORSMiddleware, allow_origins=[x.strip() for x in os.environ.get("MUKANDO_CORS_ORIGINS", "http://localhost:8080,http://localhost:3000").split(",") if x.strip()], allow_methods=["GET", "POST"], allow_headers=["Authorization", "Content-Type"]
)
if not LEDGER:
    seed()


@app.get("/api/state")
@synchronized
def state(user=Depends(auth.current_user)):
    cycle, paid, received, totals = replay()
    n = len(MEMBERS)
    complete = cycle > n
    recipient = None if complete else member_by_id(MEMBERS[(cycle - 1) % n]["id"])
    names = current_member_names()
    registered = member_account_status()
    members = [{
        "id": m["id"], "name": names[m["id"]], "has_account": m["id"] in registered, "paid": m["id"] in paid,
        "received_cycle": received.get(m["id"]),
        "total_paid": totals.get(m["id"], 0),
    } for m in MEMBERS]
    return {
        "account": user,
        "payout_request": governance.active(cycle) if not complete else None,
        "group": {**GROUP, "members": n},
        "cycle": min(cycle, n), "round_complete": complete,
        "pot": sum(paid.values()), "target": GROUP["contribution"] * n,
        "recipient": recipient,
        "can_payout": (not complete) and len(paid) == n,
        "members": members,
        "integrity": verify(),
        "ledger": list(reversed(LEDGER)),
    }


@app.get("/api/verify")
def verify_endpoint(user=Depends(auth.current_user)):
    return verify()


class RenameMemberInput(BaseModel):
    name: str


class InviteClaimInput(BaseModel):
    token: str
    username: str
    password: str


@app.post("/api/members/{member_id}/rename")
@synchronized
def rename_member(member_id: str, body: RenameMemberInput,
                  user=Depends(auth.require_role("admin"))):
    member = member_by_id(member_id)
    name = " ".join(body.name.strip().split())
    if len(name) < 2 or len(name) > 80:
        raise HTTPException(422, "Member name must have 2–80 characters")
    if not verify()["valid"]:
        raise HTTPException(409, "Ledger integrity failure")
    if member["name"] == name:
        return {"ok": True, "unchanged": True}
    return add_block("MEMBER_RENAMED", {
        "member_id": member_id, "old_name": member["name"],
        "new_name": name, "changed_by": user["username"],
    })


@app.post("/api/members/{member_id}/invite")
def invite_member(member_id: str, user=Depends(auth.require_role("admin"))):
    member_by_id(member_id)
    return invitations.create_invite(member_id, user["username"])


@app.post("/api/auth/claim-invite")
def claim_invite(body: InviteClaimInput):
    result = invitations.redeem_invite(body.token, body.username, body.password)
    return result


class LoginInput(BaseModel):
    username: str
    password: str


class PasswordChangeInput(BaseModel):
    current_password: str
    new_password: str


@app.post("/api/auth/change-password")
def change_password(body: PasswordChangeInput, user=Depends(auth.current_user)):
    return auth.change_password(
        user["username"], body.current_password, body.new_password
    )


@app.post("/api/auth/login")
def login(body: LoginInput):
    return auth.authenticate(body.username, body.password)


@app.post("/api/auth/logout")
def logout(response=Depends(auth.logout)):
    return response


@app.get("/api/auth/me")
def whoami(user=Depends(auth.current_user)):
    return user


@app.post("/api/members/{member_id}/contribute")
def contribute(member_id: str, user=Depends(auth.require_role("treasurer", "admin"))):
    return record_contribution(member_id, recorded_by=user["username"])


@app.post("/api/payout")
def deprecated_payout():
    raise HTTPException(410, "Use payout request and approval endpoints")


@app.post("/api/payout/request")
@synchronized
def request_payout(user=Depends(auth.require_role("treasurer"))):
    if not verify()["valid"]:
        raise HTTPException(409, "Ledger integrity failure")
    cycle, paid, _, _ = replay()
    if cycle > len(MEMBERS) or len(paid) != len(MEMBERS):
        raise HTTPException(409, "All members must contribute first")
    recipient = MEMBERS[(cycle - 1) % len(MEMBERS)]
    return governance.request(cycle, recipient["id"], sum(paid.values()), user["username"])


@app.post("/api/payout/approve")
@synchronized
def approve_payout(user=Depends(auth.require_role("admin"))):
    if not verify()["valid"]:
        raise HTTPException(409, "Ledger integrity failure")
    cycle, paid, _, _ = replay()
    if cycle > len(MEMBERS) or len(paid) != len(MEMBERS):
        raise HTTPException(409, "Cycle is not ready for payout")
    req = governance.active(cycle)
    if not req or req["status"] != "pending":
        raise HTTPException(409, "No pending payout request")
    recipient = MEMBERS[(cycle - 1) % len(MEMBERS)]
    if req["member_id"] != recipient["id"] or req["amount"] != sum(paid.values()):
        raise HTTPException(409, "Payout details changed")
    if req["requested_by"] == user["username"]:
        raise HTTPException(403, "You cannot approve your own request")
    req = governance.approve(cycle, user["username"])
    result = record_payout(requested_by=req["requested_by"], approved_by=user["username"])
    governance.complete(cycle)
    return result


@app.post("/api/demo/fill")
@synchronized
def demo_fill(user=Depends(auth.require_role("admin"))):
    require_demo()
    cycle, paid, _, _ = replay()
    if cycle > len(MEMBERS):
        raise HTTPException(409, "Round complete. Reset the demo.")
    for m in MEMBERS:
        if m["id"] not in paid:
            record_contribution(m["id"])
    return {"ok": True}


@app.post("/api/demo/tamper")
@synchronized
def demo_tamper(user=Depends(auth.require_role("admin"))):
    require_demo()
    """Simulates a dishonest edit: changes a recorded amount WITHOUT redoing the hashes."""
    for b in reversed(LEDGER):
        if b["type"] == "CONTRIBUTION":
            b["data"]["amount"] = 2
            storage.replace(b)
            return {"tampered_block": b["index"]}
    raise HTTPException(409, "Nothing to tamper with")


@app.post("/api/demo/reset")
@synchronized
def demo_reset(user=Depends(auth.require_role("admin"))):
    require_demo()
    seed()
    return {"ok": True}
