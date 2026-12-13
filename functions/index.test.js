'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const functions = require('./index');

test('QR endpoints are exported as HTTPS functions', () => {
  for (const name of [
    'createQrLoginSession',
    'approveQrLoginSession',
    'pollQrLoginSession',
  ]) {
    assert.equal(typeof functions[name], 'function');
  }
});
