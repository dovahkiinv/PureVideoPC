'use strict';

const { randomBytes, randomInt } = require('node:crypto');
const admin = require('firebase-admin');
const { getAuth } = require('firebase-admin/auth');
const { FieldValue, getFirestore, Timestamp } = require('firebase-admin/firestore');
const { onRequest } = require('firebase-functions/v2/https');
const {
  hashSecret,
  safeHashEquals,
  isSessionId,
  isConfirmationCode,
} = require('./security');

admin.initializeApp();

const REGION = 'us-central1';
const COLLECTION = 'qrLoginSessions';
const SESSION_TTL_MS = 3 * 60 * 1000;
const CREATE_RATE_WINDOW_MS = 15 * 60 * 1000;
const MAX_CREATE_SESSIONS_PER_WINDOW = 12;
const MAX_CODE_ATTEMPTS = 5;
const auth = getAuth();
const db = getFirestore();

function fail(res, status, code, message) {
  res.status(status).json({ error: { code, message } });
}

function jsonPost(handler) {
  return onRequest(
    {
      region: REGION,
      timeoutSeconds: 30,
      memory: '256MiB',
      maxInstances: 20,
    },
    async (req, res) => {
      res.set('Cache-Control', 'no-store, max-age=0');
      res.set('Pragma', 'no-cache');
      res.set('X-Content-Type-Options', 'nosniff');

      if (req.method !== 'POST') {
        res.set('Allow', 'POST');
        return fail(res, 405, 'METHOD_NOT_ALLOWED', 'Use POST.');
      }
      if (!req.is('application/json')) {
        return fail(res, 415, 'JSON_REQUIRED', 'Send a JSON request body.');
      }
      const body = req.body && typeof req.body === 'object' && !Array.isArray(req.body)
        ? req.body
        : {};
      if (Buffer.byteLength(JSON.stringify(body), 'utf8') > 8192) {
        return fail(res, 413, 'REQUEST_TOO_LARGE', 'Request body is too large.');
      }

      try {
        return await handler(req, res, body);
      } catch (error) {
        // Do not log request bodies, QR secrets, ID tokens, or custom tokens.
        console.error('QR login function failed:', error?.code || 'unknown');
        return fail(res, 500, 'INTERNAL', 'Temporary server error.');
      }
    },
  );
}

async function requireSignedInUser(req) {
  const header = req.get('authorization') || '';
  const match = /^Bearer\s+(.+)$/i.exec(header);
  if (!match) return null;
  try {
    return await auth.verifyIdToken(match[1], true);
  } catch (_) {
    return null;
  }
}

function getSessionRef(sessionId) {
  return db.collection(COLLECTION).doc(sessionId);
}

function isExpired(data, now = Date.now()) {
  const expiry = data.expiresAt;
  return !expiry || typeof expiry.toMillis !== 'function' || expiry.toMillis() <= now;
}

async function consumeCreateQuota(req) {
  const clientIp = req.ip || req.socket?.remoteAddress;
  if (!clientIp) return true;

  const ref = db.collection('qrLoginRateLimits').doc(hashSecret(clientIp));
  const now = Date.now();
  let allowed = true;
  await db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(ref);
    const data = snapshot.exists ? snapshot.data() : null;
    const windowOpen = data?.expiresAt &&
        typeof data.expiresAt.toMillis === 'function' &&
        data.expiresAt.toMillis() > now;
    const count = windowOpen ? (data.count || 0) : 0;
    if (count >= MAX_CREATE_SESSIONS_PER_WINDOW) {
      allowed = false;
      return;
    }
    transaction.set(ref, {
      count: count + 1,
      expiresAt: Timestamp.fromMillis(now + CREATE_RATE_WINDOW_MS),
    });
  });
  return allowed;
}

exports.createQrLoginSession = jsonPost(async (req, res) => {
  if (!(await consumeCreateQuota(req))) {
    return fail(res, 429, 'QR_RATE_LIMITED', 'Too many QR login requests.');
  }
  const sessionId = randomBytes(24).toString('base64url');
  const pollSecret = randomBytes(32).toString('base64url');
  const confirmationCode = String(randomInt(0, 1_000_000)).padStart(6, '0');
  const expiresAtMillis = Date.now() + SESSION_TTL_MS;
  const expiresAt = Timestamp.fromMillis(expiresAtMillis);

  await getSessionRef(sessionId).create({
    status: 'pending',
    pollSecretHash: hashSecret(pollSecret),
    confirmationCodeHash: hashSecret(`${sessionId}:${confirmationCode}`),
    attempts: 0,
    createdAt: FieldValue.serverTimestamp(),
    expiresAt,
  });

  return res.status(200).json({
    sessionId,
    pollSecret,
    confirmationCode,
    expiresAtMillis,
  });
});

exports.approveQrLoginSession = jsonPost(async (req, res, body) => {
  const user = await requireSignedInUser(req);
  if (!user) {
    return fail(res, 401, 'UNAUTHENTICATED', 'Sign in to PureVideo Sync first.');
  }

  const { sessionId, confirmationCode } = body;
  if (!isSessionId(sessionId) || !isConfirmationCode(confirmationCode)) {
    return fail(res, 400, 'INVALID_QR_REQUEST', 'Invalid QR session or code.');
  }

  const ref = getSessionRef(sessionId);
  let outcome = { status: 'approved' };
  await db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists) {
      outcome = { status: 'missing' };
      return;
    }
    const data = snapshot.data();
    if (data.status !== 'pending') {
      outcome = { status: data.status === 'expired' ? 'expired' : 'not-pending' };
      return;
    }
    if (isExpired(data)) {
      transaction.update(ref, { status: 'expired' });
      outcome = { status: 'expired' };
      return;
    }
    if ((data.attempts || 0) >= MAX_CODE_ATTEMPTS) {
      transaction.update(ref, { status: 'locked' });
      outcome = { status: 'locked' };
      return;
    }

    const validCode = safeHashEquals(
      data.confirmationCodeHash,
      `${sessionId}:${confirmationCode}`,
    );
    if (!validCode) {
      const attempts = (data.attempts || 0) + 1;
      transaction.update(ref, {
        attempts,
        ...(attempts >= MAX_CODE_ATTEMPTS ? { status: 'locked' } : {}),
      });
      outcome = {
        status: attempts >= MAX_CODE_ATTEMPTS ? 'locked' : 'bad-code',
      };
      return;
    }

    transaction.update(ref, {
      status: 'approved',
      approvedUid: user.uid,
      approvedAt: FieldValue.serverTimestamp(),
    });
  });

  switch (outcome.status) {
    case 'approved':
      return res.status(200).json({ status: 'approved' });
    case 'bad-code':
      return fail(res, 400, 'INVALID_CONFIRMATION_CODE', 'The confirmation code is incorrect.');
    case 'locked':
      return fail(res, 429, 'QR_SESSION_LOCKED', 'Too many confirmation attempts.');
    case 'expired':
      return fail(res, 410, 'QR_SESSION_EXPIRED', 'The QR session has expired.');
    case 'not-pending':
      return fail(res, 409, 'QR_SESSION_NOT_PENDING', 'The QR session is no longer pending.');
    default:
      return fail(res, 404, 'QR_SESSION_EXPIRED', 'The QR session was not found.');
  }
});

exports.pollQrLoginSession = jsonPost(async (_req, res, body) => {
  const { sessionId, pollSecret } = body;
  if (!isSessionId(sessionId) || typeof pollSecret !== 'string' || pollSecret.length < 40) {
    return fail(res, 400, 'INVALID_QR_REQUEST', 'Invalid QR session.');
  }

  const ref = getSessionRef(sessionId);
  const snapshot = await ref.get();
  if (!snapshot.exists) {
    return fail(res, 410, 'QR_SESSION_EXPIRED', 'The QR session was not found.');
  }
  const data = snapshot.data();
  if (!safeHashEquals(data.pollSecretHash, pollSecret)) {
    return fail(res, 403, 'INVALID_QR_SESSION', 'The QR polling secret is invalid.');
  }
  if ((data.status === 'pending' || data.status === 'approved') && isExpired(data)) {
    await ref.update({
      status: 'expired',
      pollSecretHash: '',
      confirmationCodeHash: '',
    });
    return res.status(200).json({ status: 'expired' });
  }
  if (data.status === 'pending') {
    return res.status(200).json({ status: 'pending' });
  }
  if (data.status === 'expired' || data.status === 'locked') {
    return res.status(200).json({ status: 'expired' });
  }
  if (data.status !== 'approved' || typeof data.approvedUid !== 'string') {
    return res.status(200).json({ status: 'completed_elsewhere' });
  }

  // The custom token is created only after approval, returned only to the
  // holder of the separate polling secret, and never stored or put in the QR.
  const customToken = await auth.createCustomToken(data.approvedUid);
  const claimed = await db.runTransaction(async (transaction) => {
    const latest = await transaction.get(ref);
    if (!latest.exists) return false;
    const current = latest.data();
    if (current.status !== 'approved' || isExpired(current) ||
        !safeHashEquals(current.pollSecretHash, pollSecret)) {
      if (current.status === 'approved' && isExpired(current)) {
        transaction.update(ref, {
          status: 'expired',
          pollSecretHash: '',
          confirmationCodeHash: '',
        });
      }
      return false;
    }
    transaction.update(ref, {
      status: 'completed',
      claimedAt: FieldValue.serverTimestamp(),
      pollSecretHash: '',
      confirmationCodeHash: '',
    });
    return true;
  });

  if (!claimed) {
    return res.status(200).json({ status: 'completed_elsewhere' });
  }
  return res.status(200).json({ status: 'approved', customToken });
});
