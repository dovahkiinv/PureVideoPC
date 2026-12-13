import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

class QrLoginScannerScreen extends StatefulWidget {
  const QrLoginScannerScreen({super.key});

  @override
  State<QrLoginScannerScreen> createState() => _QrLoginScannerScreenState();
}

class _QrLoginScannerScreenState extends State<QrLoginScannerScreen> {
  bool _handled = false;

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final sessionId = _readSessionId(barcode.rawValue);
      if (sessionId == null) continue;
      _handled = true;
      Navigator.of(context).pop(sessionId);
      return;
    }
  }

  String? _readSessionId(String? rawValue) {
    if (rawValue == null) return null;
    final uri = Uri.tryParse(rawValue.trim());
    if (uri == null ||
        uri.scheme != 'purevideo-sync' ||
        uri.host != 'qr-login' ||
        uri.pathSegments.length != 1) {
      return null;
    }
    final id = uri.pathSegments.single;
    return RegExp(r'^[A-Za-z0-9_-]{20,64}$').hasMatch(id) ? id : null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Zeskanuj kod logowania'),
        actions: [
          IconButton(
            tooltip: 'Zamknij skaner',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(onDetect: _onDetect),
          IgnorePointer(
            child: Center(
              child: Container(
                width: 260,
                height: 260,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white, width: 3),
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 32,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'Zeskanuj kod QR widoczny w PureVideo Sync na telewizorze lub komputerze.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
