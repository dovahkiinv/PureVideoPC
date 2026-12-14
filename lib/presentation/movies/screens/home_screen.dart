import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_cast_framework/cast.dart';
import 'package:flutter_cast_framework/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:purevideo/core/services/merg_service.dart';
import 'package:purevideo/core/services/settings_service.dart';
import 'package:purevideo/core/services/tv_preview_service.dart';
import 'package:purevideo/core/services/watched_service.dart';
import 'package:purevideo/core/utils/device_utils.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/core/utils/tv_nav_controller.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/data/models/watched_model.dart';
import 'package:purevideo/di/injection_container.dart';
import 'package:purevideo/presentation/global/widgets/error_view.dart';
import 'package:purevideo/presentation/global/widgets/poster_image.dart';
import 'package:purevideo/presentation/global/widgets/purevideo_logo.dart';
import 'package:purevideo/presentation/global/widgets/tv_focusable.dart';
import 'package:purevideo/presentation/movies/bloc/movies_bloc.dart';
import 'package:purevideo/presentation/movies/bloc/movies_event.dart';
import 'package:purevideo/presentation/movies/bloc/movies_state.dart';
import 'package:purevideo/presentation/movies/widgets/tv_expandable_movie_row.dart';
import 'package:purevideo/presentation/settings/widgets/settings_listenable.dart';

const Color _kNetflixRed = kPureVideoRed;

enum _HomeFilter { all, series, movies, myList }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

String pvAgeBadgeForMovie(MovieModel movie) {
  final cats = movie.services.map((s) => (s.category ?? '').toLowerCase()).join(' ');
  final title = movie.title.toLowerCase();
  final combined = '$cats $title';
  if (combined.contains('horror') || combined.contains('erot') || combined.contains('18+')) {
    return '18+';
  }
  if (combined.contains('thriller') ||
      combined.contains('krymin') ||
      combined.contains('sci-fi') ||
      combined.contains('akcj') ||
      combined.contains('wojen') ||
      combined.contains('dramat')) {
    return '16+';
  }
  if (combined.contains('bajk') ||
      combined.contains('familijn') ||
      combined.contains('animacj') ||
      combined.contains('animowan')) {
    return '7+';
  }
  return '12+';
}

String? pvYearForMovie(MovieModel movie, [TvMoviePreview? preview]) {
  if (preview?.year != null && preview!.year! >= 1950 && preview.year! <= 2030) {
    return '${preview.year}';
  }
  final m = RegExp(r'\b(19[5-9]\d|20[0-2]\d)\b').firstMatch(movie.title);
  return m?.group(1);
}

class MovieListItem extends StatelessWidget {
  final MovieModel movie;
  final String? bottomBadge;
  final int? topRank;
  final bool autofocus;
  final FocusNode? focusNode;

  const MovieListItem({
    super.key,
    required this.movie,
    this.bottomBadge,
    this.topRank,
    this.autofocus = false,
    this.focusNode,
  });

  @override
  Widget build(BuildContext context) {
    final ageBadge = pvAgeBadgeForMovie(movie);
    final yearText = pvYearForMovie(movie);
    final isSeries = movie.isSeries;

    return TvFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      borderRadius: BorderRadius.circular(10),
      onTap: () => context.pushNamed(
        'movie_details_plain',
        extra: movie,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF1B1B1F),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withAlpha(20), width: 0.7),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            fit: StackFit.expand,
            children: [
              PosterImage(
                url: movie.imageUrl,
                headers: movie.imageHeaders,
                fallbacks: movie.fallbackPosterCandidates,
                title: movie.title,
              ),
              // TryBox-style subtle bottom gradient fade
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 76,
                child: IgnorePointer(
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        stops: [0.0, 0.55, 1.0],
                        colors: [
                          Color(0xEB0E0E11),
                          Color(0x7A0E0E11),
                          Color(0x000E0E11),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const Positioned(
                top: 6,
                left: 6,
                child: PureVideoPosterBadge(size: 11),
              ),
              if (topRank != null && topRank! <= 10)
                Positioned(
                  top: 0,
                  right: 0,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                    decoration: const BoxDecoration(
                      color: _kNetflixRed,
                      borderRadius: BorderRadius.only(
                        bottomLeft: Radius.circular(6),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'TOP',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 7,
                            fontWeight: FontWeight.w900,
                            height: 1.0,
                          ),
                        ),
                        Text(
                          '$topRank',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            height: 1.05,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else if (bottomBadge != null && bottomBadge!.isNotEmpty)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF00B3C8), Color(0xFF05D38E)],
                      ),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: const Text(
                      'HD',
                      style: TextStyle(
                        color: Color(0xFF071316),
                        fontSize: 8.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ),
              // Title + Year / Age Rating footer (trybox.app style)
              Positioned(
                left: 7,
                right: 7,
                bottom: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      movie.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        height: 1.1,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          yearText ?? (isSeries ? 'Serial' : 'Film'),
                          style: TextStyle(
                            color: Colors.white.withAlpha(190),
                            fontSize: 9.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: Colors.black.withAlpha(140),
                            borderRadius: BorderRadius.circular(3),
                            border: Border.all(
                              color: Colors.white.withAlpha(64),
                              width: 0.7,
                            ),
                          ),
                          child: Text(
                            ageBadge,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 8.5,
                              fontWeight: FontWeight.w800,
                              height: 1.0,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HomeScreenState extends State<HomeScreen> {
  late MoviesBloc _moviesBloc;
  final WatchedService _watchedService = getIt<WatchedService>();
  final SettingsService _settingsService = getIt<SettingsService>();
  final TvPreviewService _previewService = getIt<TvPreviewService>();
  final TvNavController _tvNav = TvNavController.instance;
  final ScrollController _verticalScrollController = ScrollController();

  _HomeFilter _selectedFilter = _HomeFilter.all;
  String? _selectedCategory;
  int _heroSeed = 0;

  List<MovieModel>? _memoSource;
  _HomeFilter? _memoFilter;
  String? _memoCategory;
  List<MovieModel> _memoAllUnique = const [];
  List<String> _memoAllCategories = const [];
  List<MovieModel> _memoPool = const [];
  List<MovieModel> _memoTop10 = const [];
  List<MapEntry<String, List<MovieModel>>> _memoGroupedEntries = const [];

  void _ensureMemoized(List<MovieModel> sourceMovies) {
    if (identical(_memoSource, sourceMovies) &&
        _memoFilter == _selectedFilter &&
        _memoCategory == _selectedCategory) {
      return;
    }
    if (!identical(_memoSource, sourceMovies)) {
      _memoAllUnique = _dedupeMovies(sourceMovies);
      _memoAllCategories = _collectAllCategories(_memoAllUnique);
    }
    final filtered = _applyFilter(_memoAllUnique);
    _memoPool = filtered;
    final showTop10 = _selectedCategory == null && _memoPool.length >= 3;
    _memoTop10 = showTop10 ? _memoPool.take(10).toList() : const [];
    final excludeFromCategories = <String>{
      if (_selectedCategory == null) ..._memoTop10.map(_movieDedupeKey),
    };
    final grouped = _groupByCategories(
      _memoPool,
      excludeKeys: excludeFromCategories,
    );
    _memoGroupedEntries =
        grouped.entries.where((e) => e.value.isNotEmpty).toList();
    _memoSource = sourceMovies;
    _memoFilter = _selectedFilter;
    _memoCategory = _selectedCategory;
  }

  static const Set<String> _genericCategories = {
    'polecane dla ciebie',
    'popularne filmy',
    'gorące filmy',
    'najnowsze filmy',
    'najpopularniejsze filmy',
    'popularne',
  };

  @override
  void initState() {
    super.initState();
    _moviesBloc = MoviesBloc();
    _tvNav.homeFilter.addListener(_onTvNavFilterChanged);
    _tvNav.scrollHomeToTop = () {
      if (_verticalScrollController.hasClients) {
        _verticalScrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    };
    _tvNav.focusHomeTab = () {
      if (_verticalScrollController.hasClients &&
          _verticalScrollController.offset > 28) {
        _verticalScrollController.jumpTo(0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_tvNav.homeHeroPlayNode.canRequestFocus) {
            _tvNav.homeHeroPlayNode.requestFocus();
          } else if (_tvNav.homeGridFirstNode.canRequestFocus) {
            _tvNav.homeGridFirstNode.requestFocus();
          }
        });
        return;
      }
      if (_tvNav.homeHeroPlayNode.canRequestFocus) {
        _tvNav.homeHeroPlayNode.requestFocus();
      } else if (_tvNav.homeGridFirstNode.canRequestFocus) {
        _tvNav.homeGridFirstNode.requestFocus();
      }
    };
    _tvNav.handleHomeUpAtEdge = () {
      if (_verticalScrollController.hasClients &&
          _verticalScrollController.offset > 28) {
        _verticalScrollController.jumpTo(0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_tvNav.homeHeroPlayNode.canRequestFocus) {
            _tvNav.homeHeroPlayNode.requestFocus();
          } else if (_tvNav.homeGridFirstNode.canRequestFocus) {
            _tvNav.homeGridFirstNode.requestFocus();
          }
        });
        return true;
      }
      return false;
    };
  }

  @override
  void dispose() {
    _tvNav.scrollHomeToTop = null;
    _tvNav.focusHomeTab = null;
    _tvNav.handleHomeUpAtEdge = null;
    _tvNav.homeFilter.removeListener(_onTvNavFilterChanged);
    _verticalScrollController.dispose();
    super.dispose();
  }

  void _onTvNavFilterChanged() {
    if (!mounted) return;
    final tvFilter = _tvNav.homeFilter.value;
    setState(() {
      switch (tvFilter) {
        case HomeTabFilter.series:
          _selectedFilter = _HomeFilter.series;
          break;
        case HomeTabFilter.movies:
          _selectedFilter = _HomeFilter.movies;
          break;
        case HomeTabFilter.all:
          _selectedFilter = _HomeFilter.all;
          break;
      }
      _selectedCategory = null;
    });
  }

  String _movieDedupeKey(MovieModel m) {
    final norm = MergeService.normalizeTitle(m.title);
    final isSeries = _isSeriesMovie(m) ? 's' : 'm';
    return '$norm|$isSeries';
  }

  List<MovieModel> _dedupeMovies(List<MovieModel> input) {
    final seen = <String>{};
    final out = <MovieModel>[];
    for (final m in input) {
      final key = _movieDedupeKey(m);
      if (key.isEmpty || key.startsWith('|')) continue;
      if (seen.add(key)) {
        out.add(m);
      }
    }
    return out;
  }

  bool _isSeriesMovie(MovieModel movie) => movie.isSeries;

  String _cleanCategoryName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.toUpperCase() == 'INNE') {
      return 'Polecane dla Ciebie';
    }
    final lower = trimmed.toLowerCase();
    if (lower.contains('bajki') ||
        lower == 'animacja' ||
        lower == 'seriale animowane') {
      return 'Bajki dla dzieci';
    }
    if (lower.contains('familij')) {
      return 'Familijne';
    }
    if (lower == 'najpopularniejsze seriale' || lower == 'seriale') {
      return 'Popularne seriale';
    }
    if (lower == 'najpopularniejsze filmy' ||
        lower == 'gorące filmy' ||
        lower == 'najnowsze filmy') {
      return 'Popularne filmy';
    }
    return lower[0].toUpperCase() + lower.substring(1);
  }

  List<String> _extractMovieCategories(MovieModel movie) {
    final cats = <String>{};
    for (final s in movie.services) {
      final raw = s.category ?? '';
      for (final part in raw.split('|')) {
        if (part.trim().isNotEmpty) {
          cats.add(_cleanCategoryName(part));
        }
      }
    }
    if (cats.isEmpty) {
      cats.add(
          _isSeriesMovie(movie) ? 'Popularne seriale' : 'Popularne filmy');
    }
    return cats.toList();
  }

  String _pickPrimaryCategory(List<String> cats) {
    for (final c in const [
      'Bajki dla dzieci',
      'Anime',
      'Familijne',
      'Popularne seriale',
      'Akcja',
      'Komedia',
      'Horror',
      'Thriller',
      'Sci-Fi',
      'Dramat',
    ]) {
      if (cats.contains(c)) return c;
    }
    for (final c in cats) {
      if (!_genericCategories.contains(c.toLowerCase())) return c;
    }
    return cats.first;
  }

  List<MovieModel> _applyFilter(List<MovieModel> all) {
    var list = _dedupeMovies(all);
    if (_selectedFilter == _HomeFilter.series) {
      list = list.where(_isSeriesMovie).toList();
    } else if (_selectedFilter == _HomeFilter.movies) {
      list = list.where((m) => !_isSeriesMovie(m)).toList();
    } else if (_selectedFilter == _HomeFilter.myList) {
      return _dedupeMovies(_settingsService.getMyList());
    }
    if (_selectedCategory != null) {
      list = list
          .where((m) => _extractMovieCategories(m).contains(_selectedCategory))
          .toList();
    }
    return list;
  }

  String _emptyPoolMessage() {
    if (_selectedCategory != null) {
      return 'Brak pozycji w kategorii „$_selectedCategory”.';
    }
    return switch (_selectedFilter) {
      _HomeFilter.series => 'Brak seriali do wyświetlenia.',
      _HomeFilter.movies => 'Brak filmów do wyświetlenia.',
      _HomeFilter.myList => 'Twoja lista jest pusta.',
      _HomeFilter.all => 'Brak pozycji do wyświetlenia.',
    };
  }

  Widget _buildSourceFailureNotice(
    List<String> failures, {
    required bool isWide,
  }) {
    return Container(
      margin: EdgeInsets.fromLTRB(isWide ? 30 : 16, 8, isWide ? 30 : 16, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF392B13),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.amber.shade800),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: Colors.amber,
            size: 20,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              'Część źródeł nie odpowiedziała: ${failures.join(', ')}. Wyniki mogą być niepełne. Pociągnij w dół, aby ponowić.',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyPoolMessage() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.filter_list_off_rounded,
              color: Colors.white38,
              size: 42,
            ),
            const SizedBox(height: 12),
            Text(
              _emptyPoolMessage(),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 15),
            ),
          ],
        ),
      ),
    );
  }

  List<String> _collectAllCategories(List<MovieModel> movies) {
    final set = <String>{};
    for (final m in movies) {
      set.addAll(_extractMovieCategories(m));
    }
    final ordered = <String>[];
    for (final priority in const [
      'Bajki dla dzieci',
      'Anime',
      'Familijne',
      'Popularne seriale',
      'Popularne filmy',
      'Akcja',
      'Komedia',
      'Horror',
      'Thriller',
      'Sci-Fi',
      'Dramat',
    ]) {
      if (set.remove(priority)) {
        ordered.add(priority);
      }
    }
    ordered.addAll(set);
    return ordered;
  }

  Map<String, List<MovieModel>> _groupByCategories(
    List<MovieModel> movies, {
    Set<String> excludeKeys = const {},
  }) {
    final rawMap = <String, List<MovieModel>>{};
    final usedKeys = <String>{...excludeKeys};
    final selectedCategoryKeys = <String>{};

    for (final movie in movies) {
      final key = _movieDedupeKey(movie);
      final cats = _extractMovieCategories(movie);
      if (_selectedCategory != null) {
        if (!cats.contains(_selectedCategory)) continue;
        if (!selectedCategoryKeys.add(key)) continue;
        final bucket = rawMap.putIfAbsent(_selectedCategory!, () => []);
        bucket.add(movie);
      } else {
        if (!usedKeys.add(key)) continue;
        final primaryCat = _pickPrimaryCategory(cats);
        final bucket = rawMap.putIfAbsent(primaryCat, () => []);
        bucket.add(movie);
      }
    }

    final ordered = <String, List<MovieModel>>{};
    for (final priority in const [
      'Bajki dla dzieci',
      'Anime',
      'Familijne',
      'Popularne seriale',
      'Akcja',
      'Komedia',
      'Horror',
      'Thriller',
      'Sci-Fi',
      'Dramat',
      'Popularne filmy',
    ]) {
      if (rawMap.containsKey(priority)) {
        ordered[priority] = rawMap.remove(priority)!;
      }
    }
    ordered.addAll(rawMap);
    return ordered;
  }

  void _showCategoryPicker(BuildContext context, List<String> categories) {
    showDialog(
      context: context,
      builder: (ctx) {
        return Dialog(
          backgroundColor: const Color(0xFF141418),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Colors.white12),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 460,
              maxHeight: MediaQuery.of(ctx).size.height * 0.72,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Wybierz kategorię',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      TvFocusable(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => Navigator.of(ctx).pop(),
                        child: const Padding(
                          padding: EdgeInsets.all(6),
                          child: Icon(Icons.close, color: Colors.white70),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Colors.white12),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(10),
                    children: [
                      _CategoryDialogItem(
                        label: 'Wszystkie kategorie',
                        selected: _selectedCategory == null,
                        autofocus: _selectedCategory == null,
                        onTap: () {
                          setState(() => _selectedCategory = null);
                          Navigator.of(ctx).pop();
                        },
                      ),
                      for (final c in categories)
                        _CategoryDialogItem(
                          label: c,
                          selected: _selectedCategory == c,
                          autofocus: _selectedCategory == c,
                          onTap: () {
                            setState(() => _selectedCategory = c);
                            Navigator.of(ctx).pop();
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isWide = DeviceUtils.isWideLayout(context);

    return BlocProvider(
      create: (_) => _moviesBloc..add(LoadMoviesRequested()),
      child: Scaffold(
        backgroundColor: const Color(0xFF121212),
        body: BlocBuilder<MoviesBloc, MoviesState>(
          builder: (context, state) {
            if (state is MoviesLoading) {
              return const Center(
                child: CircularProgressIndicator(color: _kNetflixRed),
              );
            }

            if (state is MoviesError) {
              return ErrorView(
                message: state.message,
                onRetry: () {
                  context.read<MoviesBloc>().add(LoadMoviesRequested());
                },
              );
            }

            if (state is MoviesLoaded) {
              _ensureMemoized(state.movies);
              if (_memoAllUnique.isEmpty) {
                return const Center(
                  child: Text(
                    'Brak dostępnych filmów',
                    style: TextStyle(color: Colors.white70),
                  ),
                );
              }

              final allCategories = _memoAllCategories;
              final pool = _memoPool;
              final MovieModel? heroMovie = pool.isEmpty
                  ? null
                  : pool[_heroSeed % pool.length];

              if (heroMovie != null) {
                _previewService.requestPreview(heroMovie);
              }

              final top10Movies = _memoTop10;
              final showTop10 = top10Movies.isNotEmpty;
              final groupedEntries = _memoGroupedEntries;

              return SettingsListenable(
                keys: _settingsService.homeContentKeys,
                builder: (context, box, _) {
                  if (!_settingsService.isNetflixStyle) {
                    final gridCols =
                        screenWidth > 960 ? 6 : (screenWidth > 620 ? 4 : 3);
                    return Scaffold(
                      backgroundColor: const Color(0xFF121212),
                      appBar: isWide
                          ? null
                          : AppBar(
                              title: const PureVideoWordmark(height: 24),
                              actions: [
                                CastButton(
                                  castFramework: getIt<FlutterCastFramework>(),
                                  activeColor: _kNetflixRed,
                                  color: Colors.white,
                                  disabledColor: Colors.white60,
                                ),
                                IconButton(
                                  icon: const Icon(Icons.search),
                                  onPressed: () => context.go('/search'),
                                ),
                              ],
                            ),
                      body: RefreshIndicator(
                        onRefresh: () async {
                          context
                              .read<MoviesBloc>()
                              .add(LoadMoviesRequested());
                        },
                        child: pool.isEmpty
                            ? ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                children: [
                                  if (state.sourceFailures.isNotEmpty)
                                    _buildSourceFailureNotice(
                                      state.sourceFailures,
                                      isWide: isWide,
                                    ),
                                  SizedBox(
                                    height: MediaQuery.sizeOf(context).height *
                                        0.7,
                                    child: _buildEmptyPoolMessage(),
                                  ),
                                ],
                              )
                            : GridView.builder(
                                padding: EdgeInsets.all(isWide ? 24 : 10),
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: gridCols,
                                  childAspectRatio: 0.67,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 12,
                                ),
                                itemCount: pool.length,
                                itemBuilder: (context, index) => RepaintBoundary(
                                  child: MovieListItem(
                                    movie: pool[index],
                                    focusNode: index == 0
                                        ? _tvNav.homeGridFirstNode
                                        : null,
                                    autofocus: DeviceUtils.isWideLayout(context) &&
                                        index == 0,
                                  ),
                                ),
                              ),
                      ),
                    );
                  }

                  final myList = _dedupeMovies(_settingsService.getMyList());
                  final followedSeries =
                      _settingsService.getFollowedSeries();
                  return Stack(
                    children: [
                      RefreshIndicator(
                        color: _kNetflixRed,
                        backgroundColor: const Color(0xFF1A1A1A),
                        onRefresh: () async {
                          setState(() => _heroSeed++);
                          context
                              .read<MoviesBloc>()
                              .add(LoadMoviesRequested());
                        },
                        child: CustomScrollView(
                          controller: _verticalScrollController,
                          cacheExtent: DeviceUtils.isTv ? 160 : 400,
                          slivers: [
                            if (!isWide)
                              SliverToBoxAdapter(
                                child: _buildTopHeaderAndPills(
                                  context,
                                  allCategories,
                                ),
                              )
                            else if (heroMovie != null)
                              SliverToBoxAdapter(
                                child: _buildTvHeroBanner(
                                  context,
                                  heroMovie,
                                  allCategories,
                                  pool,
                                ),
                              ),
                            if (!isWide && heroMovie != null)
                              SliverToBoxAdapter(
                                child: _buildHeroBanner(context, heroMovie),
                              ),
                            if (state.sourceFailures.isNotEmpty)
                              SliverToBoxAdapter(
                                child: _buildSourceFailureNotice(
                                  state.sourceFailures,
                                  isWide: isWide,
                                ),
                              ),
                            if (heroMovie == null)
                              SliverToBoxAdapter(
                                child: SizedBox(
                                  height: 240,
                                  child: _buildEmptyPoolMessage(),
                                ),
                              ),
                            SliverToBoxAdapter(
                              child: _buildContinueWatchingSection(
                                context,
                                isWide: isWide,
                              ),
                            ),
                            if (myList.isNotEmpty)
                              SliverToBoxAdapter(
                                child: isWide
                                    ? TvExpandableMovieRow(
                                        title: 'Moja lista',
                                        items: myList
                                            .map((m) =>
                                                TvExpandableRowItem(movie: m))
                                            .toList(),
                                      )
                                    : _buildHorizontalRow(
                                        context,
                                        title: 'Moja lista',
                                        movies: myList,
                                        badgeText: null,
                                      ),
                              ),
                            if (followedSeries.isNotEmpty)
                              SliverToBoxAdapter(
                                child: isWide
                                    ? TvExpandableMovieRow(
                                        title: 'Obserwowane seriale',
                                        items: followedSeries
                                            .map((movie) =>
                                                TvExpandableRowItem(movie: movie))
                                            .toList(),
                                      )
                                    : _buildHorizontalRow(
                                        context,
                                        title: 'Obserwowane seriale',
                                        movies: followedSeries,
                                        badgeText: 'Obserwujesz',
                                      ),
                              ),
                            if (showTop10)
                              SliverToBoxAdapter(
                                child: isWide
                                    ? TvExpandableMovieRow(
                                        title: 'Top 10 dzisiaj w PureVideo',
                                        items: [
                                          for (var i = 0;
                                              i < top10Movies.length;
                                              i++)
                                            TvExpandableRowItem(
                                              movie: top10Movies[i],
                                              topRank: i + 1,
                                              bottomBadge: 'Nowy sezon',
                                            ),
                                        ],
                                      )
                                    : _buildHorizontalRow(
                                        context,
                                        title: 'Top 10 dzisiaj w PureVideo',
                                        movies: top10Movies,
                                        showRank: true,
                                        badgeText: 'Nowy sezon',
                                      ),
                              ),
                            SliverList.builder(
                              itemCount: groupedEntries.length,
                              itemBuilder: (context, rowIdx) {
                                final entry = groupedEntries[rowIdx];
                                if (isWide) {
                                  return TvExpandableMovieRow(
                                    key: ValueKey(entry.key),
                                    title: entry.key,
                                    items: [
                                      for (var i = 0;
                                          i < entry.value.length;
                                          i++)
                                        TvExpandableRowItem(
                                          movie: entry.value[i],
                                          bottomBadge: entry.key
                                                  .toLowerCase()
                                                  .contains('nowe')
                                              ? 'Ostatnio dodany'
                                              : (i % 5 == 0
                                                  ? 'Ostatnio dodany'
                                                  : null),
                                        ),
                                    ],
                                  );
                                }
                                return _buildHorizontalRow(
                                  context,
                                  title: entry.key,
                                  movies: entry.value,
                                  badgeText: entry.key
                                          .toLowerCase()
                                          .contains('nowe')
                                      ? 'Ostatnio dodany'
                                      : null,
                                );
                              },
                            ),
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 84),
                            ),
                          ],
                        ),
                      ),
                      if (!isWide && pool.isNotEmpty)
                        Positioned(
                          right: 16,
                          bottom: 16,
                          child: TvFocusable(
                            borderRadius: BorderRadius.circular(28),
                            onTap: () {
                              final randomMovie = pool[
                                  DateTime.now().millisecondsSinceEpoch %
                                      pool.length];
                              context.pushNamed(
                                'movie_details_plain',
                                extra: randomMovie,
                              );
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 10),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(28),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Colors.black54,
                                    blurRadius: 10,
                                  ),
                                ],
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.shuffle,
                                      color: _kNetflixRed, size: 20),
                                  SizedBox(width: 8),
                                  Text(
                                    'Odtwórz losowo',
                                    style: TextStyle(
                                      color: Colors.black,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              );
            }
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  }

  Widget _buildTopHeaderAndPills(
      BuildContext context, List<String> allCategories) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x55E50914),
            Color(0x00121212),
          ],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const PureVideoWordmark(height: 24),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black.withAlpha(165),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: Colors.white.withAlpha(28),
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!DeviceUtils.isWideLayout(context))
                          CastButton(
                            castFramework: getIt<FlutterCastFramework>(),
                            activeColor: _kNetflixRed,
                            color: Colors.white,
                            disabledColor: Colors.white60,
                          ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.search_rounded,
                              color: Colors.white, size: 22),
                          onPressed: () => context.go('/search'),
                        ),
                        const SizedBox(width: 2),
                        TvFocusable(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => context.pushNamed('accounts'),
                          child: Container(
                            width: 28,
                            height: 28,
                            margin: const EdgeInsets.only(right: 4),
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                colors: [_kNetflixRed, Color(0xFF7D0008)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                            ),
                            child: const Icon(
                              Icons.person_rounded,
                              color: Colors.white,
                              size: 16,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // Floating TryBox-style Frosted Capsule Nav Strip
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.black.withAlpha(175),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: Colors.white.withAlpha(28),
                      width: 0.9,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildCapsuleTab(
                        label: 'Wszystko',
                        selected: _selectedFilter == _HomeFilter.all &&
                            _selectedCategory == null,
                        onTap: () => setState(() {
                          _selectedFilter = _HomeFilter.all;
                          _selectedCategory = null;
                        }),
                      ),
                      const SizedBox(width: 4),
                      _buildCapsuleTab(
                        label: 'Filmy',
                        selected: _selectedFilter == _HomeFilter.movies,
                        onTap: () => setState(() {
                          _selectedFilter =
                              _selectedFilter == _HomeFilter.movies
                                  ? _HomeFilter.all
                                  : _HomeFilter.movies;
                        }),
                      ),
                      const SizedBox(width: 4),
                      _buildCapsuleTab(
                        label: 'Seriale',
                        selected: _selectedFilter == _HomeFilter.series,
                        onTap: () => setState(() {
                          _selectedFilter =
                              _selectedFilter == _HomeFilter.series
                                  ? _HomeFilter.all
                                  : _HomeFilter.series;
                        }),
                      ),
                      const SizedBox(width: 4),
                      _buildCapsuleTab(
                        label: 'Moja lista',
                        selected: _selectedFilter == _HomeFilter.myList,
                        onTap: () => setState(() {
                          _selectedFilter =
                              _selectedFilter == _HomeFilter.myList
                                  ? _HomeFilter.all
                                  : _HomeFilter.myList;
                        }),
                      ),
                      const SizedBox(width: 4),
                      _buildCapsuleTab(
                        label: _selectedCategory ?? 'Kategorie',
                        selected: _selectedCategory != null,
                        hasDropdown: true,
                        onTap: () => _showCategoryPicker(context, allCategories),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCapsuleTab({
    required String label,
    required bool selected,
    bool hasDropdown = false,
    required VoidCallback onTap,
  }) {
    return TvFocusable(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? Colors.white.withAlpha(40) : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? Colors.white.withAlpha(55) : Colors.transparent,
            width: 0.9,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : Colors.white.withAlpha(185),
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
            if (hasDropdown) ...[
              const SizedBox(width: 3),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                color: selected ? Colors.white : Colors.white.withAlpha(185),
                size: 16,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip({
    required String label,
    required bool selected,
    bool hasDropdown = false,
    required VoidCallback onTap,
  }) {
    return TvFocusable(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? Colors.white.withAlpha(42) : Colors.white.withAlpha(16),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? Colors.white : Colors.white24,
            width: selected ? 1.2 : 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            if (hasDropdown) ...[
              const SizedBox(width: 4),
              const Icon(Icons.keyboard_arrow_down,
                  color: Colors.white, size: 16),
            ],
          ],
        ),
      ),
    );
  }

  /// TryBox/Netflix 1:1 TV Hero Billboard Showcase with Age Rating + Year + Rounded Pill CTAs
  Widget _buildTvHeroBanner(
    BuildContext context,
    MovieModel movie,
    List<String> allCategories,
    List<MovieModel> pool,
  ) {
    final isSeries = _isSeriesMovie(movie);
    final inMyList = _settingsService.isInMyList(movie);
    final rawCat =
        movie.services.isNotEmpty ? movie.services.first.category : null;
    final catTag = (rawCat != null && rawCat.trim().isNotEmpty)
        ? _cleanCategoryName(rawCat)
        : (isSeries ? 'Serial' : 'Film');
    final serviceTag = movie.services
        .map((s) => s.service.displayName)
        .toSet()
        .join(' • ');
    final ageBadge = pvAgeBadgeForMovie(movie);

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 4, 28, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 332,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withAlpha(32), width: 1.0),
              color: const Color(0xFF16161B),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x88000000),
                  blurRadius: 30,
                  offset: Offset(0, 14),
                ),
              ],
            ),
            child: RepaintBoundary(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned.fill(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: FractionallySizedBox(
                          widthFactor: 0.70,
                          heightFactor: 1.0,
                          child: PosterImage(
                            url: movie.imageUrl,
                            headers: movie.imageHeaders,
                            fallbacks: movie.fallbackPosterCandidates,
                            decodeWidth: 600,
                            alignment: const Alignment(0, -0.22),
                            title: movie.title,
                          ),
                        ),
                      ),
                    ),
                    // TryBox obsidian + crimson ambient wash
                    Container(
                      decoration: const BoxDecoration(
                        gradient: RadialGradient(
                          center: Alignment(-0.82, -0.35),
                          radius: 1.25,
                          colors: [
                            Color(0x32E50914),
                            Color(0x00121212),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          stops: [0.0, 0.34, 0.65, 1.0],
                          colors: [
                            Color(0xFF121212),
                            Color(0xF0121212),
                            Color(0x70121212),
                            Color(0x10121212),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          stops: [0.0, 0.38, 1.0],
                          colors: [
                            Color(0xD8121212),
                            Color(0x00121212),
                            Color(0x28121212),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(32, 22, 24, 22),
                      child: ListenableBuilder(
                        listenable: _previewService,
                        builder: (context, _) {
                          final preview = _previewService.getCached(movie);
                          final yearStr = pvYearForMovie(movie, preview);
                          final metaParts = <String>[
                            catTag,
                            if (yearStr != null) yearStr,
                            if (serviceTag.isNotEmpty) serviceTag,
                          ];
                          final synopsis = (preview != null &&
                                  preview.plot.trim().isNotEmpty)
                              ? preview.plot.trim()
                              : 'Polecany tytuł z aktywnymi źródłami wideo. Odtwarzaj natychmiast w jakości HD.';

                          return Stack(
                            children: [
                              FractionallySizedBox(
                                widthFactor: 0.58,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 9, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withAlpha(155),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            border: Border.all(
                                              color: Colors.white.withAlpha(28),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Container(
                                                width: 7,
                                                height: 7,
                                                decoration: const BoxDecoration(
                                                  color: _kNetflixRed,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                isSeries ? 'SERIAL' : 'FILM',
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 10.5,
                                                  letterSpacing: 1.5,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 4),
                                          decoration: BoxDecoration(
                                            gradient: const LinearGradient(
                                              colors: [
                                                Color(0xFF00B3C8),
                                                Color(0xFF05D38E)
                                              ],
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: const Text(
                                            'HD 1080p',
                                            style: TextStyle(
                                              color: Color(0xFF071316),
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w900,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      movie.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 32,
                                        fontWeight: FontWeight.w900,
                                        height: 1.06,
                                        letterSpacing: -0.6,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withAlpha(140),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            border: Border.all(
                                              color: Colors.white.withAlpha(76),
                                            ),
                                          ),
                                          child: Text(
                                            ageBadge,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 11,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            metaParts.join('  •  '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      synopsis,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 13.5,
                                        height: 1.35,
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    Wrap(
                                      spacing: 10,
                                      runSpacing: 8,
                                      children: [
                                        TvFocusable(
                                          focusNode: _tvNav.homeHeroPlayNode,
                                          autofocus: DeviceUtils.isWideLayout(context),
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          focusScale: 1.04,
                                          onTap: () => context.pushNamed(
                                            'movie_details_plain',
                                            extra: movie,
                                          ),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 22, vertical: 10),
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: const Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(Icons.play_arrow_rounded,
                                                    color: Colors.black,
                                                    size: 22),
                                                SizedBox(width: 6),
                                                Text(
                                                  'Odtwórz',
                                                  style: TextStyle(
                                                    color: Colors.black,
                                                    fontWeight: FontWeight.w800,
                                                    fontSize: 14.5,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        TvFocusable(
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          focusScale: 1.04,
                                          onTap: () => context.pushNamed(
                                            'movie_details_plain',
                                            extra: movie,
                                          ),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 18, vertical: 10),
                                            decoration: BoxDecoration(
                                              color: Colors.white.withAlpha(36),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              border: Border.all(
                                                color:
                                                    Colors.white.withAlpha(32),
                                              ),
                                            ),
                                            child: const Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(Icons.info_outline_rounded,
                                                    color: Colors.white,
                                                    size: 19),
                                                SizedBox(width: 6),
                                                Text(
                                                  'Więcej informacji',
                                                  style: TextStyle(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        TvFocusable(
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          focusScale: 1.04,
                                          onTap: () => _settingsService
                                              .toggleMyList(movie),
                                          child: Container(
                                            width: 42,
                                            height: 42,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: inMyList
                                                  ? _kNetflixRed
                                                  : Colors.black.withAlpha(140),
                                              border: Border.all(
                                                color: inMyList
                                                    ? _kNetflixRed
                                                    : Colors.white
                                                        .withAlpha(50),
                                              ),
                                            ),
                                            child: Icon(
                                              inMyList
                                                  ? Icons.check_rounded
                                                  : Icons.add_rounded,
                                              color: Colors.white,
                                              size: 20,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              // Bottom-right TryBox "Polecamy dla Ciebie < >" Switcher
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(
                                      14, 5, 6, 5),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withAlpha(165),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: Colors.white.withAlpha(30),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Text(
                                        'Polecamy dla Ciebie',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      TvFocusable(
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        onTap: () {
                                          if (pool.isNotEmpty) {
                                            setState(() => _heroSeed =
                                                (_heroSeed - 1 + pool.length) %
                                                    pool.length);
                                          }
                                        },
                                        child: Container(
                                          width: 28,
                                          height: 28,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: Colors.white.withAlpha(28),
                                          ),
                                          child: const Icon(
                                              Icons.chevron_left_rounded,
                                              color: Colors.white,
                                              size: 18),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      TvFocusable(
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        onTap: () {
                                          if (pool.isNotEmpty) {
                                            setState(() => _heroSeed =
                                                (_heroSeed + 1) % pool.length);
                                          }
                                        },
                                        child: Container(
                                          width: 28,
                                          height: 28,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: Colors.white.withAlpha(28),
                                          ),
                                          child: const Icon(
                                              Icons.chevron_right_rounded,
                                              color: Colors.white,
                                              size: 18),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _buildFilterChip(
                label: _selectedCategory != null
                    ? 'Kategoria: $_selectedCategory'
                    : 'Wszystkie kategorie',
                selected: _selectedCategory != null,
                hasDropdown: true,
                onTap: () => _showCategoryPicker(context, allCategories),
              ),
              if (_selectedCategory != null) ...[
                const SizedBox(width: 8),
                TvFocusable(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => setState(() => _selectedCategory = null),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: Colors.white.withAlpha(24),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: Colors.white30),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.close, color: Colors.white, size: 15),
                        SizedBox(width: 4),
                        Text(
                          'Wyczyść filtr',
                          style: TextStyle(color: Colors.white, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// TryBox/Netflix 1:1 Mobile & Tablet Hero Billboard Card
  Widget _buildHeroBanner(BuildContext context, MovieModel movie) {
    final isSeries = _isSeriesMovie(movie);
    final inMyList = _settingsService.isInMyList(movie);
    final rawCat =
        movie.services.isNotEmpty ? movie.services.first.category : null;
    final catTag = (rawCat != null && rawCat.trim().isNotEmpty)
        ? _cleanCategoryName(rawCat)
        : (isSeries ? 'Serial' : 'Film');
    final serviceTag = movie.services
        .map((s) => s.service.displayName)
        .toSet()
        .join(' • ');
    final ageBadge = pvAgeBadgeForMovie(movie);
    final screenW = MediaQuery.sizeOf(context).width;
    final heroHeight = screenW >= 600 ? 375.0 : 318.0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Container(
        height: heroHeight,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withAlpha(28), width: 0.9),
          color: const Color(0xFF16161B),
          boxShadow: [
            BoxShadow(
              color: _kNetflixRed.withAlpha(32),
              blurRadius: 26,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                onTap: () => context.pushNamed(
                  'movie_details_plain',
                  extra: movie,
                ),
                child: PosterImage(
                  url: movie.imageUrl,
                  headers: movie.imageHeaders,
                  fallbacks: movie.fallbackPosterCandidates,
                  decodeWidth: 640,
                  alignment: const Alignment(0, -0.18),
                  title: movie.title,
                ),
              ),
              IgnorePointer(
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      stops: [0.0, 0.55, 1.0],
                      colors: [
                        Color(0xCE121212),
                        Color(0x45121212),
                        Color(0x00121212),
                      ],
                    ),
                  ),
                ),
              ),
              IgnorePointer(
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      stops: [0.0, 0.45, 0.85, 1.0],
                      colors: [
                        Color(0xFA121212),
                        Color(0xAA121212),
                        Color(0x18121212),
                        Color(0x55121212),
                      ],
                    ),
                  ),
                ),
              ),
              // Top-left FILM/SERIAL + HD badge
              Positioned(
                top: 14,
                left: 14,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withAlpha(155),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.white.withAlpha(26)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: _kNetflixRed,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            isSeries ? 'SERIAL' : 'FILM',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 10,
                              letterSpacing: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 4),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF00B3C8), Color(0xFF05D38E)],
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'HD',
                        style: TextStyle(
                          color: Color(0xFF071316),
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Bottom-left TryBox Content Block
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: ListenableBuilder(
                  listenable: _previewService,
                  builder: (context, _) {
                    final preview = _previewService.getCached(movie);
                    final yearStr = pvYearForMovie(movie, preview);
                    final metaParts = <String>[
                      catTag,
                      if (yearStr != null) yearStr,
                      if (serviceTag.isNotEmpty) serviceTag,
                    ];
                    final synopsis = (preview != null &&
                            preview.plot.trim().isNotEmpty)
                        ? preview.plot.trim()
                        : null;

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          movie.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 23,
                            fontWeight: FontWeight.w900,
                            height: 1.08,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: Colors.black.withAlpha(140),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: Colors.white.withAlpha(76),
                                ),
                              ),
                              child: Text(
                                ageBadge,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                metaParts.join(' • '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (synopsis != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            synopsis,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              height: 1.3,
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            ElevatedButton.icon(
                              onPressed: () => context.pushNamed(
                                'movie_details_plain',
                                extra: movie,
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: Colors.black,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 18, vertical: 10),
                                shape: const StadiumBorder(),
                                elevation: 0,
                              ),
                              icon: const Icon(Icons.play_arrow_rounded,
                                  color: Colors.black, size: 22),
                              label: const Text(
                                'Odtwórz',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: () => context.pushNamed(
                                'movie_details_plain',
                                extra: movie,
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white.withAlpha(38),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 10),
                                shape: StadiumBorder(
                                  side: BorderSide(
                                    color: Colors.white.withAlpha(38),
                                  ),
                                ),
                                elevation: 0,
                              ),
                              icon: const Icon(Icons.info_outline_rounded,
                                  color: Colors.white, size: 18),
                              label: const Text(
                                'Więcej info',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            InkWell(
                              onTap: () => _settingsService.toggleMyList(movie),
                              customBorder: const CircleBorder(),
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: inMyList
                                      ? _kNetflixRed
                                      : Colors.black.withAlpha(140),
                                  border: Border.all(
                                    color: inMyList
                                        ? _kNetflixRed
                                        : Colors.white.withAlpha(56),
                                  ),
                                ),
                                child: Icon(
                                  inMyList
                                      ? Icons.check_rounded
                                      : Icons.add_rounded,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                            ),
                            const Spacer(),
                            InkWell(
                              onTap: () => setState(() => _heroSeed++),
                              customBorder: const CircleBorder(),
                              child: Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.black.withAlpha(140),
                                  border: Border.all(
                                    color: Colors.white.withAlpha(42),
                                  ),
                                ),
                                child: const Icon(
                                  Icons.chevron_right_rounded,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContinueWatchingSection(
    BuildContext context, {
    required bool isWide,
  }) {
    return StreamBuilder<List<WatchedMovieModel>>(
      stream: _watchedService.watchedStream,
      builder: (context, snapshot) {
        final watchedList = (snapshot.data ?? _watchedService.getAll())
            .toList()
          ..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
        if (watchedList.isEmpty) {
          return const SizedBox.shrink();
        }

        if (isWide) {
          final items = watchedList.map((item) {
            final movie = MovieModel(
              services: item.movie.services
                  .map((s) => ServiceMovieModel(
                        service: s.service,
                        url: s.url,
                        title: s.title,
                        imageUrl: s.imageUrl,
                        isSeries: s.isSeries,
                      ))
                  .toList(),
            );
            final lastEp = item.lastWatchedEpisode;
            final int watchedSec = lastEp != null
                ? lastEp.watchedEpisode.watchedTime
                : item.watchedTime;
            final int denom = item.movie.isSeries ? 2700 : 5700;
            final double progress = (watchedSec / denom).clamp(0.06, 0.96);
            final String subtitle = lastEp != null
                ? 'S${lastEp.season.number}:E${lastEp.watchedEpisode.episode.number}'
                : '${(watchedSec ~/ 60) > 0 ? (watchedSec ~/ 60) : 1} min';
            return TvExpandableRowItem(
              movie: movie,
              progress: progress,
              episodeLabel: subtitle,
              subtitleOverride: lastEp != null
                  ? 'Kontynuuj odtwarzanie ($subtitle)'
                  : 'Obejrzano: $subtitle',
            );
          }).toList();

          return TvExpandableMovieRow(
            title: 'Kontynuuj oglądanie',
            items: items,
            onItemLongPress: (rowItem) {
              final found = watchedList.firstWhere(
                (w) =>
                    MergeService.normalizeTitle(w.movie.title) ==
                    MergeService.normalizeTitle(rowItem.movie.title),
                orElse: () => watchedList.first,
              );
              _watchedService.removeMovie(found.movie);
            },
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 18, 16, 10),
              child: Text(
                'Kontynuuj oglądanie',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            SizedBox(
              height: 196,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                scrollDirection: Axis.horizontal,
                itemCount: watchedList.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final item = watchedList[index];
                  final movie = MovieModel(
                    services: item.movie.services
                        .map((s) => ServiceMovieModel(
                              service: s.service,
                              url: s.url,
                              title: s.title,
                              imageUrl: s.imageUrl,
                              isSeries: s.isSeries,
                            ))
                        .toList(),
                  );
                  final lastEp = item.lastWatchedEpisode;
                  final int watchedSec = lastEp != null
                      ? lastEp.watchedEpisode.watchedTime
                      : item.watchedTime;
                  final int denom = item.movie.isSeries ? 2700 : 5700;
                  final double progress =
                      (watchedSec / denom).clamp(0.06, 0.96);
                  final String subtitle = lastEp != null
                      ? 'S${lastEp.season.number}:E${lastEp.watchedEpisode.episode.number}'
                      : '${(watchedSec ~/ 60) > 0 ? (watchedSec ~/ 60) : 1} min';
                  return SizedBox(
                    width: 126,
                    child: TvFocusable(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => context.pushNamed(
                        'movie_details_plain',
                        extra: movie,
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          color: const Color(0xFF181818),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    PosterImage(
                                      url: movie.imageUrl,
                                      headers: movie.imageHeaders,
                                      fallbacks: movie.fallbackPosterCandidates,
                                      title: movie.title,
                                    ),
                                    Container(color: Colors.black26),
                                    Positioned(
                                      top: 4,
                                      right: 4,
                                      child: GestureDetector(
                                        onTap: () {
                                          _watchedService
                                              .removeMovie(item.movie);
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.all(3),
                                          decoration: const BoxDecoration(
                                            color: Colors.black87,
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(
                                            Icons.close,
                                            color: Colors.white70,
                                            size: 14,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Center(
                                      child: Container(
                                        width: 42,
                                        height: 42,
                                        decoration: BoxDecoration(
                                          color: Colors.black.withAlpha(170),
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                              color: Colors.white, width: 1.6),
                                        ),
                                        child: const Icon(
                                          Icons.play_arrow,
                                          color: Colors.white,
                                          size: 26,
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      left: 6,
                                      right: 6,
                                      bottom: 4,
                                      child: Text(
                                        item.movie.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          shadows: [
                                            Shadow(
                                              color: Colors.black,
                                              blurRadius: 6,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              LinearProgressIndicator(
                                value: progress,
                                minHeight: 3.5,
                                backgroundColor: Colors.white24,
                                valueColor: const AlwaysStoppedAnimation<Color>(
                                    _kNetflixRed),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 5),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      subtitle,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const Icon(
                                      Icons.info_outline,
                                      color: Colors.white70,
                                      size: 16,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHorizontalRow(
    BuildContext context, {
    required String title,
    required List<MovieModel> movies,
    bool showRank = false,
    String? badgeText,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
          child: Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        SizedBox(
          height: 192,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            itemCount: movies.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final movie = movies[index];
              String? badge = badgeText;
              if (badge == null && index % 5 == 0) {
                badge = 'Ostatnio dodany';
              }
              return SizedBox(
                width: 126,
                child: MovieListItem(
                  movie: movie,
                  topRank: showRank ? index + 1 : null,
                  bottomBadge: badge,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CategoryDialogItem extends StatelessWidget {
  final String label;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;

  const _CategoryDialogItem({
    required this.label,
    required this.selected,
    this.autofocus = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: TvFocusable(
        autofocus: autofocus,
        borderRadius: BorderRadius.circular(10),
        focusScale: 1.02,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: selected
                ? _kNetflixRed.withAlpha(42)
                : Colors.white.withAlpha(10),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: selected ? Colors.white : Colors.white70,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                    fontSize: 15,
                  ),
                ),
              ),
              if (selected)
                const Icon(Icons.check_rounded, color: _kNetflixRed, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}
