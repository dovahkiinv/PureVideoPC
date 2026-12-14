import 'dart:async';

import 'package:flutter/material.dart';
import 'package:purevideo/core/services/watchlist_sync_service.dart';
import 'package:purevideo/di/injection_container.dart';
import 'package:qr_flutter/qr_flutter.dart';

class QrLoginDialog extends StatefulWidget {
  const QrLoginDialog({super.key});

  @override
  State<QrLoginDialog> createState() => _QrLoginDialogState();
}

class _QrLoginDialogState extends State<QrLoginDialog> {
  final WatchlistSyncService _syncService = getIt<WatchlistSyncService>();
  QrLoginSession? _session;
  String? _errorMessage;
  bool _creating = true;
  bool _completed = false;
  Timer? _countdownTimer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    unawaited(_createAndPoll());
  }

  Future<void> _createAndPoll() async {
    try {
      final session = await _syncService.createQrLoginSession();
      if (!mounted) return;
      setState(() {
        _session = session;
        _creating = false;
      });
      await _pollUntilFinished(session);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _errorMessage = _errorText(error);
      });
    }
  }

  Future<void> _pollUntilFinished(QrLoginSession session) async {
    while (mounted && !_completed) {
      if (!DateTime.now().isBefore(session.expiresAt)) {
        setState(() {
          _errorMessage = 'Kod QR wygasł. Zamknij to okno i utwórz nowy kod.';
        });
        return;
      }
      try {
        final status = await _syncService.pollQrLoginSession(session);
        if (status == 'completed') {
          if (!mounted) return;
          setState(() {
            _completed = true;
            _errorMessage = null;
          });
          await Future<void>.delayed(const Duration(milliseconds: 500));
          if (mounted) Navigator.of(context).pop(true);
          return;
        }
        if (status == 'expired' || status == 'completed_elsewhere') {
          setState(() {
            _errorMessage = 'Ta sesja QR nie jest już dostępna. Utwórz nowy kod.';
          });
          return;
        }
        if (mounted && _errorMessage != null) {
          setState(() => _errorMessage = null);
        }
      } catch (error) {
        if (mounted) setState(() => _errorMessage = _errorText(error));
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  String _errorText(Object error) => error is FormatException
      ? error.message
      : 'Nie udało się rozpocząć logowania QR. Spróbuj ponownie.';

  String _remainingLabel(QrLoginSession session) {
    final seconds = session.expiresAt.difference(_now).inSeconds.clamp(0, 9999);
    final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
    final remainder = (seconds % 60).toString().padLeft(2, '0');
    return '$minutes:$remainder';
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return AlertDialog(
      title: const Text('Zaloguj przez PureVideo Sync'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: 360,
          child: _creating
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 36),
                  child: Center(child: CircularProgressIndicator()),
                )
              : session == null
                  ? Text(_errorMessage ?? 'Nie udało się utworzyć kodu QR.')
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Na zalogowanym telefonie otwórz Ustawienia → Synchronizacja → Zeskanuj kod z TV/PC. Po skanowaniu wpisz kod potwierdzenia widoczny poniżej.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(12),
                          color: Colors.white,
                          child: QrImageView(
                            data: session.qrPayload,
                            size: 244,
                            backgroundColor: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Kod potwierdzenia — wpisz go na telefonie',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          '${session.confirmationCode.substring(0, 3)} ${session.confirmationCode.substring(3)}',
                          style: const TextStyle(
                            color: Color(0xFFE50914),
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 4,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text('Kod wygaśnie za ${_remainingLabel(session)}'),
                        if (_completed) ...[
                          const SizedBox(height: 10),
                          const Text('Zalogowano. Kończenie synchronizacji…'),
                        ] else if (_errorMessage != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _errorMessage!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ] else ...[
                          const SizedBox(height: 10),
                          const Text(
                            'Oczekiwanie na zatwierdzenie z telefonu…',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ],
                    ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Anuluj'),
        ),
      ],
    );
  }
}
