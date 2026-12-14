import 'dart:convert';

import 'package:collection/collection.dart';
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
  static const List<String> appearanceSettingsKeys = [
    _uiStyleKey,
    _isDarkModeKey,
    _isSystemBrightnessKey,
  ];

  static const MethodChannel _iconChannel = MethodChannel('purevideo/app_icon');

  late final Box box;

  /// Only these keys can affect the Home screen's profile-backed content.
  /// Avoid rebuilding the full TV catalogue for unrelated preference writes.
  List<String> get homeContentKeys => [
        _uiStyleKey,
        _activeWatchProfileKey,
        for (var index = 1; index <= watchProfileCount; index++) ...[
          _watchListKeyForProfile('$index'),
          _watchProfileChangesKey('$index'),
          _followedSeriesChangesKey('$index'),
        ],
      ];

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
      final updatedAtMillis = _readProfileUpdatedAt(id);
      final storedWatchlist = getMyList(profileId: id);
      final changes = _readWatchlistChanges(
        id,
        storedWatchlist,
        updatedAtMillis,
      );
      final watchlist = List<MovieModel>.of(storedWatchlist);
      for (final change in changes.where((change) => !change.removed)) {
        if (!watchlist.any(
          (movie) => _isSameWatchlistMovie(movie, change.movie),
        )) {
          watchlist.add(change.movie);
        }
      }
      final filteredWatchlist = watchlist
          .where((movie) => !changes.any(
                (change) => change.removed &&
                    _isSameWatchlistMovie(change.movie, movie),
              ))
          .toList(growable: false);
      return WatchProfile(
        id: id,
        name: savedName == null || savedName.isEmpty ? 'Konto $id' : savedName,
        watchlist: filteredWatchlist,
        watchlistChanges: changes,
        followedSeriesChanges: _readFollowedSeriesChanges(id),
        updatedAtMillis: updatedAtMillis,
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
    final changes = _normalizeWatchlistChanges(
      profile.watchlist,
      profile.watchlistChanges,
      profile.updatedAtMillis,
    );
    final followedSeriesChanges = <FollowedSeriesChange>[];
    for (final change in profile.followedSeriesChanges) {
      if (change.movie.isSeries) {
        _upsertFollowedSeriesChange(followedSeriesChanges, change);
      }
    }
    final watchlist = profile.watchlist
        .where((movie) => !changes.any(
              (change) => change.removed &&
                  _isSameWatchlistMovie(change.movie, movie),
            ))
        .toList(growable: false);
    await box.put(
      _watchProfileChangesKey(profile.id),
      _encodeWatchlistChanges(changes),
    );
    await box.put(
      _followedSeriesChangesKey(profile.id),
      _encodeFollowedSeriesChanges(followedSeriesChanges),
    );
    await box.put(
      _watchListKeyForProfile(profile.id),
      _encodeMyList(watchlist),
    );
    await box.put(
      _watchProfileUpdatedAtKey(profile.id),
      profile.updatedAtMillis,
    );
  }

  List<MovieModel> getMyList({String? profileId}) {
    try {
      final resolvedProfileId = _resolveWatchProfileId(profileId);
      final stored = _getStoredMyList(resolvedProfileId);
      final changes = _readWatchlistChanges(
        resolvedProfileId,
        stored,
        _readProfileUpdatedAt(resolvedProfileId),
      );
      final movies = List<MovieModel>.of(stored);
      for (final change in changes.where((change) => !change.removed)) {
        if (!movies.any(
          (movie) => _isSameWatchlistMovie(movie, change.movie),
        )) {
          movies.add(change.movie);
        }
      }
      return movies
          .where((movie) => !changes.any(
                (change) => change.removed &&
                    _isSameWatchlistMovie(change.movie, movie),
              ))
          .toList(growable: true);
    } catch (_) {
      return [];
    }
  }

  List<MovieModel> _getStoredMyList(String profileId) {
    try {
      final raw = box.get(_watchListKeyForProfile(profileId)) as String?;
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

  bool isInMyList(MovieModel movie) =>
      getMyList().any((item) => _isSameWatchlistMovie(item, movie));

  List<MovieModel> getFollowedSeries({String? profileId}) =>
      _readFollowedSeriesChanges(_resolveWatchProfileId(profileId))
          .where((change) => !change.removed)
          .map((change) => change.movie)
          .toList(growable: false);

  FollowedSeriesChange? getFollowedSeriesChange(
    MovieModel movie, {
    String? profileId,
  }) {
    return _readFollowedSeriesChanges(_resolveWatchProfileId(profileId))
        .where((change) => _isSameWatchlistMovie(change.movie, movie))
        .firstOrNull;
  }

  bool isFollowingSeries(MovieModel movie, {String? profileId}) =>
      getFollowedSeriesChange(movie, profileId: profileId)?.removed == false;

  void toggleFollowedSeries(
    MovieModel movie, {
    required int seenThroughSeason,
    required int seenThroughEpisode,
    String? profileId,
  }) {
    if (!movie.isSeries) return;
    final resolvedProfileId = _resolveWatchProfileId(profileId);
    final changes = _readFollowedSeriesChanges(resolvedProfileId);
    final previous = changes
        .where((change) => _isSameWatchlistMovie(change.movie, movie))
        .firstOrNull;
    final removed = previous != null && !previous.removed;
    final updatedAt = _nextProfileUpdatedAt(resolvedProfileId);
    _upsertFollowedSeriesChange(
      changes,
      FollowedSeriesChange(
        movie: previous?.movie ?? movie,
        seenThroughSeason: removed
            ? previous!.seenThroughSeason
            : seenThroughSeason,
        seenThroughEpisode: removed
            ? previous!.seenThroughEpisode
            : seenThroughEpisode,
        updatedAtMillis: updatedAt,
        removed: removed,
      ),
    );
    box.put(
      _followedSeriesChangesKey(resolvedProfileId),
      _encodeFollowedSeriesChanges(changes),
    );
    box.put(_watchProfileUpdatedAtKey(resolvedProfileId), updatedAt);
  }

  void markFollowedSeriesSeen(
    MovieModel movie, {
    required int seasonNumber,
    required int episodeNumber,
    String? profileId,
  }) {
    if (!movie.isSeries || seasonNumber < 0 || episodeNumber < 0) return;
    final resolvedProfileId = _resolveWatchProfileId(profileId);
    final changes = _readFollowedSeriesChanges(resolvedProfileId);
    final index = changes.indexWhere(
      (change) => _isSameWatchlistMovie(change.movie, movie),
    );
    if (index < 0 || changes[index].removed) return;
    final previous = changes[index];
    final isNewer = seasonNumber > previous.seenThroughSeason ||
        (seasonNumber == previous.seenThroughSeason &&
            episodeNumber > previous.seenThroughEpisode);
    if (!isNewer) return;
    final updatedAt = _nextProfileUpdatedAt(resolvedProfileId);
    changes[index] = FollowedSeriesChange(
      movie: previous.movie,
      seenThroughSeason: seasonNumber,
      seenThroughEpisode: episodeNumber,
      updatedAtMillis: updatedAt,
      removed: false,
    );
    box.put(
      _followedSeriesChangesKey(resolvedProfileId),
      _encodeFollowedSeriesChanges(changes),
    );
    box.put(_watchProfileUpdatedAtKey(resolvedProfileId), updatedAt);
  }

  void toggleMyList(MovieModel movie) {
    final profileId = activeWatchProfileId;
    final current = getMyList(profileId: profileId);
    final idx = current.indexWhere((item) => _isSameWatchlistMovie(item, movie));
    final updatedAtMillis = _nextProfileUpdatedAt(profileId);
    final changes = _readWatchlistChanges(
      profileId,
      current,
      _readProfileUpdatedAt(profileId),
    );
    final removed = idx != -1;
    final changedMovie = removed ? current.removeAt(idx) : movie;
    if (!removed) current.insert(0, movie);
    _upsertWatchlistChange(
      changes,
      WatchlistMovieChange(
        movie: changedMovie,
        updatedAtMillis: updatedAtMillis,
        removed: removed,
      ),
    );
    box.put(_watchProfileChangesKey(profileId), _encodeWatchlistChanges(changes));
    box.put(_watchListKeyForProfile(profileId), _encodeMyList(current));
    box.put(_watchProfileUpdatedAtKey(profileId), updatedAtMillis);
  }

  /// Removes several entries in one Hive update so offline state and the
  /// automatic cloud sync see the deletion as a single profile change.
  Future<void> removeMoviesFromMyList(
    Iterable<MovieModel> movies, {
    String? profileId,
  }) async {
    final selected = movies.toList(growable: false);
    if (selected.isEmpty) return;

    final resolvedProfileId = _resolveWatchProfileId(profileId);
    final current = getMyList(profileId: resolvedProfileId);
    final removedMovies = current
        .where((item) =>
            selected.any((movie) => _isSameWatchlistMovie(item, movie)))
        .toList(growable: false);
    if (removedMovies.isEmpty) return;

    final remaining = current
        .where((item) =>
            !selected.any((movie) => _isSameWatchlistMovie(item, movie)))
        .toList(growable: false);
    final updatedAtMillis = _nextProfileUpdatedAt(resolvedProfileId);
    final changes = _readWatchlistChanges(
      resolvedProfileId,
      current,
      _readProfileUpdatedAt(resolvedProfileId),
    );
    for (final movie in removedMovies) {
      _upsertWatchlistChange(
        changes,
        WatchlistMovieChange(
          movie: movie,
          updatedAtMillis: updatedAtMillis,
          removed: true,
        ),
      );
    }

    await box.put(
      _watchProfileChangesKey(resolvedProfileId),
      _encodeWatchlistChanges(changes),
    );
    await box.put(
      _watchListKeyForProfile(resolvedProfileId),
      _encodeMyList(remaining),
    );
    await box.put(
      _watchProfileUpdatedAtKey(resolvedProfileId),
      updatedAtMillis,
    );
  }

  bool _isSameWatchlistMovie(MovieModel left, MovieModel right) {
    final rightUrls = right.services
        .map((service) => service.url.trim().toLowerCase())
        .where((url) => url.isNotEmpty)
        .toSet();
    if (left.services.any((service) =>
        rightUrls.contains(service.url.trim().toLowerCase()))) {
      return true;
    }
    return left.title.trim().toLowerCase() == right.title.trim().toLowerCase();
  }

  List<WatchlistMovieChange> _readWatchlistChanges(
    String profileId,
    List<MovieModel> currentWatchlist,
    int legacyTimestamp,
  ) {
    final changes = <WatchlistMovieChange>[];
    try {
      final raw = box.get(_watchProfileChangesKey(profileId)) as String?;
      final decoded = raw == null || raw.isEmpty ? null : jsonDecode(raw);
      if (decoded is List) {
        for (final item in decoded) {
          if (item is! Map) continue;
          try {
            _upsertWatchlistChange(
              changes,
              WatchlistMovieChange.fromMap(item),
            );
          } catch (_) {
            // Ignore malformed per-movie change records.
          }
        }
      }
    } catch (_) {
      // Keep the profile usable if a local change record is damaged.
    }
    return _normalizeWatchlistChanges(
      currentWatchlist,
      changes,
      legacyTimestamp,
    );
  }

  List<FollowedSeriesChange> _readFollowedSeriesChanges(String profileId) {
    final changes = <FollowedSeriesChange>[];
    try {
      final raw = box.get(_followedSeriesChangesKey(profileId)) as String?;
      final decoded = raw == null || raw.isEmpty ? null : jsonDecode(raw);
      if (decoded is List) {
        for (final item in decoded.whereType<Map>()) {
          try {
            _upsertFollowedSeriesChange(
              changes,
              FollowedSeriesChange.fromMap(item),
            );
          } catch (_) {
            // Ignore malformed follow records; local profiles remain usable.
          }
        }
      }
    } catch (_) {
      // Treat a damaged follow list as empty without affecting watch history.
    }
    return changes;
  }

  void _upsertFollowedSeriesChange(
    List<FollowedSeriesChange> changes,
    FollowedSeriesChange candidate,
  ) {
    final index = changes.indexWhere(
      (change) => _isSameWatchlistMovie(change.movie, candidate.movie),
    );
    if (index < 0) {
      changes.add(candidate);
      return;
    }
    final previous = changes[index];
    final candidateWins = candidate.updatedAtMillis > previous.updatedAtMillis ||
        (candidate.updatedAtMillis == previous.updatedAtMillis &&
            candidate.removed &&
            !previous.removed);
    final winner = candidateWins ? candidate : previous;
    final seenCandidateWins = candidate.seenThroughSeason >
            previous.seenThroughSeason ||
        (candidate.seenThroughSeason == previous.seenThroughSeason &&
            candidate.seenThroughEpisode > previous.seenThroughEpisode);
    final newestSeen = seenCandidateWins ? candidate : previous;
    changes[index] = FollowedSeriesChange(
      movie: _combineWatchlistMovieData(previous.movie, candidate.movie),
      seenThroughSeason: newestSeen.seenThroughSeason,
      seenThroughEpisode: newestSeen.seenThroughEpisode,
      updatedAtMillis: winner.updatedAtMillis,
      removed: winner.removed,
    );
  }

  String _encodeFollowedSeriesChanges(List<FollowedSeriesChange> changes) =>
      jsonEncode(changes.map((change) => change.toMap()).toList());

  List<WatchlistMovieChange> _normalizeWatchlistChanges(
    List<MovieModel> currentWatchlist,
    List<WatchlistMovieChange> existing,
    int legacyTimestamp,
  ) {
    final changes = <WatchlistMovieChange>[];
    for (final change in existing) {
      _upsertWatchlistChange(changes, change);
    }
    for (final movie in currentWatchlist) {
      final hasChange = changes.any(
        (change) => _isSameWatchlistMovie(change.movie, movie),
      );
      if (!hasChange) {
        _upsertWatchlistChange(
          changes,
          WatchlistMovieChange(
            movie: movie,
            updatedAtMillis: legacyTimestamp,
            removed: false,
            legacy: true,
          ),
        );
      }
    }
    return changes;
  }

  void _upsertWatchlistChange(
    List<WatchlistMovieChange> changes,
    WatchlistMovieChange candidate,
  ) {
    final index = changes.indexWhere(
      (change) => _isSameWatchlistMovie(change.movie, candidate.movie),
    );
    if (index == -1) {
      changes.add(candidate);
      return;
    }
    final previous = changes[index];
    final candidateWins = !candidate.legacy && previous.legacy ||
        (candidate.legacy == previous.legacy &&
            (candidate.updatedAtMillis > previous.updatedAtMillis ||
                (candidate.updatedAtMillis == previous.updatedAtMillis &&
                    candidate.removed &&
                    !previous.removed)));
    if (candidateWins) {
      changes[index] = WatchlistMovieChange(
        movie: _combineWatchlistMovieData(previous.movie, candidate.movie),
        updatedAtMillis: candidate.updatedAtMillis,
        removed: candidate.removed,
        legacy: candidate.legacy,
      );
    } else if (candidate.legacy == previous.legacy &&
        candidate.updatedAtMillis == previous.updatedAtMillis &&
        candidate.removed == previous.removed) {
      changes[index] = WatchlistMovieChange(
        movie: _combineWatchlistMovieData(previous.movie, candidate.movie),
        updatedAtMillis: previous.updatedAtMillis,
        removed: previous.removed,
        legacy: previous.legacy,
      );
    }
  }

  MovieModel _combineWatchlistMovieData(MovieModel left, MovieModel right) {
    final servicesByKey = <String, ServiceMovieModel>{};
    for (final service in [...left.services, ...right.services]) {
      final url = service.url.trim().toLowerCase();
      final key = url.isNotEmpty
          ? url
          : '${service.service.name}:${service.title.trim().toLowerCase()}';
      servicesByKey.putIfAbsent(key, () => service);
    }
    return MovieModel(services: servicesByKey.values.toList());
  }

  String _encodeWatchlistChanges(List<WatchlistMovieChange> changes) =>
      jsonEncode(changes.map((change) => change.toMap()).toList());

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

  String _watchProfileChangesKey(String profileId) =>
      'watchProfileChanges_$profileId';

  String _followedSeriesChangesKey(String profileId) =>
      'followedSeriesChanges_$profileId';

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
