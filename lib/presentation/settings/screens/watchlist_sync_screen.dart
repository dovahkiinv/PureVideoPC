import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:purevideo/core/services/watchlist_sync_service.dart';
import 'package:purevideo/core/utils/device_utils.dart';
import 'package:purevideo/di/injection_container.dart';
import 'package:purevideo/presentation/settings/widgets/qr_login_dialog.dart';
import 'package:purevideo/presentation/settings/widgets/qr_login_scanner_screen.dart';

class WatchlistSyncScreen extends StatefulWidget {
  const WatchlistSyncScreen({super.key});

  @override
  State<WatchlistSyncScreen> createState() => _WatchlistSyncScreenState();
}

class _WatchlistSyncScreenState extends State<WatchlistSyncScreen> {
  final WatchlistSyncService _syncService = getIt<WatchlistSyncService>();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _emailController.text = _syncService.email ?? '';
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool createAccount}) async {
    FocusScope.of(context).unfocus();
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (createAccount) {
      await _syncService.createAccount(email, password);
    } else {
      await _syncService.signIn(email, password);
    }
  }

  Future<void> _showQrLoginDialog() async {
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const QrLoginDialog(),
    );
  }

  Future<void> _scanAndApproveQrLogin() async {
    final sessionId = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => const QrLoginScannerScreen(),
      ),
    );
    if (sessionId == null || !mounted) return;

    final codeController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Zatwierdź logowanie PureVideo Sync'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Porównaj sześciocyfrowy kod z kodem obok QR na telewizorze lub komputerze. Wpisz go, aby zatwierdzić logowanie.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: codeController,
              autofocus: true,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                const LengthLimitingTextInputFormatter(6),
              ],
              decoration: const InputDecoration(
                labelText: 'Kod z ekranu TV/PC',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.pin_outlined),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Anuluj'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            icon: const Icon(Icons.verified_user_outlined),
            label: const Text('Zatwierdź'),
          ),
        ],
      ),
    );
    final confirmationCode = codeController.text;
    codeController.dispose();
    if (confirmed != true || !mounted) return;

    try {
      await _syncService.approveQrLoginSession(
        sessionId: sessionId,
        confirmationCode: confirmationCode,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Logowanie zatwierdzone. TV/PC zaloguje się za chwilę.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      final message = error is FormatException
          ? error.message
          : 'Nie udało się zatwierdzić logowania QR.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 700;
    final canDisplayQr = Platform.isWindows ||
        (Platform.isAndroid && DeviceUtils.isTv);
    final canScanQr = Platform.isAndroid && !DeviceUtils.isTv;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Synchronizacja listy'),
        centerTitle: !isWide,
      ),
      body: AnimatedBuilder(
        animation: _syncService,
        builder: (context, _) {
          final isSignedIn = _syncService.isSignedIn;
          final isBusy = _syncService.isBusy;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.all(24),
                shrinkWrap: true,
                children: [
                  const Icon(
                    Icons.cloud_sync_outlined,
                    size: 54,
                    color: Color(0xFFE50914),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Moja lista na Twoich urządzeniach',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Zaloguj się tym samym kontem na Androidzie/Bravii i Windowsie. Lista, historia oglądania i obserwowane seriale synchronizują się między urządzeniami; dane pozostają dostępne lokalnie offline.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context)
                              .colorScheme
                              .onSurface
                              .withAlpha(180),
                        ),
                  ),
                  const SizedBox(height: 24),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                isSignedIn
                                    ? Icons.cloud_done_outlined
                                    : Icons.cloud_off_outlined,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _syncService.statusLabel,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (isBusy)
                                const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                            ],
                          ),
                          if (isSignedIn) ...[
                            const SizedBox(height: 10),
                            Text(
                              _syncService.email ?? '',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ],
                          if (_syncService.errorMessage != null &&
                              _syncService.status !=
                                  WatchlistSyncStatus.error &&
                              _syncService.status !=
                                  WatchlistSyncStatus.offline) ...[
                            const SizedBox(height: 8),
                            Text(
                              _syncService.errorMessage!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (!isSignedIn) ...[
                    TextField(
                      controller: _emailController,
                      enabled: !isBusy,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(
                        labelText: 'E-mail',
                        prefixIcon: Icon(Icons.email_outlined),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _passwordController,
                      enabled: !isBusy,
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.password],
                      onSubmitted: (_) => _submit(createAccount: false),
                      decoration: InputDecoration(
                        labelText: 'Hasło (minimum 6 znaków)',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          tooltip: _obscurePassword
                              ? 'Pokaż hasło'
                              : 'Ukryj hasło',
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        FilledButton.icon(
                          onPressed: isBusy
                              ? null
                              : () => _submit(createAccount: false),
                          icon: const Icon(Icons.login),
                          label: const Text('Zaloguj się'),
                        ),
                        OutlinedButton.icon(
                          onPressed: isBusy
                              ? null
                              : () => _submit(createAccount: true),
                          icon: const Icon(Icons.person_add_alt_1),
                          label: const Text('Utwórz konto'),
                        ),
                      ],
                    ),
                    if (canScanQr) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .primaryContainer
                              .withAlpha(90),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withAlpha(90),
                          ),
                        ),
                        child: const Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.info_outline, size: 20),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Aby zalogować TV/PC kodem QR, najpierw zaloguj się tutaj do PureVideo Sync (lub utwórz konto). Po zalogowaniu pojawi się przycisk „Zeskanuj kod z TV/PC”.',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (canDisplayQr) ...[
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: isBusy ? null : _showQrLoginDialog,
                        icon: const Icon(Icons.qr_code_2),
                        label: const Text('Pokaż kod do logowania telefonem'),
                      ),
                    ],
                  ] else ...[
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        FilledButton.icon(
                          onPressed: isBusy
                              ? null
                              : () async {
                                  await _syncService.syncNow();
                                },
                          icon: const Icon(Icons.sync),
                          label: const Text('Synchronizuj teraz'),
                        ),
                        if (canScanQr)
                          OutlinedButton.icon(
                            onPressed: isBusy ? null : _scanAndApproveQrLogin,
                            icon: const Icon(Icons.qr_code_scanner),
                            label: const Text('Zeskanuj kod z TV/PC'),
                          ),
                        OutlinedButton.icon(
                          onPressed: isBusy
                              ? null
                              : () async {
                                  await _syncService.signOut();
                                },
                          icon: const Icon(Icons.logout),
                          label: const Text('Wyloguj'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 24),
                  Text(
                    'Konto synchronizacji jest oddzielne od kont do serwisów filmowych. Nie udostępnia ono haseł do tych serwisów.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context)
                              .colorScheme
                              .onSurface
                              .withAlpha(150),
                        ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
