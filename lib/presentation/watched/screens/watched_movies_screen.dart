import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:purevideo/core/services/merg_service.dart';
import 'package:purevideo/core/services/settings_service.dart';
import 'package:purevideo/core/services/watched_service.dart';
import 'package:purevideo/core/utils/device_utils.dart';
import 'package:purevideo/core/utils/tv_nav_controller.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/data/models/watched_model.dart';
import 'package:purevideo/di/injection_container.dart';
import 'package:purevideo/presentation/global/widgets/poster_image.dart';
import 'package:purevideo/presentation/global/widgets/purevideo_logo.dart';
import 'package:purevideo/presentation/global/widgets/profile_switcher.dart';
import 'package:purevideo/presentation/global/widgets/tv_focusable.dart';
import 'package:purevideo/presentation/movies/widgets/tv_expandable_movie_row.dart';
import 'package:purevideo/presentation/settings/widgets/settings_listenable.dart';

const Color _kNetflixRed = kPureVideoRed;

class WatchedMoviesScreen extends StatefulWidget {
  const WatchedMoviesScreen({super.key});

  @override
  State<WatchedMoviesScreen> createState() => _WatchedMoviesScreenState();
}

class _WatchedMoviesScreenState extends State<WatchedMoviesScreen> {
  final WatchedService _watchedService = getIt<WatchedService>();
  final SettingsService _settingsService = getIt<SettingsService>();
  final Map<String, MovieModel> _selectedMyListMovies = {};
  String? _selectionProfileId;

  bool get _isSelectingMyList => _selectedMyListMovies.isNotEmpty;

  String _selectionKey(MovieModel movie) {
    final urls = movie.services
        .map((service) => service.url.trim().toLowerCase())
        .where((url) => url.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    return urls.isNotEmpty
        ? urls.join('|')
        : movie.title.trim().toLowerCase();
  }

  void _toggleMyListSelection(MovieModel movie) {
    final key = _selectionKey(movie);
    setState(() {
      if (_selectedMyListMovies.containsKey(key)) {
        _selectedMyListMovies.remove(key);
      } else {
        _selectedMyListMovies[key] = movie;
      }
    });
  }

  void _selectAllMyList(List<MovieModel> movies) {
    setState(() {
      _selectedMyListMovies
        ..clear()
        ..addEntries(movies.map((movie) => MapEntry(_selectionKey(movie), movie)));
    });
  }

  Future<void> _removeSelectedMyListMovies() async {
    final selected = _selectedMyListMovies.values.toList(growable: false);
    if (selected.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usunąć zaznaczone pozycje?'),
        content: Text(
          'Pozycje zostaną usunięte z „Mojej listy” na tym i synchronizowanych urządzeniach.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Anuluj'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).pop(true),
            icon: const Icon(Icons.delete_outline),
            label: Text('Usuń (${selected.length})'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _settingsService.removeMoviesFromMyList(selected);
    if (!mounted) return;
    setState(_selectedMyListMovies.clear);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Usunięto ${selected.length} pozycji z listy.')),
    );
  }

  Widget _buildMyListToolbar(List<MovieModel> myList, {bool wide = false}) {
    final selecting = _isSelectingMyList;
    return Padding(
      padding: EdgeInsets.fromLTRB(wide ? 28 : 16, 16, wide ? 28 : 16, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  selecting ? 'Zaznaczono ${_selectedMyListMovies.length}' : 'Moja lista',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (!selecting && !wide)
                  const Text(
                    'Przytrzymaj plakat, aby zaznaczyć kilka pozycji.',
                    style: TextStyle(color: Colors.white60, fontSize: 12),
                  ),
              ],
            ),
          ),
          if (selecting) ...[
            IconButton(
              tooltip: 'Zaznacz wszystkie',
              onPressed: _selectedMyListMovies.length == myList.length
                  ? null
                  : () => _selectAllMyList(myList),
              icon: const Icon(Icons.select_all, color: Colors.white),
            ),
            IconButton(
              tooltip: 'Usuń zaznaczone',
              onPressed: _removeSelectedMyListMovies,
              icon: const Icon(Icons.delete_outline, color: _kNetflixRed),
            ),
            IconButton(
              tooltip: 'Anuluj zaznaczanie',
              onPressed: () => setState(_selectedMyListMovies.clear),
              icon: const Icon(Icons.close, color: Colors.white70),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final bool isWide = DeviceUtils.isWideLayout(context);
    final int crossAxisCount =
        width > 1100 ? 6 : (width > 760 ? 5 : (width > 560 ? 4 : 3));

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0D),
      appBar: isWide
          ? null
          : AppBar(
              backgroundColor: Colors.black,
              title: const Text(
                'Moje PureVideo',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 22,
                ),
              ),
              actions: [
                IconButton(
                  focusColor: Colors.white24,
                  icon: const Icon(Icons.search, color: Colors.white),
                  onPressed: () => context.go('/search'),
                ),
                const ProfileSwitcher(compact: true),
              ],
            ),
      body: SettingsListenable(
        builder: (context, box, _) {
          final profileId = _settingsService.activeWatchProfileId;
          if (_selectionProfileId != profileId) {
            _selectedMyListMovies.clear();
            _selectionProfileId = profileId;
          }
          final myList = _settingsService.getMyList(profileId: profileId);
          final currentKeys = myList.map(_selectionKey).toSet();
          _selectedMyListMovies.removeWhere(
            (key, _) => !currentKeys.contains(key),
          );
          return StreamBuilder<List<WatchedMovieModel>>(
            stream: _watchedService.watchedStream,
            builder: (context, snapshot) {
              final watchedMovies =
                  (snapshot.data ?? _watchedService.getAll()).toList()
                    ..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));

              if (watchedMovies.isEmpty && myList.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.movie_filter_outlined,
                        color: Colors.white38,
                        size: 64,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Brak zapisanych i oglądanych filmów',
                        style: TextStyle(color: Colors.white70, fontSize: 16),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Dodaj tytuły do „Mojej listy” lub rozpocznij oglądanie.',
                        style: TextStyle(
                          color: Colors.white.withAlpha(120),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                );
              }

              if (isWide) {
                final watchedItems = watchedMovies.map((w) {
                  final m = MovieModel(
                    services: w.movie.services
                        .map((s) => ServiceMovieModel(
                              service: s.service,
                              url: s.url,
                              title: s.title,
                              imageUrl: s.imageUrl,
                              isSeries: s.isSeries,
                            ))
                        .toList(),
                  );
                  final lastEp = w.lastWatchedEpisode;
                  final int watchedSec = lastEp != null
                      ? lastEp.watchedEpisode.watchedTime
                      : w.watchedTime;
                  final int denom = w.movie.isSeries ? 2700 : 5700;
                  final double progress =
                      (watchedSec / denom).clamp(0.06, 0.96);
                  final String subtitle = lastEp != null
                      ? 'S${lastEp.season.number}:E${lastEp.watchedEpisode.episode.number}'
                      : '${(watchedSec ~/ 60) > 0 ? (watchedSec ~/ 60) : 1} min';
                  return TvExpandableRowItem(
                    movie: m,
                    progress: progress,
                    episodeLabel: subtitle,
                    subtitleOverride: lastEp != null
                        ? 'Kontynuuj odtwarzanie ($subtitle)'
                        : 'Obejrzano: $subtitle',
                  );
                }).toList();

                return CustomScrollView(
                  slivers: [
                    if (myList.isNotEmpty && _isSelectingMyList)
                      SliverToBoxAdapter(
                        child: _buildMyListToolbar(myList, wide: true),
                      ),
                    if (myList.isNotEmpty)
                      SliverToBoxAdapter(
                        child: TvExpandableMovieRow(
                          title: 'Moja lista',
                          firstItemFocusNode:
                              TvNavController.instance.myListFirstNode,
                          autofocusFirst: true,
                          items: myList
                              .map((movie) => TvExpandableRowItem(
                                    movie: movie,
                                    isSelected: _selectedMyListMovies
                                        .containsKey(_selectionKey(movie)),
                                  ))
                              .toList(),
                          onItemTap: (item) {
                            if (_isSelectingMyList) {
                              _toggleMyListSelection(item.movie);
                            } else {
                              context.pushNamed(
                                'movie_details_plain',
                                extra: item.movie,
                              );
                            }
                          },
                          onItemLongPress: (item) =>
                              _toggleMyListSelection(item.movie),
                        ),
                      ),
                    if (watchedItems.isNotEmpty)
                      SliverToBoxAdapter(
                        child: TvExpandableMovieRow(
                          title: 'Kontynuuj oglądanie',
                          firstItemFocusNode: myList.isEmpty
                              ? TvNavController.instance.myListFirstNode
                              : null,
                          autofocusFirst: myList.isEmpty,
                          items: watchedItems,
                          onItemLongPress: (rowItem) {
                            final found = watchedMovies.firstWhere(
                              (w) =>
                                  MergeService.normalizeTitle(w.movie.title) ==
                                  MergeService.normalizeTitle(
                                      rowItem.movie.title),
                              orElse: () => watchedMovies.first,
                            );
                            _watchedService.removeMovie(found.movie);
                          },
                        ),
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 60)),
                  ],
                );
              }

              return CustomScrollView(
                slivers: [
                  if (myList.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: _buildMyListToolbar(myList),
                    ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 170,
                        child: ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          scrollDirection: Axis.horizontal,
                          itemCount: myList.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: 12),
                          itemBuilder: (context, index) {
                            final m = myList[index];
                            final selected = _selectedMyListMovies
                                .containsKey(_selectionKey(m));
                            return SizedBox(
                              width: 114,
                              child: TvFocusable(
                                borderRadius: BorderRadius.circular(6),
                                onTap: () {
                                  if (_isSelectingMyList) {
                                    _toggleMyListSelection(m);
                                  } else {
                                    context.pushNamed(
                                      'movie_details_plain',
                                      extra: m,
                                    );
                                  }
                                },
                                onLongPress: () => _toggleMyListSelection(m),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      PosterImage(
                                        url: m.imageUrl,
                                        headers: m.imageHeaders,
                                        fallbacks: m.fallbackPosterCandidates,
                                        title: m.title,
                                      ),
                                      if (_isSelectingMyList)
                                        Positioned(
                                          top: 5,
                                          right: 5,
                                          child: Container(
                                            padding: const EdgeInsets.all(2),
                                            decoration: const BoxDecoration(
                                              color: Colors.black87,
                                              shape: BoxShape.circle,
                                            ),
                                            child: Icon(
                                              selected
                                                  ? Icons.check_circle
                                                  : Icons.circle_outlined,
                                              color: selected
                                                  ? _kNetflixRed
                                                  : Colors.white,
                                              size: 22,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                  if (watchedMovies.isNotEmpty) ...[
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(16, 22, 16, 10),
                        child: Text(
                          'Kontynuuj oglądanie',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: crossAxisCount,
                          childAspectRatio: 0.67,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 12,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final item = watchedMovies[index];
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
                                    Container(color: Colors.black26),
                                    Positioned(
                                      top: 4,
                                      right: 4,
                                      child: GestureDetector(
                                        onTap: () => _watchedService
                                            .removeMovie(item.movie),
                                        child: Container(
                                          padding: const EdgeInsets.all(4),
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
                                    Positioned(
                                      left: 6,
                                      bottom: 10,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.black87,
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          subtitle,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      left: 0,
                                      right: 0,
                                      bottom: 0,
                                      child: LinearProgressIndicator(
                                        value: progress,
                                        minHeight: 4,
                                        backgroundColor: Colors.black54,
                                        valueColor:
                                            const AlwaysStoppedAnimation<Color>(
                                                _kNetflixRed),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                          childCount: watchedMovies.length,
                        ),
                      ),
                    ),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
