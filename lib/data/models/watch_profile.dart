import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';

class WatchProfile {
  final String id;
  final String name;
  final List<MovieModel> watchlist;
  final int updatedAtMillis;

  const WatchProfile({
    required this.id,
    required this.name,
    this.watchlist = const [],
    this.updatedAtMillis = 0,
  });

  WatchProfile copyWith({
    String? name,
    List<MovieModel>? watchlist,
    int? updatedAtMillis,
  }) {
    return WatchProfile(
      id: id,
      name: name ?? this.name,
      watchlist: watchlist ?? this.watchlist,
      updatedAtMillis: updatedAtMillis ?? this.updatedAtMillis,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'updatedAtMillis': updatedAtMillis,
        'watchlist': watchlist.map(_movieToMap).toList(),
      };

  factory WatchProfile.fromMap(Map<dynamic, dynamic> map) {
    final rawWatchlist = map['watchlist'];
    final watchlist = rawWatchlist is List
        ? rawWatchlist
            .map(_movieFromMap)
            .whereType<MovieModel>()
            .toList()
        : <MovieModel>[];

    return WatchProfile(
      id: (map['id'] ?? '').toString(),
      name: (map['name'] ?? '').toString(),
      watchlist: watchlist,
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
