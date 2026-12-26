# LedgerVote: campus elections on Azure SQL ledger tables

A voting system where not even the database owner can change a ballot, and anyone can ask the database to prove
nothing was altered. A Node.js web app on **Azure App Service** backed by **Azure SQL Database**.

Built for a Cloud Computing course (December 2026). The Azure resources were deleted afterwards, so there is no live
demo; the screenshots are from the running system. All voters and candidates are invented.

![Elections page](docs/home.jpg)

## What makes it tamper-evident

- **Ballots are append-only.** They live in ledger tables, so `UPDATE` and `DELETE` fail even as `dbo` (error 37359).
- **Every transaction is hashed into a chain of blocks.** `sp_verify_database_ledger` recomputes all of them against
  saved digests.
- **One person, one vote** is enforced by the database: `UNIQUE(ElectionId, VoterId)` on an append-only table.
- **Ballots carry no voter.** `Participation` records who voted, `Ballots` records what was voted, and the app never
  reads them together. See the limit below.
- **Voters can check their own ballot** with a receipt that resolves to its ledger transaction and block.

**Known limit: the ballot is not secret from a database administrator.** Both rows are written in one transaction with
the same timestamp, so someone who can read both tables can match voter to choice. A real election would have to break
that link, for example by adding ballots in shuffled batches or by using blind signatures.

![A tamper attempt blocked by Azure SQL](docs/tamper-blocked.jpg)

Results can also be replayed to any moment of polling, rebuilt from the ballot timestamps:

![Replaying the count](docs/replay.jpg)

## Security design

- **No passwords anywhere:** the app signs in to SQL with its managed identity; SQL logins are disabled.
- **Least privilege:** the app can only `EXECUTE` stored procedures; every table is `DENY`-ed to it.
- **Private networking:** the database is reachable only through a private endpoint; public access is off.
- **Secrets** (code pepper, session secret, admin password) come from Key Vault references.
- **App hardening:** one-time voting codes stored as HMACs, rate limiting, a Helmet content security policy.
- **Delivery:** GitHub Actions signs in to Azure with OIDC, so there is no publish profile or client secret.

![Architecture](docs/architecture.jpg)

The first version ran entirely on free tiers, with a SQL firewall listing only the app's outbound addresses. The
private endpoint, Key Vault, digest storage and monitoring were added afterwards.

## Tables

| Table | Kind | Purpose |
|---|---|---|
| `Elections` | updatable ledger | elections, window, status |
| `Candidates` | updatable ledger, FK → Elections | every edit kept in `Candidates_Ledger` |
| `Voters` | normal | voter roll |
| `VoterTokens` | normal, FK → Elections, Voters | HMAC of one-time codes (the plain code is never stored) |
| `Participation` | append-only ledger | *who* voted |
| `Ballots` | append-only ledger, composite FK → Candidates | *what* was voted, with no voter column |
| `LedgerDigests` | append-only ledger | saved `sp_generate_database_ledger_digest` outputs |

## Run it

You need an Azure SQL database with a Microsoft Entra admin.

```
npm install
# .env: SQL_SERVER, SQL_DATABASE, AZURE_TENANT_ID, CODE_PEPPER, SESSION_SECRET, ADMIN_PASSWORD
node scripts/run-sql.js db/01_schema.sql db/02_procs.sql db/03_seed.sql
npm start
```

Locally the app signs in with your Entra account (in the browser, once), and your address must be allowed by the SQL
firewall. On App Service, set `SQL_SERVER`, `SQL_DATABASE`, `CODE_PEPPER`, `SESSION_SECRET` and `ADMIN_PASSWORD` as
app settings, and run `db/04_permissions.sql` to give the app's identity its limited rights.

The workflow in `.github/workflows/deploy.yml` checks every push. Deploying is a manual run, after pointing the four
values at the top of the file at your own Azure resources.
