import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:purevideo/core/utils/global_context.dart';
import 'package:purevideo/data/models/filmweb_model.dart';
import 'package:purevideo/di/injection_container.dart';
import 'package:purevideo/presentation/settings/screens/about_screen.dart';
import 'package:purevideo/presentation/global/screens/main_screen.dart';
import 'package:purevideo/presentation/movies/screens/home_screen.dart';
import 'package:purevideo/presentation/search/screens/search_screen.dart';
import 'package:purevideo/presentation/watched/screens/watched_movies_screen.dart';
import 'package:purevideo/presentation/settings/screens/settings_screen.dart';
import 'package:purevideo/presentation/accounts/screens/accounts_screen.dart';
import 'package:purevideo/presentation/accounts/screens/login_screen.dart';
import 'package:purevideo/presentation/movie_details/screens/movie_details_screen.dart';
import 'package:purevideo/presentation/player/screens/player_screen.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/presentation/settings/screens/theme_screen.dart';
import 'package:purevideo/presentation/settings/screens/extra_sources_screen.dart';
import 'package:purevideo/presentation/settings/screens/watchlist_sync_screen.dart';

final GoRouter router = GoRouter(
  initialLocation: '/',
  navigatorKey: getIt<GlobalContext>().globalNavigatorKey,
  routes: [
    GoRoute(
      path: '/login/:service',
      name: 'login',
      pageBuilder: (context, state) {
        final service = state.pathParameters['service']!;
        return NoTransitionPage(
          child: LoginScreen(
            service: SupportedService.values.firstWhere(
              (e) => e.name == service,
            ),
          ),
        );
      },
    ),
    GoRoute(
      path: '/settings/accounts',
      name: 'accounts',
      pageBuilder: (context, state) {
        return const NoTransitionPage(child: AccountsScreen());
      },
    ),
    GoRoute(
      path: '/settings/theme',
      name: 'theme',
      pageBuilder: (context, state) {
        return const NoTransitionPage(child: ThemeScreen());
      },
    ),
    GoRoute(
      path: '/settings/extra-sources',
      name: 'extra_sources',
      pageBuilder: (context, state) {
        return const NoTransitionPage(child: ExtraSourcesScreen());
      },
    ),
    GoRoute(
      path: '/settings/list-sync',
      name: 'watchlist_sync',
      pageBuilder: (context, state) {
        return const NoTransitionPage(child: WatchlistSyncScreen());
      },
    ),
    GoRoute(
      path: '/settings/about',
      name: 'about',
      pageBuilder: (context, state) {
        return const NoTransitionPage(child: AboutScreen());
      },
    ),
    GoRoute(
      path: '/movie',
      name: 'movie_details_plain',
      pageBuilder: (context, state) {
        return NoTransitionPage(
          child: state.uri.queryParameters['filmweb'] == 'true'
              ? MovieDetailsScreen(
                  filmwebData: state.extra as FilmwebPreviewModel)
              : MovieDetailsScreen(movie: state.extra as MovieModel),
        );
      },
    ),
    GoRoute(
      path: '/movie/:title',
      name: 'movie_details',
      pageBuilder: (context, state) {
        debugPrint(
            'Navigating to movie details with ${state.uri.queryParameters} and extra: ${state.extra}');
        return NoTransitionPage(
          child: state.uri.queryParameters['filmweb'] == 'true'
              ? MovieDetailsScreen(
                  filmwebData: state.extra as FilmwebPreviewModel)
              : MovieDetailsScreen(movie: state.extra as MovieModel),
        );
      },
    ),
    GoRoute(
      path: '/player',
      name: 'player',
      pageBuilder: (context, state) {
        final MovieDetailsModel movie = state.extra as MovieDetailsModel;
        final int? seasonIndex = (state.uri.queryParameters['season'] != null)
            ? int.tryParse(state.uri.queryParameters['season']!)
            : null;
        final int? episodeIndex = (state.uri.queryParameters['episode'] != null)
            ? int.tryParse(state.uri.queryParameters['episode']!)
            : null;
        final int? sourceIndex = (state.uri.queryParameters['source'] != null)
            ? int.tryParse(state.uri.queryParameters['source']!)
            : null;
        final bool startFromBeginning =
            state.uri.queryParameters['fromStart'] == '1';

        return NoTransitionPage(
          child: PlayerScreen(
            key: ValueKey(
              '${movie.title}-${seasonIndex ?? 0}-${episodeIndex ?? 0}-${sourceIndex ?? 0}-$startFromBeginning',
            ),
            movie: movie,
            seasonIndex: seasonIndex,
            episodeIndex: episodeIndex,
            initialSourceIndex: sourceIndex,
            startFromBeginning: startFromBeginning,
          ),
        );
      },
    ),
    StatefulShellRoute.indexedStack(
      builder: (context, state, navigationShell) {
        return MainScreen(navigationShell: navigationShell);
      },
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/',
              name: 'home',
              pageBuilder: (context, state) {
                return const NoTransitionPage(child: HomeScreen());
              },
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/search',
              name: 'search',
              pageBuilder: (context, state) {
                return const NoTransitionPage(child: SearchScreen());
              },
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/watched',
              name: 'watched',
              pageBuilder: (context, state) {
                return const NoTransitionPage(child: WatchedMoviesScreen());
              },
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/settings',
              name: 'settings',
              pageBuilder: (context, state) {
                return const NoTransitionPage(child: SettingsScreen());
              },
            ),
          ],
        ),
      ],
    ),
  ],
);
