// External dependencies
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fvp/mdk.dart' as mdk;
import 'package:get_it/get_it.dart';
import 'package:logger/logger.dart';

// Internal dependencies
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/torrent/torrent_service.dart';
import 'package:unyo/core/services/video/video_service.dart';
import 'package:unyo/domain/entities/extension/track.dart' as track;
import 'package:unyo/domain/entities/extension/video.dart' as video;
import 'package:unyo/domain/entities/torrent/torrent_file_stat.dart';
import 'package:unyo/domain/entities/torrent/torrent_status.dart';

class FakeTorrentService implements TorrentService {
  final List<String> addedLinks = <String>[];
  TorrentStatus status = TorrentStatusModel(
    hash: 'ABCDEF0123456789ABCDEF0123456789ABCDEF01',
    name: 'Show',
    title: 'Show',
    poster: '',
    category: '',
    stat: 1,
    fileStats: const <TorrentFileStat>[
      TorrentFileStat(id: 1, length: 1, path: 'Show/Show - 01.mkv'),
    ],
  );
  Object? addError;
  Completer<void>? waitEntered;
  Completer<TorrentStatus?>? pendingWait;
  bool Function()? lastIsCancelled;

  @override
  Future<TorrentStatus> addTorrent(
    String link, {
    String? title,
    String? poster,
    String? category,
    bool saveToDb = true,
  }) async {
    addedLinks.add(link);
    if (addError != null) throw addError!;
    return status;
  }

  @override
  Future<TorrentStatus?> getTorrent(String hash) async => status;

  @override
  Future<TorrentStatus?> waitForFiles(
    String hash, {
    int attempts = 40,
    Duration interval = const Duration(milliseconds: 500),
    bool Function()? isCancelled,
  }) async {
    lastIsCancelled = isCancelled;
    if (waitEntered != null && !waitEntered!.isCompleted) waitEntered!.complete();
    if (pendingWait != null) {
      final TorrentStatus? waited = await pendingWait!.future;
      if (isCancelled?.call() ?? false) return null;
      return waited;
    }
    if (isCancelled?.call() ?? false) return null;
    return status;
  }

  @override
  String getStreamUrl(String hash, int fileIndex) => 'http://stream/$hash/$fileIndex';

  @override
  Future<void> removeTorrent(String hash) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Records everything [VideoService] pushes into the player instead of talking
/// to libmdk. Unimplemented members are forwarded to [noSuchMethod] and return
/// null, which is enough for this test surface.
class FakePlayer implements mdk.Player {
  final List<List<int>> subtitleTrackWrites = [];
  final List<List<int>> audioTrackWrites = [];
  final List<({String uri, mdk.MediaType type})> externalMedia = [];
  final Map<String, String> properties = {};
  /// Ordered trace of the subtitle-affecting player writes, e.g. `sid=no`
  /// followed by `activeSubtitleTracks=[]`.
  final List<String> subtitleWrites = [];
  final List<String> mediaWrites = [];
  final StreamController<({mdk.MediaStatus oldValue, mdk.MediaStatus newValue})>
  mediaStatusController = StreamController<
    ({mdk.MediaStatus oldValue, mdk.MediaStatus newValue})
  >.broadcast();

  @override
  mdk.MediaInfo mediaInfo = mdk.MediaInfo();

  List<int> _activeSubtitleTracks = [];
  List<int> _activeAudioTracks = [];

  @override
  List<int> get activeSubtitleTracks => _activeSubtitleTracks;

  @override
  set activeSubtitleTracks(List<int> value) {
    _activeSubtitleTracks = value;
    subtitleTrackWrites.add(value);
    subtitleWrites.add('activeSubtitleTracks=$value');
  }

  @override
  void setProperty(String name, String value) {
    properties[name] = value;
    if (name == 'sid' || name == 'subtitle') {
      subtitleWrites.add('$name=$value');
    }
  }

  @override
  String? getProperty(String name) => properties[name];

  @override
  List<int> get activeAudioTracks => _activeAudioTracks;

  @override
  set activeAudioTracks(List<int> value) {
    _activeAudioTracks = value;
    audioTrackWrites.add(value);
  }

  @override
  void setMedia(String uri, mdk.MediaType type) {
    externalMedia.add((uri: uri, type: type));
  }

  @override
  Stream<({mdk.MediaStatus oldValue, mdk.MediaStatus newValue})>
  get onMediaStatus => mediaStatusController.stream;

  @override
  set media(String value) {
    mediaWrites.add(value);
  }

  @override
  int position = 0;

  // The OS media session reads this on every play/pause/seek transition; the
  // fake has to answer it or `_emitPlaybackState` would see null.
  @override
  double playbackRate = 1.0;

  // Same for the player state behind `VideoService.playing` (WP #119): the
  // listenable the video screen animates from reads it on every transition.
  @override
  mdk.PlaybackState state = mdk.PlaybackState.paused;

  @override
  Future<int> seek({
    required int position,
    mdk.SeekFlag flags = const mdk.SeekFlag(mdk.SeekFlag.defaultFlags),
  }) async => 0;

  final StreamController<({mdk.PlaybackState oldValue, mdk.PlaybackState newValue})> stateController =
      StreamController<({mdk.PlaybackState oldValue, mdk.PlaybackState newValue})>.broadcast();

  @override
  Stream<({mdk.PlaybackState oldValue, mdk.PlaybackState newValue})> get onStateChanged => stateController.stream;

  /// A change the player makes by itself, as it does while buffering.
  void changeState(mdk.PlaybackState next) {
    final mdk.PlaybackState previous = state;
    state = next;
    stateController.add((oldValue: previous, newValue: next));
  }

  /// The size the media reports; null when another media was set first.
  Size? videoSize = const Size(640, 360);
  Completer<void>? pendingTexture;
  final List<(int?, int?)> textures = <(int?, int?)>[];

  @override
  final ValueNotifier<int?> textureId = ValueNotifier<int?>(null);

  @override
  Future<Size?> get textureSize async => videoSize;

  @override
  Future<int> updateTexture({int? width, int? height, bool? tunnel, bool? fit}) async {
    textures.add((width, height));
    await pendingTexture?.future;
    return textureId.value = textures.length;
  }

  @override
  Future<int> prepare({
    int position = 0,
    mdk.SeekFlag flags = const mdk.SeekFlag(mdk.SeekFlag.defaultFlags),
    Future<bool> Function()? callback,
    bool reply = false,
  }) async => 1;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;

  /// Emits the "media loaded" status [VideoService] reacts to.
  void emitLoaded() {
    mediaStatusController.add((
      oldValue: const mdk.MediaStatus(mdk.MediaStatus.loading),
      newValue: const mdk.MediaStatus(mdk.MediaStatus.loaded),
    ));
  }
}

video.Video testVideo({
  List<track.Track> subtitleTracks = const [],
  List<track.Track> audioTracks = const [],
}) {
  return video.Video(
    url: 'test',
    title: 'Test',
    quality: '1080p',
    videoUrl: 'https://example.com/video.m3u8',
    headers: null,
    initialized: true,
    audioTracks: audioTracks,
    subtitleTracks: subtitleTracks,
    bitrate: null,
    resolution: null,
  );
}

void main() {
  late FakePlayer player;

  late FakeTorrentService torrentService;
  late List<String> errors;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<Logger>()) {
      getIt.registerSingleton<Logger>(Logger(level: Level.off));
    }
    if (!getIt.isRegistered<TorrentService>()) {
      getIt.registerSingleton<TorrentService>(FakeTorrentService());
    }
  });

  setUp(() {
    player = FakePlayer();
    errors = <String>[];
    torrentService = GetIt.instance<TorrentService>() as FakeTorrentService;
    torrentService.addedLinks.clear();
    torrentService.addError = null;
    torrentService.waitEntered = null;
    torrentService.pendingWait = null;
    torrentService.lastIsCancelled = null;
    torrentService.status = TorrentStatusModel(
      hash: 'ABCDEF0123456789ABCDEF0123456789ABCDEF01',
      name: 'Show',
      title: 'Show',
      poster: '',
      category: '',
      stat: 1,
      fileStats: const <TorrentFileStat>[
        TorrentFileStat(id: 1, length: 1, path: 'Show/Show - 01.mkv'),
      ],
    );
  });

  tearDown(() async {
    await player.mediaStatusController.close();
  });

  VideoService buildService(video.Video media, {int alternatives = 1}) =>
      VideoService(
        video: media,
        alternativeVideos: List.filled(alternatives, media),
        videoIndex: 0,
        episodeIndex: 0,
        onErrorCallback: (_) {},
        player: player,
      );

  Future<VideoService> buildLoadedService(
    video.Video media, {
    int alternatives = 1,
  }) async {
    final service = buildService(media, alternatives: alternatives);
    player.emitLoaded();
    await Future<void>.delayed(Duration.zero);
    return service;
  }

  void twoEmbeddedSubtitles() {
    player.mediaInfo.subtitle = [
      mdk.SubtitleStreamInfo()..metadata = {'title': 'English', 'language': 'eng'},
      mdk.SubtitleStreamInfo()..metadata = {'title': 'French', 'language': 'fra'},
    ];
  }

  void twoEmbeddedAudios() {
    player.mediaInfo.audio = [
      mdk.AudioStreamInfo()..metadata = {'title': 'Japanese', 'language': 'jpn'},
      mdk.AudioStreamInfo()..metadata = {'title': 'English', 'language': 'eng'},
    ];
  }

  group('subtitle selection', () {
    test('load auto-selects the first track', () async {
      twoEmbeddedSubtitles();
      final VideoService service = await buildLoadedService(testVideo());

      expect(service.subtitles, hasLength(2));
      expect(service.subtitleIndex, 0);
      expect(service.areSubtitlesDisabled, isFalse);
      expect(player.activeSubtitleTracks, [0]);
    });

    test('an embedded index activates that track', () async {
      twoEmbeddedSubtitles();
      final VideoService service = await buildLoadedService(testVideo());

      expect(service.setSubtitle(1), isTrue);
      expect(service.subtitleIndex, 1);
      expect(player.activeSubtitleTracks, [1]);
    });

    test('-1 disables subtitles and reports the disabled state', () async {
      twoEmbeddedSubtitles();
      final VideoService service = await buildLoadedService(testVideo());

      player.subtitleWrites.clear();
      expect(service.setSubtitle(-1), isTrue);
      expect(service.areSubtitlesDisabled, isTrue);
      expect(service.subtitleIndex, -1);
      // `subtitle=0` is what actually stops the rendering on the real player:
      // neither an empty active track set nor `sid=no` alone cleared an attached
      // .vtt (both verified live, text kept drawing on a paused frame).
      expect(player.properties['subtitle'], '0');
      expect(player.properties['sid'], 'no');
      expect(player.subtitleWrites, [
        'subtitle=0',
        'sid=no',
        'activeSubtitleTracks=[]',
      ]);
      expect(player.activeSubtitleTracks, isEmpty);
    });

    test('selecting a track again after "No subtitles" re-enables it', () async {
      twoEmbeddedSubtitles();
      final VideoService service = await buildLoadedService(testVideo());

      expect(service.setSubtitle(-1), isTrue);
      expect(player.activeSubtitleTracks, isEmpty);

      expect(service.setSubtitle(1), isTrue);
      expect(service.areSubtitlesDisabled, isFalse);
      expect(service.subtitleIndex, 1);
      expect(player.activeSubtitleTracks, [1]);
      // Rendering must be turned back on, otherwise the track decodes invisibly.
      expect(player.properties['subtitle'], '1');
    });

    test('-1 works with no subtitle tracks at all', () async {
      final VideoService service = await buildLoadedService(testVideo());

      expect(service.subtitles, isEmpty);
      expect(service.setSubtitle(-1), isTrue);
      expect(service.areSubtitlesDisabled, isTrue);
      expect(player.properties['subtitle'], '0');
      expect(player.properties['sid'], 'no');
    });

    test('an out of range index is rejected and keeps the selection', () async {
      twoEmbeddedSubtitles();
      final VideoService service = await buildLoadedService(testVideo());

      expect(service.setSubtitle(5), isFalse);
      expect(service.subtitleIndex, 0);
    });

    test('a re-init keeps the user\'s "No subtitles" choice', () async {
      twoEmbeddedSubtitles();
      final VideoService service = await buildLoadedService(testVideo(), alternatives: 2);
      service.setSubtitle(-1);

      // Swapping the server reloads the media without a new changeVideo: the
      // explicit "No subtitles" choice must survive the reload.
      await service.swapVideoUrl(1);
      player.emitLoaded();
      await Future<void>.delayed(Duration.zero);

      expect(service.subtitles, hasLength(2));
      expect(service.areSubtitlesDisabled, isTrue);
      expect(player.activeSubtitleTracks, isEmpty);
      expect(player.properties['subtitle'], '0');
      expect(player.properties['sid'], 'no');
    });

    test('a media change resets the disabled state and auto-selects again', () async {
      twoEmbeddedSubtitles();
      final VideoService service = await buildLoadedService(testVideo());
      service.setSubtitle(-1);

      await service.changeVideo(
        video: testVideo(),
        alternativeVideos: [testVideo()],
        videoIndex: 0,
        episodeIndex: 1,
      );

      player.emitLoaded();
      await Future<void>.delayed(Duration.zero);

      expect(service.areSubtitlesDisabled, isFalse);
      expect(service.subtitleIndex, 0);
      expect(player.activeSubtitleTracks, [0]);
    });
  });

  group('audio selection', () {
    test('2+ tracks auto-select the first one', () async {
      twoEmbeddedAudios();
      final VideoService service = await buildLoadedService(testVideo());

      expect(service.audios, hasLength(2));
      expect(service.audioIndex, 0);
      expect(player.activeAudioTracks, [0]);
    });

    test('-1 restores the default track instead of muting', () async {
      twoEmbeddedAudios();
      final VideoService service = await buildLoadedService(testVideo());
      service.setAudioTrack(1);
      expect(player.activeAudioTracks, [1]);

      expect(service.setAudioTrack(-1), isTrue);
      expect(service.audioIndex, -1);
      // An empty active audio set would DISABLE all audio tracks in MDK, so the
      // default must resolve to the track auto-selection would pick.
      expect(player.activeAudioTracks, isNot(isEmpty));
      expect(player.activeAudioTracks, [0]);
    });

    test('a single external audio source is still attached on load', () async {
      final VideoService service = await buildLoadedService(
        testVideo(
          audioTracks: const [
            track.Track(url: 'https://example.com/audio.m4a', lang: 'Japanese', embedded: false, embeddedIndex: -1),
          ],
        ),
      );

      expect(service.audios, hasLength(1));
      // The menu collapses this into "Default audio", but initialization still
      // attaches the only available source.
      expect(service.audioIndex, 0);
      expect(
        player.externalMedia.where((m) => m.type == mdk.MediaType.audio).map((m) => m.uri),
        contains('https://example.com/audio.m4a'),
      );
    });

    test('an explicit index activates that track', () async {
      twoEmbeddedAudios();
      final VideoService service = await buildLoadedService(testVideo());

      expect(service.setAudioTrack(1), isTrue);
      expect(service.audioIndex, 1);
      expect(player.activeAudioTracks, [1]);
    });

    test('an out of range index is rejected', () async {
      twoEmbeddedAudios();
      final VideoService service = await buildLoadedService(testVideo());

      expect(service.setAudioTrack(7), isFalse);
      expect(service.audioIndex, 0);
    });

    test('a media change resets the override to the default', () async {
      twoEmbeddedAudios();
      final VideoService service = await buildLoadedService(testVideo());
      service.setAudioTrack(1);

      await service.changeVideo(
        video: testVideo(),
        alternativeVideos: [testVideo()],
        videoIndex: 0,
        episodeIndex: 1,
      );

      expect(service.audioIndex, -1);
    });
  });

  group('media swap re-init', () {
    test('swapping to a media with fewer tracks drops the stale selections', () async {
      twoEmbeddedSubtitles();
      twoEmbeddedAudios();
      final VideoService service = await buildLoadedService(testVideo(), alternatives: 2);
      expect(service.setSubtitle(1), isTrue);
      expect(service.setAudioTrack(1), isTrue);
      expect(service.audioIndex, 1);

      // The server swapped to has a single audio source, which the menu collapses
      // into "Default audio", and no subtitle tracks at all.
      player.mediaInfo.subtitle = [];
      player.mediaInfo.audio = [
        mdk.AudioStreamInfo()..metadata = {'title': 'Japanese', 'language': 'jpn'},
      ];

      // A swap reloads the media without changeVideo, so the indexes of the
      // previous media must not survive into the new track lists.
      await service.swapVideoUrl(1);
      player.emitLoaded();
      await Future<void>.delayed(Duration.zero);

      expect(service.subtitles, isEmpty);
      expect(service.subtitleIndex, -1);
      expect(service.areSubtitlesDisabled, isTrue);
      expect(service.audios, isEmpty);
      expect(service.audioIndex, -1);
    });
  });

  test('an external (non embedded) subtitle activates through setMedia', () async {
    final VideoService service = await buildLoadedService(
      testVideo(
        subtitleTracks: const [
          track.Track(url: 'https://example.com/sub.vtt', lang: 'Spanish', embedded: false, embeddedIndex: -1),
        ],
      ),
    );

    expect(service.subtitles, hasLength(1));
    expect(player.externalMedia.last.uri, 'https://example.com/sub.vtt');
    expect(player.externalMedia.last.type, mdk.MediaType.subtitle);
  });


  group('stale requests', () {
    video.Video mediaWithUrl(String url) => video.Video(
      url: url,
      title: url,
      quality: url,
      videoUrl: url,
      headers: null,
      initialized: true,
      audioTracks: const [],
      subtitleTracks: const [],
      bitrate: null,
      resolution: null,
    );

    test('a slow magnet does not overwrite a server chosen afterwards', () async {
      torrentService.status = TorrentStatusModel(
        hash: 'ABCDEF0123456789ABCDEF0123456789ABCDEF01',
        name: 'Slow',
        title: 'Slow',
        poster: '',
        category: '',
        stat: 1,
        fileStats: const <TorrentFileStat>[],
      );
      final Completer<void> entered = Completer<void>();
      final Completer<TorrentStatus?> pending = Completer<TorrentStatus?>();
      torrentService.waitEntered = entered;
      torrentService.pendingWait = pending;

      final video.Video slowMagnet = mediaWithUrl(
        'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01',
      );
      final VideoService service = VideoService(
        video: testVideo(),
        alternativeVideos: <video.Video>[slowMagnet, mediaWithUrl('https://example.com/second.m3u8')],
        videoIndex: 0,
        episodeIndex: 0,
        onErrorCallback: errors.add,
        player: player,
      );
      player.mediaWrites.clear();

      final Future<void> slowChange = service.changeVideo(
        video: slowMagnet,
        alternativeVideos: <video.Video>[slowMagnet],
        videoIndex: 0,
        episodeIndex: 0,
      );
      await entered.future;

      final video.Video later = mediaWithUrl('https://example.com/second.m3u8');
      await service.changeVideo(
        video: later,
        alternativeVideos: <video.Video>[later],
        videoIndex: 0,
        episodeIndex: 0,
      );
      expect(player.mediaWrites, <String>['https://example.com/second.m3u8']);
      expect(torrentService.lastIsCancelled?.call(), isTrue, reason: 'the slow request must stop polling');

      pending.complete(torrentService.status);
      await slowChange;
      expect(player.mediaWrites, <String>['https://example.com/second.m3u8']);
      expect(errors, isEmpty);
    });

    test('disposing while waiting sets no media', () async {
      torrentService.status = TorrentStatusModel(
        hash: 'ABCDEF0123456789ABCDEF0123456789ABCDEF01',
        name: 'Slow',
        title: 'Slow',
        poster: '',
        category: '',
        stat: 1,
        fileStats: const <TorrentFileStat>[],
      );
      final Completer<void> entered = Completer<void>();
      final Completer<TorrentStatus?> pending = Completer<TorrentStatus?>();
      torrentService.waitEntered = entered;
      torrentService.pendingWait = pending;

      final video.Video slowMagnet = mediaWithUrl(
        'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01',
      );
      final VideoService service = VideoService(
        video: testVideo(),
        alternativeVideos: <video.Video>[slowMagnet],
        videoIndex: 0,
        episodeIndex: 0,
        onErrorCallback: errors.add,
        player: player,
      );
      player.mediaWrites.clear();

      final Future<void> slowChange = service.changeVideo(
        video: slowMagnet,
        alternativeVideos: <video.Video>[slowMagnet],
        videoIndex: 0,
        episodeIndex: 0,
      );
      await entered.future;
      service.dispose();
      expect(torrentService.lastIsCancelled?.call(), isTrue, reason: 'dispose must stop polling');

      pending.complete(torrentService.status);
      await slowChange;
      expect(player.mediaWrites, isEmpty);
      expect(errors, isEmpty);
    });
  });

  group('magnet links', () {
    video.Video magnetVideo(String url) => video.Video(
      url: 'test',
      title: 'Test',
      quality: '1080p',
      videoUrl: url,
      headers: null,
      initialized: true,
      audioTracks: const [],
      subtitleTracks: const [],
      bitrate: null,
      resolution: null,
    );

    VideoService serviceWithVideo(video.Video media) => VideoService(
      video: testVideo(),
      alternativeVideos: <video.Video>[media],
      videoIndex: 0,
      episodeIndex: 0,
      onErrorCallback: errors.add,
      player: player,
    );

    test('accepts a 40 character hex infohash in either case', () async {
      for (final String hash in <String>[
        'abcdef0123456789abcdef0123456789abcdef01',
        'ABCDEF0123456789ABCDEF0123456789ABCDEF01',
      ]) {
        final VideoService service = serviceWithVideo(magnetVideo('magnet:?xt=urn:btih:$hash&dn=Show'));
        await service.changeVideo(
          video: magnetVideo('magnet:?xt=urn:btih:$hash&dn=Show'),
          alternativeVideos: <video.Video>[magnetVideo('magnet:?xt=urn:btih:$hash&dn=Show')],
          videoIndex: 0,
          episodeIndex: 0,
        );
        expect(errors, isEmpty);
        expect(torrentService.addedLinks.last.toLowerCase(), contains(hash.toLowerCase()));
        expect(player.mediaWrites.last, 'http://stream/ABCDEF0123456789ABCDEF0123456789ABCDEF01/1');
      }
    });

    test('uppercases a 32 character base32 infohash before adding the magnet', () async {
      const String lowercase = 'abcdefghijklmnopqrstuvwxyz234567';
      final video.Video media = magnetVideo('magnet:?xt=urn:btih:$lowercase&dn=Show');
      final VideoService service = serviceWithVideo(media);
      await service.changeVideo(
        video: media,
        alternativeVideos: <video.Video>[media],
        videoIndex: 0,
        episodeIndex: 0,
      );
      expect(errors, isEmpty);
      expect(torrentService.addedLinks.last, contains('ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'));
      expect(torrentService.addedLinks.last, isNot(contains(lowercase)));
    });

    test('rejects malformed magnets with a readable message', () async {
      for (final String magnet in <String>[
        'magnet:?dn=Show',
        'magnet:?xt=urn:btih:1234',
        'magnet:?xt=urn:btih:${'g' * 40}',
        'magnet:?xt=urn:btih:${'1' * 32}',
      ]) {
        errors.clear();
        torrentService.addedLinks.clear();
        final video.Video media = magnetVideo(magnet);
        final VideoService service = serviceWithVideo(media);
        await service.changeVideo(
          video: media,
          alternativeVideos: <video.Video>[media],
          videoIndex: 0,
          episodeIndex: 0,
        );
        expect(torrentService.addedLinks, isEmpty, reason: magnet);
        expect(errors, hasLength(1), reason: magnet);
        expect(errors.single, isNot(contains('Instance of')), reason: magnet);
        expect(errors.single.toLowerCase(), contains('magnet'), reason: magnet);
      }
    });

    test('keeps trackers and peers, and only one valid btih under a lowercase xt', () async {
      final video.Video media = magnetVideo(
        'magnet:?XT=urn:btih:abcdef0123456789abcdef0123456789abcdef01&xt=urn:btmh:1220abcdef&dn=Show%20%2B%201'
        '&tr=http%3A%2F%2Fnyaa.tracker.wf%3A7777%2Fannounce&tr.1=udp%3A%2F%2Fopen.example%3A1337&x.pe=1.2.3.4',
      );
      final VideoService service = serviceWithVideo(media);
      await service.changeVideo(
        video: media,
        alternativeVideos: <video.Video>[media],
        videoIndex: 0,
        episodeIndex: 0,
      );
      final String sent = torrentService.addedLinks.last;
      expect(sent, startsWith('magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01&'));
      final Map<String, List<String>> query = Uri.parse(sent).queryParametersAll;
      expect(query['xt'], hasLength(1));
      expect(query['dn'], <String>['Show + 1']);
      expect(query['tr'], <String>['http://nyaa.tracker.wf:7777/announce', 'udp://open.example:1337']);
      expect(query.keys, unorderedEquals(<String>['xt', 'dn', 'tr']));
    });

    test('the texture is made once, when a media has loaded, in full HD', () async {
      final List<video.Video> videos = <video.Video>[
        for (int i = 1; i <= 3; i++) magnetVideo('https://example.com/$i.mp4'),
      ];
      final VideoService service = serviceWithVideo(videos.first);
      Future<void> change(video.Video next) async {
        await service.changeVideo(video: next, alternativeVideos: <video.Video>[next], videoIndex: 0, episodeIndex: 0);
        await pumpEventQueue();
      }

      await change(videos[0]);
      expect(player.textures, isEmpty, reason: 'late events of an earlier media would cancel a request now');

      player.videoSize = null;
      player.emitLoaded();
      await pumpEventQueue();
      expect(player.textures, isEmpty);

      await change(videos[1]);
      player.videoSize = const Size(640, 360);
      final Completer<void> creating = Completer<void>();
      player.pendingTexture = creating;
      player.emitLoaded();
      await pumpEventQueue();
      player.emitLoaded();
      await pumpEventQueue();
      expect(player.textures, <(int?, int?)>[(1920, 1080)], reason: 'two textures on one player leak');
      creating.complete();
      await pumpEventQueue();

      // Releasing a texture in use stops the next media from loading.
      await change(videos[2]);
      player.emitLoaded();
      await pumpEventQueue();
      expect(player.textures, hasLength(1));
    });

    test('controls follow a player that resumes after its last media status', () async {
      final VideoService service = serviceWithVideo(magnetVideo('https://example.com/1.mp4'));
      player.emitLoaded();
      await pumpEventQueue();
      expect(service.playing.value, isTrue);

      player.changeState(mdk.PlaybackState.paused);
      await pumpEventQueue();
      expect(service.playing.value, isFalse);
      player.changeState(mdk.PlaybackState.playing);
      await pumpEventQueue();
      expect(service.playing.value, isTrue);
    });

    test('a failure of the replaced media is not reported for the new one', () async {
      void emit(int from, int to) => player.mediaStatusController.add((
            oldValue: mdk.MediaStatus(from),
            newValue: mdk.MediaStatus(to),
          ));
      final video.Video next = magnetVideo('https://example.com/2.mp4');
      final VideoService service = serviceWithVideo(next);
      await service.changeVideo(video: next, alternativeVideos: <video.Video>[next], videoIndex: 0, episodeIndex: 0);

      emit(mdk.MediaStatus.loading, mdk.MediaStatus.invalid);
      await pumpEventQueue();
      expect(errors, isEmpty);

      emit(mdk.MediaStatus.noMedia, mdk.MediaStatus.loading);
      emit(mdk.MediaStatus.loading, mdk.MediaStatus.invalid);
      await pumpEventQueue();
      expect(errors, hasLength(1));
    });

    test('a failed change reports it, and events of the old media do not count for the new one', () async {
      void loaded() => player.mediaStatusController.add((
            oldValue: const mdk.MediaStatus(mdk.MediaStatus.noMedia),
            newValue: const mdk.MediaStatus(mdk.MediaStatus.loaded),
          ));
      final video.Video bad = magnetVideo('magnet:?dn=Show');
      final video.Video good = magnetVideo('https://example.com/2.mp4');
      final VideoService service = serviceWithVideo(good);
      loaded();
      await pumpEventQueue();
      expect(service.isVideoReady, isTrue);

      service.resetService();
      loaded();
      await pumpEventQueue();
      expect(service.isVideoReady, isFalse, reason: 'the old media must not look like the new one');
      expect(
        await service.changeVideo(video: bad, alternativeVideos: <video.Video>[bad], videoIndex: 0, episodeIndex: 1),
        isFalse,
      );
      expect(player.mediaWrites, isEmpty);
      expect(service.isVideoReady, isTrue, reason: 'the old episode can go on');
      expect(service.play(), isTrue);

      expect(
        await service.changeVideo(video: good, alternativeVideos: <video.Video>[good], videoIndex: 0, episodeIndex: 1),
        isTrue,
      );
      expect(service.isVideoReady, isFalse);
      loaded();
      await pumpEventQueue();
      expect(service.isVideoReady, isTrue);
    });

    test('with no file list errors for a multi-episode title and uses file 1 for a movie', () async {
      torrentService.status = TorrentStatusModel(
        hash: 'ABCDEF0123456789ABCDEF0123456789ABCDEF01',
        name: 'Show',
        title: 'Show',
        poster: '',
        category: '',
        stat: 1,
        fileStats: const <TorrentFileStat>[],
      );
      final video.Video media = magnetVideo('magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01');
      final VideoService multi = serviceWithVideo(media);
      await multi.changeVideo(
        video: media,
        alternativeVideos: <video.Video>[media],
        videoIndex: 0,
        episodeIndex: 1,
        episodeCount: 12,
        episodeNumber: 2,
      );
      expect(errors.single, isNot(contains('Instance of')));
      expect(errors.single.toLowerCase(), contains('torrent files'));

      errors.clear();
      player.mediaWrites.clear();
      final VideoService movie = serviceWithVideo(media);
      await movie.changeVideo(
        video: media,
        alternativeVideos: <video.Video>[media],
        videoIndex: 0,
        episodeIndex: 0,
        episodeCount: 1,
        isSingleEpisode: true,
        episodeNumber: 1,
      );
      expect(errors, isEmpty);
      expect(player.mediaWrites.last, endsWith('/1'));
    });

    test('surfaces an empty server error with a fallback text', () async {
      torrentService.addError = HttpServerException(500, '');
      final video.Video media = magnetVideo('magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01');
      final VideoService service = serviceWithVideo(media);
      await service.changeVideo(
        video: media,
        alternativeVideos: <video.Video>[media],
        videoIndex: 0,
        episodeIndex: 0,
      );
      expect(errors.single.trim(), isNotEmpty);
      expect(errors.single, isNot(contains('Instance of')));
    });

    test('surfaces the server error message instead of Instance of', () async {
      torrentService.addError = HttpServerException(500, 'TorrServer rejected the torrent');
      final video.Video media = magnetVideo(
        'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01',
      );
      final VideoService service = serviceWithVideo(media);
      await service.changeVideo(
        video: media,
        alternativeVideos: <video.Video>[media],
        videoIndex: 0,
        episodeIndex: 0,
      );
      expect(errors, hasLength(1));
      expect(errors.single, isNot(contains('Instance of')));
      expect(errors.single, contains('TorrServer rejected the torrent'));
    });
  });
}