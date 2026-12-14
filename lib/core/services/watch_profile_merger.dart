import 'dart:convert';

import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/data/models/watch_profile.dart';

/// Merges per-title watchlist revisions, retaining removal records so an older
/// device snapshot cannot bring a deleted title back.
class WatchProfileMerger {
  const WatchProfileMerger();

  WatchProfile merge(WatchProfile local, WatchProfile remote) {
    if (profilesEqual(local, remote)) return local;

    final legacyLocalProfile =
        local.updatedAtMillis == 0 && local.watchlist.isNotEmpty;
    final changes = _mergeMovieChanges(
      _effectiveMovieChanges(local),
      _effectiveMovieChanges(remote),
    );
    final followedSeriesChanges = _mergeFollowedSeriesChanges(
      local.followedSeriesChanges,
      remote.followedSeriesChanges,
    );
    final watchlist = changes
        .where((change) => !change.removed)
        .map((change) => change.movie)
        .toList(growable: false);
    final selectedName = _selectProfileName(
      local,
      remote,
      preferRemoteName: legacyLocalProfile,
    );
    final latestMillis = local.updatedAtMillis > remote.updatedAtMillis
        ? local.updatedAtMillis
        : remote.updatedAtMillis;
    final merged = WatchProfile(
      id: local.id,
      name: selectedName,
      watchlist: watchlist,
      watchlistChanges: changes,
      followedSeriesChanges: followedSeriesChanges,
      updatedAtMillis: latestMillis,
    );
    if (profilesEqual(merged, local)) return local;
    if (profilesEqual(merged, remote)) return remote;

    final now = DateTime.now().millisecondsSinceEpoch;
    return merged.copyWith(
      updatedAtMillis: now > latestMillis ? now : latestMillis + 1,
    );
  }

  bool profilesEqual(WatchProfile left, WatchProfile right) =>
      jsonEncode(left.toMap()) == jsonEncode(right.toMap());

  String _selectProfileName(
    WatchProfile local,
    WatchProfile remote, {
    required bool preferRemoteName,
  }) {
    final preferred = preferRemoteName
        ? remote
        : (remote.updatedAtMillis > local.updatedAtMillis
            ? remote
            : (remote.updatedAtMillis < local.updatedAtMillis
                ? local
                : (remote.name.compareTo(local.name) > 0 ? remote : local)));
    final fallback = identical(preferred, local) ? remote : local;
    return preferred.name.trim().isNotEmpty ? preferred.name : fallback.name;
  }

  List<WatchlistMovieChange> _effectiveMovieChanges(WatchProfile profile) {
    final changes = _mergeMovieChanges(const [], profile.watchlistChanges);
    for (final movie in profile.watchlist) {
      if (changes.any((change) => _sameMovie(change.movie, movie))) continue;
      changes.add(WatchlistMovieChange(
        movie: movie,
        updatedAtMillis: profile.updatedAtMillis,
        removed: false,
        legacy: true,
      ));
    }
    return changes;
  }

  List<WatchlistMovieChange> _mergeMovieChanges(
    List<WatchlistMovieChange> first,
    List<WatchlistMovieChange> second,
  ) {
    final merged = <WatchlistMovieChange>[];
    for (final candidate in [...first, ...second]) {
      final index = merged.indexWhere(
        (existing) => _sameMovie(existing.movie, candidate.movie),
      );
      if (index == -1) {
        merged.add(candidate);
        continue;
      }

      final previous = merged[index];
      final candidateWins = !candidate.legacy && previous.legacy ||
          (candidate.legacy == previous.legacy &&
              (candidate.updatedAtMillis > previous.updatedAtMillis ||
                  (candidate.updatedAtMillis == previous.updatedAtMillis &&
                      candidate.removed &&
                      !previous.removed)));
      if (candidateWins) {
        merged[index] = WatchlistMovieChange(
          movie: _mergeMovie(previous.movie, candidate.movie),
          updatedAtMillis: candidate.updatedAtMillis,
          removed: candidate.removed,
          legacy: candidate.legacy,
        );
      } else if (candidate.legacy == previous.legacy &&
          candidate.updatedAtMillis == previous.updatedAtMillis &&
          candidate.removed == previous.removed) {
        merged[index] = WatchlistMovieChange(
          movie: _mergeMovie(previous.movie, candidate.movie),
          updatedAtMillis: previous.updatedAtMillis,
          removed: previous.removed,
          legacy: previous.legacy,
        );
      }
    }
    merged.sort((left, right) =>
        _movieSortKey(left.movie).compareTo(_movieSortKey(right.movie)));
    return merged;
  }

  List<FollowedSeriesChange> _mergeFollowedSeriesChanges(
    List<FollowedSeriesChange> first,
    List<FollowedSeriesChange> second,
  ) {
    final merged = <String, FollowedSeriesChange>{};
    for (final candidate in [...first, ...second]) {
      final key = _normalizeTitle(candidate.movie.title);
      final previous = merged[key];
      if (previous == null) {
        merged[key] = candidate;
        continue;
      }
      final candidateWins = candidate.updatedAtMillis > previous.updatedAtMillis ||
          (candidate.updatedAtMillis == previous.updatedAtMillis &&
              candidate.removed &&
              !previous.removed);
      final winner = candidateWins ? candidate : previous;
      final newestSeen = _compareEpisodePosition(
                candidate.seenThroughSeason,
                candidate.seenThroughEpisode,
                previous.seenThroughSeason,
                previous.seenThroughEpisode,
              ) >
              0
          ? candidate
          : previous;
      merged[key] = FollowedSeriesChange(
        movie: _mergeMovie(previous.movie, candidate.movie),
        seenThroughSeason: newestSeen.seenThroughSeason,
        seenThroughEpisode: newestSeen.seenThroughEpisode,
        updatedAtMillis: winner.updatedAtMillis,
        removed: winner.removed,
      );
    }
    final result = merged.values.toList()
      ..sort((left, right) =>
          _movieSortKey(left.movie).compareTo(_movieSortKey(right.movie)));
    return result;
  }

  int _compareEpisodePosition(int seasonA, int episodeA, int seasonB, int episodeB) {
    final seasonOrder = seasonA.compareTo(seasonB);
    return seasonOrder != 0 ? seasonOrder : episodeA.compareTo(episodeB);
  }

  String _movieSortKey(MovieModel movie) {
    final urls = movie.services
        .map((service) => service.url.trim().toLowerCase())
        .where((url) => url.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    if (urls.isNotEmpty) return 'url:${urls.join('|')}';
    return 'title:${_normalizeTitle(movie.title)}';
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
      final previous = servicesByKey[key];
      if (previous == null ||
          _serviceTieBreakKey(service).compareTo(
                _serviceTieBreakKey(previous),
              ) >
              0) {
        servicesByKey[key] = service;
      }
    }
    final sortedEntries = servicesByKey.entries.toList()
      ..sort((left, right) => left.key.compareTo(right.key));
    return MovieModel(
      services: sortedEntries.map((entry) => entry.value).toList(),
    );
  }

  String _serviceTieBreakKey(ServiceMovieModel service) => jsonEncode([
        service.service.name,
        service.url,
        service.title,
        service.imageUrl,
        service.category,
        service.isSeries,
      ]);

  String _normalizeTitle(String title) =>
      title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}
