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
import 'package:unyo/core/services/extensions/extension_check_error.dart';
import 'package:unyo/core/services/api/dto/aniskip/aniskip_times_entity.dart';
import 'package:unyo/core/services/api/http/api_response.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/media/playback_session.dart';
import 'package:unyo/core/enums/video_display_mode.dart';
import 'package:unyo/core/services/video/skip_window.dart';
import 'package:unyo/core/services/video/video_display_mode_store.dart';
import 'package:unyo/core/services/video/video_service.dart';
import 'package:unyo/domain/utils/episode_list.dart';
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
  final VideoService Function(VideoInfo videoInfo, int episodeCount, num episodeNumber, num? extensionNumber)? _videoServiceFactory;
  final Future<List<ext.Video>> Function(Extension?, JSEpisode?)? _videoListLoader;
  final PlaybackSession Function()? _playbackSessionFactory;
  final Future<List<CastDevice>> Function()? _castDevicesLoader;

  /// mDNS cast discovery. Injectable so tests never touch the network.
  final CastDiscoveryService _castDiscoveryService;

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
  late StreamSubscription<EpisodeList> _selectedEpisodesSubscription;

  // Services
  late VideoService _videoService;
  final Logger _logger = sl<Logger>();
  final HttpService _httpService = sl<HttpService>();

  // Others
  bool _videoServiceInitialized = false;
  Timer? _videoReadyTimer;
  Timer? _updateMediaEntryTimer;
  int _episodeNavigationGeneration = 0;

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
    CastDiscoveryService? castDiscoveryService,
    @visibleForTesting VideoService Function(VideoInfo videoInfo, int episodeCount, num episodeNumber, num? extensionNumber)? videoServiceFactory,
    @visibleForTesting Future<List<ext.Video>> Function(Extension?, JSEpisode?)? videoListLoader,
    @visibleForTesting PlaybackSession Function()? playbackSessionFactory,
    @visibleForTesting Future<List<CastDevice>> Function()? castDevicesLoader,
  }) : _castDiscoveryService = castDiscoveryService ?? CastDiscoveryService(),
       _videoServiceFactory = videoServiceFactory,
       _videoListLoader = videoListLoader,
       _playbackSessionFactory = playbackSessionFactory,
       _castDevicesLoader = castDevicesLoader,
       super(
        VideoState(
          loggedUser: UserModel.empty(),
          videoInfo: VideoInfoModel.empty(),
          selectedAnime: AnimeModel.empty(),
          selectedExtension: ExtensionModel.empty(),
          extensionEpisodeResults: EpisodeList.empty,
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

  /// The status to write when the player marks an episode watched. Repeating
  /// stays Repeating for every provider that supports it; every other status
  /// (including an unlisted entry) becomes Current.
  static String statusAfterWatchingEpisode(String currentStatus) {
    final String normalized = currentStatus.toUpperCase().replaceAll(' ', '_');
    return normalized == 'REPEATING' ? 'Repeating' : 'Current';
  }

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
      emit(state.copyWith(
        loggedUser: loggedUser,
        videoDisplayMode: loggedUser.settings.videoDisplayMode,
      ));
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
    _selectedEpisodesSubscription = _selectedEpisodesNotifier.episodesStream.listen((EpisodeList list) {
      emit(state.copyWith(extensionEpisodeResults: list));
    });
    // Subscribe to video info last so list and anime are already present, and
    // read the notifiers' current values as well for a synchronous open.
    _videoInfoSubscription = _videoInfoNotifier.videoInfoStream.listen((videoInfo) {
      final EpisodeList list = _selectedEpisodesNotifier.currentEpisodes;
      final Anime anime = _selectedAnimeNotifier.currentAnime;
      if (state.extensionEpisodeResults != list || state.selectedAnime != anime) {
        emit(state.copyWith(extensionEpisodeResults: list, selectedAnime: anime));
      }
      _initializeVideoService(videoInfo);
      _videoInfoSubscription.cancel();
      _initVideoMetadata(videoInfo);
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
    final EpisodeList list = state.extensionEpisodeResults;
    final int index = videoInfo.playlistIndex;
    final int episodeCount = list.length;
    final num episodeNumber = list.numbering.numberAt(index);
    final num? extensionNumber = list.numbering.extensionNumberAt(index);
    _videoService = _videoServiceFactory?.call(videoInfo, episodeCount, episodeNumber, extensionNumber) ??
        VideoService(
          video: videoInfo.currentVideo,
          alternativeVideos: videoInfo.alternativeVideos,
          videoIndex: videoInfo.videoIndex,
          episodeIndex: index,
          episodeCount: episodeCount,
          isSingleEpisode: list.isSingleEpisode,
          episodeNumber: episodeNumber,
          extensionNumber: extensionNumber,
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
    final String label = episodeLabelOf(videoInfo);
    final cover = state.selectedAnime.coverImage;
    _publishedDuration = duration;
    session.publishMetadata(
      PlaybackMetadata(
        id: 'unyo-${state.selectedAnime.id}-ep$label',
        title: 'Episode $label',
        artist: animeTitle,
        album: animeTitle,
        artUri: cover.isEmpty ? null : Uri.tryParse(cover),
        duration: duration,
      ),
    );
  }

  /// Episode number shown and saved as progress for [videoInfo]. The extension
  /// list may hold extras, so the position in it is not always the number.
  num episodeNumberOf(VideoInfo videoInfo) =>
      state.extensionEpisodeResults.numbering.numberAt(videoInfo.playlistIndex);

  /// Display label for the header and OS media title.
  String episodeLabelOf(VideoInfo videoInfo) =>
      state.extensionEpisodeResults.labelAt(videoInfo.playlistIndex);

  int? get nextEpisodePlaylistIndex =>
      state.extensionEpisodeResults.adjacentTo(state.videoInfo.playlistIndex, forward: true);

  int? get previousEpisodePlaylistIndex =>
      state.extensionEpisodeResults.adjacentTo(state.videoInfo.playlistIndex, forward: false);

  Future<void> skipToNextEpisode() async {
    final int? next = nextEpisodePlaylistIndex;
    if (next == null) {
      _logger.d("No next episode (index ${state.videoInfo.playlistIndex} of ${state.extensionEpisodeResults.length})");
      return;
    }
    await navigateToEpisode(next);
  }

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

  /// The episode that is loading, until the player holds it. It has no servers
  /// while they are being fetched.
  VideoInfo? _pendingVideoInfo;

  /// The servers to choose from: those of the loading episode, if any.
  List<ext.Video> get selectableServers => (_pendingVideoInfo ?? state.videoInfo).alternativeVideos;

  /// Switches the server. While an episode is loading, that episode is started
  /// again with the chosen server, so header and progress stay right.
  Future<void> selectVideoServer(int index) async {
    final VideoInfo? pending = _pendingVideoInfo;
    if (pending == null) return _videoService.swapVideoUrl(index);
    if (index < 0 || index >= pending.alternativeVideos.length) return;
    await _selectNewEpisode(
      VideoInfoModel(
        currentVideo: pending.alternativeVideos[index],
        alternativeVideos: pending.alternativeVideos,
        videoIndex: index,
        playlistIndex: pending.playlistIndex,
      ),
      ++_episodeNavigationGeneration,
    );
  }

  Future<void> _selectNewEpisode(VideoInfo videoInfo, int generation) async {
    _pendingVideoInfo = videoInfo;
    _logger.i("Selecting new episode: Index ${videoInfo.playlistIndex}");
    final EpisodeList list = state.extensionEpisodeResults;
    final int index = videoInfo.playlistIndex;
    final bool changed = await _videoService.changeVideo(
      video: videoInfo.currentVideo,
      alternativeVideos: videoInfo.alternativeVideos,
      videoIndex: videoInfo.videoIndex,
      episodeIndex: index,
      episodeCount: list.length,
      episodeNumber: list.numbering.numberAt(index),
      extensionNumber: list.numbering.extensionNumberAt(index),
      isSingleEpisode: list.isSingleEpisode,
      // Header and player change together, so progress never goes to the episode
      // that was left.
      onMediaSet: () {
        if (isClosed) return;
        _pendingVideoInfo = null;
        emit(state.copyWith(videoInfo: videoInfo));
        _attachPlaybackSession(videoInfo);
        _initVideoMetadata(videoInfo);
        _logger.i("VideoService updated for new episode.");
      },
    );
    if (isClosed || generation != _episodeNavigationGeneration) return;
    if (changed) {
      // Preparing may have used up the time the ready check waits.
      if (!_videoService.isVideoReady) _triggerUserMediaEntryUpdate();
      return;
    }
    // The previous episode is still loaded, so its header stays and its own
    // progress keeps counting.
    _pendingVideoInfo = null;
    _triggerUserMediaEntryUpdate();
  }

  Future<void> _getAniskipSkipTimes(Anime selectedAnime, VideoInfo videoInfo) async {
    if (isClosed) return;
    final num episode = episodeNumberOf(videoInfo);
    if (episode <= 0 || episode != episode.truncate()) return;
    double formattedDuration = selectedAnime.duration > 0 ? selectedAnime.duration * 60 : 24 * 60;
    ApiResponse<AniskipTimesEntity> aniskipResponse =
      await _httpService.get(
          "${config.aniskiBaseEndpoint}/v2/skip-times/${selectedAnime.idMal}/${episode.toInt()}?types=op&types=ed&episodeLength=$formattedDuration",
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
    try {
      List<CastDevice> availableCastDevices = await (_castDevicesLoader ?? _castDiscoveryService.search)();
      if (isClosed) return;
      emit(state.copyWith(availableCastDevices: availableCastDevices));
    } catch (e, stackTrace) {
      _logger.w("Cast discovery unavailable: $e", stackTrace: stackTrace);
    }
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
    final String episodeNumber = episodeLabelOf(state.videoInfo);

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
      _logger.w("Episode index $episodeIndex is outside the extension list (${state.extensionEpisodeResults.length} episodes)");
      return;
    }
    final int generation = ++_episodeNavigationGeneration;
    _pendingVideoInfo = VideoInfoModel(
      currentVideo: state.videoInfo.currentVideo,
      alternativeVideos: const <ext.Video>[],
      videoIndex: 0,
      playlistIndex: episodeIndex,
    );
    _videoReadyTimer?.cancel();
    _updateMediaEntryTimer?.cancel();
    try {
      _logger.i("Navigating to episode index: $episodeIndex");
      _videoService.resetService();
      VideoInfo currentVideoInfo = state.videoInfo;
      List<ext.Video> alternativeVideos = await _getVideosFromSelectedExtension(
        state.selectedExtension,
        state.extensionEpisodeResults[episodeIndex],
      );
      if (isClosed || generation != _episodeNavigationGeneration) return;
      if (alternativeVideos.isEmpty) {
        // The user has been told why.
        await _keepCurrentEpisode(generation);
        return;
      }
      // Another episode may offer fewer servers.
      final int videoIndex = currentVideoInfo.videoIndex.clamp(0, alternativeVideos.length - 1);
      VideoInfo videoInfo = VideoInfoModel(
        currentVideo: alternativeVideos[videoIndex],
        alternativeVideos: alternativeVideos,
        videoIndex: videoIndex,
        playlistIndex: episodeIndex,
      );
      await _selectNewEpisode(videoInfo, generation);
    } catch (e, stackTrace) {
      if (isClosed || generation != _episodeNavigationGeneration) return;
      logger.e("Error navigating to episode $e", stackTrace: stackTrace);
      handleError("Error navigating to episode", stackTrace: stackTrace);
      await _keepCurrentEpisode(generation);
    }
  }

  /// A switch that failed before anything was loaded.
  Future<void> _keepCurrentEpisode(int generation) async {
    _pendingVideoInfo = null;
    _videoService.keepCurrentMedia();
    if (!_videoService.hasMedia) {
      // The first episode was still loading when the other one was chosen.
      await _selectNewEpisode(state.videoInfo, generation);
      return;
    }
    _triggerUserMediaEntryUpdate();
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
      if (isExtensionCheckError(e)) {
        showSnackBarEffect(
          'error_extension_check_title',
          messageKey: 'error_extension_check_message',
          contentType: ContentType.failure,
        );
      } else {
        handleError("Error fetching Videos Info from selected extension: $e", stackTrace: stackTrace);
      }
      return [];
    }
  }

  void _triggerUserMediaEntryUpdate() {
    _videoReadyTimer?.cancel();
    _updateMediaEntryTimer?.cancel();

    const timeout = Duration(minutes: 1);
    const pollInterval = Duration(milliseconds: 100);
    DateTime startTime = DateTime.now();

    _videoReadyTimer = Timer.periodic(pollInterval, (timer){
      // Finding the files of a torrent takes its own time before that.
      if (!_videoService.hasMedia) {
        if (_videoService.hasLoadFailed) {
          timer.cancel();
          return;
        }
        startTime = DateTime.now();
      }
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
    final Anime requestedAnime = state.selectedAnime;
    final int requestedAnimeId = requestedAnime.id;
    final User loggedUser = state.loggedUser;
    final int? watchedThrough = state.extensionEpisodeResults.numbering.progressAt(state.videoInfo.playlistIndex);
    if (watchedThrough == null) {
      _logger.d("Episode at index ${state.videoInfo.playlistIndex} is not list progress.");
      return;
    }
    if (!_mediaListEntryNotifier.currentEntryRead) {
      try {
        _logger.i("List entry was not read; reading it before marking episode $watchedThrough watched");
        final MediaListEntry read = await _animeRepository.getMediaListEntry(
          requestedAnime,
          loggedUser,
          ignoreCache: true,
        );
        if (isClosed || state.selectedAnime.id != requestedAnimeId) {
          _logger.d("Discarding the entry re-read: the title changed or the cubit closed");
          return;
        }
        _mediaListEntryNotifier.updateSelectedMediaListEntry(read, entryRead: true);
        emit(state.copyWith(mediaListEntry: read));
      } catch (e, stackTrace) {
        if (isClosed || state.selectedAnime.id != requestedAnimeId) return;
        _logger.w(
          "Skipped marking the episode as watched: the list entry could not be read: $e",
          stackTrace: stackTrace,
        );
        showSnackBarEffect(
          'error_progress_not_saved',
          messageKey: 'error_progress_entry_not_matched',
          contentType: ContentType.warning,
        );
        return;
      }
    }
    if (isClosed || state.selectedAnime.id != requestedAnimeId) return;
    final MediaListEntry currentEntry = state.mediaListEntry;
    if (currentEntry.progress >= watchedThrough) {
      _logger.d("Episode $watchedThrough is already marked as watched. No update needed.");
      return;
    }
    _logger.i("Marking episode $watchedThrough as watched in media list.");
    try {
      MediaListEntry desiredMediaListEntry = (currentEntry as MediaListEntryModel).copyWith(
        progress: watchedThrough,
        status: VideoCubit.statusAfterWatchingEpisode(currentEntry.status),
      );
      _logger.i("Updating Media List Entry to $desiredMediaListEntry");
      MediaListEntry savedMediaListEntry = await _animeRepository.updateMediaListEntry(
        desiredMediaListEntry,
        requestedAnime,
        loggedUser,
        previousStatus: currentEntry.status,
      );
      // The entry is saved, so the pages reload even if the player was closed or
      // moved on meanwhile; only the player's own state depends on the title.
      if (!isClosed &&
          state.selectedAnime.id == requestedAnimeId &&
          state.mediaListEntry.progress <= savedMediaListEntry.progress) {
        emit(state.copyWith(mediaListEntry: savedMediaListEntry));
        _mediaListEntryNotifier.updateSelectedMediaListEntry(savedMediaListEntry, entryRead: true);
      }
      _reloadNotifier.emitReload(ReloadType.videoMediaListEntryUpdated);
      // Watching an episode is a progress-only edit: home shows that progress in
      // Continue Watching, so it has to reload too (WP #110).
      _reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated);
      if (isClosed) return;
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
      if (isClosed) return;
      handleError("Error updating Anime Entry:", responseBody: e.message, stackTrace: stackTrace);
      return;
    } catch (e, stackTrace) {
      if (isClosed) return;
      handleError("Error updating Anime Entry: $e", stackTrace: stackTrace);
      return;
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
