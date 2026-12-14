import 'package:flutter_test/flutter_test.dart';
import 'package:purevideo/core/services/watch_profile_merger.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/data/models/watch_profile.dart';

void main() {
  const merger = WatchProfileMerger();
  const removedMovie = MovieModel(
    services: [
      ServiceMovieModel(
        service: SupportedService.filman,
        url: 'https://filman.cc/title/removed',
        title: 'Usunięty tytuł',
        imageUrl: 'https://example.com/removed.jpg',
      ),
    ],
  );
  const addedMovie = MovieModel(
    services: [
      ServiceMovieModel(
        service: SupportedService.docchi,
        url: 'https://docchi.pl/anime/added',
        title: 'Dodany tytuł',
        imageUrl: 'https://example.com/added.jpg',
      ),
    ],
  );
  const followedSeries = MovieModel(
    services: [
      ServiceMovieModel(
        service: SupportedService.filman,
        url: 'https://filman.cc/serial/followed',
        title: 'Śledzony serial',
        imageUrl: 'https://example.com/series.jpg',
        isSeries: true,
      ),
    ],
  );

  group('WatchProfileMerger', () {
    test('a removal tombstone wins over a stale device snapshot', () {
      const local = WatchProfile(
        id: '1',
        name: 'Główne',
        updatedAtMillis: 200,
        watchlistChanges: [
          WatchlistMovieChange(
            movie: removedMovie,
            updatedAtMillis: 200,
            removed: true,
          ),
        ],
      );
      const staleRemote = WatchProfile(
        id: '1',
        name: 'Główne',
        // Old clients only have a profile-wide timestamp; even a later name
        // edit on a stale snapshot must not revive this explicitly removed title.
        updatedAtMillis: 999,
        watchlist: [removedMovie],
      );

      final merged = merger.merge(local, staleRemote);

      expect(merged.watchlist, isEmpty);
      expect(merged.watchlistChanges.single.removed, isTrue);
      expect(merged.watchlistChanges.single.legacy, isFalse);
      expect(merged.watchlistChanges.single.movie.title, 'Usunięty tytuł');
    });

    test('newer additions survive merging and can intentionally restore a title', () {
      const local = WatchProfile(
        id: '1',
        name: 'Główne',
        updatedAtMillis: 300,
        watchlist: [addedMovie],
        watchlistChanges: [
          WatchlistMovieChange(
            movie: addedMovie,
            updatedAtMillis: 300,
            removed: false,
          ),
        ],
      );
      const remote = WatchProfile(
        id: '1',
        name: 'Główne',
        updatedAtMillis: 250,
        watchlistChanges: [
          WatchlistMovieChange(
            movie: removedMovie,
            updatedAtMillis: 250,
            removed: true,
          ),
        ],
      );

      final merged = merger.merge(local, remote);

      expect(merged.watchlist.map((movie) => movie.title), ['Dodany tytuł']);
      expect(
        merged.watchlistChanges.map((change) => change.removed),
        [false, true],
      );
    });

    test('a later explicit add can re-add a previously removed title', () {
      const removed = WatchProfile(
        id: '1',
        name: 'Główne',
        updatedAtMillis: 400,
        watchlistChanges: [
          WatchlistMovieChange(
            movie: removedMovie,
            updatedAtMillis: 400,
            removed: true,
          ),
        ],
      );
      const readded = WatchProfile(
        id: '1',
        name: 'Główne',
        updatedAtMillis: 401,
        watchlist: [removedMovie],
        watchlistChanges: [
          WatchlistMovieChange(
            movie: removedMovie,
            updatedAtMillis: 401,
            removed: false,
          ),
        ],
      );

      final merged = merger.merge(removed, readded);

      expect(merged.watchlist.single.title, 'Usunięty tytuł');
      expect(merged.watchlistChanges.single.removed, isFalse);
    });

    test('follow removal tombstones prevent stale devices re-following a series', () {
      const local = WatchProfile(
        id: '1',
        name: 'Główne',
        followedSeriesChanges: [
          FollowedSeriesChange(
            movie: followedSeries,
            seenThroughSeason: 1,
            seenThroughEpisode: 5,
            updatedAtMillis: 20,
            removed: true,
          ),
        ],
      );
      const staleRemote = WatchProfile(
        id: '1',
        name: 'Główne',
        updatedAtMillis: 999,
        followedSeriesChanges: [
          FollowedSeriesChange(
            movie: followedSeries,
            seenThroughSeason: 1,
            seenThroughEpisode: 3,
            updatedAtMillis: 10,
            removed: false,
          ),
        ],
      );

      final merged = merger.merge(local, staleRemote);

      expect(merged.followedSeriesChanges.single.removed, isTrue);
      expect(merged.followedSeriesChanges.single.seenThroughEpisode, 5);
    });

    test('followed series keeps the furthest acknowledged episode', () {
      const local = WatchProfile(
        id: '1',
        name: 'Główne',
        followedSeriesChanges: [
          FollowedSeriesChange(
            movie: followedSeries,
            seenThroughSeason: 1,
            seenThroughEpisode: 5,
            updatedAtMillis: 10,
            removed: false,
          ),
        ],
      );
      const remote = WatchProfile(
        id: '1',
        name: 'Główne',
        followedSeriesChanges: [
          FollowedSeriesChange(
            movie: followedSeries,
            seenThroughSeason: 1,
            seenThroughEpisode: 3,
            updatedAtMillis: 20,
            removed: false,
          ),
        ],
      );

      final merged = merger.merge(local, remote);

      expect(merged.followedSeriesChanges.single.removed, isFalse);
      expect(merged.followedSeriesChanges.single.seenThroughEpisode, 5);
    });
  });
}
