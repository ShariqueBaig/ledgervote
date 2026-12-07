'use strict';
const crypto = require('crypto');

// No 0/O, 1/I/L: easy to read aloud and type
const ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

function randomCode(groups, size) {
  const out = [];
  for (let g = 0; g < groups; g++) {
    let s = '';
    for (let i = 0; i < size; i++) s += ALPHABET[crypto.randomInt(ALPHABET.length)];
    out.push(s);
  }
  return out.join('-');
}

const normalize = (code) => String(code || '').toUpperCase().replace(/[^A-Z0-9]/g, '');

function pepper() {
  const p = process.env.CODE_PEPPER;
  if (!p) throw new Error('CODE_PEPPER is not configured');
  return p;
}

/** One-time voting code: 8 chars (~40 bits). Only its peppered hash goes to the DB. */
const newVotingCode = () => randomCode(2, 4);
const hashVotingCode = (code) =>
  crypto.createHmac('sha256', pepper()).update(normalize(code)).digest();

/** Ballot receipt: 12 chars (~60 bits). Plain SHA-256 so anyone can recompute it. */
const newReceipt = () => 'LV-' + randomCode(3, 4);
const hashReceipt = (receipt) =>
  crypto.createHash('sha256').update('ledgervote-receipt:' + normalize(receipt).replace(/^LV/, '')).digest();

module.exports = { newVotingCode, hashVotingCode, newReceipt, hashReceipt, normalize };
