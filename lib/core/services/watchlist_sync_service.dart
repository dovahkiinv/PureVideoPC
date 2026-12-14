import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:hive/hive.dart';
import 'package:purevideo/core/config/firebase_sync_config.dart';
import 'package:purevideo/core/services/secure_storage_service.dart';
import 'package:purevideo/core/services/settings_service.dart';
import 'package:purevideo/core/services/watch_profile_merger.dart';
import 'package:purevideo/core/services/watched_service.dart';
import 'package:purevideo/data/models/watch_profile.dart';
import 'package:purevideo/data/models/watch_progress.dart';
import 'package:purevideo/data/models/watched_model.dart';

const String _refreshTokenStorageKey = 'pv_list_sync_refresh_token';
const String _syncEmailStorageKey = 'pv_list_sync_email';
const String _syncUserIdStorageKey = 'pv_list_sync_user_id';

class QrLoginSession {
  final String sessionId;
  final String pollSecret;
  final String confirmationCode;
  final DateTime expiresAt;

  const QrLoginSession({
    required this.sessionId,
    required this.pollSecret,
    required this.confirmationCode,
    required this.expiresAt,
  });

  /// The QR contains only a short-lived, random session identifier. The
  /// separate polling secret stays in memory on the TV/PC and is never encoded.
  String get qrPayload => 'purevideo-sync://qr-login/$sessionId';
}

/// Uses Firebase Authentication, Firestore REST APIs, and HTTPS Cloud
/// Functions so Android/TV and Windows share the same sync and QR flow.
class WatchlistSyncService extends ChangeNotifier with WidgetsBindingObserver {
  final Dio _dio;
  final SettingsService _settings;
  final WatchedService _watched;
  final WatchProfileMerger _profileMerger = const WatchProfileMerger();
  final WatchProgressMerger _progressMerger = const WatchProgressMerger();

  WatchlistSyncService({
    required Dio dio,
    required SettingsService settings,
    required WatchedService watched,
  })  : _dio = dio,
        _settings = settings,
        _watched = watched;

  StreamSubscription<BoxEvent>? _settingsSubscription;
  StreamSubscription<List<WatchedMovieModel>>? _watchedSubscription;
  Timer? _syncDebounce;
  Timer? _periodicSyncTimer;
  bool _initialized = false;
  bool _disposed = false;
  bool _isSyncing = false;
  bool _syncRequestedWhileBusy = false;
  bool _applyingRemoteData = false;
  List<WatchProgressRecord>? _pendingImportedProgressSnapshot;

  String? _email;
  String? _userId;
  String? _idToken;
  String? _refreshToken;
  DateTime? _idTokenExpiresAt;
  DateTime? _lastSyncAt;
  WatchlistSyncStatus _status = WatchlistSyncStatus.signedOut;
  String? _errorMessage;

  bool get isSignedIn =>
      _userId != null && _refreshToken != null && _refreshToken!.isNotEmpty;
  bool get isBusy =>
      _status == WatchlistSyncStatus.signingIn ||
      _status == WatchlistSyncStatus.syncing;
  String? get email => _email;
  DateTime? get lastSyncAt => _lastSyncAt;
  WatchlistSyncStatus get status => _status;
  String? get errorMessage => _errorMessage;

  String get statusLabel {
    switch (_status) {
      case WatchlistSyncStatus.signedOut:
        return 'Nie zalogowano — lista działa lokalnie';
      case WatchlistSyncStatus.signingIn:
        return 'Logowanie…';
      case WatchlistSyncStatus.syncing:
        return 'Synchronizowanie listy, historii i obserwowanych seriali…';
      case WatchlistSyncStatus.synced:
        final lastSync = _lastSyncAt;
        if (lastSync == null) return 'Synchronizacja zakończona';
        final local = lastSync.toLocal().toString();
        return 'Zsynchronizowano: ${local.substring(0, 16)}';
      case WatchlistSyncStatus.offline:
        return 'Brak połączenia — lista pozostaje zapisana lokalnie';
      case WatchlistSyncStatus.error:
        return _errorMessage ?? 'Nie udało się zsynchronizować listy';
    }
  }

  /// Starts listening for local list/profile edits and restores an existing
  /// Firebase session without blocking the app's local startup.
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    _settingsSubscription = _settings.box.watch().listen(_onSettingsChanged);
    _watchedSubscription = _watched.watchedStream.listen((watched) {
      final pendingSnapshot = _pendingImportedProgressSnapshot;
      if (pendingSnapshot != null) {
        final eventRecords = watched
            .map(WatchProgressRecord.fromWatched)
            .where((record) => record.sources.isNotEmpty)
            .toList(growable: false);
        if (_progressMerger.recordsEqual(eventRecords, pendingSnapshot)) {
          _pendingImportedProgressSnapshot = null;
          return;
        }
      }
      _scheduleSync();
    });

    _email = await SecureStorageService.getData(_syncEmailStorageKey);
    _userId = await SecureStorageService.getData(_syncUserIdStorageKey);
    _refreshToken =
        await SecureStorageService.getData(_refreshTokenStorageKey);
    if (_refreshToken == null || _refreshToken!.isEmpty) {
      _refreshToken = null;
      _setStatus(WatchlistSyncStatus.signedOut);
      return;
    }

    _setStatus(WatchlistSyncStatus.syncing);
    _ensurePeriodicSync();
    unawaited(_restoreSessionAndSync());
  }

  Future<bool> createAccount(String email, String password) =>
      _authenticate(email, password, create: true);

  Future<bool> signIn(String email, String password) =>
      _authenticate(email, password, create: false);

  Future<QrLoginSession> createQrLoginSession() async {
    if (isSignedIn) {
      throw const FormatException(
        'To urządzenie jest już zalogowane do PureVideo Sync.',
      );
    }
    final data = await _callQrFunction('createQrLoginSession', const <String, dynamic>{});
    final sessionId = data['sessionId']?.toString() ?? '';
    final pollSecret = data['pollSecret']?.toString() ?? '';
    final confirmationCode = data['confirmationCode']?.toString() ?? '';
    final expiresAtMillis = int.tryParse(data['expiresAtMillis']?.toString() ?? '');
    if (sessionId.isEmpty ||
        pollSecret.isEmpty ||
        confirmationCode.length != 6 ||
        expiresAtMillis == null) {
      throw const FormatException(
        'Firebase zwrócił nieprawidłową sesję logowania QR.',
      );
    }
    return QrLoginSession(
      sessionId: sessionId,
      pollSecret: pollSecret,
      confirmationCode: confirmationCode,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expiresAtMillis),
    );
  }

  Future<void> approveQrLoginSession({
    required String sessionId,
    required String confirmationCode,
  }) async {
    if (!isSignedIn) {
      throw const FormatException(
        'Zaloguj się do PureVideo Sync na telefonie przed zatwierdzeniem.',
      );
    }
    if (!RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(sessionId) ||
        confirmationCode.length != 6 ||
        confirmationCode.codeUnits.any((digit) => digit < 48 || digit > 57)) {
      throw const FormatException('Wpisz sześciocyfrowy kod z ekranu TV/PC.');
    }
    final token = await _validIdToken();
    await _callQrFunction(
      'approveQrLoginSession',
      {
        'sessionId': sessionId,
        'confirmationCode': confirmationCode,
      },
      idToken: token,
    );
  }

  /// Polls a pending QR session. On approval, the short-lived Firebase custom
  /// token is exchanged immediately for this device's normal refresh session.
  Future<String> pollQrLoginSession(QrLoginSession session) async {
    final data = await _callQrFunction(
      'pollQrLoginSession',
      {
        'sessionId': session.sessionId,
        'pollSecret': session.pollSecret,
      },
    );
    final status = data['status']?.toString() ?? 'pending';
    if (status != 'approved') return status;

    final customToken = data['customToken']?.toString();
    if (customToken == null || customToken.isEmpty) {
      throw const FormatException(
        'Brak tokenu jednorazowego logowania. Utwórz nowy kod QR.',
      );
    }
    try {
      final response = await _dio.postUri(
        _authUri('accounts:signInWithCustomToken'),
        data: {
          'token': customToken,
          'returnSecureToken': true,
        },
      );
      await _acceptAuthResponse(_asMap(response.data));
      await syncNow();
      return 'completed';
    } catch (error) {
      throw FormatException(_friendlyError(error));
    }
  }

  Future<Map<String, dynamic>> _callQrFunction(
    String functionName,
    Map<String, dynamic> data, {
    String? idToken,
  }) async {
    final uri = Uri.parse(
      '${FirebaseSyncConfig.functionsBaseUrl}/$functionName',
    );
    try {
      final response = await _dio.postUri(
        uri,
        data: data,
        options: Options(
          headers: {
            if (idToken != null) 'Authorization': 'Bearer $idToken',
          },
        ),
      );
      return _asMap(response.data);
    } on DioException catch (error) {
      final body = _asMap(error.response?.data);
      final detail = _asMap(body['error']);
      final code = detail['code']?.toString();
      if (error.response?.statusCode == 404 && code == null) {
        throw const FormatException(
          'Usługa logowania QR nie jest wdrożona w Firebase. Wdróż funkcje Cloud Functions.',
        );
      }
      final message = switch (code) {
        'INVALID_CONFIRMATION_CODE' =>
          'Kod potwierdzający jest nieprawidłowy. Sprawdź kod na ekranie TV/PC.',
        'QR_SESSION_EXPIRED' => 'Kod QR wygasł. Utwórz nową sesję logowania.',
        'QR_SESSION_NOT_PENDING' =>
          'Ta sesja QR została już użyta lub anulowana.',
        'QR_SESSION_LOCKED' =>
          'Zbyt wiele błędnych kodów. Utwórz nową sesję QR na TV/PC.',
        'INVALID_QR_SESSION' =>
          'Nieprawidłowa sesja QR. Zamknij okno i wygeneruj nowy kod.',
        'UNAUTHENTICATED' => 'Zaloguj się do PureVideo Sync na telefonie.',
        'QR_RATE_LIMITED' =>
          'Wygenerowano zbyt wiele kodów QR. Odczekaj chwilę i spróbuj ponownie.',
        _ => _friendlyError(error),
      };
      throw FormatException(message);
    }
  }

  Future<bool> _authenticate(
    String email,
    String password, {
    required bool create,
  }) async {
    final normalizedEmail = email.trim();
    if (!normalizedEmail.contains('@')) {
      _setStatus(WatchlistSyncStatus.error, 'Wpisz poprawny adres e-mail.');
      return false;
    }
    if (password.length < 6) {
      _setStatus(
        WatchlistSyncStatus.error,
        'Hasło musi mieć co najmniej 6 znaków.',
      );
      return false;
    }

    _setStatus(WatchlistSyncStatus.signingIn);
    try {
      final endpoint = create ? 'accounts:signUp' : 'accounts:signInWithPassword';
      final response = await _dio.postUri(
        _authUri(endpoint),
        data: {
          'email': normalizedEmail,
          'password': password,
          'returnSecureToken': true,
        },
      );
      await _acceptAuthResponse(_asMap(response.data), fallbackEmail: normalizedEmail);
      await syncNow();
      return true;
    } catch (error) {
      _setStatus(WatchlistSyncStatus.error, _friendlyError(error));
      return false;
    }
  }

  Future<void> signOut() async {
    _syncDebounce?.cancel();
    _periodicSyncTimer?.cancel();
    _periodicSyncTimer = null;
    _idToken = null;
    _refreshToken = null;
    _userId = null;
    _email = null;
    _idTokenExpiresAt = null;
    _lastSyncAt = null;
    await SecureStorageService.deleteData(_refreshTokenStorageKey);
    await SecureStorageService.deleteData(_syncEmailStorageKey);
    await SecureStorageService.deleteData(_syncUserIdStorageKey);
    _setStatus(WatchlistSyncStatus.signedOut);
  }

  Future<bool> syncNow() async {
    if (!isSignedIn) return false;
    if (_isSyncing) {
      _syncRequestedWhileBusy = true;
      return true;
    }

    _isSyncing = true;
    var succeeded = false;
    try {
      do {
        _syncRequestedWhileBusy = false;
        _setStatus(WatchlistSyncStatus.syncing);
        try {
          await _syncAllProfiles();
          succeeded = true;
        } catch (error) {
          succeeded = false;
          final offline = _isNetworkError(error);
          _setStatus(
            offline ? WatchlistSyncStatus.offline : WatchlistSyncStatus.error,
            _friendlyError(error),
          );
          break;
        }
      } while (_syncRequestedWhileBusy);

      if (succeeded) {
        _lastSyncAt = DateTime.now();
        _setStatus(WatchlistSyncStatus.synced);
      }
      return succeeded;
    } finally {
      _isSyncing = false;
    }
  }

  Future<void> _restoreSessionAndSync() async {
    try {
      await _refreshIdToken();
      await syncNow();
    } catch (error) {
      if (_firebaseErrorCode(error) == 'INVALID_GRANT') {
        await SecureStorageService.deleteData(_refreshTokenStorageKey);
        await SecureStorageService.deleteData(_syncUserIdStorageKey);
        _periodicSyncTimer?.cancel();
        _periodicSyncTimer = null;
        _refreshToken = null;
        _userId = null;
        _idToken = null;
        _idTokenExpiresAt = null;
        _setStatus(
          WatchlistSyncStatus.error,
          'Sesja wygasła. Zaloguj się ponownie; lokalna lista jest zachowana.',
        );
      } else {
        _setStatus(
          _isNetworkError(error)
              ? WatchlistSyncStatus.offline
              : WatchlistSyncStatus.error,
          _friendlyError(error),
        );
      }
    }
  }

  Future<void> _acceptAuthResponse(
    Map<String, dynamic> data, {
    String? fallbackEmail,
  }) async {
    _idToken = (data['idToken'] ?? data['id_token'])?.toString();
    _refreshToken = (data['refreshToken'] ?? data['refresh_token'])?.toString();
    _userId = (data['localId'] ?? data['user_id'])?.toString();
    _email = (data['email'] ?? fallbackEmail)?.toString();

    final expiresIn = int.tryParse(
          (data['expiresIn'] ?? data['expires_in'])?.toString() ?? '',
        ) ??
        3600;
    _idTokenExpiresAt = DateTime.now().add(Duration(seconds: expiresIn));

    if (_idToken == null || _refreshToken == null || _userId == null) {
      throw const FormatException('Firebase nie zwrócił danych sesji.');
    }
    await SecureStorageService.saveData(
      _refreshTokenStorageKey,
      _refreshToken!,
    );
    await SecureStorageService.saveData(_syncUserIdStorageKey, _userId!);
    if (_email != null) {
      await SecureStorageService.saveData(_syncEmailStorageKey, _email!);
    }
    _ensurePeriodicSync();
  }

  Future<String> _validIdToken() async {
    final tokenExpiresAt = _idTokenExpiresAt;
    if (_idToken != null &&
        tokenExpiresAt != null &&
        tokenExpiresAt.isAfter(DateTime.now().add(const Duration(minutes: 1)))) {
      return _idToken!;
    }
    await _refreshIdToken();
    if (_idToken == null) {
      throw const FormatException('Nie udało się odświeżyć sesji Firebase.');
    }
    return _idToken!;
  }

  Future<void> _refreshIdToken() async {
    final refreshToken = _refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      throw const FormatException('Brak sesji logowania.');
    }

    final response = await _dio.postUri(
      _authUri('token', host: 'securetoken.googleapis.com'),
      data: {
        'grant_type': 'refresh_token',
        'refresh_token': refreshToken,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    await _acceptAuthResponse(_asMap(response.data), fallbackEmail: _email);
  }

  Future<void> _syncAllProfiles() async {
    final userId = _userId;
    if (userId == null) throw const FormatException('Brak zalogowanego konta.');

    final remoteProfiles = await _readRemoteProfiles(userId);
    for (final localProfile in _settings.getWatchProfiles()) {
      final remoteProfile = remoteProfiles[localProfile.id];
      if (remoteProfile == null) {
        await _writeRemoteProfile(userId, localProfile);
        continue;
      }

      final selected = _profileMerger.merge(localProfile, remoteProfile);
      if (!_profileMerger.profilesEqual(selected, localProfile)) {
        _applyingRemoteData = true;
        try {
          await _settings.setWatchProfileData(selected);
        } finally {
          _applyingRemoteData = false;
        }
      }
      if (!_profileMerger.profilesEqual(selected, remoteProfile)) {
        await _writeRemoteProfile(userId, selected);
      }
    }
    await _syncWatchProgress(userId);
  }

  Future<Map<String, WatchProfile>> _readRemoteProfiles(String userId) async {
    final uri = Uri.https(
      'firestore.googleapis.com',
      '/v1/projects/${FirebaseSyncConfig.projectId}/databases/(default)/documents/users/${Uri.encodeComponent(userId)}/profiles',
      const {'pageSize': '10'},
    );
    final response = await _authenticatedGet(uri);
    final documents = _asMap(response.data)['documents'];
    if (documents is! List) return {};

    final profiles = <String, WatchProfile>{};
    for (final rawDocument in documents) {
      final fields = _asMap(_asMap(rawDocument)['fields']);
      final rawId = _firestoreString(fields['profileId']);
      final rawSnapshot = _firestoreString(fields['snapshotJson']);
      if (rawId == null || rawSnapshot == null) continue;
      try {
        final decoded = jsonDecode(rawSnapshot);
        if (decoded is! Map) continue;
        final profile = WatchProfile.fromMap(decoded);
        if (_isProfileId(profile.id)) profiles[profile.id] = profile;
      } catch (_) {
        // Ignore malformed documents; local profiles remain untouched.
      }
    }
    return profiles;
  }

  Future<void> _syncWatchProgress(String userId) async {
    final remoteRecords = await _readRemoteWatchProgress(userId);
    // Take the local snapshot after the network read so progress updated while
    // Firestore is responding cannot be overwritten by a stale pre-request view.
    final localRecords = _watched.getProgressSnapshot();
    var merged = _progressMerger.merge(localRecords, remoteRecords);

    if (!_progressMerger.recordsEqual(merged, localRecords)) {
      // WatchedService re-merges with its latest snapshot at the point of
      // writing, closing the small race between this snapshot and the import.
      final applied = _watched.applyProgressSnapshot(merged);
      if (applied == null) {
        _pendingImportedProgressSnapshot = null;
      } else {
        merged = applied;
        // Match the resulting event by value, so a concurrent local progress
        // update is not accidentally swallowed while an import is in flight.
        _pendingImportedProgressSnapshot = applied;
      }
    }

    final remoteById = {for (final record in remoteRecords) record.id: record};
    final changed = merged.where((record) {
      final remote = remoteById[record.id];
      return remote == null ||
          !_progressMerger.recordsEqual([record], [remote]);
    }).toList(growable: false);
    for (var offset = 0; offset < changed.length; offset += 25) {
      final batch = changed.skip(offset).take(25).toList(growable: false);
      await _writeRemoteWatchProgressBatch(userId, batch);
    }
  }

  Future<List<WatchProgressRecord>> _readRemoteWatchProgress(
    String userId,
  ) async {
    final records = <WatchProgressRecord>[];
    String? pageToken;
    var pageCount = 0;
    do {
      final query = <String, String>{'pageSize': '1000'};
      if (pageToken != null && pageToken.isNotEmpty) {
        query['pageToken'] = pageToken;
      }
      final uri = Uri.https(
        'firestore.googleapis.com',
        '/v1/projects/${FirebaseSyncConfig.projectId}/databases/(default)/documents/users/${Uri.encodeComponent(userId)}/watchHistory',
        query,
      );
      final response = await _authenticatedGet(uri);
      final body = _asMap(response.data);
      final documents = body['documents'];
      if (documents is List) {
        for (final rawDocument in documents) {
          final fields = _asMap(_asMap(rawDocument)['fields']);
          final rawSnapshot = _firestoreString(fields['snapshotJson']);
          if (rawSnapshot == null) continue;
          try {
            final decoded = jsonDecode(rawSnapshot);
            if (decoded is Map) {
              records.add(WatchProgressRecord.fromMap(decoded));
            }
          } catch (_) {
            // Ignore one damaged remote progress record without blocking sync.
          }
        }
      }
      pageToken = body['nextPageToken']?.toString();
      pageCount++;
    } while (pageToken != null && pageToken.isNotEmpty && pageCount < 10);
    return records;
  }

  Future<void> _writeRemoteWatchProgressBatch(
    String userId,
    List<WatchProgressRecord> records,
  ) async {
    if (records.isEmpty) return;
    final uri = Uri.https(
      'firestore.googleapis.com',
      '/v1/projects/${FirebaseSyncConfig.projectId}/databases/(default)/documents:commit',
    );
    final writes = records.map((record) {
      final documentName =
          'projects/${FirebaseSyncConfig.projectId}/databases/(default)/documents/users/$userId/watchHistory/${record.id}';
      return {
        'update': {
          'name': documentName,
          'fields': {
            'progressId': {'stringValue': record.id},
            'updatedAtMillis': {
              'integerValue': record.updatedAtMillis.toString(),
            },
            'snapshotJson': {'stringValue': jsonEncode(record.toMap())},
          },
        },
      };
    }).toList(growable: false);
    await _authenticatedPost(uri, data: {'writes': writes});
  }

  Future<void> _writeRemoteProfile(
    String userId,
    WatchProfile profile,
  ) async {
    final documentName =
        'projects/${FirebaseSyncConfig.projectId}/databases/(default)/documents/users/$userId/profiles/${profile.id}';
    final uri = Uri.https(
      'firestore.googleapis.com',
      '/v1/projects/${FirebaseSyncConfig.projectId}/databases/(default)/documents:commit',
    );
    final fields = <String, dynamic>{
      'profileId': {'stringValue': profile.id},
      'updatedAtMillis': {
        'integerValue': profile.updatedAtMillis.toString(),
      },
      'snapshotJson': {'stringValue': jsonEncode(profile.toMap())},
    };

    await _authenticatedPost(
      uri,
      data: {
        'writes': [
          {
            'update': {
              'name': documentName,
              'fields': fields,
            },
          },
        ],
      },
    );
  }

  Future<Response<dynamic>> _authenticatedGet(Uri uri) async {
    var token = await _validIdToken();
    try {
      return await _dio.getUri(
        uri,
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
    } on DioException catch (error) {
      if (error.response?.statusCode != 401) rethrow;
      await _refreshIdToken();
      token = await _validIdToken();
      return _dio.getUri(
        uri,
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
    }
  }

  Future<Response<dynamic>> _authenticatedPost(
    Uri uri, {
    required Object data,
  }) async {
    var token = await _validIdToken();
    try {
      return await _dio.postUri(
        uri,
        data: data,
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
    } on DioException catch (error) {
      if (error.response?.statusCode != 401) rethrow;
      await _refreshIdToken();
      token = await _validIdToken();
      return _dio.postUri(
        uri,
        data: data,
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
    }
  }

  bool _isProfileId(String id) =>
      id == '1' || id == '2' || id == '3' || id == '4';

  void _onSettingsChanged(BoxEvent event) {
    if (_disposed || _applyingRemoteData || !isSignedIn) return;
    final key = event.key?.toString();
    if (key == null) return;
    if (key == 'watchProfileNamesJson' ||
        key == 'myListJson' ||
        key.startsWith('myListJson_profile_') ||
        key.startsWith('watchProfileUpdatedAt_') ||
        key.startsWith('followedSeriesChanges_')) {
      _scheduleSync();
    }
  }

  void _scheduleSync() {
    if (!isSignedIn || _disposed) return;
    _syncDebounce?.cancel();
    _syncDebounce = Timer(const Duration(milliseconds: 650), () {
      unawaited(syncNow());
    });
  }

  /// Pulls remote edits while the app stays open; lifecycle resume also syncs
  /// immediately so adds and tombstones reach foreground devices automatically.
  void _ensurePeriodicSync() {
    if (!isSignedIn || _disposed || _periodicSyncTimer != null) return;
    _periodicSyncTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      unawaited(syncNow());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && isSignedIn) {
      _scheduleSync();
    }
  }

  Uri _authUri(String endpoint, {String host = 'identitytoolkit.googleapis.com'}) =>
      Uri.https(host, '/v1/$endpoint', {'key': FirebaseSyncConfig.apiKey});

  void _setStatus(WatchlistSyncStatus status, [String? message]) {
    _status = status;
    _errorMessage = message;
    if (!_disposed) notifyListeners();
  }

  String? _firebaseErrorCode(Object error) {
    if (error is! DioException) return null;
    final data = error.response?.data;
    if (data is! Map) return null;
    final firebaseError = data['error'];
    if (firebaseError is! Map) return null;
    final message = firebaseError['message']?.toString();
    return message?.split(':').first.toUpperCase();
  }

  bool _isNetworkError(Object error) {
    if (error is! DioException) return false;
    return error.response == null ||
        error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout;
  }

  String _friendlyError(Object error) {
    final code = _firebaseErrorCode(error);
    switch (code) {
      case 'EMAIL_EXISTS':
        return 'Konto z tym adresem już istnieje — wybierz „Zaloguj się”.';
      case 'INVALID_LOGIN_CREDENTIALS':
      case 'EMAIL_NOT_FOUND':
      case 'INVALID_PASSWORD':
        return 'Nieprawidłowy adres e-mail lub hasło.';
      case 'WEAK_PASSWORD':
        return 'Hasło musi mieć co najmniej 6 znaków.';
      case 'USER_DISABLED':
        return 'To konto zostało wyłączone.';
      case 'OPERATION_NOT_ALLOWED':
        return 'Logowanie e-mail/hasło nie jest włączone w Firebase.';
      case 'TOO_MANY_ATTEMPTS_TRY_LATER':
        return 'Zbyt wiele prób. Spróbuj ponownie później.';
      case 'INVALID_GRANT':
        return 'Sesja wygasła. Zaloguj się ponownie.';
    }

    if (error is DioException) {
      if (_isNetworkError(error)) {
        return 'Brak połączenia z internetem. Lista nadal działa lokalnie.';
      }
      if (error.response?.statusCode == 403) {
        return 'Firestore odrzucił dostęp. Sprawdź i opublikuj bezpieczne reguły bazy.';
      }
      if (error.response?.statusCode == 404) {
        return 'Nie znaleziono projektu lub bazy Firestore. Sprawdź konfigurację Firebase.';
      }
      if (error.response?.statusCode == 400 && code == null) {
        return 'Firebase odrzucił żądanie. Sprawdź konfigurację i dane logowania.';
      }
    }
    if (error is FormatException) return error.message;
    return 'Nie udało się połączyć z Firebase. Lista lokalna jest zachowana.';
  }

  Map<String, dynamic> _asMap(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  String? _firestoreString(dynamic field) {
    if (field is! Map) return null;
    return field['stringValue']?.toString();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _syncDebounce?.cancel();
    _periodicSyncTimer?.cancel();
    _settingsSubscription?.cancel();
    _watchedSubscription?.cancel();
    super.dispose();
  }
}

enum WatchlistSyncStatus {
  signedOut,
  signingIn,
  syncing,
  synced,
  offline,
  error,
}
