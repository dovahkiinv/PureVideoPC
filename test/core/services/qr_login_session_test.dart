import 'package:flutter_test/flutter_test.dart';
import 'package:purevideo/core/services/watchlist_sync_service.dart';

void main() {
  test('QR payload contains only the temporary session identifier', () {
    final session = QrLoginSession(
      sessionId: 'aBcDeFgHiJkLmNoPqRsTuVwXyZ012345',
      pollSecret: 'private-poll-secret',
      confirmationCode: '004219',
      expiresAt: DateTime.fromMillisecondsSinceEpoch(1800000000000),
    );

    expect(
      session.qrPayload,
      'purevideo-sync://qr-login/aBcDeFgHiJkLmNoPqRsTuVwXyZ012345',
    );
    expect(session.qrPayload, isNot(contains(session.pollSecret)));
    expect(session.qrPayload, isNot(contains(session.confirmationCode)));
  });
}
