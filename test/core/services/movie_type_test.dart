import 'package:flutter_test/flutter_test.dart';
import 'package:purevideo/core/services/merg_service.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';

void main() {
  group('ServiceMovieModel media type', () {
    test('uses explicit type for Obejrzyj.to watch URLs', () {
      final series = ServiceMovieModel(
        service: SupportedService.obejrzyjto,
        url: '/watch/123',
        title: 'Przykładowy tytuł',
        imageUrl: '',
        category: 'Dramat',
        isSeries: true,
      );
      final movie = ServiceMovieModel(
        service: SupportedService.obejrzyjto,
        url: '/watch/456',
        title: 'Inny tytuł',
        imageUrl: '',
        category: 'Dramat',
        isSeries: false,
      );

      expect(series.isSeriesEntry, isTrue);
      expect(MovieModel(services: [series]).isSeries, isTrue);
      expect(movie.isSeriesEntry, isFalse);
      expect(MovieModel(services: [movie]).isSeries, isFalse);
    });

    test('falls back to known series categories and route segments', () {
      final byCategory = ServiceMovieModel(
        service: SupportedService.docchi,
        url: '/docchi/title/abc',
        title: 'Anime serial',
        imageUrl: '',
        category: 'Anime|Seriale',
      );
      final byRoute = ServiceMovieModel(
        service: SupportedService.ekino,
        url: '/serie/show/abc',
        title: 'Serial z trasy',
        imageUrl: '',
      );

      expect(byCategory.isSeriesEntry, isTrue);
      expect(byRoute.isSeriesEntry, isTrue);
    });

    test('does not classify an unrelated /s/ path as a series', () {
      final movie = ServiceMovieModel(
        service: SupportedService.filman,
        url: 'https://example.test/s/film-123',
        title: 'Film',
        imageUrl: '',
      );

      expect(movie.isSeriesEntry, isFalse);
    });
  });

  test('keeps a movie and series with the same title in separate entries',
      () async {
    final mergeService = MergeService();
    await mergeService.addFromService([
      ServiceMovieModel(
        service: SupportedService.obejrzyjto,
        url: '/watch/100',
        title: 'Wspólny tytuł',
        imageUrl: '',
        isSeries: false,
      ),
      ServiceMovieModel(
        service: SupportedService.obejrzyjto,
        url: '/watch/200',
        title: 'Wspólny tytuł',
        imageUrl: '',
        isSeries: true,
      ),
    ]);

    expect(mergeService.getMovies, hasLength(2));
    expect(
      mergeService.getMovies.map((movie) => movie.isSeries).toSet(),
      {false, true},
    );
  });
}
