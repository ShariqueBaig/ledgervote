'use strict';
const path = require('path');
const fs = require('fs');

// Local development: read .env (never committed). On Azure, values come from App Settings.
const envFile = path.join(__dirname, '.env');
if (fs.existsSync(envFile)) {
  for (const line of fs.readFileSync(envFile, 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/);
    if (m && !(m[1] in process.env)) process.env[m[1]] = m[2];
  }
}

const express = require('express');
const helmet = require('helmet');
const cookieSession = require('cookie-session');
const { ON_AZURE } = require('./src/db');
const fmt = require('./src/format');

const ASSET_VERSION = Date.now().toString(36); // busts the CSS cache on every deploy/restart
const app = express();
app.set('view engine', 'ejs');
app.set('views', path.join(__dirname, 'views'));
app.set('trust proxy', 1); // App Service terminates TLS in front of the app

app.use(helmet({
  contentSecurityPolicy: {
    directives: {
      defaultSrc: ["'self'"],
      scriptSrc: ["'self'"],
      styleSrc: ["'self'"],
      styleSrcAttr: ["'unsafe-inline'"],   // small layout tweaks in templates; no inline <style> or scripts
      imgSrc: ["'self'", 'data:'],
      formAction: ["'self'"],
      frameAncestors: ["'none'"],
      upgradeInsecureRequests: ON_AZURE ? [] : null,
    },
  },
}));
app.use(express.urlencoded({ extended: false, limit: '200kb' }));
app.use(express.json({ limit: '50kb' }));
app.use(cookieSession({
  name: 'lv_admin',
  keys: [process.env.SESSION_SECRET || process.env.CODE_PEPPER || 'dev-only-secret'],
  httpOnly: true,
  sameSite: 'strict',
  secure: ON_AZURE,
  maxAge: 4 * 60 * 60 * 1000,
}));
app.use('/static', express.static(path.join(__dirname, 'public'), { maxAge: '1h' }));

app.use((req, res, next) => {
  res.locals.fmt = fmt;
  res.locals.path = req.path;
  res.locals.isAdmin = Boolean(req.session && req.session.admin);
  res.locals.onAzure = ON_AZURE;
  res.locals.assetVersion = ASSET_VERSION;
  next();
});

app.use('/', require('./src/routes/public'));
app.use('/audit', require('./src/routes/audit'));
app.use('/admin', require('./src/routes/admin'));

app.get('/healthz', (req, res) => res.json({ ok: true }));

app.use((req, res) => res.status(404).render('error', { title: 'Not found', message: 'That page does not exist.' }));

// eslint-disable-next-line no-unused-vars
app.use((err, req, res, next) => {
  console.error(err);
  const waking = /timeout|paused|not currently available|40613/i.test(String(err && err.message));
  res.status(500).render('error', {
    title: waking ? 'The database is waking up' : 'Something went wrong',
    message: waking
      ? 'The serverless database pauses itself when idle to stay free. It is resuming now — refresh in about a minute.'
      : (err && err.message) || 'Unexpected error',
  });
});

const port = process.env.PORT || 3000;
app.listen(port, () => console.log(`LedgerVote listening on http://localhost:${port} (azure=${ON_AZURE})`));
