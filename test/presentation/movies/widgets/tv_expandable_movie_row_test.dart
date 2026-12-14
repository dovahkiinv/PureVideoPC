import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purevideo/core/services/tv_preview_service.dart';
import 'package:purevideo/core/utils/device_utils.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/filmweb_model.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/data/repositories/filmweb/filmweb_info_repository.dart';
import 'package:purevideo/di/injection_container.dart';
import 'package:purevideo/presentation/movies/widgets/tv_expandable_movie_row.dart';

const _deviceChannel = MethodChannel('purevideo/device');

class _NoopFilmwebInfoRepository extends FilmwebInfoRepository {
  @override
  Future<FilmwebPreviewModel?> searchTopPreview(
    String query, {
    bool? isSeries,
  }) async => null;
}

MovieModel _movie(String title, String url) => MovieModel(
      services: [
        ServiceMovieModel(
          service: SupportedService.docchi,
          url: url,
          title: title,
          imageUrl: '',
          isSeries: false,
        ),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_deviceChannel, (call) async => true);
    await DeviceUtils.init();
    await getIt.reset();
    getIt.registerSingleton<TvPreviewService>(
      TvPreviewService(_NoopFilmwebInfoRepository()),
    );
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_deviceChannel, (call) async => false);
    await DeviceUtils.init();
    messenger.setMockMethodCallHandler(_deviceChannel, null);
    await getIt.reset();
  });

  testWidgets('focused preview follows D-pad focus changes on TV',
      (tester) async {
    final firstFocusNode = FocusNode();
    addTearDown(firstFocusNode.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TvExpandableMovieRow(
            title: 'Test row',
            autofocusFirst: true,
            firstItemFocusNode: firstFocusNode,
            items: [
              TvExpandableRowItem(
                movie: _movie('Pierwszy film', 'https://docchi.pl/1'),
                subtitleOverride: 'PODGLAD_PIERWSZY',
              ),
              TvExpandableRowItem(
                movie: _movie('Drugi film', 'https://docchi.pl/2'),
                subtitleOverride: 'PODGLAD_DRUGI',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(DeviceUtils.isTv, isTrue);
    expect(firstFocusNode.hasFocus, isTrue);
    expect(find.textContaining('PODGLAD_PIERWSZY'), findsOneWidget);

    final secondTitle = find.text('Drugi film').first;
    Focus.of(tester.element(secondTitle)).requestFocus();
    await tester.pump();

    expect(find.textContaining('PODGLAD_DRUGI'), findsOneWidget);
  });
}
