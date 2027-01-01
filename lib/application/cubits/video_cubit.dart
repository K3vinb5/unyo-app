// External dependencies
import 'package:awesome_snackbar_content/awesome_snackbar_content.dart';
import 'package:cast/cast.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:unyo_lib/jmodels/jsepisode.dart';
import 'package:unyo_lib/jmodels/jvideo.dart';
import 'package:logger/logger.dart';
import 'dart:async';

// Internal dependencies
import 'package:unyo/application/cubits/effect_mixin.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/video_state.dart';

import 'package:unyo/core/notification/anime_notifier.dart';
import 'package:unyo/core/notification/episode_info_notifier.dart';
import 'package:unyo/core/notification/episodes_notifier.dart';
import 'package:unyo/core/notification/extension_notifier.dart';
import 'package:unyo/core/notification/media_list_entry_notifier.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/notification/video_info_notifier.dart';
import 'package:unyo/core/services/api/dto/aniskip/aniskip_times_entity.dart';
import 'package:unyo/core/services/api/http/api_response.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/media/playback_session.dart';
import 'package:unyo/core/enums/video_display_mode.dart';
import 'package:unyo/core/services/video/skip_window.dart';
import 'package:unyo/core/services/video/video_display_mode_store.dart';
import 'package:unyo/core/services/video/video_service.dart';
import 'package:unyo/domain/utils/episode_index.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';
import 'package:unyo/core/services/media/media_link_exception.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/episode_info.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/extension/video.dart' as ext;
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/domain/entities/media/video_info.dart';
import 'package:unyo/presentation/dialogs/warning_dialog.dart';

class VideoCubit extends Cubit<VideoState> with EffectMixin<VideoState> {

  // Repositories
  final ExtensionRepositoryAniyomi _extensionRepositoryAniyomi;
  final AnimeRepository _animeRepository;

  /// Per-user persistence for the video display mode (WP #114).
  final VideoDisplayModeStore _videoDisplayModeStore;
  final VideoService Function(VideoInfo videoInfo, num episodeNumber)? _videoServiceFactory;
  final Future<List<ext.Video>> Function(Extension?, JSEpisode?)? _videoListLoader;
  final PlaybackSession Function()? _playbackSessionFactory;
  final Future<List<CastDevice>> Function()? _castDevicesLoader;

  // Notifiers / Subscriptions
  final UserNotifier _loggedUserNotifier;
  final VideoInfoNotifier _videoInfoNotifier;
  final AnimeNotifier _selectedAnimeNotifier;
  final EpisodesInfoNotifier _episodesInfoNotifier;
  final MediaListEntryNotifier _mediaListEntryNotifier;
  final ExtensionNotifier _selectedExtensionNotifier;
  final EpisodesNotifier _selectedEpisodesNotifier;
  final ReloadNotifier _reloadNotifier;
  late StreamSubscription<User> _loggedUserSubscription;
  late StreamSubscription<VideoInfo> _videoInfoSubscription;
  late StreamSubscription<Anime> _selectedAnimeSubscription;
  late StreamSubscription<List<EpisodeInfo>> _episodeInfoSubscription;
  late StreamSubscription<MediaListEntry> _mediaListEntrySubscription;
  late StreamSubscription<Extension> _selectedExtensionSubscription;
  late StreamSubscription<List<JSEpisode>> _selectedEpisodesSubscription;

  // Services
  late VideoService _videoService;
  final Logger _logger = sl<Logger>();
  final HttpService _httpService = sl<HttpService>();

  // Others
  bool _videoServiceInitialized = false;
  Timer? _videoReadyTimer;
  Timer? _updateMediaEntryTimer;

  // OS media integration (MPRIS / Now Playing). One session for the whole
  // screen lifetime; the player lifetime stays with VideoService.
  PlaybackSession? _playbackSession;
  StreamSubscription<PlaybackSnapshot>? _playbackSnapshotSubscription;
  Duration? _publishedDuration;

  VideoCubit(
    this._loggedUserNotifier,
    this._videoInfoNotifier,
    this._selectedAnimeNotifier,
    this._episodesInfoNotifier,
    this._mediaListEntryNotifier,
    this._selectedExtensionNotifier,
    this._selectedEpisodesNotifier,
    this._extensionRepositoryAniyomi,
    this._animeRepository,
    this._reloadNotifier,
    this._videoDisplayModeStore, {
    @visibleForTesting VideoService Function(VideoInfo videoInfo, num episodeNumber)? videoServiceFactory,
    @visibleForTesting Future<List<ext.Video>> Function(Extension?, JSEpisode?)? videoListLoader,
    @visibleForTesting PlaybackSession Function()? playbackSessionFactory,
    @visibleForTesting Future<List<CastDevice>> Function()? castDevicesLoader,
  }) : _videoServiceFactory = videoServiceFactory,
       _videoListLoader = videoListLoader,
       _playbackSessionFactory = playbackSessionFactory,
       _castDevicesLoader = castDevicesLoader,
       super(
        VideoState(
          loggedUser: UserModel.empty(),
          videoInfo: VideoInfoModel.empty(),
          selectedAnime: AnimeModel.empty(),
          selectedExtension: ExtensionModel.empty(),
          extensionEpisodeResults: [],
          episodesInfo: [],
          episodesLoaded: false,
          mediaListEntry: MediaListEntryModel.empty(),
          availableCastDevices: [],
          openingSkipTimes: AniskipTimesResults(),
          endingSkipTimes: AniskipTimesResults(),
          isLoading: true,
        ),
      ) {
    _init();
  }

  @override
  VideoState copyStateWithEffects(VideoState state, List<AppEffect> effects) {
    return state.copyWith(effects: effects);
  }

  @override
  Logger get logger => _logger;

  VideoService get videoService => _videoService;

  @override
  Future<void> close() {
    _playbackSnapshotSubscription?.cancel();
    _playbackSnapshotSubscription = null;
    _playbackSession?.deactivate();
    _playbackSession = null;
    if (_videoServiceInitialized) {
      _videoService.setPreventSleep(false);
      _videoService.dispose();
    }
    _loggedUserSubscription.cancel();
    _selectedAnimeSubscription.cancel();
    _episodeInfoSubscription.cancel();
    _mediaListEntrySubscription.cancel();
    _selectedExtensionSubscription.cancel();
    _selectedEpisodesSubscription.cancel();
    _videoReadyTimer?.cancel();
    _updateMediaEntryTimer?.cancel();
    _logger.d("VideoCubit closed and subscriptions cancelled.");
    return super.close();
  }

  void _init() {
    _loggedUserSubscription = _loggedUserNotifier.userStream.listen((loggedUser) {
      // The display mode is a per-user setting: seed it from whoever is logged
      // in (default Fit for a new user) so the button's icon is derived, never
      // mirrored in widget state.
      emit(state.copyWith(
        loggedUser: loggedUser,
        videoDisplayMode: loggedUser.settings.videoDisplayMode,
      ));
    });
    _videoInfoSubscription = _videoInfoNotifier.videoInfoStream.listen((videoInfo) {
      _initializeVideoService(videoInfo);
      _videoInfoSubscription.cancel();
      _initVideoMetadata(videoInfo);
    });
    _selectedAnimeSubscription = _selectedAnimeNotifier.animeStream.listen((selectedAnime) {
      emit(state.copyWith(selectedAnime: selectedAnime));
    });
    _episodeInfoSubscription = _episodesInfoNotifier.episodeInfoStream.listen((episodesInfo) {
      emit(state.copyWith(episodesInfo: episodesInfo, episodesLoaded: true));
    });
    _mediaListEntrySubscription = _mediaListEntryNotifier.mediaListEntryStream.listen((mediaListEntry) {
      emit(state.copyWith(mediaListEntry: mediaListEntry));
    });
    _selectedExtensionSubscription = _selectedExtensionNotifier.extensionStream.listen((selectedExtension) {
      emit(state.copyWith(selectedExtension: selectedExtension));
    });
    _selectedEpisodesSubscription = _selectedEpisodesNotifier.episodesStream.listen((
      extensionEpisodeResults,
    ) {
      emit(state.copyWith(extensionEpisodeResults: extensionEpisodeResults));
    });
    _getAvailableCastDevices();
  }

  void _initVideoMetadata(VideoInfo videoInfo) {
    Future.delayed(const Duration(seconds: 1), () => _getAniskipSkipTimes(state.selectedAnime, videoInfo));
    _triggerUserMediaEntryUpdate();
  }

  void _initializeVideoService(VideoInfo videoInfo) {
    if (_videoServiceInitialized) {
      _videoService.dispose();
      _logger.d("Previous VideoService disposed.");
    }
    final num episodeNumber = episodeNumberOf(videoInfo);
    _videoService = _videoServiceFactory?.call(videoInfo, episodeNumber) ??
        VideoService(
          video: videoInfo.currentVideo,
          alternativeVideos: videoInfo.alternativeVideos,
          videoIndex: videoInfo.videoIndex,
          episodeIndex: videoInfo.playlistIndex,
          episodeNumber: episodeNumber,
          onErrorCallback: _handleVideoError,
        );
    _videoService.setPreventSleep(true);
    _videoServiceInitialized = true;
    _attachPlaybackSession(videoInfo);
    emit(state.copyWith(videoInfo: videoInfo, isLoading: false));
  }

  /// Wires the OS media session (MPRIS on Linux) to the fresh VideoService.
  Future<void> _attachPlaybackSession(VideoInfo videoInfo) async {
    _playbackSnapshotSubscription?.cancel();
    _playbackSnapshotSubscription = _videoService.playbackEvents.listen((snapshot) {
      final session = _playbackSession;
      if (session == null) return;
      session.publishState(
        status: snapshot.status,
        position: snapshot.position,
        speed: snapshot.speed,
      );
      // The duration is only known once the media is loaded; republish the
      // metadata when it arrives (and again if the episode's duration differs)
      // so mpris:length / Now Playing stay right.
      final duration = _videoService.duration;
      if (duration > Duration.zero && duration != _publishedDuration) {
        _publishPlaybackMetadata(videoInfo, duration: duration);
      }
    });
    if (_playbackSession == null) {
      _playbackSession = (_playbackSessionFactory ?? createPlaybackSession)();
      await _playbackSession!.activate(_VideoPlaybackCommands(this));
    }
    _publishPlaybackMetadata(videoInfo);
  }

  void _publishPlaybackMetadata(VideoInfo videoInfo, {Duration? duration}) {
    final session = _playbackSession;
    if (session == null) return;
    final animeTitle = state.selectedAnime.title.userPreferred;
    final num episode = episodeNumberOf(videoInfo);
    final cover = state.selectedAnime.coverImage;
    _publishedDuration = duration;
    session.publishMetadata(
      PlaybackMetadata(
        id: 'unyo-${state.selectedAnime.id}-ep$episode',
        title: 'Episode $episode',
        artist: animeTitle,
        album: animeTitle,
        artUri: cover.isEmpty ? null : Uri.tryParse(cover),
        duration: duration,
      ),
    );
  }

  /// Episode number shown and saved as progress for [videoInfo]. The extension
  /// list may hold extras, so the position in it is not always the number.
  num episodeNumberOf(VideoInfo videoInfo) => EpisodeIndex.episodeNumberAt(
        state.extensionEpisodeResults
            .map((JSEpisode episode) => episode.getEpisode_number())
            .toList(growable: false),
        videoInfo.playlistIndex,
        knownEpisodeCount: EpisodeIndex.knownCount(
          totalEpisodes: state.selectedAnime.episodes,
          nextAiringEpisode: state.selectedAnime.nextAiringEpisode.episode,
        ),
      );

  int? get _knownEpisodeCount => EpisodeIndex.knownCount(
        totalEpisodes: state.selectedAnime.episodes,
        nextAiringEpisode: state.selectedAnime.nextAiringEpisode.episode,
      );

  /// The playlist index of the next distinct episode number, skipping other
  /// dubs of the same episode.
  int? get nextEpisodePlaylistIndex => EpisodeIndex.adjacentEpisodeIndex(
        state.extensionEpisodeResults,
        state.videoInfo.playlistIndex,
        knownEpisodeCount: _knownEpisodeCount,
        forward: true,
      );

  /// The playlist index of the previous distinct episode number.
  int? get previousEpisodePlaylistIndex => EpisodeIndex.adjacentEpisodeIndex(
        state.extensionEpisodeResults,
        state.videoInfo.playlistIndex,
        knownEpisodeCount: _knownEpisodeCount,
        forward: false,
      );

  /// OS "next": advance one episode in the list. MPRIS hardcodes CanGoNext to
  /// true, so the bounds check has to live here.
  Future<void> skipToNextEpisode() async {
    final int? next = nextEpisodePlaylistIndex;
    if (next == null) {
      _logger.d("No next episode (index ${state.videoInfo.playlistIndex} of ${state.extensionEpisodeResults.length})");
      return;
    }
    await navigateToEpisode(next);
  }

  /// OS "previous": go back one episode in the list.
  Future<void> skipToPreviousEpisode() async {
    final int? previous = previousEpisodePlaylistIndex;
    if (previous == null) {
      _logger.d("No previous episode (index ${state.videoInfo.playlistIndex})");
      return;
    }
    await navigateToEpisode(previous);
  }

  /// Shows the same "episode not available" notice as the details screen.
  void showEpisodeNotAvailable() {
    showSnackBarEffect(
      'error_extension_error_title',
      titleArgs: <String, String>{'extension': state.selectedExtension.name},
      messageKey: 'error_only_n_episodes_found',
      messageArgs: <String, String>{'count': '${state.extensionEpisodeResults.length}'},
      contentType: ContentType.warning,
    );
  }

  Future<void> _selectNewEpisode(VideoInfo videoInfo) async {
    _logger.i("Selecting new episode: Index ${videoInfo.playlistIndex}");
    await _videoService.changeVideo(
      video: videoInfo.currentVideo,
      alternativeVideos: videoInfo.alternativeVideos,
      videoIndex: videoInfo.videoIndex,
      episodeIndex: videoInfo.playlistIndex,
      episodeNumber: episodeNumberOf(videoInfo),
    );
    if (isClosed) return;
    emit(state.copyWith(videoInfo: videoInfo));
    // Episode changed: new title + a duration we no longer know -> republish.
    _attachPlaybackSession(videoInfo);
    _initVideoMetadata(videoInfo);
    _logger.i("VideoService updated for new episode.");
  }

  Future<void> _getAniskipSkipTimes(Anime selectedAnime, VideoInfo videoInfo) async {
    if (isClosed) return;
    double formattedDuration = selectedAnime.duration > 0 ? selectedAnime.duration * 60 : 24 * 60;
    ApiResponse<AniskipTimesEntity> aniskipResponse =
      await _httpService.get(
          "${config.aniskiBaseEndpoint}/v2/skip-times/${selectedAnime.idMal}/${episodeNumberOf(videoInfo)}?types=op&types=ed&episodeLength=$formattedDuration",
          fromJson: AniskipTimesEntity.fromJson
      );
    if (isClosed) return;
    if (aniskipResponse.statusCode > 299 || aniskipResponse.data.statusCode > 299) {
    _logger.e("Failed to fetch Aniskip times for malId: ${selectedAnime.idMal}. Status code: ${aniskipResponse.data.statusCode}. Message: ${aniskipResponse.data.message}");
      return;
    }
    final openingSkipTimes = aniskipResponse.data.results.where((skip) => skip.skipType == "op").firstOrNull;
    final endingSkipTimes = aniskipResponse.data.results.where((skip) => skip.skipType == "ed").firstOrNull;
    if (isClosed) return;
    emit(state.copyWith(openingSkipTimes: openingSkipTimes ?? AniskipTimesResults(), endingSkipTimes: endingSkipTimes ?? AniskipTimesResults()));
  }

  String getSkipTimeText() {
    switch (activeSkipWindow(position: _videoService.position, opening: state.openingSkipTimes, ending: state.endingSkipTimes)) {
      case SkipWindowKind.opening:
        return "Skip Opening";
      case SkipWindowKind.ending:
        return "Skip Ending";
      case SkipWindowKind.none:
        return "+ ${state.loggedUser.settings.manualSkipTime.toString()}s";
    }
  }


  void performSkipActin() {
    switch (activeSkipWindow(position: _videoService.position, opening: state.openingSkipTimes, ending: state.endingSkipTimes)) {
      case SkipWindowKind.opening:
        _videoService.seekTo(Duration(seconds: state.openingSkipTimes.interval.endTime.toInt()));
      case SkipWindowKind.ending:
        _videoService.seekTo(Duration(seconds: state.endingSkipTimes.interval.endTime.toInt()));
      case SkipWindowKind.none:
        _videoService.forward(Duration(seconds: state.loggedUser.settings.manualSkipTime));
    }
  }

  /// The skip window the playhead is in, or [SkipWindowKind.none]. The skip pill
  /// uses it to stay on screen while the rest of the bar is auto-hidden.
  SkipWindowKind get activeSkipWindowKind => activeSkipWindow(
        position: _videoService.position,
        opening: state.openingSkipTimes,
        ending: state.endingSkipTimes,
      );

  /// Cycles Fit -> Crop -> Stretch -> Fit (WP #114) and persists the choice for
  /// the logged-in user. The state flips first so the icon updates on the same
  /// frame as the tap.
  Future<void> cycleVideoDisplayMode() async {
    final VideoDisplayMode next = nextVideoDisplayMode(state.videoDisplayMode);
    emit(state.copyWith(videoDisplayMode: next));
    try {
      await _videoDisplayModeStore.save(state.loggedUser, next);
    } catch (e, stackTrace) {
      _logger.w("Failed to persist the video display mode", error: e, stackTrace: stackTrace);
    }
  }

  /// True when the playlist has an episode after the one playing.
  bool get hasNextEpisode => nextEpisodePlaylistIndex != null;

  /// Hides the up-next card for the rest of *this* episode. Moving to another
  /// episode re-arms it (the dismissal is stored per playlist index).
  void dismissUpNextCard() {
    emit(state.copyWith(upNextDismissedPlaylistIndex: state.videoInfo.playlistIndex));
  }

  /// `Dismiss` scoping: the card is hidden only when the dismissal belongs to
  /// the episode that is playing.
  bool get isUpNextDismissed => state.upNextDismissedPlaylistIndex == state.videoInfo.playlistIndex;


  Future<void> _getAvailableCastDevices() async {
    final Future<List<CastDevice>> Function() loader =
        _castDevicesLoader ?? () => CastDiscoveryService().search();
    final List<CastDevice> availableCastDevices = await loader();
    if (isClosed) return;
    emit(state.copyWith(availableCastDevices: availableCastDevices));
  }

  Future<void> _connectAndPlayMediaOnCastDevice(CastDevice device) async {
    final session = await CastSessionManager().startSession(device);

    session.stateStream.listen((castState) {
      if (castState == CastSessionState.connected) {
        _logger.d("Connected to Cast device: ${device.name}");
        showSnackBarEffect(
          'common_cast_connected',
          messageKey: 'common_cast_connected_to',
          messageArgs: <String, String>{'device': device.name},
          contentType: ContentType.success,
        );
      }
    });

    var messageIndex = 0;
    session.messageStream.listen((message) {
      messageIndex += 1;
      _logger.d("Cast message received ($messageIndex): $message");

      // After receiving the initial messages, send the media load command
      if (messageIndex == 2) {
        Future.delayed(const Duration(seconds: 2)).then((_) {
          _sendMediaToCastSession(session);
        });
      }
    });

    // Launch the default media receiver app
    session.sendMessage(CastSession.kNamespaceReceiver, {
      'type': 'LAUNCH',
      'appId': 'CC1AD845', // Google's default media receiver app ID
    });
  }

  void _sendMediaToCastSession(CastSession session) {
    final video = state.videoInfo.currentVideo;
    final anime = state.selectedAnime;
    final num episodeNumber = episodeNumberOf(state.videoInfo);

    // Determine the content type based on the video URL
    final contentType = _getContentType(video.videoUrl);
    final streamType = _getStreamType(video.videoUrl);

    _logger.d("Casting video: ${video.videoUrl} with contentType: $contentType, streamType: $streamType");

    // Build the media message
    final Map<String, dynamic> message = {
      'contentId': video.videoUrl,
      'contentType': contentType,
      'streamType': streamType,
      'metadata': {
        'type': 0,
        'metadataType': 0,
        'title': "${anime.title.userPreferred} - Episode $episodeNumber",
        'images': [
          {'url': anime.coverImage},
        ],
      },
    };

    // Add custom headers if available (for custom receivers that support it)
    // Note: The default media receiver (CC1AD845) has limited header support.
    // For full header support, a custom receiver app may be needed.
    if (video.headers != null && video.headers!.headersMap.isNotEmpty) {
      final headers = video.headers!.headersMap;
      _logger.d("Including custom headers for cast: $headers");

      // Add headers via customData (requires custom receiver support)
      message['customData'] = {'headers': headers};
    }

    session.sendMessage(CastSession.kNamespaceMedia, {
      'type': 'LOAD',
      'autoPlay': true,
      'currentTime': _videoService.position.inSeconds,
      'media': message,
    });

    // Pause local playback when casting
    _videoService.pause();
  }

  String _getContentType(String videoUrl) {
    final lowerUrl = videoUrl.toLowerCase();

    if (lowerUrl.contains('.m3u8') || lowerUrl.contains('m3u8')) {
      return 'application/x-mpegurl';
    } else if (lowerUrl.contains('.mpd')) {
      return 'application/dash+xml';
    } else if (lowerUrl.endsWith('.webm')) {
      return 'video/webm';
    } else if (lowerUrl.endsWith('.mkv')) {
      return 'video/x-matroska';
    } else if (lowerUrl.endsWith('.avi')) {
      return 'video/x-msvideo';
    } else if (lowerUrl.endsWith('.mov')) {
      return 'video/quicktime';
    } else if (lowerUrl.endsWith('.ts')) {
      return 'video/mp2t';
    } else if (lowerUrl.endsWith('.flv')) {
      return 'video/x-flv';
    } else if (lowerUrl.endsWith('.mp3')) {
      return 'audio/mpeg';
    } else if (lowerUrl.endsWith('.aac')) {
      return 'audio/aac';
    } else {
      // Default to mp4 for most video streams
      return 'video/mp4';
    }
  }

  String _getStreamType(String videoUrl) {
    final lowerUrl = videoUrl.toLowerCase();

    // HLS and DASH are typically live/buffered streams
    if (lowerUrl.contains('.m3u8') || lowerUrl.contains('m3u8') || lowerUrl.contains('.mpd')) {
      // Could be LIVE or BUFFERED depending on the stream
      // For VOD content, BUFFERED is more appropriate
      return 'BUFFERED';
    }

    // Regular file-based content
    return 'BUFFERED';
  }

  void navigateBackToAnimeDetailsPage(BuildContext context) {
    _logger.d("Returning to Anime Details Page");
    popRouteEffect(context);
    // The BlocProvider will dispose/close this cubit when the route is popped.
  }

  void castToDevice(CastDevice device) {
    _logger.d("Casting to device: ${device.name}");
    _connectAndPlayMediaOnCastDevice(device);
  }

  void _handleVideoError(String errorTitle) {
    showWidgetDialogEffect(dialog: WarningDialog(width: 500, height: 200, title: errorTitle));
  }

  Future<void> navigateToEpisode(int episodeIndex) async {
    if (episodeIndex < 0 || episodeIndex >= state.extensionEpisodeResults.length) {
      // Rendered rows can outnumber the extension list (extra metadata rows,
      // WP #115); a row without an extension episode has nothing to play.
      _logger.w("Episode index $episodeIndex is outside the extension list (${state.extensionEpisodeResults.length} episodes)");
      return;
    }
    try {
      _logger.i("Navigating to episode index: $episodeIndex");
      _videoService.resetService();
      VideoInfo currentVideoInfo = state.videoInfo;
      List<ext.Video> alternativeVideos = await _getVideosFromSelectedExtension(
        state.selectedExtension,
        state.extensionEpisodeResults[episodeIndex],
      );
      VideoInfo videoInfo = VideoInfoModel(
        currentVideo: alternativeVideos[currentVideoInfo.videoIndex],
        alternativeVideos: alternativeVideos,
        videoIndex: currentVideoInfo.videoIndex,
        playlistIndex: episodeIndex,
      );
      await _selectNewEpisode(videoInfo);
    } catch (e, stackTrace) {
      logger.e("Error navigating to episode $e", stackTrace: stackTrace);
      handleError("Error navigating to episode", stackTrace: stackTrace);
    }
  }

  Future<List<ext.Video>> _getVideosFromSelectedExtension(
    Extension? selectedExtension,
    JSEpisode? selectedJSEpisode,
  ) async {
    if (selectedExtension == null) {
      _logger.w("No extension selected to fetch videos.");
      showSnackBarEffect(
        'error_no_extension_selected',
        messageKey: 'error_select_extension_videos',
        contentType: ContentType.warning,
      );
      return [];
    } else if (selectedJSEpisode == null) {
      _logger.w("No JSEpisode selected to fetch videos.");
      showSnackBarEffect(
        'error_no_episode_selected',
        messageKey: 'error_select_episode_videos',
        contentType: ContentType.warning,
      );
      return [];
    }
    try {
      _logger.i(
        "Fetching Videos Info from extension ${selectedExtension.name} for ${state.selectedAnime.title.userPreferred}",
      );
      final Future<List<ext.Video>> Function(Extension?, JSEpisode?)? loader = _videoListLoader;
      if (loader != null) return await loader(selectedExtension, selectedJSEpisode);
      List<JVideo> videoResults = await _extensionRepositoryAniyomi.getAnimeVideoList(
        selectedJSEpisode,
        selectedExtension,
      );
      if (videoResults.isNotEmpty) {
        return videoResults.map((jVideo) => ext.Video.fromJVideo(jVideo)).toList();
      } else {
        showSnackBarEffect(
          'common_provider_name',
          titleArgs: <String, String>{'name': selectedExtension.name},
          messageKey: 'error_no_video_links_in_extension',
          messageArgs: <String, String>{
            'extension': selectedExtension.name,
            'title': state.selectedAnime.title.userPreferred,
          },
          contentType: ContentType.warning,
        );
        return [];
      }
    } catch (e, stackTrace) {
      handleError("Error fetching Videos Info from selected extension: $e", stackTrace: stackTrace);
      return [];
    }
  }

  void _triggerUserMediaEntryUpdate() {
    _videoReadyTimer?.cancel();
    _updateMediaEntryTimer?.cancel();

    const timeout = Duration(minutes: 1);
    const pollInterval = Duration(milliseconds: 100);
    final startTime = DateTime.now();

    _videoReadyTimer = Timer.periodic(pollInterval, (timer){
      if (_videoService.isVideoReady) {
        _logger.d("Video is ready, triggering media entry update timer.");
        timer.cancel();
        // TODO add a setting for this percentage value
        final updateMediaEntryTriggerDuration = Duration(seconds: (_videoService.duration.inSeconds * 0.8).toInt());
        _updateMediaEntryTimer = Timer.periodic(const Duration(seconds: 30), (updateTimer) async {
          if (_videoService.position >= updateMediaEntryTriggerDuration) {
            markEpisodeAsWatched();
            updateTimer.cancel();
          }
        });
        return;
      }
      if (DateTime.now().difference(startTime) > timeout) {
        timer.cancel();
        _logger.w("Video ready timeout after 1 minute");
      }
    });
  }

  @visibleForTesting
  Future<void> markEpisodeAsWatched() async {
    final num episode = episodeNumberOf(state.videoInfo);
    if (episode < 1 || episode != episode.truncate()) {
      _logger.d("Episode $episode is not a whole list episode; not list progress.");
      return;
    }
    final int watchedThrough = episode.toInt();
    if (watchedThrough < 1) {
      _logger.d("Extras such as a preview are not list progress.");
      return;
    }
    if (state.mediaListEntry.progress >= watchedThrough) {
      _logger.d("Episode $watchedThrough is already marked as watched. No update needed.");
      return;
    }
    _logger.i("Marking episode $watchedThrough as watched in media list.");
    try {
      MediaListEntry desiredMediaListEntry = (state.mediaListEntry as MediaListEntryModel).copyWith(
        progress: watchedThrough,
        status: "Current",
      );
      _logger.i("Updating Media List Entry to $desiredMediaListEntry");
      MediaListEntry savedMediaListEntry = await _animeRepository.updateMediaListEntry(
        desiredMediaListEntry,
        state.selectedAnime,
        state.loggedUser,
      );
      emit(state.copyWith(mediaListEntry: savedMediaListEntry));
      _reloadNotifier.emitReload(ReloadType.videoMediaListEntryUpdated);
      // Watching an episode is a progress-only edit: home shows that progress in
      // Continue Watching, so it has to reload too (WP #110).
      _reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated);
    } on MediaLinkUnresolvedException catch (e, stackTrace) {
      // No verified user-provider entry: the progress write was skipped, so do
      // not claim success either.
      _logger.w("Skipped marking the episode as watched: $e", stackTrace: stackTrace);
      showSnackBarEffect(
        'error_progress_not_saved',
        messageKey: 'error_progress_entry_not_matched',
        contentType: ContentType.warning,
      );
      return;
    } on HttpServerException catch (e, stackTrace) {
      handleError("Error updating Anime Entry:", responseBody: e.message, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      handleError("Error updating Anime Entry: $e", stackTrace: stackTrace);
    }
    showSnackBarEffect(
      'common_episode_marked_complete',
      messageKey: 'common_episode_marked_complete_message',
      contentType: ContentType.success,
    );
  }
}

/// Forwards OS media-control commands (MPRIS on Linux) to the active
/// [VideoService] / episode list. Created and torn down with the cubit.
class _VideoPlaybackCommands implements PlaybackCommandHandler {
  _VideoPlaybackCommands(this._cubit);

  final VideoCubit _cubit;

  VideoService get _service => _cubit.videoService;

  @override
  Future<void> onPlay() async {
    _service.play();
  }

  @override
  Future<void> onPause() async {
    _service.pause();
  }

  @override
  Future<void> onTogglePlayPause() async {
    _service.togglePlay();
  }

  @override
  Future<void> onSeek(Duration position) async {
    _cubit._logger.i("OS media control: seek to $position");
    _service.seekTo(position);
  }

  @override
  Future<void> onStop() async {
    _service.pause();
  }

  @override
  Future<void> onNext() => _cubit.skipToNextEpisode();

  @override
  Future<void> onPrevious() => _cubit.skipToPreviousEpisode();
}
