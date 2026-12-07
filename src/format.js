'use strict';
// Display helpers. All times are stored in UTC and shown in Pakistan time (UTC+5).
const TZ = 'Asia/Karachi';

const dt = new Intl.DateTimeFormat('en-GB', {
  timeZone: TZ, day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false,
});
const tm = new Intl.DateTimeFormat('en-GB', { timeZone: TZ, hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false });

// mssql returns DATETIME2 values as JS Dates interpreted as UTC (useUTC default)
const date = (d) => (d ? dt.format(new Date(d)) + ' PKT' : '—');
const time = (d) => (d ? tm.format(new Date(d)) : '—');
const num = (n) => Number(n || 0).toLocaleString('en-US');
const pct = (a, b) => (b ? Math.round((1000 * a) / b) / 10 : 0);
const short = (hex, n = 10) => (hex ? `${hex.slice(0, n)}…${hex.slice(-6)}` : '—');

function phase(e, now = new Date()) {
  if (e.Status === 'Draft') return { key: 'draft', label: 'Draft' };
  if (e.Status === 'Closed' || now >= new Date(e.ClosesAt)) return { key: 'closed', label: 'Closed' };
  if (now < new Date(e.OpensAt)) return { key: 'soon', label: 'Opens soon' };
  return { key: 'live', label: 'Voting open' };
}

module.exports = { date, time, num, pct, short, phase };
