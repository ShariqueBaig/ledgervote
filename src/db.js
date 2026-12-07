'use strict';
/*
 * Database access for LedgerVote.
 *
 * There is no password or connection-string secret anywhere:
 *  - On Azure App Service the app signs in to Azure SQL with its
 *    system-assigned MANAGED IDENTITY (Microsoft Entra token).
 *  - On a developer laptop it opens a browser sign-in once (Entra user).
 * The SQL server has "Microsoft Entra-only authentication" switched on, so
 * SQL logins/passwords are rejected outright.
 */
const sql = require('mssql');
const { ManagedIdentityCredential, InteractiveBrowserCredential } = require('@azure/identity');

const ON_AZURE = Boolean(process.env.WEBSITE_SITE_NAME);

function makeCredential() {
  // mssql clones its config, which drops class-prototype methods; expose getToken as an own property.
  if (ON_AZURE) {
    const mi = new ManagedIdentityCredential();
    return { getToken: (scopes, options) => mi.getToken(scopes, options) };
  }
  return localDevCredential();
}

/* Developer laptop only: browser sign-in once, then a token cache (encrypted with
   Windows DPAPI) + an authentication record so later runs are silent. */
function localDevCredential() {
  const fs = require('fs');
  const os = require('os');
  const path = require('path');
  const identity = require('@azure/identity');
  let persist = false;
  try {
    identity.useIdentityPlugin(require('@azure/identity-cache-persistence').cachePersistencePlugin);
    persist = true;
  } catch { /* plugin optional */ }

  const recordFile = path.join(os.homedir(), '.ledgervote-dev-auth.json');
  let record = fs.existsSync(recordFile)
    ? identity.deserializeAuthenticationRecord(fs.readFileSync(recordFile, 'utf8'))
    : undefined;
  const cred = new InteractiveBrowserCredential({
    tenantId: process.env.AZURE_TENANT_ID || 'organizations',
    redirectUri: 'http://localhost:8400',
    authenticationRecord: record,
    tokenCachePersistenceOptions: persist ? { enabled: true, name: 'ledgervote-dev' } : undefined,
  });
  let signingIn = null;
  return {
    getToken: async (scopes, options) => {
      if (!record && persist) {
        signingIn = signingIn || cred.authenticate(scopes).then((r) => {
          record = r;
          fs.writeFileSync(recordFile, identity.serializeAuthenticationRecord(r));
        });
        await signingIn;
      }
      return cred.getToken(scopes, options);
    },
  };
}

const config = {
  server: process.env.SQL_SERVER,            // e.g. ledgervote-sql-7k2.database.windows.net
  database: process.env.SQL_DATABASE || 'ledgervote',
  port: 1433,
  options: { encrypt: true, trustServerCertificate: false },
  authentication: { type: 'token-credential', options: { credential: makeCredential() } },
  pool: { max: 6, min: 0, idleTimeoutMillis: 60000 },
  // serverless DB may be auto-paused (resume ~30-60 s); locally also allow time for the browser sign-in
  connectionTimeout: ON_AZURE ? 90000 : 300000,
  requestTimeout: 60000,
};

let poolPromise = null;

async function getPool() {
  if (!config.server) throw new Error('SQL_SERVER environment variable is not set.');
  if (!poolPromise) {
    poolPromise = new sql.ConnectionPool(config).connect().catch((err) => {
      poolPromise = null;
      throw err;
    });
  }
  return poolPromise;
}

// Transient errors worth retrying (serverless resume, failover, throttling)
const TRANSIENT = new Set([40613, 40197, 40501, 49918, 49919, 49920, 4060, 10928, 10929, 'ESOCKET', 'ETIMEOUT']);

function isTransient(err) {
  return TRANSIENT.has(err && (err.number || err.code)) ||
         (err && err.originalError && TRANSIENT.has(err.originalError.number));
}

/**
 * Execute a stored procedure.
 * params: { Name: [sql.Type, value] }
 * returns: { recordsets, ms }
 */
async function proc(name, params = {}, attempt = 1) {
  const started = process.hrtime.bigint();
  try {
    const pool = await getPool();
    const req = pool.request();
    for (const [key, [type, value]] of Object.entries(params)) req.input(key, type, value);
    const result = await req.execute(name);
    const ms = Number(process.hrtime.bigint() - started) / 1e6;
    return { recordsets: result.recordsets, ms };
  } catch (err) {
    if (attempt < 4 && isTransient(err)) {
      await new Promise((r) => setTimeout(r, 2000 * attempt));
      return proc(name, params, attempt + 1);
    }
    throw err;
  }
}

/** Run a raw batch (only used for ledger system procedures that cannot be wrapped). */
async function batch(text, params = {}) {
  const pool = await getPool();
  const req = pool.request();
  for (const [key, [type, value]] of Object.entries(params)) req.input(key, type, value);
  return req.query(text);
}

module.exports = { sql, proc, batch, getPool, ON_AZURE };
