'use strict';
/*
 * Run one or more .sql files against the Azure SQL database, batch by batch
 * (batches are separated by lines containing only GO, like sqlcmd/SSMS).
 * Usage:  node scripts/run-sql.js db/01_schema.sql db/02_procs.sql
 * Locally this opens a browser sign-in (Microsoft Entra) the first time.
 */
const fs = require('fs');
const path = require('path');

const envFile = path.join(__dirname, '..', '.env');
if (fs.existsSync(envFile)) {
  for (const line of fs.readFileSync(envFile, 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/);
    if (m && !(m[1] in process.env)) process.env[m[1]] = m[2];
  }
}

const { getPool } = require('../src/db');

(async () => {
  const files = process.argv.slice(2);
  if (!files.length) {
    console.error('usage: node scripts/run-sql.js <file.sql> [...]');
    process.exit(2);
  }
  const pool = await getPool();
  for (const file of files) {
    const text = fs.readFileSync(file, 'utf8');
    const batches = text.split(/^\s*GO\s*$/im).map((b) => b.trim()).filter(Boolean);
    console.log(`\n== ${file}: ${batches.length} batch(es)`);
    for (const [i, b] of batches.entries()) {
      const first = b.split('\n').find((l) => l.trim() && !l.trim().startsWith('--') && !l.trim().startsWith('/*') && !l.trim().startsWith('*')) || '';
      try {
        const r = await pool.request().batch(b);
        console.log(`  ok  [${i + 1}] ${first.trim().slice(0, 90)}`);
        (r.recordsets || []).forEach((rs) => rs.length && console.table(rs.slice(0, 25)));
      } catch (err) {
        console.error(`  ERR [${i + 1}] ${first.trim().slice(0, 90)}\n      ${err.message}`);
        process.exitCode = 1;
        if (!process.env.CONTINUE_ON_ERROR) { await pool.close(); return; }
      }
    }
  }
  await pool.close();
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
