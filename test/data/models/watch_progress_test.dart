import 'package:flutter_test/flutter_test.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/data/models/watched_model.dart';
import 'package:purevideo/data/models/watch_progress.dart';

void main() {
  const merger = WatchProgressMerger();

  MovieDetailsModel movie({String url = 'https://example.com/show'}) =>
      MovieDetailsModel(
        services: [
          ServiceMovieDetailsModel(
            service: SupportedService.filman,
            url: url,
            title: 'Przykładowy serial',
            description: 'Nie synchronizujemy opisu.',
            imageUrl: 'https://example.com/poster.jpg',
            isSeries: true,
          ),
        ],
      );

  test('restart at zero wins over older saved movie progress', () {
    final old = WatchProgressRecord.fromWatched(
      WatchedMovieModel(
        movie: movie(),
        watchedTime: 900,
        watchedAt: DateTime.fromMillisecondsSinceEpoch(1000),
      ),
    );
    final restarted = WatchProgressRecord(
      id: old.id,
      title: old.title,
      isSeries: true,
      sources: old.sources,
      watchedSeconds: 0,
      updatedAtMillis: 2000,
      episodesResetAtMillis: 2000,
    );

    final merged = merger.merge([old], [restarted]);

    expect(merged.single.watchedSeconds, 0);
    expect(merged.single.updatedAtMillis, 2000);
  });

  test('episode reset drops stale remote episodes but keeps later playback', () {
    final id = WatchProgressRecord.createId('Przykładowy serial', true);
    const source = ServiceMovieModel(
      service: SupportedService.filman,
      url: 'https://example.com/show',
      title: 'Przykładowy serial',
      imageUrl: 'https://example.com/poster.jpg',
      isSeries: true,
    );
    final reset = WatchProgressRecord(
      id: id,
      title: 'Przykładowy serial',
      isSeries: true,
      sources: [source],
      watchedSeconds: 0,
      updatedAtMillis: 3002,
      episodesResetAtMillis: 3000,
      episodes: const [
        WatchProgressEpisode(
          seasonNumber: 1,
          episodeNumber: 3,
          title: 'Odcinek wybrany po resecie',
          pageUrl: 'https://example.com/episode-3',
          watchedSeconds: 0,
          updatedAtMillis: 3001,
        ),
      ],
    );
    final staleRemote = WatchProgressRecord(
      id: id,
      title: 'Przykładowy serial',
      isSeries: true,
      sources: [source],
      watchedSeconds: 400,
      updatedAtMillis: 2500,
      episodes: const [
        WatchProgressEpisode(
          seasonNumber: 1,
          episodeNumber: 1,
          title: 'Stary odcinek 1',
          pageUrl: 'https://example.com/episode-1',
          watchedSeconds: 400,
          updatedAtMillis: 1000,
        ),
        WatchProgressEpisode(
          seasonNumber: 1,
          episodeNumber: 2,
          title: 'Stary odcinek 2',
          pageUrl: 'https://example.com/episode-2',
          watchedSeconds: 250,
          updatedAtMillis: 2400,
        ),
      ],
    );

    expect(
      WatchProgressRecord.fromMap(reset.toMap()).episodesResetAtMillis,
      3000,
    );
    final afterReset = merger.merge([reset], [staleRemote]).single;
    expect(afterReset.episodes.map((episode) => episode.episodeNumber), [3]);

    final resumedRemote = WatchProgressRecord(
      id: id,
      title: 'Przykładowy serial',
      isSeries: true,
      sources: [source],
      watchedSeconds: 60,
      updatedAtMillis: 3500,
      episodes: const [
        WatchProgressEpisode(
          seasonNumber: 1,
          episodeNumber: 1,
          title: 'Stary odcinek 1',
          pageUrl: 'https://example.com/episode-1',
          watchedSeconds: 400,
          updatedAtMillis: 1000,
        ),
        WatchProgressEpisode(
          seasonNumber: 1,
          episodeNumber: 4,
          title: 'Nowy odcinek',
          pageUrl: 'https://example.com/episode-4',
          watchedSeconds: 60,
          updatedAtMillis: 3500,
        ),
      ],
    );

    final resumed = merger.merge([afterReset], [resumedRemote]).single;

    expect(resumed.episodes.map((episode) => episode.episodeNumber), [3, 4]);
    expect(resumed.episodesResetAtMillis, 3000);
    expect(
      resumed.toWatchedMovieModel().episodesResetAt,
      DateTime.fromMillisecondsSinceEpoch(3000),
    );
  });

  test('a restart made during a remote read is not undone by its snapshot', () {
    const source = ServiceMovieModel(
      service: SupportedService.filman,
      url: 'https://example.com/show',
      title: 'Przykładowy serial',
      imageUrl: 'https://example.com/poster.jpg',
      isSeries: true,
    );
    final id = WatchProgressRecord.createId('Przykładowy serial', true);
    final importedSnapshot = WatchProgressRecord(
      id: id,
      title: 'Przykładowy serial',
      isSeries: true,
      sources: [source],
      watchedSeconds: 240,
      updatedAtMillis: 2000,
      episodes: const [
        WatchProgressEpisode(
          seasonNumber: 1,
          episodeNumber: 2,
          title: 'Odcinek z poprzedniej sesji',
          pageUrl: 'https://example.com/episode-2',
          watchedSeconds: 240,
          updatedAtMillis: 1900,
        ),
      ],
    );
    final restartMadeDuringRead = WatchProgressRecord(
      id: id,
      title: 'Przykładowy serial',
      isSeries: true,
      sources: [source],
      watchedSeconds: 0,
      updatedAtMillis: 3000,
      episodesResetAtMillis: 3000,
    );

    final applied = merger.merge(
      [restartMadeDuringRead],
      [importedSnapshot],
    ).single;

    expect(applied.watchedSeconds, 0);
    expect(applied.updatedAtMillis, 3000);
    expect(applied.episodesResetAtMillis, 3000);
    expect(applied.episodes, isEmpty);
  });

  test('episode progress merges independently and newest revision wins', () {
    final left = WatchProgressRecord(
      id: WatchProgressRecord.createId('Przykładowy serial', true),
      title: 'Przykładowy serial',
      isSeries: true,
      sources: [
        const ServiceMovieModel(
          service: SupportedService.filman,
          url: 'https://example.com/show',
          title: 'Przykładowy serial',
          imageUrl: 'https://example.com/poster.jpg',
          isSeries: true,
        ),
      ],
      watchedSeconds: 600,
      updatedAtMillis: 3000,
      episodes: const [
        WatchProgressEpisode(
          seasonNumber: 1,
          episodeNumber: 1,
          title: 'Pilot',
          pageUrl: 'https://example.com/episode-1',
          watchedSeconds: 600,
          updatedAtMillis: 2000,
        ),
      ],
    );
    final right = WatchProgressRecord(
      id: left.id,
      title: left.title,
      isSeries: true,
      sources: [
        const ServiceMovieModel(
          service: SupportedService.obejrzyjto,
          url: 'https://other.example/show',
          title: 'Przykładowy serial',
          imageUrl: 'https://other.example/poster.jpg',
          isSeries: true,
        ),
      ],
      watchedSeconds: 120,
      updatedAtMillis: 5000,
      episodes: const [
        WatchProgressEpisode(
          seasonNumber: 1,
          episodeNumber: 1,
          title: 'Pilot',
          pageUrl: 'https://other.example/episode-1',
          watchedSeconds: 120,
          updatedAtMillis: 4000,
        ),
        WatchProgressEpisode(
          seasonNumber: 1,
          episodeNumber: 2,
          title: 'Drugi odcinek',
          pageUrl: 'https://other.example/episode-2',
          watchedSeconds: 60,
          updatedAtMillis: 4500,
        ),
      ],
    );

    final merged = merger.merge([left], [right]).single;

    expect(merged.watchedSeconds, 120);
    expect(merged.episodes, hasLength(2));
    expect(merged.episodes.first.watchedSeconds, 120);
    expect(merged.sources, hasLength(2));
  });

  test('bounds remote timestamps before converting them to DateTime', () {
    final record = WatchProgressRecord(
      id: WatchProgressRecord.createId('Przykładowy serial', true),
      title: 'Przykładowy serial',
      isSeries: true,
      sources: [
        const ServiceMovieModel(
          service: SupportedService.filman,
          url: 'https://example.com/show',
          title: 'Przykładowy serial',
          imageUrl: 'https://example.com/poster.jpg',
          isSeries: true,
        ),
      ],
      watchedSeconds: 1,
      updatedAtMillis: 9007199254740991,
      episodes: const [
        WatchProgressEpisode(
          seasonNumber: 1,
          episodeNumber: 1,
          title: 'Pilot',
          pageUrl: 'https://example.com/episode-1',
          watchedSeconds: 1,
          updatedAtMillis: 9007199254740991,
        ),
      ],
    );

    final decoded = WatchProgressRecord.fromMap(record.toMap());

    expect(() => decoded.toWatchedMovieModel(), returnsNormally);
  });

  test('sanitizes page URLs and removes secret query data', () {
    final record = WatchProgressRecord(
      id: WatchProgressRecord.createId('Przykładowy serial', true),
      title: 'Przykładowy serial',
      isSeries: true,
      sources: [
        const ServiceMovieModel(
          service: SupportedService.filman,
          url: 'https://example.com/show?token=secret&year=2024#private',
          title: 'Przykładowy serial',
          imageUrl: 'https://example.com/poster.jpg?apiKey=image-secret',
          isSeries: true,
        ),
      ],
      watchedSeconds: 30,
      updatedAtMillis: 100,
      episodes: const [
        WatchProgressEpisode(
          seasonNumber: 1,
          episodeNumber: 1,
          title: 'Pilot',
          pageUrl:
              'https://example.com/episode?session=secret&lang=pl#private',
          watchedSeconds: 30,
          updatedAtMillis: 100,
        ),
      ],
    );

    final exported = record.toMap();
    final source = (exported['sources'] as List).single as Map;
    final episode = (exported['episodes'] as List).single as Map;

    expect(source['url'], 'https://example.com/show?year=2024');
    expect(episode['pageUrl'], 'https://example.com/episode?lang=pl');
    expect(exported.toString(), isNot(contains('secret')));
    expect(exported.toString(), isNot(contains('private')));

    final withUserInfo = WatchProgressRecord(
      id: record.id,
      title: record.title,
      isSeries: true,
      sources: [
        const ServiceMovieModel(
          service: SupportedService.filman,
          url: 'https://user:pass@example.com/show',
          title: 'Przykładowy serial',
          imageUrl: 'https://example.com/poster.jpg',
          isSeries: true,
        ),
      ],
      watchedSeconds: 0,
      updatedAtMillis: 100,
    );
    final userInfoSource = (withUserInfo.toMap()['sources'] as List).single as Map;
    expect(userInfoSource['url'], isEmpty);
  });

  test('serialized progress excludes stream URLs and credentials', () {
    final watched = WatchedMovieModel(
      movie: movie(),
      watchedTime: 120,
      watchedAt: DateTime.fromMillisecondsSinceEpoch(5000),
      episodes: [
        WatchedSeasonEpisode(
          season: SeasonModel(number: 1, episodes: const []),
          watchedEpisode: WatchedEpisodeModel(
            episode: EpisodeModel(
              title: 'Pilot',
              number: 1,
              url: 'https://example.com/episode-1',
              videoUrls: null,
              directUrls: null,
            ),
            watchedTime: 120,
            watchedAt: DateTime.fromMillisecondsSinceEpoch(5000),
          ),
        ),
      ],
    );

    final serialized = WatchProgressRecord.fromWatched(watched).toMap().toString();

    expect(serialized, contains('https://example.com/episode-1'));
    expect(serialized, isNot(contains('videoUrls')));
    expect(serialized, isNot(contains('directUrls')));
    expect(serialized, isNot(contains('Cookie')));
  });
}
