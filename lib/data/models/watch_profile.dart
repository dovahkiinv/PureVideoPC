import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';

class WatchlistMovieChange {
  final MovieModel movie;
  final int updatedAtMillis;
  final bool removed;
  final bool legacy;

  const WatchlistMovieChange({
    required this.movie,
    required this.updatedAtMillis,
    required this.removed,
    this.legacy = false,
  });

  Map<String, dynamic> toMap() => {
        'movie': WatchProfile._movieToMap(movie),
        'updatedAtMillis': updatedAtMillis,
        'removed': removed,
        'legacy': legacy,
      };

  factory WatchlistMovieChange.fromMap(Map<dynamic, dynamic> map) {
    final movie = WatchProfile._movieFromMap(map['movie']);
    if (movie == null) {
      throw const FormatException('Invalid watchlist change movie.');
    }
    return WatchlistMovieChange(
      movie: movie,
      updatedAtMillis: WatchProfile._parseMillis(map['updatedAtMillis']),
      removed: map['removed'] == true,
      legacy: map['legacy'] == true,
    );
  }
}

class FollowedSeriesChange {
  final MovieModel movie;
  final int seenThroughSeason;
  final int seenThroughEpisode;
  final int updatedAtMillis;
  final bool removed;

  const FollowedSeriesChange({
    required this.movie,
    required this.seenThroughSeason,
    required this.seenThroughEpisode,
    required this.updatedAtMillis,
    required this.removed,
  });

  Map<String, dynamic> toMap() => {
        'movie': WatchProfile._movieToMap(movie),
        'seenThroughSeason': seenThroughSeason,
        'seenThroughEpisode': seenThroughEpisode,
        'updatedAtMillis': updatedAtMillis,
        'removed': removed,
      };

  factory FollowedSeriesChange.fromMap(Map<dynamic, dynamic> map) {
    final movie = WatchProfile._movieFromMap(map['movie']);
    if (movie == null || !movie.isSeries) {
      throw const FormatException('Invalid followed series record.');
    }
    return FollowedSeriesChange(
      movie: movie,
      seenThroughSeason: WatchProfile._parseMillis(map['seenThroughSeason']),
      seenThroughEpisode: WatchProfile._parseMillis(map['seenThroughEpisode']),
      updatedAtMillis: WatchProfile._parseMillis(map['updatedAtMillis']),
      removed: map['removed'] == true,
    );
  }
}

class WatchProfile {
  final String id;
  final String name;
  final List<MovieModel> watchlist;
  final List<WatchlistMovieChange> watchlistChanges;
  final List<FollowedSeriesChange> followedSeriesChanges;
  final int updatedAtMillis;

  const WatchProfile({
    required this.id,
    required this.name,
    this.watchlist = const [],
    this.watchlistChanges = const [],
    this.followedSeriesChanges = const [],
    this.updatedAtMillis = 0,
  });

  WatchProfile copyWith({
    String? name,
    List<MovieModel>? watchlist,
    List<WatchlistMovieChange>? watchlistChanges,
    List<FollowedSeriesChange>? followedSeriesChanges,
    int? updatedAtMillis,
  }) {
    return WatchProfile(
      id: id,
      name: name ?? this.name,
      watchlist: watchlist ?? this.watchlist,
      watchlistChanges: watchlistChanges ?? this.watchlistChanges,
      followedSeriesChanges:
          followedSeriesChanges ?? this.followedSeriesChanges,
      updatedAtMillis: updatedAtMillis ?? this.updatedAtMillis,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'updatedAtMillis': updatedAtMillis,
        'watchlist': watchlist.map(_movieToMap).toList(),
        'watchlistChanges': watchlistChanges.map((change) => change.toMap()).toList(),
        'followedSeriesChanges':
            followedSeriesChanges.map((change) => change.toMap()).toList(),
      };

  factory WatchProfile.fromMap(Map<dynamic, dynamic> map) {
    final rawWatchlist = map['watchlist'];
    final watchlist = rawWatchlist is List
        ? rawWatchlist
            .map(_movieFromMap)
            .whereType<MovieModel>()
            .toList()
        : <MovieModel>[];
    final rawChanges = map['watchlistChanges'];
    final changes = rawChanges is List
        ? rawChanges
            .whereType<Map>()
            .map((change) {
              try {
                return WatchlistMovieChange.fromMap(change);
              } catch (_) {
                return null;
              }
            })
            .whereType<WatchlistMovieChange>()
            .toList()
        : <WatchlistMovieChange>[];
    final rawFollowedSeries = map['followedSeriesChanges'];
    final followedSeriesChanges = rawFollowedSeries is List
        ? rawFollowedSeries
            .whereType<Map>()
            .map((change) {
              try {
                return FollowedSeriesChange.fromMap(change);
              } catch (_) {
                return null;
              }
            })
            .whereType<FollowedSeriesChange>()
            .toList()
        : <FollowedSeriesChange>[];

    return WatchProfile(
      id: (map['id'] ?? '').toString(),
      name: (map['name'] ?? '').toString(),
      watchlist: watchlist,
      watchlistChanges: changes,
      followedSeriesChanges: followedSeriesChanges,
      updatedAtMillis: _parseMillis(map['updatedAtMillis']),
    );
  }

  static Map<String, dynamic> _movieToMap(MovieModel movie) => {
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
      };

  static MovieModel? _movieFromMap(dynamic rawMovie) {
    if (rawMovie is! Map) return null;
    final rawServices = rawMovie['services'];
    if (rawServices is! List) return null;

    final services = rawServices.whereType<Map>().map((service) {
      final serviceName = (service['service'] ?? '').toString();
      return ServiceMovieModel(
        service: SupportedService.values.firstWhere(
          (value) => value.name == serviceName,
          orElse: () => SupportedService.filman,
        ),
        url: (service['url'] ?? '').toString(),
        title: (service['title'] ?? '').toString(),
        imageUrl: (service['imageUrl'] ?? '').toString(),
        category: service['category']?.toString(),
        isSeries: service['isSeries'] as bool?,
      );
    }).toList();

    return services.isEmpty ? null : MovieModel(services: services);
  }

  static int _parseMillis(dynamic value) {
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}
