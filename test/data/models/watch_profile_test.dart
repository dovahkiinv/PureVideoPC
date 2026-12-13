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

    test('ignores malformed list entries', () {
      final profile = WatchProfile.fromMap({
        'id': '1',
        'name': 'Profil 1',
        'watchlist': [
          'not a movie',
          {'services': []},
        ],
      });

      expect(profile.watchlist, isEmpty);
      expect(profile.updatedAtMillis, 0);
    });
  });
}
