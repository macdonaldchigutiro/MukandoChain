# MukandoChain — backend

A **local demonstration** of a rotating savings group using a SHA-256 hash-chained ledger. This is **not** a distributed blockchain, an authenticated financial service, or a payment processor.

## Setup

From `mukando_backend`, create a virtual environment and install requirements:

**Windows PowerShell**
```powershell
py -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
$env:MUKANDO_DEMO_MODE = "1"
python -m uvicorn main:app --reload --host 127.0.0.1 --port 8001
```

**macOS / Linux**
```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
MUKANDO_DEMO_MODE=1 python -m uvicorn main:app --reload --host 127.0.0.1 --port 8001
```

Open http://127.0.0.1:8001/docs or http://127.0.0.1:8001/api/state .

## Data persistence and integrity

Transactions are saved to a local SQLite file at `mukando_backend/mukando.sqlite3`. Set `MUKANDO_DB_PATH` to a different local filesystem path to use another database. The first run seeds illustrative members and payments; subsequent restarts **retain** the ledger. Back up the SQLite file safely; don't commit it to Git.

Each ledger block contains the prior block's SHA-256 hash. `GET /api/verify` verifies the chain. If verification fails, the backend **refuses new contributions and payouts**. This detects accidental or unsophisticated edits, but does not protect against an attacker who can rewrite both the data and all hashes. No public anchoring or independently held copies exist.

Demo endpoints (`/api/demo/fill`, `/api/demo/tamper`, `/api/demo/reset`) are disabled unless `MUKANDO_DEMO_MODE=1`. **Never expose this demo API to the public internet.** Reset permanently replaces the current demo ledger; tamper intentionally corrupts a block. Use a separate throwaway database for demonstrations.

## Tests

```bash
cd mukando_backend
python -m unittest discover -s tests -v
```

## Flutter frontend

Run from `mukando_app` after setting up Flutter:
```bash
flutter pub get
flutter run -d chrome --dart-define=MUKANDO_API_URL=http://localhost:8001
```

For an Android emulator, use `--dart-define=MUKANDO_API_URL=http://10.0.2.2:8001`; a physical device needs the server's reachable LAN address and appropriate network settings. The web build also needs a permitted CORS origin.

## Before real-money use

**Not production ready.** Contributions and payouts currently have **no authentication, authorisation, or second approval**. Add identity and role checks, dual-approval payouts, a transaction-level audit trail with external anchoring, group isolation, backups and recovery drills, TLS, restricted CORS, rate limits, and a deployment strategy before connecting actual member data or money. The application only records transactions; it does not transfer funds.
