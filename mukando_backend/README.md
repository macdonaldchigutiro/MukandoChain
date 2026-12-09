# MukandoChain — backend

A **local demonstration** of a rotating savings group using a SHA-256 hash-chained ledger with provisioned accounts and separate payout request/approval roles. This is **not** a distributed blockchain, an authenticated financial service, or a payment processor.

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

## Create user accounts (required)

From `mukando_backend` after installing dependencies, provision separate accounts with private passwords:

```bash
python provision_user.py treasurer1 treasurer
python provision_user.py admin1 admin
python provision_user.py member1 member m1
```

To recover an existing user's password from the same trusted backend computer:

```powershell
python reset_password.py admin1
```

The command prompts twice for a new password, updates **only** the named account, and revokes that account's existing sessions. It does not change member contributions, payouts, or ledger history. If the account does not exist, use `provision_user.py` instead.

**There is currently no public self-registration or email password recovery** because this prototype has no verified invitation or identity-recovery service. The circle operator must create member accounts, and only a trusted operator with local server access may reset passwords. Never expose these management scripts as unauthenticated web endpoints.

Each command securely prompts for a password (12 characters or longer). **No default password is created and no passwords should be committed.** `member1` is associated with the illustrative member `m1`. Other member IDs are `m2` through `m8`.

Use the Flutter login screen, or `POST /api/auth/login` to obtain a bearer token. Set `Authorization: Bearer <token>` on other API requests. Sessions expire after eight hours. `POST /api/auth/logout` revokes a token.

## Administrator dashboard and member invitations

The Administrator tab in the Flutter app now shows cycle collections, outstanding
contributions, member-account counts, and pending payout approvals.

The **Manage members** area currently works with the eight **existing** rotating
payout slots. Administrators can edit a slot's display name (recorded as a new
`MEMBER_RENAMED` block, without changing previous ledger entries) and issue a
single-use invitation token for an unregistered slot. Invitations expire after
48 hours. Members can select **Join using invitation** on the login screen, enter
their token, choose a username and create a password.

**Important:** Adding or deleting payout slots, reordering recipients, and
changing contribution obligations are intentionally unsupported in this phase:
those changes require explicit round/version rules and accounting safeguards.
Invitations should be shared privately. This local prototype does not yet
implement online identity verification, rate limits or an email delivery
service. Do not use it for live member financial records.

## Dashboard and account improvements

The Admin tab now offers member search, status filters, compact rows, member
contribution-history dialogs and recent ledger payout summaries. Use **Copy CSV**
to copy the ledger report into Excel. It is a report of recorded transactions,
not evidence of an external bank transfer; CSV export is disabled when the
hash-chain check fails.

Signed-in users can choose **Account settings** (person-and-gear icon) to
change their password. Their current password is required, and all sessions
are revoked after a successful change; sign in again with the new one.

## Roles and payout approvals

- **Member:** read-only access to circle, members and ledger.
- **Treasurer:** view records, record contributions and request a payout after all members have paid.
- **Administrator:** view records, record contributions and approve a Treasurer's pending payout request. Demo controls also require Administrator access and `MUKANDO_DEMO_MODE=1`.

The legacy `POST /api/payout` returns HTTP 410 and **cannot bypass approval**. The two routes are:

1. Treasurer: `POST /api/payout/request`
2. Administrator: `POST /api/payout/approve`

The approving account cannot be the requester. Approval records a payout in the hash-chained ledger, **not a bank transfer**. Pending requests are stored in SQLite. The app deliberately uses manually provisioned local accounts: self-service signup, email-based recovery, account administration, 2FA, login rate limiting and secure online deployment are not yet implemented.

Open http://127.0.0.1:8001/docs for endpoint documentation after starting the backend.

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
# If this checkout has no platform directories, run once:
flutter create --project-name mukandochain --platforms=android,ios,web,windows,macos,linux .
flutter pub get
flutter run -d chrome --web-port=8080 --dart-define=MUKANDO_API_URL=http://localhost:8001
```

For an Android emulator, use `--dart-define=MUKANDO_API_URL=http://10.0.2.2:8001`; a physical device needs the server's reachable LAN address and appropriate network settings. The web build needs a permitted CORS origin. The server defaults to localhost:8080 and localhost:3000 only. Set `MUKANDO_CORS_ORIGINS` to a comma-separated list for other trusted frontend origins. For an emulator or physical device, make sure the backend is accessible from that device; avoid public exposure. Flutter's generated platform folders must be created locally if absent.

## Before real-money use

**Not production ready.** Basic password authentication, roles, and dual approval are now implemented, but have not been independently security-audited. Add MFA, login rate limiting, robust user management and recovery, group isolation, immutable request/audit history, external ledger anchoring, backups and recovery drills, TLS, transactional payout consistency, and a secure deployment strategy before connecting actual member data or money. The application only records transactions; it does not transfer funds.
