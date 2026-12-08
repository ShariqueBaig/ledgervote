'use strict';
const express = require('express');
const rateLimit = require('express-rate-limit');
const { sql, proc, batch, ON_AZURE } = require('../db');
const codes = require('../codes');

const router = express.Router();
const wrap = (fn) => (req, res, next) => fn(req, res, next).catch(next);
const id = (v) => {
  const n = Number.parseInt(v, 10);
  return Number.isInteger(n) && n > 0 ? n : null;
};

// Brute-force protection on the two endpoints that take secrets
const voteLimiter = rateLimit({ windowMs: 10 * 60 * 1000, limit: 30, standardHeaders: 'draft-7', legacyHeaders: false });

const VOTE_ERRORS = {
  50001: 'This election is not open for voting right now.',
  50002: 'That ERP ID and voting code do not match. Check both and try again.',
  50003: 'A ballot has already been cast for this voter in this election. Each voter can vote once.',
  50004: 'That candidate is not standing in this election.',
  2627: 'A ballot has already been cast for this voter in this election. Each voter can vote once.',
  2601: 'A ballot has already been cast for this voter in this election. Each voter can vote once.',
};

/* ---------- Home ---------- */
router.get('/', wrap(async (req, res) => {
  const { recordsets, ms } = await proc('dbo.usp_ListElections');
  res.render('index', { title: 'Elections', elections: recordsets[0], ms });
}));

/* ---------- Election page + ballot ---------- */
async function loadElection(electionId) {
  const { recordsets, ms } = await proc('dbo.usp_GetElection', { ElectionId: [sql.Int, electionId] });
  return { election: recordsets[0][0], candidates: recordsets[1], ms };
}

router.get('/e/:id', wrap(async (req, res, next) => {
  const electionId = id(req.params.id);
  if (!electionId) return next();
  const { election, candidates, ms } = await loadElection(electionId);
  if (!election) return next();
  res.render('election', { title: election.Title, election, candidates, ms, error: null, form: {} });
}));

router.post('/e/:id/vote', voteLimiter, wrap(async (req, res, next) => {
  const electionId = id(req.params.id);
  if (!electionId) return next();
  const erp = String(req.body.erp || '').trim().slice(0, 10);
  const code = String(req.body.code || '').trim();
  const candidateId = id(req.body.candidate);

  const fail = async (message) => {
    const { election, candidates, ms } = await loadElection(electionId);
    if (!election) return next();
    return res.status(400).render('election', {
      title: election.Title, election, candidates, ms, error: message, form: { erp, candidate: candidateId },
    });
  };

  if (!/^\d{5}$/.test(erp)) return fail('Enter your 5-digit ERP ID.');
  if (codes.normalize(code).length !== 8) return fail('Enter the 8-character voting code you were given (e.g. K7QM-3XPA).');
  if (!candidateId) return fail('Choose a candidate.');

  const receipt = codes.newReceipt();
  try {
    const { recordsets, ms } = await proc('dbo.usp_CastVote', {
      ElectionId: [sql.Int, electionId],
      ErpId: [sql.VarChar(10), erp],
      CodeHash: [sql.Binary(32), codes.hashVotingCode(code)],
      CandidateId: [sql.Int, candidateId],
      ReceiptHash: [sql.Binary(32), codes.hashReceipt(receipt)],
    });
    const ballot = recordsets[0][0];
    const { election } = await loadElection(electionId);
    return res.render('receipt', { title: 'Ballot recorded', election, receipt, ballot, ms });
  } catch (err) {
    const n = err.number || (err.originalError && err.originalError.info && err.originalError.info.number);
    if (VOTE_ERRORS[n]) return fail(VOTE_ERRORS[n]);
    throw err;
  }
}));

/* ---------- Results + time-travel replay ---------- */
router.get('/e/:id/results', wrap(async (req, res, next) => {
  const electionId = id(req.params.id);
  if (!electionId) return next();
  const { election, ms } = await loadElection(electionId);
  if (!election) return next();
  res.render('results', { title: `Results — ${election.Title}`, election, ms });
}));

router.get('/api/e/:id/results', wrap(async (req, res, next) => {
  const electionId = id(req.params.id);
  if (!electionId) return next();
  const at = req.query.at ? new Date(req.query.at) : null;
  const { recordsets, ms } = await proc('dbo.usp_ResultsAt', {
    ElectionId: [sql.Int, electionId],
    At: [sql.DateTime2(3), at && !Number.isNaN(at.getTime()) ? at : null],
  });
  const { election } = await loadElection(electionId);
  res.json({ at, ms: Math.round(ms), voted: election.Voted, eligible: election.Eligible, results: recordsets[0] });
}));

router.get('/api/e/:id/timeline', wrap(async (req, res, next) => {
  const electionId = id(req.params.id);
  if (!electionId) return next();
  const { recordsets, ms } = await proc('dbo.usp_Timeline', { ElectionId: [sql.Int, electionId] });
  res.json({ ms: Math.round(ms), ballots: recordsets[0].map((b) => [new Date(b.CastAt).getTime(), b.CandidateId]) });
}));

/* ---------- Verify a receipt ---------- */
router.get('/verify', (req, res) => res.render('verify', { title: 'Verify your ballot', receipt: '', result: null, notFound: false, ms: null }));

router.post('/verify', voteLimiter, wrap(async (req, res) => {
  const receipt = String(req.body.receipt || '').trim().toUpperCase().slice(0, 20);
  const { recordsets, ms } = await proc('dbo.usp_VerifyReceipt', { ReceiptHash: [sql.Binary(32), codes.hashReceipt(receipt)] });
  const result = recordsets[0][0] || null;
  res.render('verify', { title: 'Verify your ballot', receipt, result, notFound: !result, ms });
}));

/* ---------- Proof it's running on Azure ---------- */
router.get('/system', wrap(async (req, res) => {
  const t0 = process.hrtime.bigint();
  const { recordsets, ms } = await proc('dbo.usp_SystemInfo');
  const roundTrip = Number(process.hrtime.bigint() - t0) / 1e6;
  const info = recordsets[0][0];
  // The app is DENY-ed on dbo, which also hides table metadata from it; ledger history is
  // visible through VIEW LEDGER CONTENT, so count live ledger tables from there instead.
  try {
    const r = await batch(`SELECT COUNT(*) AS n FROM sys.ledger_table_history h
      WHERE h.operation_type_desc = 'CREATE'
        AND NOT EXISTS (SELECT 1 FROM sys.ledger_table_history d
                        WHERE d.object_id = h.object_id AND d.operation_type_desc = 'DROP')`);
    if (r.recordset[0].n > 0) info.LedgerTables = r.recordset[0].n;
  } catch { /* keep the procedure's value */ }
  res.render('system', {
    title: 'System',
    info,
    ms,
    roundTrip,
    host: {
      onAzure: ON_AZURE,
      site: process.env.WEBSITE_SITE_NAME || '(local laptop)',
      region: process.env.REGION_NAME || '—',
      sku: process.env.WEBSITE_SKU || '—',
      instance: (process.env.WEBSITE_INSTANCE_ID || '').slice(0, 12) || '—',
      identity: ON_AZURE ? 'System-assigned managed identity' : 'Developer Entra sign-in (interactive)',
      node: process.version,
    },
  });
}));

module.exports = router;
