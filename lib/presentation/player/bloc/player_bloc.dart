import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_cast_framework/cast.dart' hide PlayerState;
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:pip/pip.dart';
import 'package:purevideo/core/services/cast_proxy_service.dart';
import 'package:purevideo/core/services/media_service.dart';
import 'package:purevideo/core/services/settings_service.dart';
import 'package:purevideo/core/services/watched_service.dart';
import 'package:purevideo/core/utils/supported_enum.dart';
import 'package:purevideo/data/models/link_model.dart';
import 'package:purevideo/data/models/movie_model.dart';
import 'package:purevideo/data/repositories/movie_repository.dart';
import 'package:purevideo/data/repositories/video_source_repository.dart';
import 'package:purevideo/di/injection_container.dart';
import 'package:purevideo/presentation/player/bloc/player_event.dart';
import 'package:purevideo/presentation/player/bloc/player_state.dart';

class PlayerBloc extends Bloc<PlayerEvent, PlayerState> {
  static const MethodChannel _castChannel = MethodChannel('purevideo/cast');
  static const MethodChannel _windowChannel = MethodChannel('purevideo/window');

  final WatchedService watchedService = getIt();
  final SettingsService _settingsService = getIt<SettingsService>();
  final CastProxyService _castProxyService = getIt<CastProxyService>();

  late final Player _player;
  late final VideoController _controller;
  late StreamSubscription<Duration> _positionSubscription;
  late StreamSubscription<Duration?> _durationSubscription;
  late StreamSubscription<bool> _playingSubscription;
  late StreamSubscription<bool> _bufferingSubscription;
  StreamSubscription<MediaStatus>? _castStatusSubscription;

  Timer? _hideControlsTimer;
  Timer? _seekingTimer;
  Timer? _debounceHideControlsTimer;
  Timer? _bufferingDebounceTimer;
  VoidCallback? _castStateListener;

  final VideoSourceRepository _videoSourceRepository =
      getIt<VideoSourceRepository>();
  final Map<SupportedService, MovieRepository> _movieRepositories =
      getIt<Map<SupportedService, MovieRepository>>();
  final MediaService _mediaService = getIt<MediaService>();

  AudioSession? _audioSession;

  MovieDetailsModel? _movie;
  int? _seasonIndex;
  int? _episodeIndex;
  int? _initialSourceIndex;
  bool _startFromBeginning = false;
  bool _restartApplied = false;
  String? _lastAutoMarkedEpisode;
  int _lastSavedSecond = -1;
  int _lastEmittedSecond = -1;
  Duration _latestPosition = Duration.zero;
  bool _localMediaOpened = false;
  bool? _pendingFullscreenState;

  PlayerBloc()
      : super(PlayerState(
            castFramework: getIt<FlutterCastFramework>(),
            pipFramework: Pip())) {
    on<InitializePlayer>(_onInitializePlayer);
    on<LoadVideoSources>(_onLoadVideoSources);
    on<InitializeVideoPlayer>(_onInitializeVideoPlayer);
    on<PlayPause>(_onPlayPause);
    on<SeekTo>(_onSeekTo);
    on<SeekWithDirection>(_onSeekWithDirection);
    on<ChangeVideoSource>(_onChangeVideoSource);
    on<ChangePlaybackRate>(_onChangePlaybackRate);
    on<ToggleControlsVisibility>(_onToggleControlsVisibility);
    on<ShowControls>(_onShowControls);
    on<HideControls>(_onHideControls);
    on<HideSeekingIndicator>(_onHideSeekingIndicator);
    on<UpdatePosition>(_onUpdatePosition);
    on<UpdateDuration>(_onUpdateDuration);
    on<UpdatePlayingState>(_onUpdatePlayingState);
    on<UpdateBufferingState>(_onUpdateBufferingState);
    on<PlayerError>(_onPlayerError);
    on<DisposePlayer>(_onDisposePlayer);
    on<ToggleImmersiveMode>(_onToggleImmersiveMode);
    on<CastVideo>(_onCastVideo);
    on<UpdateCastState>(_onUpdateCastState);
  }

  bool _mediaItemAdded = false;

  bool get _isCastConnected =>
      state.castFramework.castContext.state.value == CastState.connected;

  void _saveWatchedProgress([
    int? overrideSeconds,
    bool notify = false,
    bool resetProgress = false,
  ]) {
    if (_movie == null) return;
    try {
      final sec = overrideSeconds ?? _latestPosition.inSeconds;
      if (sec <= 0 && !resetProgress) return;
      if (_movie!.isSeries &&
          _seasonIndex != null &&
          _episodeIndex != null &&
          _movie!.seasons != null &&
          _seasonIndex! >= 0 &&
          _episodeIndex! >= 0 &&
          _seasonIndex! < _movie!.seasons!.length &&
          _episodeIndex! < _movie!.seasons![_seasonIndex!].episodes.length) {
        watchedService.watchEpisode(
          _movie!,
          _movie!.seasons![_seasonIndex!],
          _movie!.seasons![_seasonIndex!].episodes[_episodeIndex!],
          sec,
          notify: notify,
          resetProgress: resetProgress,
        );
      } else {
        watchedService.watchMovie(
          _movie!,
          sec,
          notify: notify,
          resetProgress: resetProgress,
        );
      }
    } catch (e) {
      debugPrint('Error saving watched progress: $e');
    }
  }

  void _applyStartFromBeginningProgress() {
    if (!_startFromBeginning || _restartApplied || _movie == null) return;
    watchedService.restartProgress(_movie!);
    _restartApplied = true;
    _saveWatchedProgress(0, false, true);
  }

  void _markFollowedEpisodeSeenIfComplete(Duration position) {
    final movie = _movie;
    final seasonIndex = _seasonIndex;
    final episodeIndex = _episodeIndex;
    final duration = state.duration;
    if (movie == null ||
        !movie.isSeries ||
        seasonIndex == null ||
        episodeIndex == null ||
        movie.seasons == null ||
        seasonIndex < 0 ||
        seasonIndex >= movie.seasons!.length ||
        episodeIndex < 0 ||
        episodeIndex >= movie.seasons![seasonIndex].episodes.length ||
        duration.inSeconds < 60 ||
        position.inMilliseconds * 10 < duration.inMilliseconds * 9) {
      return;
    }

    final season = movie.seasons![seasonIndex];
    final episode = season.episodes[episodeIndex];
    final episodeKey = '${movie.title}:${season.number}:${episode.number}';
    if (_lastAutoMarkedEpisode == episodeKey) return;
    _lastAutoMarkedEpisode = episodeKey;

    final profileMovie = MovieModel(
      services: movie.services
          .map((service) => ServiceMovieModel(
                service: service.service,
                url: service.url,
                title: service.title,
                imageUrl: service.imageUrl,
                isSeries: service.isSeries,
              ))
          .toList(growable: false),
    );
    if (!_settingsService.isFollowingSeries(profileMovie)) return;
    _settingsService.markFollowedSeriesSeen(
      profileMovie,
      seasonNumber: season.number,
      episodeNumber: episode.number,
    );
  }

  @override
  Future<void> close() async {
    if (defaultTargetPlatform == TargetPlatform.windows) {
      try {
        await _windowChannel.invokeMethod<void>(
          'setFullscreen',
          const {'fullscreen': false},
        );
      } catch (_) {}
    }

    try {
      _audioSession?.setActive(false);
    } catch (_) {}
    try {
      _mediaService.audioHandler.playbackState.add(PlaybackState(
        playing: false,
      ));
    } catch (_) {}
    _saveWatchedProgress(null, true);
    try {
      state.pipFramework.dispose().catchError((_) {});
    } catch (_) {}
    _disposeMediaKit();
    _hideControlsTimer?.cancel();
    _seekingTimer?.cancel();
    _debounceHideControlsTimer?.cancel();
    _bufferingDebounceTimer?.cancel();
    _castStatusSubscription?.cancel();
    if (_castStateListener != null) {
      try {
        state.castFramework.castContext.state
            .removeListener(_castStateListener!);
      } catch (e) {
        debugPrint('Error removing cast state listener: $e');
      }
    }
    try {
      state.castFramework.castContext.sessionManager.remoteMediaClient
          .onProgressUpdated = null;
    } catch (_) {}
    await super.close();
  }

  Future<void> _initMediaKit() async {
    _player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 32 * 1024 * 1024,
      ),
    );

    _controller = VideoController(
      _player,
      configuration: const VideoControllerConfiguration(
        enableHardwareAcceleration: true,
      ),
    );

    try {
      final dynamic nativePlayer = _player.platform;
      await nativePlayer.setProperty('audio-channels', 'stereo');
      await nativePlayer.setProperty('cache', 'yes');
      await nativePlayer.setProperty('cache-secs', '60');
      await nativePlayer.setProperty('demuxer-readahead-secs', '30');
      await nativePlayer.setProperty('demuxer-max-bytes', '33554432');
      await nativePlayer.setProperty('demuxer-max-back-bytes', '16777216');
      await nativePlayer.setProperty('cache-pause', 'yes');
      await nativePlayer.setProperty('cache-pause-initial', 'no');
      await nativePlayer.setProperty('cache-pause-wait', '1');
      await nativePlayer.setProperty(
        'stream-lavf-o',
        'reconnect=1,reconnect_streamed=1,reconnect_delay_max=2',
      );
      await nativePlayer.setProperty('framedrop', 'vo');
    } catch (_) {}

    _positionSubscription = _player.stream.position.listen((position) {
      if (_isCastConnected || state.isCasting) return;
      _latestPosition = position;
      final sec = position.inSeconds;
      if (sec != _lastEmittedSecond) {
        _lastEmittedSecond = sec;
        add(UpdatePosition(position: position));
      }
    });

    _durationSubscription = _player.stream.duration.listen((duration) {
      if (_isCastConnected || state.isCasting) return;
      if (duration.inSeconds > 0 &&
          duration.inSeconds != state.duration.inSeconds) {
        add(UpdateDuration(duration: duration));
      }
    });

    _playingSubscription = _player.stream.playing.listen((playing) {
      if (_isCastConnected || state.isCasting) return;
      if (playing != state.isPlaying) {
        add(UpdatePlayingState(isPlaying: playing));
      }
    });

    _bufferingSubscription = _player.stream.buffering.listen((buffering) {
      if (_isCastConnected || state.isCasting) return;
      _bufferingDebounceTimer?.cancel();
      if (buffering) {
        _bufferingDebounceTimer = Timer(const Duration(milliseconds: 900), () {
          if (!isClosed && !state.isBuffering && !state.isCasting) {
            add(const UpdateBufferingState(isBuffering: true));
          }
        });
      } else {
        if (state.isBuffering) {
          add(const UpdateBufferingState(isBuffering: false));
        }
      }
    });
  }

  void _disposeMediaKit() {
    try {
      _positionSubscription.cancel();
    } catch (_) {}
    try {
      _durationSubscription.cancel();
    } catch (_) {}
    try {
      _playingSubscription.cancel();
    } catch (_) {}
    try {
      _bufferingSubscription.cancel();
    } catch (_) {}
    try {
      _player.dispose();
    } catch (_) {}
  }

  void _attachCastListeners() {
    try {
      final sessionManager = state.castFramework.castContext.sessionManager;
      final rmc = sessionManager.remoteMediaClient;

      rmc.onProgressUpdated = (final progressMs, final durationMs) {
        if (isClosed) return;
        if (durationMs > 0) {
          final dur = Duration(milliseconds: durationMs);
          if ((dur.inSeconds - state.duration.inSeconds).abs() >= 1) {
            add(UpdateDuration(duration: dur));
          }
        }
        if (progressMs >= 0) {
          final pos = Duration(milliseconds: progressMs);
          _latestPosition = pos;
          if (pos.inSeconds != _lastEmittedSecond) {
            _lastEmittedSecond = pos.inSeconds;
            add(UpdatePosition(position: pos));
          }
        }
      };

      _castStatusSubscription ??= rmc.mediaStatusStream.listen((status) {
        if (isClosed) return;
        final streamDur = status.mediaInfo?.streamDuration;
        if (streamDur != null && streamDur > 0) {
          final dur = Duration(milliseconds: streamDur);
          if (dur.inSeconds != state.duration.inSeconds) {
            add(UpdateDuration(duration: dur));
          }
        }
        final ps = status.playerState;
        if (ps != null) {
          final idx = ps.index;
          // 2 = playing, 3 = paused, 4 = buffering, 5 = loading
          if (idx == 2 && !state.isPlaying) {
            add(const UpdatePlayingState(isPlaying: true));
            add(const UpdateBufferingState(isBuffering: false));
          } else if (idx == 3 && state.isPlaying) {
            add(const UpdatePlayingState(isPlaying: false));
            add(const UpdateBufferingState(isBuffering: false));
          } else if ((idx == 4 || idx == 5) && !state.isBuffering) {
            add(const UpdateBufferingState(isBuffering: true));
          }
        }
      });

      if (_castStateListener == null) {
        _castStateListener = () async {
          if (isClosed) return;
          final castState = state.castFramework.castContext.state.value;
          if (castState == CastState.connected) {
            String? deviceName;
            try {
              deviceName = await _castChannel.invokeMethod<String>('getDeviceName');
            } catch (_) {}
            if (!isClosed) {
              add(UpdateCastState(isCasting: true, deviceName: deviceName));
              if (state.selectedSource != null) {
                add(const CastVideo());
              }
            }
          } else if (castState == CastState.unconnected ||
              castState == CastState.unavailable) {
            if (!isClosed && state.isCasting) {
              add(const UpdateCastState(isCasting: false));
            }
          }
        };
        state.castFramework.castContext.state.addListener(_castStateListener!);
      }
    } catch (e) {
      debugPrint('Error initializing google cast listeners: $e');
    }
  }

  Future<void> _onUpdateCastState(
    UpdateCastState event,
    Emitter<PlayerState> emit,
  ) async {
    emit(state.copyWith(
      isCasting: event.isCasting,
      castDeviceName: event.deviceName,
      clearCastDeviceName: !event.isCasting,
    ));

    if (!event.isCasting &&
        !_localMediaOpened &&
        state.selectedSource != null &&
        !state.selectedSource!.host.contains('(Web)')) {
      try {
        _localMediaOpened = true;
        await _player.open(
          Media(
            state.selectedSource!.url,
            httpHeaders: state.selectedSource!.headers ?? {},
            start: _latestPosition,
          ),
          play: true,
        );
        emit(state.copyWith(
          isBuffering: false,
          isPlaying: true,
        ));
        _resetHideControlsTimer();
      } catch (e) {
        debugPrint('Error resuming local player after cast disconnect: $e');
      }
    }
  }

  Future<void> _onInitializePlayer(
    InitializePlayer event,
    Emitter<PlayerState> emit,
  ) async {
    _movie = event.movie;
    _seasonIndex = event.seasonIndex;
    _episodeIndex = event.episodeIndex;
    _initialSourceIndex = event.initialSourceIndex;
    _startFromBeginning = event.startFromBeginning;
    _restartApplied = false;
    _lastAutoMarkedEpisode = null;

    // Start platform audio-service setup while video sources are being loaded;
    // it is awaited again just before playback starts if the setup is pending.
    unawaited(_mediaService.init());
    await _initMediaKit();
    _attachCastListeners();

    const options = PipOptions(
      autoEnterEnabled: true,
      aspectRatioX: 16,
      aspectRatioY: 9,
      sourceRectHintLeft: 0,
      sourceRectHintTop: 0,
      sourceRectHintRight: 1080,
      sourceRectHintBottom: 720,
      sourceContentView: 0,
      contentView: 0,
      preferredContentWidth: 480,
      preferredContentHeight: 270,
      controlStyle: 2,
    );

    try {
      await state.pipFramework.setup(options);
      await state.pipFramework
          .registerStateChangedObserver(PipStateChangedObserver(
        onPipStateChanged: (pipState, error) {
          switch (pipState) {
            case PipState.pipStateStarted:
              emit(state.copyWith(isOverlayVisible: false));
              _hideControlsTimer?.cancel();
              break;
            default:
              break;
          }
        },
      ));
    } catch (_) {}

    emit(state.copyWith(
      isLoading: true,
      errorMessage: null,
    ));

    add(const LoadVideoSources());
  }

  Future<void> _onLoadVideoSources(
    LoadVideoSources event,
    Emitter<PlayerState> emit,
  ) async {
    if (_movie == null) return;

    emit(state.copyWith(
      isLoading: true,
      errorMessage: null,
    ));

    try {
      MovieDetailsModel movieDetails;

      if (_seasonIndex != null && _episodeIndex != null) {
        final episodes = <EpisodeModel>[];
        final combinedSeasons = _movie!.seasons;
        final targetSeason = (combinedSeasons != null &&
                _seasonIndex! < combinedSeasons.length)
            ? combinedSeasons[_seasonIndex!]
            : null;
        final targetEpisode = (targetSeason != null &&
                _episodeIndex! < targetSeason.episodes.length)
            ? targetSeason.episodes[_episodeIndex!]
            : null;

        for (final service in _movie!.services) {
          final movieRepository = _movieRepositories[service.service];
          if (movieRepository == null) continue;
          final svcSeasons = service.seasons;
          if (svcSeasons == null || svcSeasons.isEmpty) continue;

          SeasonModel? season;
          if (targetSeason != null) {
            for (final s in svcSeasons) {
              if (s.number == targetSeason.number) {
                season = s;
                break;
              }
            }
          }
          season ??= (_seasonIndex! < svcSeasons.length)
              ? svcSeasons[_seasonIndex!]
              : null;
          if (season == null || season.episodes.isEmpty) continue;

          EpisodeModel? episode;
          if (targetEpisode != null) {
            for (final e in season.episodes) {
              if (e.number == targetEpisode.number) {
                episode = e;
                break;
              }
            }
          }
          episode ??= (_episodeIndex! < season.episodes.length)
              ? season.episodes[_episodeIndex!]
              : null;
          if (episode == null) continue;

          if (episode.videoUrls != null && episode.videoUrls!.isNotEmpty) {
            episodes.add(episode);
          } else {
            try {
              final episodeWithHosts =
                  await movieRepository.getEpisodeHosts(episode);
              episodes.add(episodeWithHosts);
            } catch (e) {
              debugPrint('Error loading episode hosts (${service.service}): $e');
            }
          }
        }

        final tempModel = MovieDetailsModel(
          services: [
            ServiceMovieDetailsModel(
                service: SupportedService.values.first,
                url: '',
                title: '',
                description: '',
                imageUrl: '',
                isSeries: true,
                videoUrls:
                    episodes.expand((e) => e.videoUrls!).toList()),
          ],
          filmwebInfo: _movie!.filmwebInfo,
        );

        movieDetails = await _videoSourceRepository.scrapeVideoUrls(tempModel);
      } else {
        movieDetails = _movie!;
        if (movieDetails.directUrls == null ||
            movieDetails.directUrls!.isEmpty) {
          movieDetails = await _videoSourceRepository.scrapeVideoUrls(_movie!);
        }
      }

      if (movieDetails.directUrls != null &&
          movieDetails.directUrls!.isNotEmpty) {
        final sources = movieDetails.directUrls!;
        final idx = (_initialSourceIndex != null &&
                _initialSourceIndex! >= 0 &&
                _initialSourceIndex! < sources.length)
            ? _initialSourceIndex!
            : 0;
        final selectedSource = sources[idx];

        emit(state.copyWith(
          videoSources: sources,
          selectedSource: selectedSource,
          isLoading: false,
        ));

        add(InitializeVideoPlayer(source: selectedSource));
      } else {
        // Distinguish "the site returned no links at all" from
        // "links exist but neither Dart nor the Python resolver could
        // resolve them" – the next screenshot of this message tells
        // us exactly which branch failed.
        final videoLinks = movieDetails.videoUrls ?? const <HostLink>[];
        final linkCount = videoLinks.length;
        final linkHosts = videoLinks
            .map((link) => Uri.tryParse(link.url)?.host)
            .whereType<String>()
            .where((host) => host.isNotEmpty)
            .toSet()
            .join(', ');
        final hostsLabel = linkHosts.isEmpty ? '' : ' ($linkHosts)';
        emit(state.copyWith(
          isLoading: false,
          errorMessage: linkCount == 0
              ? 'Brak linków na stronie – tytuł bez źródeł'
              : 'Znaleziono $linkCount linków$hostsLabel, lecz nie udało się ich rozwiązać',
        ));
      }
    } catch (e) {
      emit(state.copyWith(
        isLoading: false,
        errorMessage: 'Wystąpił błąd: $e',
      ));
    }
  }

  Future<void> _onInitializeVideoPlayer(
    InitializeVideoPlayer event,
    Emitter<PlayerState> emit,
  ) async {
    emit(state.copyWith(
      selectedSource: event.source,
      displayState: 'Przygotowywanie odtwarzacza...',
      isBuffering: true,
    ));

    _attachCastListeners();

    try {
      await _mediaService.init();
      if (_audioSession == null) {
        _audioSession = await AudioSession.instance;
        await _audioSession!.configure(const AudioSessionConfiguration.music());
      }
    } catch (e) {
      debugPrint('Error initializing audio session: $e');
    }

    try {
      final Map<String, String> headers = event.source.headers ?? {};

      int? watchedPosition;
      if (_startFromBeginning) {
        watchedPosition = 0;
      } else if (_seasonIndex != null &&
          _episodeIndex != null &&
          _movie!.seasons != null &&
          _seasonIndex! >= 0 &&
          _episodeIndex! >= 0 &&
          _seasonIndex! < _movie!.seasons!.length &&
          _episodeIndex! < _movie!.seasons![_seasonIndex!].episodes.length) {
        final season = _movie!.seasons![_seasonIndex!];
        final episode = season.episodes[_episodeIndex!];
        final watchedEpisode = watchedService.getByEpisode(
          _movie!,
          episode,
          seasonNumber: season.number,
        );
        watchedPosition = watchedEpisode?.watchedTime;
      } else {
        final watchedMovie = watchedService.getByMovie(_movie!);
        watchedPosition = watchedMovie?.watchedTime;
      }
      _latestPosition = Duration(seconds: watchedPosition ?? 0);

      debugPrint('[PlayerBloc] Opening media: ${event.source.url}');

      Future.delayed(const Duration(seconds: 6), () {
        if (!isClosed && state.isBuffering) {
          add(const UpdateBufferingState(isBuffering: false));
        }
      });

      if (event.source.host.contains('(Web)')) {
        _localMediaOpened = false;
        await _player.stop();
        emit(state.copyWith(
          isBuffering: false,
          isPlaying: true,
          selectedSource: event.source,
          displayState: '',
        ));
        _applyStartFromBeginningProgress();
        _resetHideControlsTimer();
        return;
      }

      if (_isCastConnected) {
        _localMediaOpened = false;
        try {
          await _player.pause();
        } catch (_) {}
        String? deviceName;
        try {
          deviceName = await _castChannel.invokeMethod<String>('getDeviceName');
        } catch (_) {}
        emit(state.copyWith(
          isCasting: true,
          castDeviceName: deviceName,
          selectedSource: event.source,
          displayState: 'Przesyłanie na TV...',
        ));
        _applyStartFromBeginningProgress();
        add(const CastVideo());
        return;
      }

      _localMediaOpened = true;
      await _player.open(
        Media(
          event.source.url,
          httpHeaders: headers,
          start: Duration(seconds: watchedPosition ?? 0),
        ),
        play: true,
      );

      emit(state.copyWith(
        isBuffering: false,
        isPlaying: true,
        isCasting: false,
        selectedSource: event.source,
        displayState: '',
      ));
      _applyStartFromBeginningProgress();
      _resetHideControlsTimer();
    } catch (e) {
      emit(state.copyWith(
        isBuffering: false,
        errorMessage: 'Błąd inicjalizacji odtwarzacza: $e',
      ));
    }
  }

  Future<void> _onPlayPause(
    PlayPause event,
    Emitter<PlayerState> emit,
  ) async {
    if (state.isCasting || _isCastConnected) {
      final rmc = state.castFramework.castContext.sessionManager.remoteMediaClient;
      final nextPlaying = !state.isPlaying;
      try {
        if (nextPlaying) {
          rmc.play();
        } else {
          rmc.pause();
        }
      } catch (e) {
        debugPrint('Cast play/pause error: $e');
      }
      emit(state.copyWith(isPlaying: nextPlaying));
      _saveWatchedProgress();
      if (state.isOverlayVisible) {
        _resetHideControlsTimer();
      }
      return;
    }

    _audioSession?.setActive(!state.isPlaying);
    _player.playOrPause();
    _saveWatchedProgress();
    if (state.isOverlayVisible) {
      _resetHideControlsTimer();
    }
  }

  Future<void> _onSeekTo(
    SeekTo event,
    Emitter<PlayerState> emit,
  ) async {
    final position = Duration(
      milliseconds: (event.position * state.duration.inMilliseconds).round(),
    );
    _latestPosition = position;
    _lastEmittedSecond = position.inSeconds;

    if (state.isCasting || _isCastConnected) {
      try {
        await _castChannel.invokeMethod('seek', {
          'positionMs': position.inMilliseconds,
        });
      } catch (e) {
        debugPrint('Cast seek error: $e');
      }
      emit(state.copyWith(position: position));
      _saveWatchedProgress(position.inSeconds);
      return;
    }

    _player.seek(position);
    emit(state.copyWith(position: position));
    _saveWatchedProgress(position.inSeconds);
    _updateNotification();
  }

  Future<void> _onSeekWithDirection(
    SeekWithDirection event,
    Emitter<PlayerState> emit,
  ) async {
    final direction =
        event.isForward ? SeekDirection.forward : SeekDirection.backward;

    int newPositionSeconds = _latestPosition.inSeconds;
    if (direction == SeekDirection.backward) {
      newPositionSeconds = max(0, newPositionSeconds - 10);
    } else {
      final maxDur = state.duration.inSeconds;
      newPositionSeconds =
          maxDur > 0 ? min(newPositionSeconds + 10, maxDur) : newPositionSeconds + 10;
    }

    final newPos = Duration(seconds: newPositionSeconds);
    _latestPosition = newPos;
    _lastEmittedSecond = newPositionSeconds;

    emit(state.copyWith(
      seekDirection: direction,
      isSeeking: true,
      isOverlayVisible: false,
      position: newPos,
    ));

    _seekingTimer?.cancel();
    _seekingTimer = Timer(const Duration(milliseconds: 400), () {
      add(const HideSeekingIndicator());
    });

    if (state.isCasting || _isCastConnected) {
      try {
        await _castChannel.invokeMethod('seek', {
          'positionMs': newPos.inMilliseconds,
        });
      } catch (e) {
        debugPrint('Cast seek error: $e');
      }
      _saveWatchedProgress(newPositionSeconds);
      return;
    }

    _player.seek(newPos);
    _saveWatchedProgress(newPositionSeconds);
    _updateNotification();
  }

  Future<void> _onChangeVideoSource(
    ChangeVideoSource event,
    Emitter<PlayerState> emit,
  ) async {
    emit(state.copyWith(selectedSource: event.source));
    add(InitializeVideoPlayer(source: event.source));
  }

  Future<void> _onChangePlaybackRate(
    ChangePlaybackRate event,
    Emitter<PlayerState> emit,
  ) async {
    if (state.isCasting || _isCastConnected) return;
    final rate = event.rate.clamp(0.5, 2.0).toDouble();
    try {
      await _player.setRate(rate);
      emit(state.copyWith(playbackRate: rate));
      _resetHideControlsTimer();
    } catch (error) {
      debugPrint('Unable to change playback speed: $error');
    }
  }

  Future<void> _onToggleControlsVisibility(
    ToggleControlsVisibility event,
    Emitter<PlayerState> emit,
  ) async {
    if (state.isOverlayVisible) {
      emit(state.copyWith(isOverlayVisible: false));
      _hideControlsTimer?.cancel();
    } else {
      emit(state.copyWith(
        isOverlayVisible: true,
        position: _latestPosition,
      ));
      _resetHideControlsTimer();
    }
  }

  Future<void> _onShowControls(
    ShowControls event,
    Emitter<PlayerState> emit,
  ) async {
    if (!state.isOverlayVisible) {
      emit(state.copyWith(
        isOverlayVisible: true,
        position: _latestPosition,
      ));
    }
    _resetHideControlsTimer();
  }

  Future<void> _onHideControls(
    HideControls event,
    Emitter<PlayerState> emit,
  ) async {
    if (state.isOverlayVisible) {
      emit(state.copyWith(isOverlayVisible: false));
    }
  }

  Future<void> _onHideSeekingIndicator(
    HideSeekingIndicator event,
    Emitter<PlayerState> emit,
  ) async {
    emit(state.copyWith(isSeeking: false));
  }

  Future<void> _onUpdatePosition(
    UpdatePosition event,
    Emitter<PlayerState> emit,
  ) async {
    _latestPosition = event.position;
    _markFollowedEpisodeSeenIfComplete(event.position);
    final curSec = event.position.inSeconds;
    if (curSec > 0 && (curSec - _lastSavedSecond).abs() >= 180) {
      _lastSavedSecond = curSec;
      _saveWatchedProgress(curSec);
    }
    if (state.isOverlayVisible) {
      emit(state.copyWith(position: event.position));
    }
  }

  Future<void> _onUpdateDuration(
    UpdateDuration event,
    Emitter<PlayerState> emit,
  ) async {
    emit(state.copyWith(duration: event.duration));
    if (event.duration.inSeconds == 0) {
      return;
    }

    if (!_mediaItemAdded && _movie != null) {
      _mediaItemAdded = true;
      final poster = MovieModel.normalizePosterUrl(_movie!.imageUrl);
      _mediaService.audioHandler.add(MediaItem(
        id: _movie!.title,
        title: _movie!.title,
        artUri: poster.startsWith('http') ? Uri.tryParse(poster) : null,
        duration: state.duration,
      ));
      _updateNotification();
    }
  }

  Future<void> _onUpdatePlayingState(
    UpdatePlayingState event,
    Emitter<PlayerState> emit,
  ) async {
    emit(state.copyWith(isPlaying: event.isPlaying));
    if (event.isPlaying) {
      _resetHideControlsTimer();
    } else {
      _hideControlsTimer?.cancel();
      _debounceHideControlsTimer?.cancel();
      if (!state.isOverlayVisible) {
        emit(state.copyWith(
          isOverlayVisible: true,
          position: _latestPosition,
        ));
      }
    }
    _updateNotification();
  }

  Future<void> _onUpdateBufferingState(
    UpdateBufferingState event,
    Emitter<PlayerState> emit,
  ) async {
    if (event.isBuffering) {
      emit(state.copyWith(isBuffering: true));
    } else {
      emit(state.copyWith(
        isBuffering: false,
        displayState: '',
      ));
    }
  }

  Future<void> _onPlayerError(
    PlayerError event,
    Emitter<PlayerState> emit,
  ) async {
    emit(state.copyWith(
      isBuffering: false,
      errorMessage: event.message,
    ));
  }

  Future<void> _onDisposePlayer(
    DisposePlayer event,
    Emitter<PlayerState> emit,
  ) async {
    if (isClosed) return;
    try {
      _audioSession?.setActive(false);
    } catch (_) {}
    try {
      _mediaService.audioHandler.playbackState.add(PlaybackState(
        playing: false,
      ));
    } catch (_) {}
    _saveWatchedProgress(null, true);
    try {
      state.pipFramework.dispose().catchError((_) {});
    } catch (_) {}
    _disposeMediaKit();
    _hideControlsTimer?.cancel();
    _seekingTimer?.cancel();
    _debounceHideControlsTimer?.cancel();
    _bufferingDebounceTimer?.cancel();
  }

  void _resetHideControlsTimer() {
    _debounceHideControlsTimer?.cancel();
    _bufferingDebounceTimer?.cancel();
    _debounceHideControlsTimer = Timer(const Duration(milliseconds: 500), () {
      _hideControlsTimer?.cancel();
      _hideControlsTimer = Timer(const Duration(seconds: 3), () {
        if (!isClosed && state.isPlaying) {
          add(const HideControls());
        }
      });
    });
  }

  Future<void> _onToggleImmersiveMode(
    ToggleImmersiveMode event,
    Emitter<PlayerState> emit,
  ) async {
    final currentFullscreen = _pendingFullscreenState ?? state.isImersive;
    final isFullscreen = !currentFullscreen;
    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    if (isWindows) {
      _pendingFullscreenState = isFullscreen;
      try {
        await _windowChannel.invokeMethod<void>(
          'setFullscreen',
          {'fullscreen': isFullscreen},
        );
      } catch (error) {
        if (_pendingFullscreenState == isFullscreen) {
          _pendingFullscreenState = null;
        }
        debugPrint('Unable to change Windows fullscreen mode: $error');
        return;
      }
    }
    emit(state.copyWith(isImersive: isFullscreen));
    if (isWindows && _pendingFullscreenState == isFullscreen) {
      _pendingFullscreenState = null;
    }
  }

  VideoController get controller => _controller;

  void setVolume(double normalizedVolume) {
    try {
      final vol = (normalizedVolume.clamp(0.0, 1.0)) * 100.0;
      _player.setVolume(vol);
    } catch (_) {}
  }

  Future<void> _onCastVideo(CastVideo event, Emitter<PlayerState> emit) async {
    if (!_isCastConnected) return;

    final source = state.selectedSource;
    if (source == null) {
      emit(state.copyWith(
        errorMessage: 'Nie wybrano źródła wideo do przesłania.',
      ));
      return;
    }

    if (source.host.contains('(Web)')) {
      emit(state.copyWith(
        errorMessage:
            'To źródło otwarto w trybie Web. Wybierz natywne źródło z listy (np. Voe, Streamtape, Vidoza), aby przesłać na TV.',
      ));
      return;
    }

    try {
      await _player.pause();
    } catch (_) {}

    final castUrl = await _castProxyService.registerStream(
      url: source.url,
      headers: source.headers,
    );

    String? deviceName = state.castDeviceName;
    if (deviceName == null || deviceName.isEmpty) {
      try {
        deviceName = await _castChannel.invokeMethod<String>('getDeviceName');
      } catch (_) {}
    }

    final posterUrl = MovieModel.normalizePosterUrl(_movie?.imageUrl ?? '');
    final webImages = posterUrl.startsWith('http')
        ? <WebImage>[WebImage(url: posterUrl)]
        : <WebImage>[];

    final isHls = source.url.toLowerCase().contains('.m3u8');
    final durationMs =
        state.duration.inMilliseconds > 0 ? state.duration.inMilliseconds : -1;

    try {
      state.castFramework.castContext.sessionManager.remoteMediaClient.load(
        MediaLoadRequestData(
          currentTime: _latestPosition.inMilliseconds,
          shouldAutoplay: true,
          mediaInfo: MediaInfo(
            streamDuration: durationMs,
            streamType: StreamType.buffered,
            contentType: isHls ? 'application/x-mpegurl' : 'video/mp4',
            contentId: castUrl,
            customDataAsJson: '{}',
            mediaMetadata: MediaMetadata(
              mediaType: _movie?.isSeries == true
                  ? MediaType.tvShow
                  : MediaType.movie,
              strings: (_movie != null &&
                      _movie!.isSeries &&
                      _seasonIndex != null &&
                      _episodeIndex != null)
                  ? {
                      MediaMetadataKey.title.name: _movie!
                          .seasons![_seasonIndex!]
                          .episodes[_episodeIndex!]
                          .title,
                      MediaMetadataKey.subtitle.name: _movie!.title,
                    }
                  : {MediaMetadataKey.title.name: _movie?.title ?? 'PureVideo'},
              webImages: webImages,
            ),
          ),
        ),
      );

      emit(state.copyWith(
        isCasting: true,
        castDeviceName: deviceName,
        isBuffering: false,
        isPlaying: true,
        displayState: '',
      ));
      _resetHideControlsTimer();
    } catch (e) {
      debugPrint('Error loading media on Cast: $e');
      emit(state.copyWith(
        errorMessage: 'Nie udało się wysłać wideo na TV: $e',
      ));
    }
  }

  void _updateNotification() {
    try {
      _mediaService.audioHandler.playbackState.add(PlaybackState(
        playing: state.isPlaying,
        updatePosition: _latestPosition,
        processingState: state.isBuffering
            ? AudioProcessingState.buffering
            : AudioProcessingState.ready,
        bufferedPosition: state.duration,
      ));
    } catch (_) {}
  }
}
