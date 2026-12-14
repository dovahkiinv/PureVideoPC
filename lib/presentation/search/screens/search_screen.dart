import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:purevideo/core/utils/tv_nav_controller.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:purevideo/core/services/merg_service.dart';
import 'package:purevideo/core/services/settings_service.dart';
import 'package:purevideo/core/utils/device_utils.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/di/injection_container.dart';
import 'package:purevideo/presentation/global/widgets/error_view.dart';
import 'package:purevideo/presentation/global/widgets/poster_image.dart';
import 'package:purevideo/presentation/global/widgets/purevideo_logo.dart';
import 'package:purevideo/presentation/global/widgets/tv_focusable.dart';
import 'package:purevideo/presentation/search/bloc/search_block.dart';
import 'package:purevideo/presentation/search/bloc/search_event.dart';
import 'package:purevideo/presentation/search/bloc/search_state.dart';

const Color _kNetflixRed = kPureVideoRed;

class SearchScreen extends StatelessWidget {
  const SearchScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final isWide = DeviceUtils.isWideLayout(context);
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0D),
      appBar: isWide
          ? null
          : AppBar(title: const Text('Szukaj'), centerTitle: true),
      body: BlocProvider(
        create: (context) => SearchBloc(),
        child: const SearchScreenContent(),
      ),
    );
  }
}

class SearchMovieTile extends StatelessWidget {
  final MovieModel movie;

  const SearchMovieTile({super.key, required this.movie});

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      borderRadius: BorderRadius.circular(8),
      onTap: () => context.pushNamed(
        'movie_details_plain',
        extra: movie,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            PosterImage(
              url: movie.imageUrl,
              headers: movie.imageHeaders,
              fallbacks: movie.fallbackPosterCandidates,
              title: movie.title,
            ),
            const Positioned(
              top: 6,
              left: 6,
              child: PureVideoPosterBadge(size: 12),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(6, 18, 6, 6),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87],
                  ),
                ),
                child: Text(
                  movie.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    height: 1.15,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SearchScreenContent extends StatefulWidget {
  const SearchScreenContent({super.key});

  @override
  State<SearchScreenContent> createState() => _SearchScreenContentState();
}

class _SearchScreenContentState extends State<SearchScreenContent> {
  final TextEditingController _searchController = TextEditingController();
  final TvNavController _tvNav = TvNavController.instance;
  Timer? _debounce;
  String? _mediaTypeFilter;
  String? _serviceFilter;
  String? _genreFilter;
  String? _yearFilter;

  @override
  void initState() {
    super.initState();
    _tvNav.searchInputNode.onKeyEvent = _onSearchInputKey;
  }

  KeyEventResult _onSearchInputKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!DeviceUtils.isWideLayout(context)) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _tvNav.focusActiveTopNav(1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      FocusScope.of(context).focusInDirection(TraversalDirection.down);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      final sel = _searchController.selection;
      if (_searchController.text.isEmpty ||
          (sel.isValid && sel.extentOffset >= _searchController.text.length)) {
        if (_tvNav.searchButtonNode.canRequestFocus) {
          _tvNav.searchButtonNode.requestFocus();
          return KeyEventResult.handled;
        }
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _tvNav.searchInputNode.onKeyEvent = null;
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _submitSearch() {
    _debounce?.cancel();
    final query = _searchController.text.trim();
    if (query.isNotEmpty) {
      context.read<SearchBloc>().add(SearchRequested(query));
    }
  }

  void _onSearchChanged(String query) {
    _debounce?.cancel();
    if (query.trim().isEmpty) {
      context.read<SearchBloc>().add(const SearchCleared());
      return;
    }

    // On TV the remote's virtual keyboard sends one key at a time. Searching
    // after every short pause starts many provider requests while typing.
    // Let the user submit once the full title has been entered instead.
    if (DeviceUtils.isWideLayout(context)) return;

    _debounce = Timer(const Duration(milliseconds: 500), () {
      if (mounted && query.trim().length >= 2) {
        context.read<SearchBloc>().add(SearchRequested(query.trim()));
      }
    });
  }

  List<MovieModel> _filterResults(List<MovieModel> results) {
    return results.where((movie) {
      if (_mediaTypeFilter == 'movies' && movie.isSeries) return false;
      if (_mediaTypeFilter == 'series' && !movie.isSeries) return false;
      if (_serviceFilter != null &&
          !movie.services.any((source) => source.service.name == _serviceFilter)) {
        return false;
      }
      if (_genreFilter != null &&
          !movie.services.any((source) => (source.category ?? '')
              .split(RegExp(r'[|,]'))
              .map((genre) => genre.trim().toLowerCase())
              .contains(_genreFilter!.toLowerCase()))) {
        return false;
      }
      if (_yearFilter != null && _yearForMovie(movie) != _yearFilter) {
        return false;
      }
      return true;
    }).toList(growable: false);
  }

  String? _yearForMovie(MovieModel movie) {
    final match = RegExp(r'\b(?:19|20)\d{2}\b').firstMatch(movie.title);
    return match?.group(0);
  }

  Map<String, String> _availableGenres(List<MovieModel> results) {
    final values = <String>{};
    for (final source in results.expand((movie) => movie.services)) {
      values.addAll((source.category ?? '')
          .split(RegExp(r'[|,]'))
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty));
    }
    final sorted = values.toList()..sort();
    return {for (final value in sorted) value: value};
  }

  Widget _filterMenu({
    required String label,
    required String? selectedValue,
    required Map<String, String> options,
    required ValueChanged<String?> onSelected,
  }) {
    return PopupMenuButton<String>(
      tooltip: label,
      onSelected: (value) => onSelected(value == '*' ? null : value),
      itemBuilder: (context) => [
        const PopupMenuItem<String>(value: '*', child: Text('Wszystkie')),
        ...options.entries.map((entry) => PopupMenuItem<String>(
              value: entry.key,
              child: Text(entry.value),
            )),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selectedValue == null
              ? const Color(0xFF1A1A20)
              : _kNetflixRed.withAlpha(48),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selectedValue == null ? Colors.white24 : _kNetflixRed,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              selectedValue == null
                  ? label
                  : options[selectedValue] ?? label,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.keyboard_arrow_down, color: Colors.white70, size: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchFilters(List<MovieModel> results) {
    final sources = <String, String>{};
    for (final source in results.expand((movie) => movie.services)) {
      sources[source.service.name] = source.service.displayName;
    }
    final sortedSources = Map.fromEntries(
      sources.entries.toList()..sort((a, b) => a.value.compareTo(b.value)),
    );
    final genres = _availableGenres(results);
    final years = <String, String>{};
    for (final movie in results) {
      final year = _yearForMovie(movie);
      if (year != null) years[year] = year;
    }
    final sortedYears = Map.fromEntries(
      years.entries.toList()
        ..sort((a, b) => b.key.compareTo(a.key)),
    );
    final hasActiveFilter = _mediaTypeFilter != null ||
        _serviceFilter != null ||
        _genreFilter != null ||
        _yearFilter != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final filter in <MapEntry<String?, String>>[
              const MapEntry(null, 'Wszystko'),
              const MapEntry('movies', 'Filmy'),
              const MapEntry('series', 'Seriale'),
            ])
              ChoiceChip(
                label: Text(filter.value),
                selected: _mediaTypeFilter == filter.key,
                onSelected: (_) => setState(() => _mediaTypeFilter = filter.key),
                selectedColor: _kNetflixRed,
                backgroundColor: const Color(0xFF1A1A20),
                labelStyle: const TextStyle(color: Colors.white),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            _filterMenu(
              label: 'Źródło',
              selectedValue: _serviceFilter,
              options: sortedSources,
              onSelected: (value) => setState(() => _serviceFilter = value),
            ),
            _filterMenu(
              label: 'Gatunek',
              selectedValue: _genreFilter,
              options: genres,
              onSelected: (value) => setState(() => _genreFilter = value),
            ),
            _filterMenu(
              label: 'Rok',
              selectedValue: _yearFilter,
              options: sortedYears,
              onSelected: (value) => setState(() => _yearFilter = value),
            ),
            if (hasActiveFilter)
              TextButton.icon(
                onPressed: () => setState(() {
                  _mediaTypeFilter = null;
                  _serviceFilter = null;
                  _genreFilter = null;
                  _yearFilter = null;
                }),
                icon: const Icon(Icons.clear, size: 16),
                label: const Text('Wyczyść'),
                style: TextButton.styleFrom(foregroundColor: Colors.white70),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final suggested = getIt<MergeService>().getMovies.isNotEmpty
        ? getIt<MergeService>().getMovies
        : getIt<SettingsService>().getCachedHomeMovies();
    final isWide = DeviceUtils.isWideLayout(context);
    final width = MediaQuery.sizeOf(context).width;
    final int crossAxisCount =
        width > 1100 ? 6 : (width > 760 ? 5 : (width > 560 ? 4 : 3));

    return ListView(
      padding: EdgeInsets.fromLTRB(
        isWide ? 28 : 16,
        isWide ? 14 : 16,
        isWide ? 28 : 16,
        28,
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF1A1A20),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white12),
                ),
                child: TextField(
                  focusNode: _tvNav.searchInputNode,
                  controller: _searchController,
                  autofocus: false,
                  textInputAction: TextInputAction.search,
                  onChanged: _onSearchChanged,
                  onSubmitted: (_) => _submitSearch(),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Szukaj filmów i seriali...',
                    hintStyle:
                        const TextStyle(color: Colors.white54, fontSize: 14),
                    prefixIcon: const Icon(
                      Icons.search,
                      color: Colors.white70,
                    ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 14),
                    suffixIcon: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _searchController,
                      builder: (context, value, _) => value.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear,
                                  color: Colors.white70),
                              onPressed: () {
                                _searchController.clear();
                                _onSearchChanged('');
                              },
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            TvFocusable(
              focusNode: _tvNav.searchButtonNode,
              borderRadius: BorderRadius.circular(12),
              focusScale: 1.04,
              onTap: _submitSearch,
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                decoration: BoxDecoration(
                  color: _kNetflixRed,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.search, color: Colors.white, size: 20),
                    SizedBox(width: 6),
                    Text(
                      'Szukaj',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        BlocBuilder<SearchBloc, SearchState>(
          builder: (context, state) {
            if (state is SearchInitial) {
              if (suggested.isEmpty) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'Wpisz tytuł, aby wyszukać filmy i seriale z dostępnymi linkami',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Polecane i popularne w PureVideo',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      childAspectRatio: 0.67,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                    ),
                    itemCount: suggested.take(24).length,
                    itemBuilder: (context, index) {
                      return SearchMovieTile(movie: suggested[index]);
                    },
                  ),
                ],
              );
            } else if (state is SearchLoading) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(38),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: _kNetflixRed),
                      SizedBox(height: 14),
                      Text(
                        'Wyszukiwanie tytułów z aktywnymi linkami...',
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              );
            } else if (state is SearchLoaded) {
              final filteredResults = _filterResults(state.results);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (state.sourceFailures.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF392B13),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.amber.shade800),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded,
                              color: Colors.amber, size: 20),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              'Brak odpowiedzi z: ${state.sourceFailures.join(', ')}. Wyniki mogą być niepełne.',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                height: 1.35,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Ponów wyszukiwanie',
                            onPressed: _submitSearch,
                            icon: const Icon(Icons.refresh, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  if (state.results.isNotEmpty) ...[
                    _buildSearchFilters(state.results),
                    const SizedBox(height: 10),
                    Text(
                      'Wyniki: ${filteredResults.length}',
                      style: const TextStyle(color: Colors.white60, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (filteredResults.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Center(
                        child: Text(
                          state.results.isEmpty
                              ? 'Brak tytułów dla podanej frazy. Sprawdź źródła powyżej lub spróbuj ponownie.'
                              : 'Brak wyników dla wybranych filtrów.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ),
                    )
                  else
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: crossAxisCount,
                        childAspectRatio: 0.67,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                      ),
                      itemCount: filteredResults.length,
                      itemBuilder: (context, index) {
                        return SearchMovieTile(movie: filteredResults[index]);
                      },
                    ),
                ],
              );
            } else if (state is SearchError) {
              return ErrorView(
                message: state.message,
                onRetry: _submitSearch,
              );
            }
            return const SizedBox.shrink();
          },
        ),
      ],
    );
  }
}
