import 'package:flutter_test/flutter_test.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/data/models/watch_profile.dart';

void main() {
  group('WatchProfile serialization', () {
    test('round-trips profile names, timestamps, and movie services', () {
      const profile = WatchProfile(
        id: '2',
        name: 'Dzieci',
        updatedAtMillis: 1720000000000,
        watchlist: [
          MovieModel(
            services: [
              ServiceMovieModel(
                service: SupportedService.docchi,
                url: 'https://docchi.pl/anime/abc',
                title: 'Przykładowy serial',
                imageUrl: 'https://example.com/poster.jpg',
                category: 'Anime',
                isSeries: true,
              ),
            ],
          ),
        ],
      );

      final decoded = WatchProfile.fromMap(profile.toMap());
      final movie = decoded.watchlist.single;
      final service = movie.services.single;

      expect(decoded.id, '2');
      expect(decoded.name, 'Dzieci');
      expect(decoded.updatedAtMillis, 1720000000000);
      expect(service.service, SupportedService.docchi);
      expect(service.url, 'https://docchi.pl/anime/abc');
      expect(service.title, 'Przykładowy serial');
      expect(service.imageUrl, 'https://example.com/poster.jpg');
      expect(service.category, 'Anime');
      expect(service.isSeries, isTrue);
    });

    test('round-trips explicit watchlist removal changes', () {
      const movie = MovieModel(
        services: [
          ServiceMovieModel(
            service: SupportedService.filman,
            url: 'https://filman.cc/title/example',
            title: 'Usunięty film',
            imageUrl: 'https://example.com/poster.jpg',
          ),
        ],
      );
      const profile = WatchProfile(
        id: '1',
        name: 'Główne',
        updatedAtMillis: 1720000001000,
        watchlistChanges: [
          WatchlistMovieChange(
            movie: movie,
            updatedAtMillis: 1720000001000,
            removed: true,
          ),
        ],
      );

      final decoded = WatchProfile.fromMap(profile.toMap());

      expect(decoded.watchlist, isEmpty);
      expect(decoded.watchlistChanges.single.removed, isTrue);
      expect(decoded.watchlistChanges.single.legacy, isFalse);
      expect(decoded.watchlistChanges.single.updatedAtMillis, 1720000001000);
      expect(decoded.watchlistChanges.single.movie.title, 'Usunięty film');
    });

    test('round-trips followed-series baseline and removal tombstone', () {
      const movie = MovieModel(
        services: [
          ServiceMovieModel(
            service: SupportedService.filman,
            url: 'https://filman.cc/serial/example',
            title: 'Serial do obserwowania',
            imageUrl: 'https://example.com/series.jpg',
            isSeries: true,
          ),
        ],
      );
      const profile = WatchProfile(
        id: '1',
        name: 'Główne',
        followedSeriesChanges: [
          FollowedSeriesChange(
            movie: movie,
            seenThroughSeason: 2,
            seenThroughEpisode: 5,
            updatedAtMillis: 1720000002000,
            removed: false,
          ),
        ],
      );

      final decoded = WatchProfile.fromMap(profile.toMap());
      final followed = decoded.followedSeriesChanges.single;

      expect(followed.movie.title, 'Serial do obserwowania');
      expect(followed.seenThroughSeason, 2);
      expect(followed.seenThroughEpisode, 5);
      expect(followed.updatedAtMillis, 1720000002000);
      expect(followed.removed, isFalse);
    });

    test('ignores malformed list entries and malformed change records', () {
      final profile = WatchProfile.fromMap({
        'id': '1',
        'name': 'Profil 1',
        'watchlist': [
          'not a movie',
          {'services': []},
        ],
        'watchlistChanges': [
          'not a change',
          {'movie': {'services': []}},
        ],
      });

      expect(profile.watchlist, isEmpty);
      expect(profile.watchlistChanges, isEmpty);
      expect(profile.updatedAtMillis, 0);
    });
  });
}
