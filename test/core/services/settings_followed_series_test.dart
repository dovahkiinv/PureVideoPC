import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:purevideo/core/services/settings_service.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';

void main() {
  late Directory hiveDirectory;
  late SettingsService settings;

  const series = MovieModel(
    services: [
      ServiceMovieModel(
        service: SupportedService.filman,
        url: 'https://filman.cc/serial/test',
        title: 'Testowy serial',
        imageUrl: 'https://example.com/serial.jpg',
        isSeries: true,
      ),
    ],
  );

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    hiveDirectory = await Directory.systemTemp.createTemp('purevideo-hive-');
    Hive.init(hiveDirectory.path);
    settings = SettingsService();
    await settings.init();
  });

  tearDown(() async {
    await Hive.close();
    await hiveDirectory.delete(recursive: true);
  });

  test('follow, acknowledge newer episodes, and unfollow a series', () {
    settings.toggleFollowedSeries(
      series,
      seenThroughSeason: 1,
      seenThroughEpisode: 4,
    );

    expect(settings.isFollowingSeries(series), isTrue);
    expect(settings.getFollowedSeries().single.title, 'Testowy serial');
    expect(
      settings.getFollowedSeriesChange(series)?.seenThroughEpisode,
      4,
    );

    settings.markFollowedSeriesSeen(
      series,
      seasonNumber: 1,
      episodeNumber: 6,
    );
    settings.markFollowedSeriesSeen(
      series,
      seasonNumber: 1,
      episodeNumber: 5,
    );

    expect(
      settings.getFollowedSeriesChange(series)?.seenThroughEpisode,
      6,
      reason: 'Acknowledging an older episode must not move progress backwards.',
    );

    settings.toggleFollowedSeries(
      series,
      seenThroughSeason: 1,
      seenThroughEpisode: 6,
    );

    expect(settings.isFollowingSeries(series), isFalse);
    expect(settings.getFollowedSeries(), isEmpty);
    expect(settings.getWatchProfiles().first.followedSeriesChanges.single.removed,
        isTrue);
  });
}
