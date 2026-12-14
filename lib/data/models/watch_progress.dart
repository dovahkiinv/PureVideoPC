import 'dart:convert';

import 'package:diacritic/diacritic.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/data/models/watched_model.dart';

const int _maxDateTimeMillis = 8640000000000000;

/// A privacy-conscious, source-independent snapshot of local watch progress.
/// Direct stream URLs, cookies, auth headers, and resolver output are never
/// included in this model or uploaded to Firestore.
class WatchProgressEpisode {
  final int seasonNumber;
  final int episodeNumber;
  final String title;
  final String pageUrl;
  final int watchedSeconds;
  final int updatedAtMillis;

  const WatchProgressEpisode({
    required this.seasonNumber,
    required this.episodeNumber,
    required this.title,
    required this.pageUrl,
    required this.watchedSeconds,
    required this.updatedAtMillis,
  });

  String get identity => '$seasonNumber:$episodeNumber';

  Map<String, dynamic> toMap() => {
        'seasonNumber': seasonNumber,
        'episodeNumber': episodeNumber,
        'title': title,
        'pageUrl': _readSafePageUrl(pageUrl),
        'watchedSeconds': watchedSeconds,
        'updatedAtMillis': updatedAtMillis,
      };

  factory WatchProgressEpisode.fromMap(Map<dynamic, dynamic> map) =>
      WatchProgressEpisode(
        seasonNumber: _readInt(map['seasonNumber'], fallback: 1),
        episodeNumber: _readInt(map['episodeNumber'], fallback: 1),
        title: (map['title'] ?? '').toString(),
        pageUrl: _readSafePageUrl(map['pageUrl']),
        watchedSeconds: _readInt(map['watchedSeconds'])
            .clamp(0, 7 * 24 * 60 * 60)
            .toInt(),
        updatedAtMillis: _readTimestampMillis(map['updatedAtMillis']),
      );
}

class WatchProgressRecord {
  final String id;
  final String title;
  final bool isSeries;
  final List<ServiceMovieModel> sources;
  final int watchedSeconds;
  final int updatedAtMillis;
  /// A reset revision that prevents stale devices from restoring old episodes.
  final int episodesResetAtMillis;
  final List<WatchProgressEpisode> episodes;

  const WatchProgressRecord({
    required this.id,
    required this.title,
    required this.isSeries,
    required this.sources,
    required this.watchedSeconds,
    required this.updatedAtMillis,
    this.episodesResetAtMillis = 0,
    this.episodes = const [],
  });

  static String createId(String title, bool isSeries) {
    var normalized = removeDiacritics(title.trim().toLowerCase())
        .replaceAll(RegExp(r'\s*\((?:19|20)\d{2}\)\s*$'), '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.isEmpty) normalized = 'bez-tytulu';
    final key = '${isSeries ? 'series' : 'movie'}:$normalized';
    // URL-safe deterministic Firestore document ID; no slash or user secrets.
    return base64Url.encode(utf8.encode(key)).replaceAll('=', '');
  }

  factory WatchProgressRecord.fromWatched(WatchedMovieModel watched) {
    final isSeries = watched.movie.isSeries;
    final sources = watched.movie.services
        .map((service) => ServiceMovieModel(
              service: service.service,
              url: _readSafePageUrl(service.url),
              title: service.title,
              imageUrl: _readSafePageUrl(service.imageUrl),
              isSeries: service.isSeries,
            ))
        .where((service) => service.url.isNotEmpty)
        .toList(growable: false);
    final episodes = (watched.episodes ?? const <WatchedSeasonEpisode>[])
        .map((entry) {
          final episode = entry.watchedEpisode;
          return WatchProgressEpisode(
            seasonNumber: entry.season.number,
            episodeNumber: episode.episode.number,
            title: episode.episode.title,
            pageUrl: _readSafePageUrl(episode.episode.url),
            watchedSeconds: episode.watchedTime
                .clamp(0, 7 * 24 * 60 * 60)
                .toInt(),
            updatedAtMillis: (episode.watchedAt ?? watched.watchedAt)
                .millisecondsSinceEpoch,
          );
        })
        .toList()
      ..sort(_compareEpisodes);
    final title = watched.movie.title.trim();
    return WatchProgressRecord(
      id: createId(title, isSeries),
      title: title,
      isSeries: isSeries,
      sources: sources,
      watchedSeconds:
          watched.watchedTime.clamp(0, 7 * 24 * 60 * 60).toInt(),
      updatedAtMillis: watched.watchedAt.millisecondsSinceEpoch,
      episodesResetAtMillis:
          watched.episodesResetAt?.millisecondsSinceEpoch ?? 0,
      episodes: episodes,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'isSeries': isSeries,
        'sources': sources
            .map((source) => {
                  'service': source.service.name,
                  'url': _readSafePageUrl(source.url),
                  'title': source.title,
                  'imageUrl': _readSafePageUrl(source.imageUrl),
                  'isSeries': source.isSeries,
                })
            .toList(),
        'watchedSeconds': watchedSeconds,
        'updatedAtMillis': updatedAtMillis,
        'episodesResetAtMillis': episodesResetAtMillis,
        'episodes': episodes.map((episode) => episode.toMap()).toList(),
      };

  factory WatchProgressRecord.fromMap(Map<dynamic, dynamic> map) {
    final title = (map['title'] ?? '').toString().trim();
    final isSeries = map['isSeries'] == true;
    final rawSources = map['sources'];
    final sources = rawSources is List
        ? rawSources.whereType<Map>().map((source) {
            final serviceName = (source['service'] ?? '').toString();
            final url = _readSafePageUrl(source['url']);
            return ServiceMovieModel(
              service: SupportedService.values.firstWhere(
                (service) => service.name == serviceName,
                orElse: () => SupportedService.filman,
              ),
              url: url,
              title: (source['title'] ?? title).toString(),
              imageUrl: _readSafePageUrl(source['imageUrl']),
              isSeries: source['isSeries'] as bool? ?? isSeries,
            );
          }).where((source) => source.url.isNotEmpty).toList()
        : <ServiceMovieModel>[];
    if (title.isEmpty || sources.isEmpty) {
      throw const FormatException('Invalid watch progress record.');
    }

    final rawEpisodes = map['episodes'];
    final episodes = rawEpisodes is List
        ? rawEpisodes.whereType<Map>().map(WatchProgressEpisode.fromMap).toList()
        : <WatchProgressEpisode>[];
    final expectedId = createId(title, isSeries);
    final suppliedId = (map['id'] ?? expectedId).toString();
    if (suppliedId != expectedId) {
      throw const FormatException('Watch progress ID does not match its title.');
    }
    episodes.sort(_compareEpisodes);
    return WatchProgressRecord(
      id: expectedId,
      title: title,
      isSeries: isSeries,
      sources: sources,
      watchedSeconds: _readInt(map['watchedSeconds'])
          .clamp(0, 7 * 24 * 60 * 60)
          .toInt(),
      updatedAtMillis: _readTimestampMillis(map['updatedAtMillis']),
      episodesResetAtMillis: _readInt(map['episodesResetAtMillis'])
          .clamp(0, _maxDateTimeMillis)
          .toInt(),
      episodes: episodes,
    );
  }

  WatchedMovieModel toWatchedMovieModel() {
    final now = DateTime.fromMillisecondsSinceEpoch(updatedAtMillis);
    final seasonEpisodes = <int, List<EpisodeModel>>{};
    final watchedEpisodes = <WatchedSeasonEpisode>[];
    for (final progress in episodes) {
      final episode = EpisodeModel(
        title: progress.title,
        number: progress.episodeNumber,
        url: progress.pageUrl,
        videoUrls: null,
      );
      seasonEpisodes.putIfAbsent(progress.seasonNumber, () => []).add(episode);
      watchedEpisodes.add(
        WatchedSeasonEpisode(
          season: SeasonModel(
            number: progress.seasonNumber,
            episodes: [episode],
          ),
          watchedEpisode: WatchedEpisodeModel(
            episode: episode,
            watchedTime: progress.watchedSeconds,
            watchedAt: DateTime.fromMillisecondsSinceEpoch(
              progress.updatedAtMillis,
            ),
          ),
        ),
      );
    }

    final services = sources
        .map((source) => ServiceMovieDetailsModel(
              service: source.service,
              url: source.url,
              title: source.title,
              description: '',
              imageUrl: source.imageUrl,
              isSeries: source.isSeries ?? isSeries,
              seasons: seasonEpisodes.entries
                  .map((entry) => SeasonModel(
                        number: entry.key,
                        episodes: entry.value,
                      ))
                  .toList(),
            ))
        .toList(growable: false);
    return WatchedMovieModel(
      movie: MovieDetailsModel(services: services),
      episodes: watchedEpisodes,
      watchedTime: watchedSeconds,
      watchedAt: now,
      episodesResetAt: episodesResetAtMillis > 0
          ? DateTime.fromMillisecondsSinceEpoch(episodesResetAtMillis)
          : null,
    );
  }
}

/// Deterministic last-write-wins merger for movie progress and per-episode
/// progress. A zero-second restart is a real revision and can sync to devices.
class WatchProgressMerger {
  const WatchProgressMerger();

  List<WatchProgressRecord> merge(
    List<WatchProgressRecord> local,
    List<WatchProgressRecord> remote,
  ) {
    final byId = <String, WatchProgressRecord>{};
    for (final candidate in [...local, ...remote]) {
      final previous = byId[candidate.id];
      byId[candidate.id] = previous == null
          ? _mergeRecord(candidate, candidate)
          : _mergeRecord(previous, candidate);
    }
    final records = byId.values.toList()
      ..sort((left, right) => left.id.compareTo(right.id));
    return records;
  }

  bool recordsEqual(
    List<WatchProgressRecord> left,
    List<WatchProgressRecord> right,
  ) {
    final leftMaps = merge(left, const []).map((record) => record.toMap()).toList();
    final rightMaps = merge(right, const []).map((record) => record.toMap()).toList();
    return jsonEncode(leftMaps) == jsonEncode(rightMaps);
  }

  WatchProgressRecord _mergeRecord(
    WatchProgressRecord left,
    WatchProgressRecord right,
  ) {
    final resetAtMillis = left.episodesResetAtMillis > right.episodesResetAtMillis
        ? left.episodesResetAtMillis
        : right.episodesResetAtMillis;
    final rightCarriesNewerReset =
        right.episodesResetAtMillis > left.updatedAtMillis;
    final leftCarriesNewerReset =
        left.episodesResetAtMillis > right.updatedAtMillis;
    final rightWins = rightCarriesNewerReset &&
            (!leftCarriesNewerReset ||
                right.episodesResetAtMillis > left.episodesResetAtMillis) ||
        (!leftCarriesNewerReset &&
            !rightCarriesNewerReset &&
            (right.updatedAtMillis > left.updatedAtMillis ||
                (right.updatedAtMillis == left.updatedAtMillis &&
                    _recordTieBreak(right).compareTo(_recordTieBreak(left)) > 0)));
    final progressWinner = rightWins ? right : left;
    final episodes = <String, WatchProgressEpisode>{};
    for (final candidate in [...left.episodes, ...right.episodes]) {
      final key = candidate.identity;
      final previous = episodes[key];
      if (previous == null || _episodeWins(candidate, previous)) {
        episodes[key] = candidate;
      }
    }
    final mergedEpisodes = episodes.values
        .where((episode) =>
            resetAtMillis == 0 || episode.updatedAtMillis > resetAtMillis)
        .toList()
      ..sort(_compareEpisodes);
    return WatchProgressRecord(
      id: left.id,
      title: _stableString(left.title, right.title),
      isSeries: left.isSeries || right.isSeries,
      sources: _mergeSources(left.sources, right.sources),
      watchedSeconds: progressWinner.watchedSeconds,
      updatedAtMillis: progressWinner.updatedAtMillis,
      episodesResetAtMillis: resetAtMillis,
      episodes: mergedEpisodes,
    );
  }

  bool _episodeWins(WatchProgressEpisode candidate, WatchProgressEpisode previous) {
    if (candidate.updatedAtMillis != previous.updatedAtMillis) {
      return candidate.updatedAtMillis > previous.updatedAtMillis;
    }
    final candidateKey = jsonEncode(candidate.toMap());
    final previousKey = jsonEncode(previous.toMap());
    return candidateKey.compareTo(previousKey) > 0;
  }

  String _recordTieBreak(WatchProgressRecord record) => jsonEncode([
        record.episodesResetAtMillis,
        record.watchedSeconds,
        record.title,
        record.sources.map((source) => [source.service.name, source.url]).toList(),
      ]);

  String _stableString(String left, String right) =>
      left.compareTo(right) <= 0 ? left : right;

  List<ServiceMovieModel> _mergeSources(
    List<ServiceMovieModel> left,
    List<ServiceMovieModel> right,
  ) {
    final byKey = <String, ServiceMovieModel>{};
    for (final source in [...left, ...right]) {
      final url = source.url.trim().toLowerCase();
      final key = '${source.service.name}:$url';
      final previous = byKey[key];
      if (previous == null ||
          jsonEncode(_sourceTieBreak(source))
                  .compareTo(jsonEncode(_sourceTieBreak(previous))) >
              0) {
        byKey[key] = source;
      }
    }
    final entries = byKey.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    return entries.map((entry) => entry.value).toList(growable: false);
  }

  List<Object?> _sourceTieBreak(ServiceMovieModel source) => [
        source.service.name,
        source.url,
        source.title,
        source.imageUrl,
        source.category,
        source.isSeries,
      ];
}

int _compareEpisodes(WatchProgressEpisode left, WatchProgressEpisode right) {
  final seasonOrder = left.seasonNumber.compareTo(right.seasonNumber);
  return seasonOrder != 0
      ? seasonOrder
      : left.episodeNumber.compareTo(right.episodeNumber);
}

int _readTimestampMillis(dynamic value) => _readInt(value)
    .clamp(-_maxDateTimeMillis, _maxDateTimeMillis)
    .toInt();

int _readInt(dynamic value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

String _readSafePageUrl(dynamic value) {
  final raw = (value ?? '').toString().trim();
  final uri = Uri.tryParse(raw);
  if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) return '';
  if (uri.userInfo.isNotEmpty) return '';
  final sensitiveQueryKey = RegExp(
    r'(?:token|auth|session|secret|signature|apikey|(^|[_-])key($|[_-])|jwt|password|cookie|expires)',
    caseSensitive: false,
  );
  final safeQuery = Map<String, String>.from(uri.queryParameters)
    ..removeWhere((key, queryValue) {
      final valueUri = Uri.tryParse(queryValue);
      return sensitiveQueryKey.hasMatch(key) ||
          queryValue.contains('://') ||
          (valueUri?.hasScheme ?? false);
    });
  final safeUri = uri.replace(
    query: safeQuery.isEmpty ? '' : null,
    queryParameters: safeQuery.isEmpty ? null : safeQuery,
    fragment: '',
  );
  final safeUrl = safeUri.toString();
  return safeQuery.isEmpty && safeUrl.endsWith('?')
      ? safeUrl.substring(0, safeUrl.length - 1)
      : safeUrl;
}
