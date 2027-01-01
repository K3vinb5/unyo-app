// External dependencies
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fvp/mdk.dart' as mdk;
import 'package:logger/logger.dart';

// Internal dependencies
import 'package:unyo/domain/entities/extension/headers.dart' as ext;
import 'package:unyo/domain/entities/extension/track.dart' as ext;
import 'package:unyo/domain/entities/extension/video.dart' as ext;
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/media/playback_session.dart';
import 'package:unyo/core/services/torrent/torrent_file_selector.dart';
import 'package:unyo/core/services/torrent/torrent_service.dart';
import 'package:unyo/core/services/video/video_playback_commands.dart';
import 'package:unyo/domain/entities/torrent/torrent_status.dart';
import 'package:unyo/presentation/widgets/text/text_utils.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

/// What the player loads, with the torrent that serves it.
typedef _ResolvedMedia = ({String url, String? torrentHash});

class VideoService implements VideoPlaybackCommands {
  // Services
  final Logger _logger = sl<Logger>();
  final TorrentService _torrentService = sl<TorrentService>();
  final Set<String> _torrentHashes = {};

  ext.Video _video;
  List<ext.Video> _alternativeVideos;
  int _videoIndex;
  int _episodeIndex; // Position of the episode in the extension list
  int _episodeCount;

  /// Whether the title is known to have one episode, such as a movie.
  bool _isSingleEpisode;
  num _episodeNumber; // The title's episode number
  num? _extensionNumber; // The extension's own number (later seasons)
  int _requestGeneration = 0;

  /// From [resetService] until the next media is set. Status events in between
  /// belong to the media being left and must not start it again.
  bool _isSwitching = false;

  /// Whether the media the player holds has been loaded.
  bool _isMediaLoaded = false;

  /// Whether the media set last has reported that it is loading. An `invalid`
  /// before that belongs to the media it replaced.
  bool _hasMediaStartedLoading = false;

  /// Puts back the episode and server of the media the player holds, after a
  /// request that got as far as the fields but not to the player.
  void Function()? _restoreHeldMedia;

  /// Whether any media has been handed to the player.
  bool get hasMedia => _restoreHeldMedia != null;

  /// Whether the last request ended before the player was given its media.
  bool get hasLoadFailed => _hasLoadFailed;
  bool _hasLoadFailed = false;
  final void Function(String) _onErrorCallback;

  final mdk.Player _player;
  final List<ext.Track> subtitleTracks = [];
  final List<ext.Track> audioTracks = [];
  // Selection is index based. -1 means "none" for subtitles (subtitles off) and
  // "player default / no explicit override" for audio.
  int _subtitleIndex = -1;
  int _audioIndex = -1;
  // Last subtitle track the user explicitly picked, so the captions toggle (`C`)
  // can restore it after turning subtitles off.
  int _lastSubtitleIndex = 0;
  // The user explicitly picked "No subtitles" for the current media, so the
  // auto-selection on load must not turn the first track back on.
  bool _subtitlesDisabledByUser = false;

  late bool _initialFullscreen;
  late bool _isFullscreen;
  bool _isVideoReady = false;
  bool _isBuffering = true;
  bool _isLoading = false;
  bool _isDisposed = false;
  StreamSubscription<({mdk.MediaStatus oldValue, mdk.MediaStatus newValue})>?
  _mediaStatusSubscription;
  StreamSubscription<({mdk.PlaybackState oldValue, mdk.PlaybackState newValue})>? _playbackStateSubscription;

  /// Playback transitions for the OS media session. Broadcasts on
  /// play/pause/seek/speed/buffer changes only — never per tick.
  final StreamController<PlaybackSnapshot> _playbackEvents =
      StreamController<PlaybackSnapshot>.broadcast();
  static const mdk.SeekFlag _seekFlags = mdk.SeekFlag(
    mdk.SeekFlag.fromStart | mdk.SeekFlag.inCache | mdk.SeekFlag.fast,
  );

  /// Playback state as a listenable, refreshed at the end of every
  /// [PlaybackSnapshot] emit — the one place a state change is published.
  ///
  /// The video screen drives its pause-glyph animation and its bar countdown
  /// from this instead of from the widget that raised the change, so a pause
  /// that arrives from *any* path (mouse, keyboard, MPRIS/audio_service, end of
  /// media) animates identically, without those paths knowing a widget exists
  /// (WP #119). Only notifies on an actual flip, never per tick.
  final ValueNotifier<bool> playing = ValueNotifier<bool>(false);

  VideoService({
    required ext.Video video,
    required List<ext.Video> alternativeVideos,
    required int videoIndex,
    required int episodeIndex,
    int? episodeCount,
    bool isSingleEpisode = false,
    num? episodeNumber,
    num? extensionNumber,
    required void Function(String) onErrorCallback,
    @visibleForTesting mdk.Player? player,
  }) : _episodeIndex = episodeIndex,
       _episodeCount = episodeCount ?? 1,
       _isSingleEpisode = isSingleEpisode,
       _episodeNumber = episodeNumber ?? episodeIndex + 1,
       _extensionNumber = extensionNumber,
       _videoIndex = videoIndex,
       _video = video,
       _alternativeVideos = alternativeVideos,
       _onErrorCallback = onErrorCallback,
       _player = player ?? mdk.Player() {
    if (player != null) {
      // Test seam: the caller owns the player, so skip device/media setup and
      // only wire the status stream.
      _initialFullscreen = false;
      _isFullscreen = false;
      _restoreHeldMedia = _captureRequest();
      _listenToMediaStatus();
      return;
    }
    _configureDecoder();
    _configurePlayer();
    _setPlayerHttpHeaders(_video.headers);
    _initAsync();
  }

  void _listenToMediaStatus() {
    _mediaStatusSubscription = _player.onMediaStatus.listen(
      (event) => _onMediaStatusInit(event.oldValue, event.newValue),
    );
    // While a media starts, the player goes playing, paused, playing. The last
    // step can come after the last media status, and without it the controls
    // would take the video for paused and stop updating.
    _playbackStateSubscription = _player.onStateChanged.listen((_) {
      if (!_isDisposed) _emitPlaybackState();
    });
  }

  bool _isStale(int generation) => _isDisposed || generation != _requestGeneration;

  /// Inits asynchronous properties and sets player media
  Future<void> _initAsync() async {
    final int generation = _requestGeneration;
    _initialFullscreen = await windowManager.isFullScreen();
    if (_isDisposed) return;
    _isFullscreen = _initialFullscreen;
    // Also when another episode was chosen meanwhile: this is the only place
    // that attaches the listener.
    _listenToMediaStatus();
    if (_isStale(generation)) return;
    try {
      final _ResolvedMedia media = await _resolveVideoUrl(_video.videoUrl, generation);
      if (_isStale(generation)) return;
      _setMedia(media);
      await _player.prepare();
      if (_isStale(generation)) return;
    } catch (e, st) {
      _logger.e("Failed to resolve video URL in _initAsync", error: e, stackTrace: st);
      if (_isStale(generation)) return;
      _hasLoadFailed = true;
      _onErrorCallback(_errorMessage(e));
      return;
    }
    _player.loop = 0;
  }

  /// [onMediaSet] runs as soon as the player holds the new media, before it is
  /// prepared: a request that fails after that keeps this episode.
  /// Returns whether the player was given the new media. When it was not, the
  /// previous episode stays selected, or a newer request has taken over.
  Future<bool> changeVideo({
    required ext.Video video,
    required List<ext.Video> alternativeVideos,
    required int videoIndex,
    required int episodeIndex,
    int? episodeCount,
    num? episodeNumber,
    num? extensionNumber,
    bool isSingleEpisode = false,
    void Function()? onMediaSet,
  }) async {
    final int generation = ++_requestGeneration;
    _hasLoadFailed = false;
    _video = video;
    _alternativeVideos = alternativeVideos;
    _videoIndex = videoIndex;
    _episodeIndex = episodeIndex;
    _episodeCount = episodeCount ?? _episodeCount;
    _episodeNumber = episodeNumber ?? episodeIndex + 1;
    _extensionNumber = extensionNumber;
    _isSingleEpisode = isSingleEpisode;
    _isSwitching = true;
    _isVideoReady = false;
    _isBuffering = true;
    _emitPlaybackState();
    try {
      final _ResolvedMedia media = await _resolveVideoUrl(_video.videoUrl, generation);
      if (_isStale(generation)) return false;
      // A new media starts from the defaults again: auto-selection on load picks
      // the first subtitle track and the player default audio.
      _subtitleIndex = -1;
      _audioIndex = -1;
      _subtitlesDisabledByUser = false;
      _setMedia(media);
    } catch (e, st) {
      _logger.e("Failed to resolve video URL on change", error: e, stackTrace: st);
      if (_isStale(generation)) return false;
      _hasLoadFailed = true;
      keepCurrentMedia();
      _onErrorCallback(_errorMessage(e));
      return false;
    }
    onMediaSet?.call();
    try {
      await _player.prepare();
    } catch (e, st) {
      _logger.e("Failed to prepare the new media", error: e, stackTrace: st);
      if (!_isStale(generation)) _onErrorCallback(_errorMessage(e));
    }
    return true;
  }

  void Function() _captureRequest() {
    final ext.Video video = _video;
    final List<ext.Video> alternativeVideos = _alternativeVideos;
    final int videoIndex = _videoIndex;
    final int episodeIndex = _episodeIndex;
    final int episodeCount = _episodeCount;
    final num episodeNumber = _episodeNumber;
    final num? extensionNumber = _extensionNumber;
    final bool isSingleEpisode = _isSingleEpisode;
    return () {
      _video = video;
      _alternativeVideos = alternativeVideos;
      _videoIndex = videoIndex;
      _episodeIndex = episodeIndex;
      _episodeCount = episodeCount;
      _episodeNumber = episodeNumber;
      _extensionNumber = extensionNumber;
      _isSingleEpisode = isSingleEpisode;
    };
  }

  static const int _minTextureHeight = 1080;

  /// The creation that is running, so that no second one starts and [dispose]
  /// can wait for it.
  Future<void>? _textureCreation;

  /// Creates the video texture when a media has loaded and there is none yet.
  ///
  /// Not when the media is set: late events of the media before answer that
  /// request with null. An existing texture is kept, because fvp 0.39 stops
  /// loading the next media when a texture is released on a player in use. Later
  /// media are drawn into it with their own aspect ratio, so it is not created
  /// smaller than full HD.
  Future<void> _ensureTexture() async {
    bool isNeeded() => !_isDisposed && _textureCreation == null && (_player.textureId.value ?? -1) < 0;
    if (!isNeeded()) return;
    final Size? size = await _player.textureSize;
    if (size == null || size.isEmpty || !isNeeded()) return;
    final double scale = size.height < _minTextureHeight ? _minTextureHeight / size.height : 1;
    final Future<void> creation = _createTexture((size.width * scale).round(), (size.height * scale).round());
    _textureCreation = creation;
    await creation;
    _textureCreation = null;
  }

  Future<void> _createTexture(int width, int height) async {
    try {
      await _player.updateTexture(width: width, height: height);
    } catch (e, st) {
      _logger.w("Could not create the video texture", error: e, stackTrace: st);
    }
  }

  /// Hands [media] to the player and releases the torrents of earlier ones.
  void _setMedia(_ResolvedMedia media) {
    _isSwitching = false;
    _isMediaLoaded = false;
    _isVideoReady = false;
    _isBuffering = true;
    _player.media = media.url;
    _hasMediaStartedLoading = false;
    _restoreHeldMedia = _captureRequest();
    for (final String hash in _torrentHashes.toList()) {
      if (hash == media.torrentHash) continue;
      _torrentService.removeTorrent(hash);
      _torrentHashes.remove(hash);
    }
  }

  /// Ends a switch that did not work out: the player still holds the media from
  /// before, paused, and it can be played again.
  void keepCurrentMedia() {
    _requestGeneration++;
    _restoreHeldMedia?.call();
    _isSwitching = false;
    _isVideoReady = _isMediaLoaded;
    _isBuffering = !_isMediaLoaded;
    _emitPlaybackState();
  }

  // Getters
  @override
  Duration get position => Duration(milliseconds: _player.position);

  String get formattedPosition => TextUtils.formatMilliseconds(position.inMilliseconds);

  ValueNotifier<int?> get textureId => _player.textureId;

  @override
  Duration get duration => Duration(milliseconds: _player.mediaInfo.duration);

  double get percentagePlayed => (position.inMilliseconds / duration.inMilliseconds);

  @override
  double get volume => _player.volume;

  @override
  bool get isPlaying => _player.state == mdk.PlaybackState.playing;

  bool get isBuffering => _isBuffering;

  bool get isLoading => _isLoading;

  @override
  bool get isFullscreen => _isFullscreen;

  bool get isVideoReady => _isVideoReady;

  Stream<PlaybackSnapshot> get playbackEvents => _playbackEvents.stream;

  @override
  double get playbackSpeed => _player.playbackRate;

  @override
  bool get subtitlesEnabled => _subtitleIndex >= 0;

  double get aspectRatio {
    final streams = _player.mediaInfo.video;
    if (streams != null && streams.isNotEmpty) {
      final codec = streams.first.codec;
      return codec.width / codec.height;
    }
    return -1;
  }

  List<ext.Track> get subtitles => subtitleTracks;

  List<ext.Track> get audios => audioTracks;

  /// Active subtitle selection, or -1 when subtitles are off.
  int get subtitleIndex => _subtitleIndex;

  /// Active audio override, or -1 when the player default is used.
  int get audioIndex => _audioIndex;

  bool get areSubtitlesDisabled => _subtitleIndex < 0;

  int get videoIndex => _videoIndex;

  // Setters
  @override
  bool play() {
    if (_isBuffering) return false;
    _player.state = mdk.PlaybackState.playing;
    _emitPlaybackState();
    return true;
  }

  @override
  bool pause() {
    if (_isBuffering) return false;
    _player.state = mdk.PlaybackState.paused;
    _emitPlaybackState();
    return true;
  }

  @override
  bool togglePlay() {
    if (_isBuffering) return false;
    if (isPlaying) {
      pause();
    } else {
      play();
    }
    return true;
  }

  bool setLooping(bool loop) {
    loop ? _player.loop = -1 : _player.loop = 0;
    return true;
  }

  @override
  bool setVolume(double volume) {
    _player.volume = volume;
    return true;
  }

  @override
  bool setPlaybackSpeed(double newPlayBackSpeed) {
    _player.playbackRate = newPlayBackSpeed;
    _emitPlaybackState();
    return true;
  }

  @override
  bool seekTo(Duration newPosition) {
    final clamped = Duration(
      milliseconds: newPosition.inMilliseconds.clamp(0, duration.inMilliseconds),
    );
    _player.seek(position: clamped.inMilliseconds, flags: _seekFlags);
    _emitPlaybackState(position: clamped);
    return true;
  }

  bool reverse(Duration reverseDuration) {
    return seekTo(Duration(milliseconds: position.inMilliseconds - reverseDuration.inMilliseconds));
  }

  bool forward(Duration forwardDuration) {
    return seekTo(Duration(milliseconds: position.inMilliseconds + forwardDuration.inMilliseconds));
  }

  bool setSubtitleOffset(Duration duration) {
    return false;
  }

  /// Call when another episode is chosen: pauses, and drops a request that is
  /// still running so it cannot start under the wrong title.
  bool resetService() {
    _requestGeneration++;
    _isSwitching = true;
    _player.state = mdk.PlaybackState.paused;
    _isVideoReady = false;
    _isBuffering = true;
    _isLoading = false;
    _emitPlaybackState();
    return true;
  }

  /// Switches the server of the episode the player holds. While another episode
  /// is loading this does nothing: the cubit starts that episode again instead.
  Future<void> swapVideoUrl(int index) async {
    if (_isSwitching) return;
    if (index < 0 || index >= _alternativeVideos.length) {
      return;
    }
    final int generation = ++_requestGeneration;
    pause();
    ext.Video video = _alternativeVideos[index];
    _videoIndex = index;
    _video = video;
    final position = this.position;
    _isVideoReady = false;
    _isBuffering = true;
    try {
      final _ResolvedMedia media = await _resolveVideoUrl(video.videoUrl, generation);
      if (_isStale(generation)) return;
      _setMedia(media);
      await _player.prepare();
      if (_isStale(generation)) return;
    } catch (e, st) {
      _logger.e("Failed to resolve video URL on swap", error: e, stackTrace: st);
      if (_isStale(generation)) return;
      if (hasMedia) keepCurrentMedia();
      _onErrorCallback(_errorMessage(e));
      return;
    }
    await _player.seek(position: position.inMilliseconds, flags: _seekFlags);
    if (_isStale(generation)) return;
    play();
  }

  /// [subtitleIndex] == -1 turns subtitles off; other out of range indexes are
  /// rejected and leave the current selection untouched.
  bool setSubtitle(int subtitleIndex) {
    if (subtitleIndex == -1) {
      _subtitlesDisabledByUser = true;
      return _disableSubtitles();
    }
    if (subtitleIndex < 0 || subtitleIndex >= subtitleTracks.length) {
      return false;
    }
    _subtitlesDisabledByUser = false;
    _subtitleIndex = subtitleIndex;
    _lastSubtitleIndex = subtitleIndex;
    final track = subtitleTracks[subtitleIndex];
    // `subtitle=0` (written by _disableSubtitles) turns off subtitle RENDERING
    // for every stream type, so it must be lifted before selecting a track.
    _player.setProperty('subtitle', '1');
    if (track.embedded) {
      // The index on the track set is what selects the stream.
      _player.activeSubtitleTracks = [track.embeddedIndex];
      _logger.d(
        "Subtitle selected: index=$subtitleIndex embedded=${track.embeddedIndex} "
        "(${track.lang}) -> setProperty(subtitle=1), "
        "activeSubtitleTracks=${_player.activeSubtitleTracks} "
        "sid=${_player.getProperty('sid')} subtitle=${_player.getProperty('subtitle')}",
      );
    } else {
      _player.setMedia(track.url, mdk.MediaType.subtitle);
      _logger.d(
        "Subtitle selected: index=$subtitleIndex external (${track.lang}) "
        "url=${track.url} -> setProperty(subtitle=1), "
        "setMedia(MediaType.subtitle) sid=${_player.getProperty('sid')} "
        "subtitle=${_player.getProperty('subtitle')}",
      );
    }
    return true;
  }

  /// Captions toggle (`C`): off when a track is active, back to the last
  /// picked track otherwise (first track when nothing was picked yet).
  @override
  bool toggleSubtitles() {
    if (subtitleTracks.isEmpty) return false;
    if (subtitlesEnabled) return setSubtitle(-1);
    return setSubtitle(_lastSubtitleIndex.clamp(0, subtitleTracks.length - 1));
  }

  /// Turns every subtitle off, including an external file attached with
  /// [mdk.Player.setMedia] / [mdk.MediaType.subtitle].
  ///
  /// Two things that do NOT stop an already rendering subtitle stream on the
  /// real MDK player (both verified live on an attached .vtt from KickAssAnime):
  /// an empty active track set, and `sid=no` — the menu said "No subtitles"
  /// while the text kept drawing on the paused frame. What actually stops it is
  /// MDK's `subtitle` property ("0" disables subtitle *rendering*, for embedded,
  /// attached and closed-caption streams alike; `setActiveTracks` only controls
  /// decoding). It is written first, then `sid=no` and the empty track set keep
  /// the track selection consistent.
  bool _disableSubtitles() {
    _subtitleIndex = -1;
    final previousTracks = _player.activeSubtitleTracks;
    final previousSid = _player.getProperty('sid');
    final previousRendering = _player.getProperty('subtitle');
    _player.setProperty('subtitle', '0');
    _player.setProperty('sid', 'no');
    _player.activeSubtitleTracks = const <int>[];
    _logger.d(
      "Subtitles disabled: wrote subtitle=0, sid=no (was subtitle=$previousRendering "
      "sid=$previousSid activeSubtitleTracks=$previousTracks) -> now "
      "activeSubtitleTracks=${_player.activeSubtitleTracks} "
      "sid=${_player.getProperty('sid')} "
      "subtitle=${_player.getProperty('subtitle')}",
    );
    return true;
  }

  /// [audioTrackIndex] == -1 falls back to the player default audio: the track
  /// auto-selection itself would pick (the first available source), NOT an empty
  /// active track set — in MDK an empty set disables every audio track, which
  /// would mute playback instead of restoring the default. Only when there is no
  /// audio source at all is there nothing to select, and clearing is then a
  /// no-op on the player. Other out of range indexes are rejected.
  bool setAudioTrack(int audioTrackIndex) {
    if (audioTrackIndex == -1) {
      _audioIndex = -1;
      if (audioTracks.isEmpty) {
        _player.activeAudioTracks = const <int>[];
        _logger.d(
          "Audio track selection reset to default: no audio source available "
          "-> activeAudioTracks cleared",
        );
        return true;
      }
      _logger.d(
        "Audio track selection reset to default: falling back to "
        "${audioTracks.first.lang}",
      );
      _activateAudioTrack(audioTracks.first);
      return true;
    }
    if (audioTrackIndex < 0 || audioTrackIndex >= audioTracks.length) {
      return false;
    }
    _audioIndex = audioTrackIndex;
    _activateAudioTrack(audioTracks[audioTrackIndex]);
    return true;
  }

  void _activateAudioTrack(ext.Track track) {
    if (track.embedded) {
      // An embedded stream is selectable by its stream index.
      _player.activeAudioTracks = [track.embeddedIndex];
      _logger.d(
        "Audio track selected: index=$_audioIndex embedded=${track.embeddedIndex} "
        "(${track.lang}) -> activeAudioTracks=${_player.activeAudioTracks}",
      );
    } else {
      // An external/dub file is attached as an audio media for the player.
      _player.setMedia(track.url, mdk.MediaType.audio);
      _logger.d(
        "Audio track selected: index=$_audioIndex external (${track.lang}) "
        "url=${track.url} -> setMedia(MediaType.audio)",
      );
    }
  }

  @override
  bool setFullscreen(bool fullscreen) {
    _isFullscreen = fullscreen;
    unawaited(windowManager.setFullScreen(fullscreen).catchError((Object _) {}));
    return true;
  }

  bool setPreventSleep(bool preventSleep) {
    unawaited(WakelockPlus.toggle(enable: preventSleep).catchError((Object _) {}));
    return true;
  }

  void dispose() {
    _requestGeneration++;
    _isDisposed = true;
    _emitPlaybackState();
    _playbackEvents.close();
    playing.dispose();
    _mediaStatusSubscription?.cancel();
    _playbackStateSubscription?.cancel();
    setFullscreen(_initialFullscreen);
    final Future<void>? creation = _textureCreation;
    if (creation == null) {
      _player.dispose();
    } else {
      // A texture that appears after the player is gone would point at it.
      _player.state = mdk.PlaybackState.paused;
      creation.timeout(const Duration(seconds: 2), onTimeout: () {}).whenComplete(_player.dispose);
    }
    _attemptDisposeTorrent();
  }

  String _errorMessage(Object error) {
    if (error is HttpException) {
      return error.message.trim().isEmpty ? 'The server returned an error.' : error.message;
    }
    if (error is FormatException) return error.message;
    final String text = error.toString();
    return text.trim().isEmpty ? 'Something went wrong while loading the video.' : text;
  }

  // Magnet / Torrent resolution
  Future<_ResolvedMedia> _resolveVideoUrl(String url, int generation) async {
    if (!url.toLowerCase().startsWith("magnet:")) {
      return (url: url, torrentHash: null);
    }
    final String cleanMagnet = _prepareMagnetUrl(url);
    TorrentStatus status = await _torrentService.addTorrent(cleanMagnet);
    if (_isDisposed) {
      _torrentService.removeTorrent(status.hash);
      return (url: url, torrentHash: null);
    }
    // The server answers with the hex infohash it serves files under; the magnet
    // may carry the same hash in base32, which the server does not accept.
    final String hash = status.hash;
    // A newer request may want the same torrent, so a stale one stays until the
    // next media is set.
    _torrentHashes.add(hash);
    if (_isStale(generation)) return (url: url, torrentHash: null);
    if (status.fileStats.isEmpty) {
      status = await _torrentService.waitForFiles(
            hash,
            isCancelled: () => _isStale(generation),
          ) ??
          status;
      if (_isStale(generation)) return (url: url, torrentHash: null);
    }
    if (status.fileStats.isNotEmpty) {
      final int fileId = TorrentFileSelector.select(
        status.fileStats,
        episodeIndex: _episodeIndex,
        episodeCount: _episodeCount,
        episodeNumber: _episodeNumber,
        extensionNumber: _extensionNumber,
        isSingleEpisode: _isSingleEpisode,
      );
      return (url: _torrentService.getStreamUrl(hash, fileId), torrentHash: hash);
    }
    if (_isSingleEpisode) {
      return (url: _torrentService.getStreamUrl(hash, 1), torrentHash: hash);
    }
    throw const FormatException('No torrent files were found for this episode.');
  }

  static const Set<String> _magnetParameters = <String>{'dn', 'tr', 'ws', 'xs', 'as'};

  /// Keeps one valid btih under a lowercase `xt`, in upper case when it is
  /// base32: TorrServer rejects other hashes before it and lowercase base32.
  /// The other standard parameters stay; many torrents have peers only on their
  /// own trackers (`tr`, also written `tr.1`).
  String _prepareMagnetUrl(String magnet) {
    final Uri uri;
    try {
      uri = Uri.parse(magnet);
    } catch (_) {
      throw const FormatException('The magnet link is not a valid URI.');
    }
    String? hash;
    for (final MapEntry<String, List<String>> entry in uri.queryParametersAll.entries) {
      if (entry.key.toLowerCase() != 'xt') continue;
      for (final String value in entry.value) {
        if (!value.toLowerCase().startsWith('urn:btih:')) continue;
        final String raw = value.substring('urn:btih:'.length);
        if (RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(raw)) {
          hash = raw;
          break;
        }
        if (RegExp(r'^[A-Za-z2-7]{32}$').hasMatch(raw)) {
          hash = raw.toUpperCase();
          break;
        }
        throw FormatException(
          'The magnet link has an invalid infohash "$raw": expected 40 hex or 32 base32 characters.',
        );
      }
      if (hash != null) break;
    }
    if (hash == null) {
      throw const FormatException('The magnet link is missing a btih infohash.');
    }
    final StringBuffer result = StringBuffer('magnet:?xt=urn:btih:$hash');
    for (final MapEntry<String, List<String>> entry in uri.queryParametersAll.entries) {
      final String key = entry.key.toLowerCase().split('.').first;
      if (!_magnetParameters.contains(key)) continue;
      for (final String value in entry.value) {
        if (value.isNotEmpty) result.write('&$key=${Uri.encodeQueryComponent(value)}');
      }
    }
    return result.toString();
  }

  void _attemptDisposeTorrent() {
    for (final hash in _torrentHashes) {
      _torrentService.removeTorrent(hash);
    }
    _torrentHashes.clear();
  }

  void _configureDecoder() {
    final vd = {
      'windows': ['MFT:d3d=11', "D3D11", "DXVA", 'CUDA', 'hap', 'FFmpeg', 'dav1d'],
      'macos': ['VT', 'hap', 'FFmpeg', 'dav1d'],
      'linux': ['VAAPI', 'CUDA', 'VDPAU', 'hap', 'FFmpeg', 'dav1d'],
    };
    _player.setDecoders(mdk.MediaType.video, vd[Platform.operatingSystem]!);
  }

  void _configurePlayer() {
    _player.setProperty(
      'avio.protocol_whitelist',
      'file,ftp,rtmp,http,https,tls,rtp,tcp,udp,crypto,httpproxy,data,concatf,concat,subfile',
    );
    // Not sure about this flags, if I ever detect an issue I'll consider enabling them
    // _player.setProperty('video.decoder', 'shader_resource=0');
    // _player.setProperty('sub.ass.font_fallback', '1');
    _player.setProperty('avformat.strict', 'experimental');
    _player.setProperty('avformat.safe', '0');
    _player.setProperty('avio.reconnect', '1');
    _player.setProperty('avio.reconnect_delay_max', '7');
    _player.setProperty('avformat.rtsp_transport', 'tcp');
    _player.setProperty('avformat.extension_picky', '0');
    _player.setProperty('avformat.allowed_segment_extensions', 'ALL');
    _player.setBufferRange(min: 3500, max: 15000, drop: false);
  }

  void _setPlayerHttpHeaders(ext.Headers? headers) {
    if (headers == null || headers.headersMap.isEmpty) return;
    final userAgent = headers.headersMap.entries
        .firstWhere((e) => e.key.toLowerCase() == 'user-agent', orElse: () => const MapEntry('', ''))
        .value;

    if (userAgent.isNotEmpty) {
      _player.setProperty('user_agent', userAgent);
    }
    final formattedHeaders = headers.headersMap.entries
        .map((e) {
          // Fix cookie separator logic (HTTP spec requires '; ' not ',')
          final value = e.key.toLowerCase() == 'cookie' ? e.value.replaceAll(',', '; ') : e.value;
          return '${e.key}: $value';
        })
        .join('\r\n'); // Join with CRLF

    if (formattedHeaders.isNotEmpty) {
      _player.setProperty('headers', formattedHeaders);
      _player.setProperty('avio.headers', formattedHeaders);
    }
  }

  bool _onMediaStatusInit(mdk.MediaStatus oldStatus, mdk.MediaStatus newStatus) {
    if (_isDisposed) return false;
    if (newStatus.test(mdk.MediaStatus.loading)) _hasMediaStartedLoading = true;
    if (newStatus.test(mdk.MediaStatus.loaded)) {
      _isMediaLoaded = true;
      unawaited(_ensureTexture());
    }
    if (_isSwitching) return false;

    if (newStatus.test(mdk.MediaStatus.loaded) && !_isVideoReady) {
      _initSubtitlesAndAudiotracks();
      _player.state = mdk.PlaybackState.playing;
      setVolume(1.0);
      _isVideoReady = true;
    }
    if (newStatus.test(mdk.MediaStatus.loaded) && _isVideoReady) {
      _isLoading = false;
    }
    if (newStatus.test(mdk.MediaStatus.loading)) {
      _isLoading = true;
    }
    if (newStatus.test(mdk.MediaStatus.buffering)) {
      _isBuffering = true;
    }
    if (newStatus.test(mdk.MediaStatus.buffered)) {
      _isBuffering = false;
    }
    if (newStatus.test(mdk.MediaStatus.invalid)) {
      if (!_hasMediaStartedLoading) return false;
      if (!_isDisposed) {
        _onErrorCallback("Failed to load media. Please try again later.");
      }
      return false;
    }
    _emitPlaybackState();
    return true;
  }

  PlaybackStatus get _playbackStatus {
    if (_isDisposed) return PlaybackStatus.stopped;
    if (!_isVideoReady || _isBuffering) return PlaybackStatus.buffering;
    return isPlaying ? PlaybackStatus.playing : PlaybackStatus.paused;
  }

  void _emitPlaybackState({Duration? position}) {
    if (_playbackEvents.isClosed) return;
    // Every playback-state change publishes here, so this is also where the
    // listenable the UI animates from is refreshed — one emitter, one truth.
    _syncPlayingNotifier();
    _playbackEvents.add(
      PlaybackSnapshot(
        status: _playbackStatus,
        position: position ?? this.position,
        speed: _player.playbackRate,
      ),
    );
  }

  /// Mirrors [isPlaying] into [playing]. Guarded for a disposed player and
  /// deliberately not derived from [PlaybackStatus]: a buffering blip must not
  /// morph the pause glyph, only a real play/pause flip must.
  void _syncPlayingNotifier() {
    if (_isDisposed) return;
    final bool value = _player.state == mdk.PlaybackState.playing;
    if (playing.value != value) playing.value = value;
  }

  void _initSubtitlesAndAudiotracks() {
    subtitleTracks.clear();
    audioTracks.clear();
    // The lists above are rebuilt for whatever media just loaded — including a
    // server swap through swapVideoUrl, which never goes through changeVideo.
    // Selections of the previous media are meaningless now: a stale index would
    // point outside the new lists (no menu entry checked, "No subtitles" not
    // reported as off). The branches below re-select when there is a track.
    _subtitleIndex = -1;
    _audioIndex = -1;
    int index = 0;
    if (_player.mediaInfo.subtitle != null && _player.mediaInfo.subtitle!.isNotEmpty) {
      for (mdk.SubtitleStreamInfo subtitleStreamInfo in _player.mediaInfo.subtitle!) {
        subtitleTracks.add(
          ext.Track(
            url: "",
            lang:
                "${subtitleStreamInfo.metadata["title"] ?? ""} (${subtitleStreamInfo.metadata["language"]} - Embedded)",
            embedded: true,
            embeddedIndex: index++,
          ),
        );
      }
    }
    subtitleTracks.addAll(_video.subtitleTracks);
    if (_subtitlesDisabledByUser) {
      // The user picked "No subtitles" for this media: keep them off.
      _disableSubtitles();
    } else if (subtitleTracks.isNotEmpty) {
      setSubtitle(0);
    }
    index = 0;
    if (_player.mediaInfo.audio != null && _player.mediaInfo.audio!.length > 1) {
      for (mdk.AudioStreamInfo audioStreamInfo in _player.mediaInfo.audio!) {
        audioTracks.add(
          ext.Track(
            url: "",
            lang:
                "${audioStreamInfo.metadata["title"] ?? ""} (${audioStreamInfo.metadata["language"]} - Embedded)",
            embedded: true,
            embeddedIndex: index++,
          ),
        );
      }
    }
    audioTracks.addAll(_video.audioTracks);
    // The menu hides this behind a single "Default audio" entry when there is at
    // most one source, but initialization must still activate what is available:
    // with a single external/dub file that means attaching it via setMedia.
    if (audioTracks.isNotEmpty) {
      setAudioTrack(0);
    }
  }
}
