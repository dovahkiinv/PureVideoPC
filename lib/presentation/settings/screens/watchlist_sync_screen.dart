import 'package:flutter/material.dart';
import 'package:purevideo/core/services/watchlist_sync_service.dart';
import 'package:purevideo/di/injection_container.dart';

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

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 700;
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
                    'Zaloguj się tym samym kontem na Androidzie/Bravii i Windowsie. Lista pozostaje zapisana lokalnie i działa offline.',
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
