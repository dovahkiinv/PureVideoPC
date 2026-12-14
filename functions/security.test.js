'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const {
  hashSecret,
  safeHashEquals,
  isSessionId,
  isConfirmationCode,
} = require('./security');

test('session identifiers have sufficient URL-safe entropy shape', () => {
  assert.equal(isSessionId('a'.repeat(32)), true);
  assert.equal(isSessionId('short'), false);
  assert.equal(isSessionId('x'.repeat(31)), false);
  assert.equal(isSessionId('x'.repeat(33)), false);
  assert.equal(isSessionId(`${'x'.repeat(31)}.`), false);
});

test('poll secrets are compared by fixed-length digest', () => {
  const secret = 'a-random-secret-that-is-not-in-the-qr';
  assert.equal(safeHashEquals(hashSecret(secret), secret), true);
  assert.equal(safeHashEquals(hashSecret(secret), `${secret}x`), false);
  assert.equal(safeHashEquals('not-a-hash', secret), false);
});

test('display confirmation codes are exactly six digits', () => {
  assert.equal(isConfirmationCode('004219'), true);
  assert.equal(isConfirmationCode('4219'), false);
  assert.equal(isConfirmationCode('12A456'), false);
});
