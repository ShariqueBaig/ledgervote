'use strict';
const crypto = require('crypto');
const express = require('express');
const rateLimit = require('express-rate-limit');
const { sql, proc } = require('../db');
const codes = require('../codes');

const router = express.Router();
const wrap = (fn) => (req, res, next) => fn(req, res, next).catch(next);
const id = (v) => {
  const n = Number.parseInt(v, 10);
  return Number.isInteger(n) && n > 0 ? n : null;
};
const clip = (v, n) => {
  const s = String(v == null ? '' : v).trim().slice(0, n);
  return s.length ? s : null;
};

/* ---------- Sign-in ---------- */
const loginLimiter = rateLimit({ windowMs: 15 * 60 * 1000, limit: 10, standardHeaders: 'draft-7', legacyHeaders: false });

function safeEqual(a, b) {
  const ha = crypto.createHash('sha256').update(String(a)).digest();
  const hb = crypto.createHash('sha256').update(String(b)).digest();
  return crypto.timingSafeEqual(ha, hb);
}

router.get('/login', (req, res) => res.render('admin-login', { title: 'Admin sign-in', error: null }));

router.post('/login', loginLimiter, (req, res) => {
  const expected = process.env.ADMIN_PASSWORD;
  if (expected && safeEqual(req.body.password || '', expected)) {
    req.session.admin = true;
    return res.redirect('/admin');
  }
  return res.status(401).render('admin-login', { title: 'Admin sign-in', error: 'Wrong password.' });
});

router.post('/logout', (req, res) => {
  req.session = null;
  res.redirect('/');
});

router.use((req, res, next) => (req.session && req.session.admin ? next() : res.redirect('/admin/login')));

/* ---------- Dashboard ---------- */
router.get('/', wrap(async (req, res) => {
  const { recordsets } = await proc('dbo.usp_ListElections');
  res.render('admin', { title: 'Admin', elections: recordsets[0], flash: req.query.ok || null });
}));

router.post('/elections', wrap(async (req, res) => {
  const opens = new Date(req.body.opens + ':00+05:00');   // form inputs are Pakistan time
  const closes = new Date(req.body.closes + ':00+05:00');
  if (Number.isNaN(opens.getTime()) || Number.isNaN(closes.getTime()) || closes <= opens) {
    return res.redirect('/admin?ok=' + encodeURIComponent('Check the dates: closing must be after opening.'));
  }
  const { recordsets } = await proc('dbo.usp_CreateElection', {
    Title: [sql.NVarChar(120), clip(req.body.title, 120) || 'Untitled election'],
    Description: [sql.NVarChar(600), clip(req.body.description, 600)],
    OpensAt: [sql.DateTime2(0), opens],
    ClosesAt: [sql.DateTime2(0), closes],
  });
  res.redirect(`/admin/e/${recordsets[0][0].ElectionId}`);
}));

/* ---------- One election ---------- */
async function electionView(electionId) {
  const [e, v] = await Promise.all([
    proc('dbo.usp_GetElection', { ElectionId: [sql.Int, electionId] }),
    proc('dbo.usp_ListVoters', { ElectionId: [sql.Int, electionId] }),
  ]);
  return { election: e.recordsets[0][0], candidates: e.recordsets[1], voters: v.recordsets[0] };
}

router.get('/e/:id', wrap(async (req, res, next) => {
  const electionId = id(req.params.id);
  if (!electionId) return next();
  const data = await electionView(electionId);
  if (!data.election) return next();
  res.render('admin-election', { title: data.election.Title, ...data, issued: null, flash: req.query.ok || null });
}));

router.post('/e/:id/status', wrap(async (req, res) => {
  const electionId = id(req.params.id);
  const status = ['Draft', 'Open', 'Closed'].includes(req.body.status) ? req.body.status : 'Draft';
  await proc('dbo.usp_SetElectionStatus', { ElectionId: [sql.Int, electionId], Status: [sql.VarChar(10), status] });
  res.redirect(`/admin/e/${electionId}?ok=` + encodeURIComponent(`Status set to ${status}.`));
}));

router.post('/e/:id/candidates', wrap(async (req, res) => {
  const electionId = id(req.params.id);
  await proc('dbo.usp_AddCandidate', {
    ElectionId: [sql.Int, electionId],
    FullName: [sql.NVarChar(80), clip(req.body.name, 80) || 'Unnamed'],
    Program: [sql.NVarChar(40), clip(req.body.program, 40)],
    Slogan: [sql.NVarChar(120), clip(req.body.slogan, 120)],
    Manifesto: [sql.NVarChar(800), clip(req.body.manifesto, 800)],
  });
  res.redirect(`/admin/e/${electionId}?ok=` + encodeURIComponent('Candidate added.'));
}));

router.post('/candidates/:cid', wrap(async (req, res) => {
  const electionId = id(req.body.election);
  await proc('dbo.usp_UpdateCandidate', {
    CandidateId: [sql.Int, id(req.params.cid)],
    FullName: [sql.NVarChar(80), clip(req.body.name, 80) || 'Unnamed'],
    Program: [sql.NVarChar(40), clip(req.body.program, 40)],
    Slogan: [sql.NVarChar(120), clip(req.body.slogan, 120)],
    Manifesto: [sql.NVarChar(800), clip(req.body.manifesto, 800)],
  });
  res.redirect(`/admin/e/${electionId}?ok=` + encodeURIComponent('Candidate updated — the old version is kept in the ledger history (see Audit).'));
}));

/* Issue one-time voting codes. The plain codes are shown ONCE; only hashes are stored. */
router.post('/e/:id/codes', wrap(async (req, res, next) => {
  const electionId = id(req.params.id);
  if (!electionId) return next();
  const count = Math.min(Math.max(Number.parseInt(req.body.count, 10) || 10, 1), 50);
  const wanted = String(req.body.erps || '').split(/[\s,;]+/).filter((x) => /^\d{5}$/.test(x));

  const before = await electionView(electionId);
  const pool = before.voters.filter((v) => !v.HasVoted);
  const targets = wanted.length
    ? pool.filter((v) => wanted.includes(v.ErpId))
    : pool.filter((v) => !v.HasCode).concat(pool.filter((v) => v.HasCode)).slice(0, count);

  const issued = [];
  for (const v of targets) {
    const code = codes.newVotingCode();
    // eslint-disable-next-line no-await-in-loop
    await proc('dbo.usp_IssueToken', {
      ElectionId: [sql.Int, electionId],
      VoterId: [sql.Int, v.VoterId],
      CodeHash: [sql.Binary(32), codes.hashVotingCode(code)],
    });
    issued.push({ erp: v.ErpId, name: v.FullName, code });
  }
  const data = await electionView(electionId);
  res.render('admin-election', { title: data.election.Title, ...data, issued, flash: `${issued.length} code(s) issued. Copy them now — they cannot be shown again.` });
}));

/* Import or update voters: one per line, "ERP, Full name, Program" */
router.post('/voters', wrap(async (req, res) => {
  const back = id(req.body.election);
  let n = 0;
  for (const line of String(req.body.rows || '').split(/\r?\n/).slice(0, 500)) {
    const [erp, name, program] = line.split(',').map((s) => s && s.trim());
    if (!/^\d{5}$/.test(erp || '') || !name) continue;
    // eslint-disable-next-line no-await-in-loop
    await proc('dbo.usp_UpsertVoter', {
      ErpId: [sql.VarChar(10), erp],
      FullName: [sql.NVarChar(80), name.slice(0, 80)],
      Program: [sql.NVarChar(40), (program || 'Unspecified').slice(0, 40)],
    });
    n += 1;
  }
  res.redirect((back ? `/admin/e/${back}` : '/admin') + '?ok=' + encodeURIComponent(`${n} voter(s) imported.`));
}));

module.exports = router;
