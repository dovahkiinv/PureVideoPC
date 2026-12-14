import 'package:flutter_test/flutter_test.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';

void main() {
  test('MovieDetailsModel preview preserves card data while details load', () {
    const movie = MovieModel(
      services: [
        ServiceMovieModel(
          service: SupportedService.docchi,
          url: 'https://docchi.pl/serial/abc',
          title: 'Przykładowy serial',
          imageUrl: 'https://images.example/poster.jpg',
          category: 'Seriale',
          isSeries: true,
        ),
      ],
    );

    final preview = MovieDetailsModel.fromMoviePreview(movie);

    expect(preview.title, 'Przykładowy serial');
    expect(preview.imageUrl, 'https://images.example/poster.jpg');
    expect(preview.isSeries, isTrue);
    expect(preview.services.single.url, 'https://docchi.pl/serial/abc');
    expect(preview.services.single.description, isEmpty);
    expect(preview.services.single.videoUrls, isNull);
    expect(preview.directUrls, isNull);
  });
}
