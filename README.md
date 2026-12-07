# LedgerVote — tamper-evident campus elections on Azure SQL

Cloud Computing · Task 5 (Database on Azure). A Node.js web app on **Azure App Service** that reads and writes an
**Azure SQL Database** whose ballots live in **ledger tables**: every transaction is hashed into a chain of blocks,
ballots are append-only (even `dbo` cannot update or delete them), and Azure SQL can prove nothing was altered.

## Architecture

```
Student browser ──HTTPS──▶ App Service (Linux, F1 free, East Asia)
                              │  system-assigned managed identity
                              │  Entra access token (no password anywhere)
                              ▼
                     Azure SQL Database (free offer, serverless, East Asia)
                       firewall: ONLY the Web App's outbound IPs
                       auth: Microsoft Entra-only (SQL logins disabled)
```

## Database (≥ 2 related tables — there are 7)

| Table | Kind | Purpose |
|---|---|---|
| `Elections` | updatable ledger | elections, window, status |
| `Candidates` | updatable ledger, FK → Elections | every edit kept in `Candidates_Ledger` |
| `Voters` | normal | voter roll |
| `VoterTokens` | normal, FK → Elections, Voters | HMAC of one-time codes (plain code never stored) |
| `Participation` | **append-only ledger**, FK, `UNIQUE(ElectionId, VoterId)` | *who* voted — DB-enforced one vote |
| `Ballots` | **append-only ledger**, composite FK → Candidates | *what* was voted — no voter column (secret ballot) |
| `LedgerDigests` | append-only ledger | saved `sp_generate_database_ledger_digest` outputs |

All app access goes through stored procedures (`db/02_procs.sql`). The app's identity has `EXECUTE` only and every
table is `DENY`-ed to it (`db/04_permissions.sql`).

## Features
- Vote with ERP ID + one-time code, receive a receipt; verify the receipt → ledger transaction + block.
- Live results, and a **time-travel replay** slider rebuilt from ballot timestamps (+ server-side `usp_ResultsAt @At`).
- **Integrity audit**: tamper attempt as database owner (blocked, error 37359), digest generation, full ledger verification, candidate edit history.
- `/system` proves the connection: server, edition, signed-in identity, client IP seen by SQL.
- Admin: create elections, candidates, issue codes, import voters. Rate limiting, Helmet CSP, HMAC-peppered codes.

## Run locally
```
npm install
# .env: SQL_SERVER, SQL_DATABASE, AZURE_TENANT_ID, CODE_PEPPER, SESSION_SECRET, ADMIN_PASSWORD
node scripts/run-sql.js db/01_schema.sql db/02_procs.sql db/03_seed.sql
npm start
```
Locally the app signs in with your Entra account (browser, once); your IP must be in the SQL firewall.

## App Settings on Azure
`SQL_SERVER`, `SQL_DATABASE`, `CODE_PEPPER`, `SESSION_SECRET`, `ADMIN_PASSWORD` — no database credentials.
