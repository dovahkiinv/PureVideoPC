import 'dart:async';
import 'dart:math';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/adapters.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/data/models/watched_model.dart';
import 'package:purevideo/data/models/watch_progress.dart';

class WatchedService {
  late final Box<WatchedMovieModel> box;
  final StreamController<List<WatchedMovieModel>> _watchedController =
      StreamController<List<WatchedMovieModel>>.broadcast();

  final Map<String, WatchedMovieModel> _urlCache = {};

  bool _initialized = false;
  List<WatchedMovieModel> _cachedList = [];

  Stream<List<WatchedMovieModel>> get watchedStream => _getInitializedStream();

  Stream<List<WatchedMovieModel>> _getInitializedStream() {
    if (_initialized) {
      return Stream<List<WatchedMovieModel>>.multi((controller) {
        controller.add(_cachedList);

        final subscription = _watchedController.stream.listen(
          (data) => controller.add(data),
          onError: (error) => controller.addError(error),
          onDone: () => controller.close(),
        );

        controller.onCancel = subscription.cancel;
      });
    }
    return _watchedController.stream;
  }

  Future<void> init() async {
    try {
      box = await Hive.openBox<WatchedMovieModel>('watched');
    } catch (e) {
      await Hive.deleteBoxFromDisk('watched');
      box = await Hive.openBox<WatchedMovieModel>('watched');
    }
    await _cleanupInvalidEntries();
    _rebuildCache();
    _cachedList = getAll();
    _notifyListeners();
    _initialized = true;
  }

  Future<void> _cleanupInvalidEntries() async {
    try {
      final keysToDelete = <dynamic>[];
      final entriesToUpdate = <dynamic, WatchedMovieModel>{};

      for (final entry in box.toMap().entries) {
        final w = entry.value;
        final validServices = w.movie.services
            .where((s) =>
                
                s.url.trim().isNotEmpty &&
                s.title.trim().isNotEmpty &&
                s.title.trim() != 'Brak tytułu' &&
                s.title.trim() != 'Brak danych')
            .toList();

        if (validServices.isEmpty) {
          keysToDelete.add(entry.key);
        } else if (validServices.length != w.movie.services.length ||
            w.movie.filmwebInfo != null ||
            w.movie.directUrls != null) {
          entriesToUpdate[entry.key] = w.copyWith(
            movie: _sanitizeMovie(w.movie),
          );
        }
      }

      for (final k in keysToDelete) {
        await box.delete(k);
      }
      for (final e in entriesToUpdate.entries) {
        await box.put(e.key, e.value);
      }
    } catch (e) {
      debugPrint('Error cleaning watched box: $e');
    }
  }

  MovieDetailsModel _sanitizeMovie(MovieDetailsModel movie) {
    final fallbackTitle = movie.filmwebInfo?.title.trim() ?? '';
    final fallbackPoster = movie.filmwebInfo?.posterUrl.trim() ?? '';

    final sanitizedServices = movie.services
        .where((s) =>
             s.url.trim().isNotEmpty)
        .map((s) {
          final cleanTitle =
              (s.title.trim().isEmpty || s.title.trim() == 'Brak tytułu') &&
                      fallbackTitle.isNotEmpty
                  ? fallbackTitle
                  : s.title.trim();
          final cleanImage =
              s.imageUrl.trim().isEmpty && fallbackPoster.isNotEmpty
                  ? fallbackPoster
                  : s.imageUrl.trim();
          final cleanSeasons = s.seasons
              ?.map((season) => SeasonModel(
                    number: season.number,
                    episodes: season.episodes
                        .map((ep) => EpisodeModel(
                              title: ep.title,
                              number: ep.number,
                              url: ep.url,
                              videoUrls: ep.videoUrls,
                              directUrls: null,
                            ))
                        .toList(),
                  ))
              .toList();
          return ServiceMovieDetailsModel(
            service: s.service,
            url: s.url.trim(),
            title: cleanTitle,
            description: s.description,
            imageUrl: cleanImage,
            isSeries: s.isSeries,
            videoUrls: s.videoUrls,
            seasons: cleanSeasons,
          );
        })
        .toList();

    return MovieDetailsModel(
      services: sanitizedServices,
      filmwebInfo: null,
      directUrls: null,
    );
  }

  void _rebuildCache() {
    _urlCache.clear();
    for (final watched in box.values) {
      for (final service in watched.movie.services) {
        _urlCache[service.url] = watched;
      }
    }
  }

  void _removeFromCache(MovieDetailsModel movie) {
    for (final service in movie.services) {
      _urlCache.remove(service.url);
    }
  }

  void _addToCache(WatchedMovieModel watched) {
    for (final service in watched.movie.services) {
      _urlCache[service.url] = watched;
    }
  }

  void _notifyListeners() {
    _cachedList = getAll();
    _watchedController.add(_cachedList);
  }

  void dispose() {
    _watchedController.close();
  }

  List<WatchedMovieModel> getAll() {
    return box.values
        .where((w) =>
            w.movie.services.isNotEmpty &&
            w.movie.services.first.url.trim().isNotEmpty &&
            w.movie.services.first.title.trim().isNotEmpty)
        .toList();
  }

  List<WatchProgressRecord> getProgressSnapshot() => getAll()
      .map(WatchProgressRecord.fromWatched)
      .where((record) => record.sources.isNotEmpty)
      .toList(growable: false);

  DateTime? _latestDate(Iterable<DateTime?> dates) {
    DateTime? latest;
    for (final date in dates) {
      if (date != null && (latest == null || date.isAfter(latest))) {
        latest = date;
      }
    }
    return latest;
  }

  DateTime? _latestProgressTimestamp(WatchedMovieModel? watched) {
    final episodes = watched?.episodes ?? const <WatchedSeasonEpisode>[];
    return _latestDate([
      watched?.watchedAt,
      watched?.episodesResetAt,
      for (final entry in episodes) entry.watchedEpisode.watchedAt,
    ]);
  }

  DateTime _nextUpdatedAt(DateTime? previous) {
    final now = DateTime.now();
    if (previous == null || now.isAfter(previous)) return now;
    return previous.add(const Duration(milliseconds: 1));
  }

  /// Applies already-merged remote progress in one local notification. Merge
  /// with the latest local snapshot again immediately before writing so a
  /// playback update arriving during the sync cannot be lost. Stream URLs and
  /// authentication data are not part of the imported snapshot.
  List<WatchProgressRecord>? applyProgressSnapshot(
    List<WatchProgressRecord> records,
  ) {
    try {
      final appliedRecords = const WatchProgressMerger().merge(
        getProgressSnapshot(),
        records,
      );
      for (final record in appliedRecords) {
        final watched = record.toWatchedMovieModel();
        final key = getKeyByMovie(watched.movie);
        if (key == null) {
          box.add(watched);
        } else {
          box.put(key, watched);
        }
      }
      _rebuildCache();
      _notifyListeners();
      return appliedRecords;
    } catch (e) {
      debugPrint('Error applying synced watch progress: $e');
      return null;
    }
  }

  /// Clears saved resume points so a series restart begins with a clean slate.
  void restartProgress(MovieDetailsModel movie, {bool notify = true}) {
    try {
      final cleanMovie = _sanitizeMovie(movie);
      if (cleanMovie.services.isEmpty) return;
      final previous = getByMovie(cleanMovie);
      final resetAt = _nextUpdatedAt(_latestProgressTimestamp(previous));
      final reset = WatchedMovieModel(
        movie: cleanMovie,
        watchedTime: 0,
        watchedAt: resetAt,
        episodes: const [],
        episodesResetAt: resetAt,
      );
      final key = getKeyByMovie(cleanMovie);
      if (key == null) {
        box.add(reset);
      } else {
        box.put(key, reset);
      }
      _rebuildCache();
      if (notify) _notifyListeners();
    } catch (e) {
      debugPrint('Error restarting watch progress: $e');
    }
  }

  WatchedMovieModel? getByMovie(MovieDetailsModel movie) {
    final movieServiceUrls =
        movie.services.map((service) => service.url.trim()).toSet();

    for (final url in movieServiceUrls) {
      final cached = _urlCache[url];
      if (cached != null && cached.movie.isSeries == movie.isSeries) {
        return cached;
      }
    }

    return box.values.firstWhereOrNull((boxElement) {
      final boxServiceUrls =
          boxElement.movie.services.map((service) => service.url.trim()).toSet();
      final matchingSource =
          movieServiceUrls.intersection(boxServiceUrls).isNotEmpty &&
              boxElement.movie.isSeries == movie.isSeries;
      final matchingIdentity =
          WatchProgressRecord.createId(
                boxElement.movie.title,
                boxElement.movie.isSeries,
              ) ==
              WatchProgressRecord.createId(movie.title, movie.isSeries);
      return matchingSource || matchingIdentity;
    });
  }

  dynamic getKeyByMovie(MovieDetailsModel movie) {
    final movieServiceUrls =
        movie.services.map((service) => service.url.trim()).toSet();
    for (final entry in box.toMap().entries) {
      final boxUrls = entry.value.movie.services
          .map((service) => service.url.trim())
          .toSet();
      final matchingSource =
          movieServiceUrls.intersection(boxUrls).isNotEmpty &&
              entry.value.movie.isSeries == movie.isSeries;
      final matchingIdentity =
          WatchProgressRecord.createId(
                entry.value.movie.title,
                entry.value.movie.isSeries,
              ) ==
              WatchProgressRecord.createId(movie.title, movie.isSeries);
      if (matchingSource || matchingIdentity) return entry.key;
    }
    return null;
  }

  WatchedEpisodeModel? getByEpisode(
    MovieDetailsModel movie,
    EpisodeModel episode, {
    int? seasonNumber,
  }) {
    final watchedMovie = getByMovie(movie);
    if (watchedMovie == null) return null;
    final byUrl = episode.url.trim().isEmpty
        ? null
        : watchedMovie.getEpisodeByUrl(episode.url);
    if (byUrl != null) return byUrl;

    final resolvedSeason = seasonNumber ?? movie.seasons
        ?.where((season) => season.episodes.any(
              (candidate) => candidate.number == episode.number &&
                  (candidate.url == episode.url || candidate.title == episode.title),
            ))
        .firstOrNull
        ?.number;
    if (resolvedSeason == null) return null;
    return watchedMovie.episodes
        ?.where((entry) =>
            entry.season.number == resolvedSeason &&
            entry.watchedEpisode.episode.number == episode.number)
        .map((entry) => entry.watchedEpisode)
        .firstOrNull;
  }

  void removeMovie(MovieDetailsModel movie) {
    try {
      final existingKey = getKeyByMovie(movie);
      if (existingKey != null) {
        final oldMovie = box.get(existingKey);
        if (oldMovie != null) {
          _removeFromCache(oldMovie.movie);
        }
        box.delete(existingKey);
        _notifyListeners();
      }
    } catch (e) {
      debugPrint('Error removing watched movie: $e');
    }
  }

  void watchMovie(
    MovieDetailsModel movie,
    int watchedTime, {
    bool notify = true,
    bool resetProgress = false,
  }) {
    try {
      final cleanMovie = _sanitizeMovie(movie);
      if (cleanMovie.services.isEmpty) return;

      final existing = getByMovie(cleanMovie);
      final effectiveTime = resetProgress
          ? max(0, watchedTime)
          : (watchedTime > 0 ? watchedTime : existing?.watchedTime ?? 0);

      final watchedMovie = WatchedMovieModel(
        movie: cleanMovie,
        watchedTime: effectiveTime,
        watchedAt: _nextUpdatedAt(_latestProgressTimestamp(existing)),
        episodes: existing?.episodes != null
            ? List<WatchedSeasonEpisode>.from(existing!.episodes!)
            : null,
        episodesResetAt: existing?.episodesResetAt,
      );
      final existingKey = getKeyByMovie(cleanMovie);
      if (existingKey != null) {
        box.put(existingKey, watchedMovie);
      } else {
        box.add(watchedMovie);
      }
      _addToCache(watchedMovie);
      if (notify) _notifyListeners();
    } catch (e) {
      debugPrint('Error in watchMovie: $e');
    }
  }

  void watchEpisode(
    MovieDetailsModel movie,
    SeasonModel season,
    EpisodeModel episode,
    int watchedTime, {
    bool notify = true,
    bool resetProgress = false,
  }) {
    try {
      final cleanMovie = _sanitizeMovie(movie);
      if (cleanMovie.services.isEmpty) return;

      final cleanEpisode = EpisodeModel(
        title: episode.title,
        number: episode.number,
        url: episode.url,
        videoUrls: episode.videoUrls,
        directUrls: null,
      );
      final cleanSeason = SeasonModel(
        number: season.number,
        episodes: season.episodes
            .map((ep) => EpisodeModel(
                  title: ep.title,
                  number: ep.number,
                  url: ep.url,
                  videoUrls: ep.videoUrls,
                  directUrls: null,
                ))
            .toList(),
      );

      final existing = getByMovie(cleanMovie);
      final byUrl = cleanEpisode.url.trim().isEmpty
          ? null
          : existing?.getEpisodeByUrl(cleanEpisode.url);
      final prevEp = byUrl ??
          existing?.episodes
              ?.where((entry) =>
                  entry.season.number == cleanSeason.number &&
                  entry.watchedEpisode.episode.number == cleanEpisode.number)
              .map((entry) => entry.watchedEpisode)
              .firstOrNull;
      final effectiveTime = resetProgress
          ? max(0, watchedTime)
          : (watchedTime > 0 ? watchedTime : prevEp?.watchedTime ?? 0);

      final existingEpisodes = <WatchedSeasonEpisode>[
        ...(existing?.episodes ?? const <WatchedSeasonEpisode>[]),
      ]..removeWhere((entry) =>
          (cleanEpisode.url.trim().isNotEmpty &&
              entry.watchedEpisode.episode.url == cleanEpisode.url) ||
          (entry.season.number == cleanSeason.number &&
              entry.watchedEpisode.episode.number == cleanEpisode.number));

      final watchedEpisode = WatchedEpisodeModel(
        episode: cleanEpisode,
        watchedTime: effectiveTime,
        watchedAt: _nextUpdatedAt(
          _latestDate([prevEp?.watchedAt, existing?.episodesResetAt]),
        ),
      );

      existingEpisodes.add(
        WatchedSeasonEpisode(
          season: cleanSeason,
          watchedEpisode: watchedEpisode,
        ),
      );

      final watchedMovie = WatchedMovieModel(
        movie: cleanMovie,
        watchedTime: effectiveTime,
        watchedAt: _nextUpdatedAt(_latestProgressTimestamp(existing)),
        episodes: existingEpisodes,
        episodesResetAt: existing?.episodesResetAt,
      );

      final existingKey = getKeyByMovie(cleanMovie);
      if (existingKey != null) {
        box.put(existingKey, watchedMovie);
      } else {
        box.add(watchedMovie);
      }
      _addToCache(watchedMovie);
      if (notify) _notifyListeners();
    } catch (e) {
      debugPrint('Error in watchEpisode: $e');
    }
  }
}
