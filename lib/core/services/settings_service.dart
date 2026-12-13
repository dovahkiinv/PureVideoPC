import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive_flutter/adapters.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/data/models/watch_profile.dart';

class SettingsService {
  static const String _isDeveloperModeKey = 'isDeveloperMode';
  static const String _isDebugVisibleKey = 'isDebugVisible';
  static const String _isDarkModeKey = 'isDarkMode';
  static const String _isSystemBrightnessKey = 'isSystemBrightness';
  static const String _myListKey = 'myListJson';
  static const String _activeWatchProfileKey = 'activeWatchProfileId';
  static const String _watchProfileNamesKey = 'watchProfileNamesJson';
  static const int watchProfileCount = 4;
  static const String _cachedHomeMoviesKey = 'cachedHomeMoviesJson_v12';
  static const String _extraSourcesEnabledKey = 'extraSourcesEnabled';
  static const String _remoteSourcesKey = 'remoteExtraSourcesJson';
  static const String _localSourcesKey = 'localExtraSourcesJson';
  static const String _remoteMediaKey = 'remoteExtraMediaJson';
  static const String _localMediaKey = 'localExtraMediaJson';
  static const String _extraSourcesVersionKey = 'extraSourcesVersion';
  static const String _linklessUrlsKey = 'linklessUrlsJson_v1';
  static const String _verifiedUrlsKey = 'verifiedUrlsJson_v1';
  static const String _uiStyleKey = 'uiStyle'; // 'netflix' or 'original'
  static const String _appIconKey = 'appIcon'; // 'default' or 'netflix'

  static const MethodChannel _iconChannel = MethodChannel('purevideo/app_icon');

  late final Box box;

  Future<void> init() async {
    try {
      box = await Hive.openBox('settings');
    } catch (e) {
      await Hive.deleteBoxFromDisk('settings');
      box = await Hive.openBox('settings');
    }
    try {
      await box.delete(_linklessUrlsKey);
      await box.delete(_verifiedUrlsKey);
    } catch (_) {}
  }

  bool isUrlLinkless(String url) => false;

  bool isUrlVerified(String url) => true;

  void markUrlVerified(String url) {}

  void markUrlLinkless(String url) {}

  List<MovieModel> getCachedHomeMovies() {
    try {
      final raw = box.get(_cachedHomeMoviesKey) as String?;
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw) as List;
      return list
          .map((item) {
            final services = ((item['services'] as List?) ?? [])
                .map((s) {
                  final sName = s['service']?.toString() ?? '';
                  
                  final url = s['url']?.toString().trim() ?? '';
                  final title = s['title']?.toString().trim() ?? '';
                  final imageUrl = s['imageUrl']?.toString().trim() ?? '';
                  if (url.isEmpty ||
                      title.isEmpty ||
                      title == 'Brak danych') {
                    return null;
                  }
                  return ServiceMovieModel(
                    service: SupportedService.values.firstWhere(
                      (e) => e.name == sName,
                      orElse: () => SupportedService.filman,
                    ),
                    url: url,
                    title: title,
                    imageUrl: imageUrl,
                    category: s['category']?.toString(),
                    isSeries: s['isSeries'] as bool?,
                  );
                })
                .whereType<ServiceMovieModel>()
                .toList();
            return services.isEmpty ? null : MovieModel(services: services);
          })
          .whereType<MovieModel>()
          .toList();
    } catch (_) {
      return [];
    }
  }

  void setCachedHomeMovies(List<MovieModel> movies) {
    try {
      final encoded = jsonEncode(movies.take(180)
          .map((m) => {
                'services': m.services
                    
                    .map((s) => {
                          'service': s.service.name,
                          'url': s.url,
                          'title': s.title,
                          'imageUrl': s.imageUrl,
                          'category': s.category,
                          'isSeries': s.isSeries,
                        })
                    .toList(),
              })
          .where((m) => (m['services'] as List).isNotEmpty)
          .toList());
      box.put(_cachedHomeMoviesKey, encoded);
    } catch (_) {}
  }

  String get uiStyle => (box.get(_uiStyleKey) as String?) ?? 'netflix';

  bool get isNetflixStyle => uiStyle == 'netflix';

  void setUiStyle(String style) {
    box.put(_uiStyleKey, style);
  }

  String get appIcon {
    final val = (box.get(_appIconKey) as String?) ?? 'default';
    if (val != 'default' && val != 'netflix') return 'default';
    return val;
  }

  Future<void> setAppIcon(String iconKey) async {
    final normalized = (iconKey == 'netflix') ? 'netflix' : 'default';
    await box.put(_appIconKey, normalized);
    try {
      await _iconChannel.invokeMethod('setIcon', {'icon': normalized});
    } catch (e) {
      debugPrint('Failed to change launcher icon: $e');
    }
  }

  String get activeWatchProfileId {
    try {
      final id = box.get(_activeWatchProfileKey)?.toString();
      return _isWatchProfileId(id) ? id! : '1';
    } catch (_) {
      return '1';
    }
  }

  WatchProfile get activeWatchProfile {
    return getWatchProfiles().firstWhere(
      (profile) => profile.id == activeWatchProfileId,
    );
  }

  List<WatchProfile> getWatchProfiles() {
    final names = _readWatchProfileNames();
    return List.generate(watchProfileCount, (index) {
      final id = '${index + 1}';
      final savedName = names[id]?.trim();
      return WatchProfile(
        id: id,
        name: savedName == null || savedName.isEmpty ? 'Konto $id' : savedName,
        watchlist: getMyList(profileId: id),
        updatedAtMillis: _readProfileUpdatedAt(id),
      );
    }, growable: false);
  }

  Future<void> setActiveWatchProfile(String profileId) async {
    if (!_isWatchProfileId(profileId)) return;
    await box.put(_activeWatchProfileKey, profileId);
  }

  void setWatchProfileName(String profileId, String name) {
    if (!_isWatchProfileId(profileId)) return;
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) return;

    final names = _readWatchProfileNames();
    names[profileId] = normalizedName;
    box.put(_watchProfileNamesKey, jsonEncode(names));
    box.put(_watchProfileUpdatedAtKey(profileId),
        _nextProfileUpdatedAt(profileId));
  }

  /// Replaces one profile's local snapshot. This remains a Hive write so the
  /// selected profile and its list are available instantly while offline.
  Future<void> setWatchProfileData(WatchProfile profile) async {
    if (!_isWatchProfileId(profile.id)) return;
    final normalizedName = profile.name.trim();
    if (normalizedName.isNotEmpty) {
      final names = _readWatchProfileNames();
      names[profile.id] = normalizedName;
      await box.put(_watchProfileNamesKey, jsonEncode(names));
    }
    await box.put(
      _watchListKeyForProfile(profile.id),
      _encodeMyList(profile.watchlist),
    );
    await box.put(
      _watchProfileUpdatedAtKey(profile.id),
      profile.updatedAtMillis,
    );
  }

  List<MovieModel> getMyList({String? profileId}) {
    try {
      final resolvedProfileId = _resolveWatchProfileId(profileId);
      final raw = box.get(_watchListKeyForProfile(resolvedProfileId)) as String?;
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw) as List;
      return list
          .map((item) {
            final services = ((item['services'] as List?) ?? [])
                .map((s) {
                  final sName = s['service']?.toString() ?? '';
                  return ServiceMovieModel(
                    service: SupportedService.values.firstWhere(
                      (e) => e.name == sName,
                      orElse: () => SupportedService.filman,
                    ),
                    url: s['url']?.toString() ?? '',
                    title: s['title']?.toString() ?? '',
                    imageUrl: s['imageUrl']?.toString() ?? '',
                    category: s['category']?.toString(),
                    isSeries: s['isSeries'] as bool?,
                  );
                })
                .whereType<ServiceMovieModel>()
                .toList();
            return services.isEmpty ? null : MovieModel(services: services);
          })
          .whereType<MovieModel>()
          .toList();
    } catch (_) {
      return [];
    }
  }

  bool isInMyList(MovieModel movie) {
    final urls = movie.services.map((s) => s.url).toSet();
    return getMyList().any(
      (m) =>
          m.services.any((s) => urls.contains(s.url)) || m.title == movie.title,
    );
  }

  void toggleMyList(MovieModel movie) {
    final profileId = activeWatchProfileId;
    final current = getMyList(profileId: profileId);
    final urls = movie.services.map((s) => s.url).toSet();
    final idx = current.indexWhere(
      (m) =>
          m.services.any((s) => urls.contains(s.url)) || m.title == movie.title,
    );
    if (idx != -1) {
      current.removeAt(idx);
    } else {
      current.insert(0, movie);
    }
    box.put(_watchListKeyForProfile(profileId), _encodeMyList(current));
    box.put(_watchProfileUpdatedAtKey(profileId),
        _nextProfileUpdatedAt(profileId));
  }

  int _nextProfileUpdatedAt(String profileId) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final previous = _readProfileUpdatedAt(profileId);
    return now > previous ? now : previous + 1;
  }

  String _resolveWatchProfileId(String? profileId) {
    if (profileId == null) return activeWatchProfileId;
    return _isWatchProfileId(profileId) ? profileId : '1';
  }

  bool _isWatchProfileId(String? id) =>
      id == '1' || id == '2' || id == '3' || id == '4';

  String _watchListKeyForProfile(String profileId) =>
      profileId == '1' ? _myListKey : '${_myListKey}_profile_$profileId';

  String _watchProfileUpdatedAtKey(String profileId) =>
      'watchProfileUpdatedAt_$profileId';

  int _readProfileUpdatedAt(String profileId) {
    final value = box.get(_watchProfileUpdatedAtKey(profileId));
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Map<String, String> _readWatchProfileNames() {
    try {
      final raw = box.get(_watchProfileNamesKey) as String?;
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return decoded.map((key, value) => MapEntry(
            key.toString(),
            value.toString(),
          ));
    } catch (_) {
      return {};
    }
  }

  String _encodeMyList(List<MovieModel> movies) => jsonEncode(movies
      .map((movie) => {
            'services': movie.services
                .map((service) => {
                      'service': service.service.name,
                      'url': service.url,
                      'title': service.title,
                      'imageUrl': service.imageUrl,
                      'category': service.category,
                      'isSeries': service.isSeries,
                    })
                .toList(),
          })
      .toList());


  bool get extraSourcesEnabled =>
      bool.parse(box.get(_extraSourcesEnabledKey) ?? 'false');

  void setExtraSourcesEnabled(bool value) {
    box.put(_extraSourcesEnabledKey, value.toString());
  }

  bool isBuiltinExtraEnabled(SupportedService service) {
    if (!service.isExtraSource || service == SupportedService.custom) return true;
    return bool.parse(box.get('extraBuiltin_${service.name}') ?? 'true');
  }

  void setBuiltinExtraEnabled(SupportedService service, bool value) {
    box.put('extraBuiltin_${service.name}', value.toString());
  }

  bool isServiceEnabled(SupportedService service) {
    if (!service.isExtraSource) return true;
    if (!extraSourcesEnabled) return false;
    if (service == SupportedService.custom) return true;
    return isBuiltinExtraEnabled(service);
  }

  void bumpExtraSourcesVersion() {
    final cur = (box.get(_extraSourcesVersionKey) as int?) ?? 0;
    box.put(_extraSourcesVersionKey, cur + 1);
  }

  List<Map<String, dynamic>> getRemoteSourcesMaps() {
    try {
      final raw = box.get(_remoteSourcesKey) as String?;
      if (raw == null || raw.isEmpty) return const [];
      return (jsonDecode(raw) as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  void setRemoteSourcesMaps(List<Map<String, dynamic>> list) {
    box.put(_remoteSourcesKey, jsonEncode(list));
  }

  List<Map<String, dynamic>> getLocalSourcesMaps() {
    try {
      final raw = box.get(_localSourcesKey) as String?;
      if (raw == null || raw.isEmpty) return const [];
      return (jsonDecode(raw) as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  void setLocalSourcesMaps(List<Map<String, dynamic>> list) {
    box.put(_localSourcesKey, jsonEncode(list));
  }

  List<Map<String, dynamic>> getRemoteMediaMaps() {
    try {
      final raw = box.get(_remoteMediaKey) as String?;
      if (raw == null || raw.isEmpty) return const [];
      return (jsonDecode(raw) as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  void setRemoteMediaMaps(List<Map<String, dynamic>> list) {
    box.put(_remoteMediaKey, jsonEncode(list));
  }

  List<Map<String, dynamic>> getLocalMediaMaps() {
    try {
      final raw = box.get(_localMediaKey) as String?;
      if (raw == null || raw.isEmpty) return const [];
      return (jsonDecode(raw) as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  void setLocalMediaMaps(List<Map<String, dynamic>> list) {
    box.put(_localMediaKey, jsonEncode(list));
  }

  bool get isDeveloperMode =>
      bool.parse(box.get(_isDeveloperModeKey) ?? 'false');

  void setDeveloperMode(bool value) {
    box.put(_isDeveloperModeKey, value.toString());
  }

  bool get isDebugVisible => bool.parse(box.get(_isDebugVisibleKey) ?? 'false');

  void setDebugVisible(bool value) {
    box.put(_isDebugVisibleKey, value.toString());
  }

  bool get isDarkMode => bool.parse(box.get(_isDarkModeKey) ?? 'true');

  void setDarkMode(bool value) {
    box.put(_isDarkModeKey, value.toString());
  }

  bool get isSystemBrightness =>
      bool.parse(box.get(_isSystemBrightnessKey) ?? 'false');

  void setSystemBrightness(bool value) {
    box.put(_isSystemBrightnessKey, value.toString());
  }

  ThemeMode get theme {
    if (isNetflixStyle) {
      return ThemeMode.dark;
    }
    if (isSystemBrightness) {
      return ThemeMode.system;
    } else if (isDarkMode) {
      return ThemeMode.dark;
    } else {
      return ThemeMode.light;
    }
  }
}
