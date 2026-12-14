# PureVideo Sync QR login functions

The QR pairing endpoints in this directory are configured for the `purevideo-sync` Firebase project (the repository's `.firebaserc` default) and must be deployed before the QR flow can be used. The Flutter Firebase Analytics project remains `purevideo`; the sync service independently uses `FirebaseSyncConfig` and talks to `purevideo-sync`.

## Pairing protocol

1. A TV/PC creates a session and keeps its random polling secret only in memory.
2. The QR contains only a random, short-lived session ID. The six-digit confirmation code is shown beside the QR, not encoded in it.
3. A signed-in Android phone scans the QR, asks the user to compare and enter the displayed code, and approves the session using its Firebase ID token.
4. The TV/PC polls using the separate polling secret. After approval, the function returns a Firebase custom token once; the client exchanges it immediately for its own refresh session. The custom token and refresh token are never placed in the QR.

Sessions expire after three minutes, reject repeated code attempts, and are inaccessible to client SDK reads/writes under `firestore.rules`. Anonymous session creation is rate-limited per hashed client IP. Firestore TTL is configured for session and rate-limit records in `firestore.indexes.json`.

## Validate and deploy

```sh
npm --prefix functions install
npm --prefix functions test
firebase deploy --only functions,firestore:rules,firestore:indexes --project purevideo-sync
```

Before deploying, enable the Email/Password provider in Firebase Authentication for `purevideo-sync`, ensure the project has Cloud Functions and Firestore enabled, and check the billing/plan requirements for Cloud Functions in that project. The Android app needs camera permission to scan. Windows/Android TV can display the QR without needing a camera.
