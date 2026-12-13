import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:hive/hive.dart';
import 'package:purevideo/core/config/firebase_sync_config.dart';
import 'package:purevideo/core/services/secure_storage_service.dart';
import 'package:purevideo/core/services/settings_service.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/data/models/watch_profile.dart';

const String _refreshTokenStorageKey = 'pv_list_sync_refresh_token';
const String _syncEmailStorageKey = 'pv_list_sync_email';
const String _syncUserIdStorageKey = 'pv_list_sync_user_id';

/// Uses Firebase Authentication and Firestore REST APIs so the same sync path
/// works on Android/TV and Windows without a Windows Firebase native plugin.
class WatchlistSyncService extends ChangeNotifier with WidgetsBindingObserver {
  final Dio _dio;
  final SettingsService _settings;

  WatchlistSyncService({required Dio dio, required SettingsService settings})
      : _dio = dio,
        _settings = settings;

  StreamSubscription<BoxEvent>? _settingsSubscription;
  Timer? _syncDebounce;
  bool _initialized = false;
  bool _disposed = false;
  bool _isSyncing = false;
  bool _syncRequestedWhileBusy = false;
  bool _applyingRemoteData = false;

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
        return 'Synchronizowanie listy…';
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
    unawaited(_restoreSessionAndSync());
  }

  Future<bool> createAccount(String email, String password) =>
      _authenticate(email, password, create: true);

  Future<bool> signIn(String email, String password) =>
      _authenticate(email, password, create: false);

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

      final selected = _resolveProfileConflict(localProfile, remoteProfile);
      if (!_profilesEqual(selected, localProfile)) {
        _applyingRemoteData = true;
        try {
          await _settings.setWatchProfileData(selected);
        } finally {
          _applyingRemoteData = false;
        }
      }
      if (!_profilesEqual(selected, remoteProfile)) {
        await _writeRemoteProfile(userId, selected);
      }
    }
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

  WatchProfile _resolveProfileConflict(
    WatchProfile local,
    WatchProfile remote,
  ) {
    // Preserve the user's old, pre-profile local list on its first cloud sync.
    if (local.updatedAtMillis == 0 && local.watchlist.isNotEmpty) {
      return _mergeProfiles(local, remote, preferRemoteName: true);
    }
    if (local.updatedAtMillis > remote.updatedAtMillis) return local;
    if (remote.updatedAtMillis > local.updatedAtMillis) return remote;
    if (_profilesEqual(local, remote)) return local;
    return _mergeProfiles(local, remote);
  }

  WatchProfile _mergeProfiles(
    WatchProfile local,
    WatchProfile remote, {
    bool preferRemoteName = false,
  }) {
    final movies = _mergeMovies(local.watchlist, remote.watchlist);
    final selectedName = preferRemoteName
        ? (remote.name.trim().isEmpty ? local.name : remote.name)
        : (local.name.trim().isEmpty ? remote.name : local.name);
    final latestMillis = local.updatedAtMillis > remote.updatedAtMillis
        ? local.updatedAtMillis
        : remote.updatedAtMillis;
    final now = DateTime.now().millisecondsSinceEpoch;
    return WatchProfile(
      id: local.id,
      name: selectedName,
      watchlist: movies,
      updatedAtMillis: now > latestMillis ? now : latestMillis + 1,
    );
  }

  List<MovieModel> _mergeMovies(
    List<MovieModel> first,
    List<MovieModel> second,
  ) {
    final merged = <MovieModel>[];
    for (final movie in [...first, ...second]) {
      final index = merged.indexWhere((existing) => _sameMovie(existing, movie));
      if (index == -1) {
        merged.add(movie);
      } else {
        merged[index] = _mergeMovie(merged[index], movie);
      }
    }
    return merged;
  }

  bool _sameMovie(MovieModel left, MovieModel right) {
    final rightUrls = right.services
        .map((service) => service.url.trim().toLowerCase())
        .where((url) => url.isNotEmpty)
        .toSet();
    if (left.services.any(
      (service) => rightUrls.contains(service.url.trim().toLowerCase()),
    )) {
      return true;
    }
    return _normalizeTitle(left.title) == _normalizeTitle(right.title);
  }

  MovieModel _mergeMovie(MovieModel left, MovieModel right) {
    final servicesByKey = <String, ServiceMovieModel>{};
    for (final service in [...left.services, ...right.services]) {
      final url = service.url.trim().toLowerCase();
      final key = url.isNotEmpty
          ? url
          : '${service.service.name}:${_normalizeTitle(service.title)}';
      servicesByKey.putIfAbsent(key, () => service);
    }
    return MovieModel(services: servicesByKey.values.toList());
  }

  String _normalizeTitle(String title) =>
      title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  bool _profilesEqual(WatchProfile left, WatchProfile right) =>
      jsonEncode(left.toMap()) == jsonEncode(right.toMap());

  bool _isProfileId(String id) =>
      id == '1' || id == '2' || id == '3' || id == '4';

  void _onSettingsChanged(BoxEvent event) {
    if (_disposed || _applyingRemoteData || !isSignedIn) return;
    final key = event.key?.toString();
    if (key == null) return;
    if (key == 'watchProfileNamesJson' ||
        key == 'myListJson' ||
        key.startsWith('myListJson_profile_') ||
        key.startsWith('watchProfileUpdatedAt_')) {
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
    _settingsSubscription?.cancel();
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
