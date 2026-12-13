'use strict';

const { createHash, timingSafeEqual } = require('node:crypto');

function hashSecret(value) {
  return createHash('sha256').update(String(value), 'utf8').digest('hex');
}

function safeHashEquals(expectedHex, candidate) {
  if (typeof expectedHex !== 'string' || typeof candidate !== 'string') {
    return false;
  }
  const expected = Buffer.from(expectedHex, 'hex');
  const actual = Buffer.from(hashSecret(candidate), 'hex');
  return expected.length === actual.length && timingSafeEqual(expected, actual);
}

function isSessionId(value) {
  return typeof value === 'string' && /^[A-Za-z0-9_-]{32}$/.test(value);
}

function isConfirmationCode(value) {
  return typeof value === 'string' && /^\d{6}$/.test(value);
}

module.exports = { hashSecret, safeHashEquals, isSessionId, isConfirmationCode };
