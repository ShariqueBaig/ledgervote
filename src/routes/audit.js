'use strict';
const express = require('express');
const rateLimit = require('express-rate-limit');
const { sql, proc, batch } = require('../db');

const router = express.Router();
const wrap = (fn) => (req, res, next) => fn(req, res, next).catch(next);
const actionLimiter = rateLimit({ windowMs: 5 * 60 * 1000, limit: 20, standardHeaders: 'draft-7', legacyHeaders: false });

async function auditData() {
  const [blocks, digests, history, elections] = await Promise.all([
    proc('dbo.usp_LedgerBlocks', { Top: [sql.Int, 6] }),
    proc('dbo.usp_ListDigests', { Top: [sql.Int, 6] }),
    proc('dbo.usp_CandidateHistory', { Top: [sql.Int, 12] }),
    proc('dbo.usp_ListElections'),
  ]);
  return {
    blocks: blocks.recordsets[0],
    stats: blocks.recordsets[1][0],
    digests: digests.recordsets[0],
    history: history.recordsets[0],
    elections: elections.recordsets[0].filter((e) => e.Voted > 0),
  };
}

function render(res, extra = {}) {
  return auditData().then((data) => res.render('audit', { title: 'Integrity audit', ...data, flash: null, ...extra }));
}

router.get('/', wrap(async (req, res) => render(res)));

/* Ask Azure SQL for a signed-off summary (digest) of the whole ledger right now,
   and keep it so the database can later be checked against it. */
router.post('/digest', actionLimiter, wrap(async (req, res) => {
  const t0 = Date.now();
  const result = await batch('EXEC sys.sp_generate_database_ledger_digest;');
  const json = result.recordset && result.recordset[0] && result.recordset[0].latest_digest;
  if (!json) {
    return render(res, { flash: { kind: 'warn', title: 'No closed block yet', body: 'Azure SQL closes a ledger block every 30 seconds. Try again in a moment.' } });
  }
  const digest = JSON.parse(json);
  await proc('dbo.usp_SaveDigest', { BlockId: [sql.BigInt, digest.block_id], DigestJson: [sql.NVarChar(4000), json] });
  return render(res, {
    flash: {
      kind: 'ok',
      title: `Digest saved for block #${digest.block_id}`,
      body: `Hash ${digest.hash} — generated in ${Date.now() - t0} ms.`,
    },
  });
}));

/* Recompute every hash in the ledger and compare with the saved digests. */
router.post('/verify', actionLimiter, wrap(async (req, res) => {
  const { recordsets } = await proc('dbo.usp_ListDigests', { Top: [sql.Int, 20] });
  const saved = recordsets[0];
  if (!saved.length) {
    return render(res, { flash: { kind: 'warn', title: 'Nothing to verify against', body: 'Generate a digest first.' } });
  }
  const digests = '[' + saved.map((d) => d.DigestJson).join(',') + ']';
  const t0 = Date.now();
  try {
    await batch('EXEC sys.sp_verify_database_ledger @digests;', { digests: [sql.NVarChar(sql.MAX), digests] });
    return render(res, {
      flash: {
        kind: 'ok',
        title: 'Ledger verification succeeded',
        body: `Azure SQL recomputed the hashes of every ledger table and block and they match all ${saved.length} saved digest(s). Nothing has been altered. (${Date.now() - t0} ms)`,
      },
    });
  } catch (err) {
    return render(res, { flash: { kind: 'bad', title: 'Ledger verification FAILED', body: err.message } });
  }
}));

/* Try to change a ballot as the database owner and show what Azure SQL says. */
router.post('/tamper', actionLimiter, wrap(async (req, res) => {
  const electionId = Number.parseInt(req.body.election, 10) || 1;
  const kind = req.body.kind === 'delete' ? 'delete' : 'update';
  const { recordsets } = await proc('dbo.usp_TamperAttempt', {
    ElectionId: [sql.Int, electionId],
    Kind: [sql.VarChar(10), kind],
  });
  const r = recordsets[0][0];
  return render(res, {
    tamper: r,
    flash: r.Succeeded
      ? { kind: 'bad', title: 'The change went through', body: r.Message }
      : { kind: 'ok', title: `Blocked by Azure SQL (error ${r.ErrorNumber})`, body: r.Message },
  });
}));

module.exports = router;
