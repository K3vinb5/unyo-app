// External dependencies
import 'dart:async';

import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fvp/mdk.dart' as mdk;
import 'package:get_it/get_it.dart';
import 'package:jni/jni.dart' show JString;
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:unyo_lib/jmodels/jsepisode.dart';

// Internal dependencies
import 'package:unyo/application/cubits/video_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/core/notification/anime_notifier.dart';
import 'package:unyo/core/notification/episode_info_notifier.dart';
import 'package:unyo/core/notification/episodes_notifier.dart';
import 'package:unyo/core/notification/extension_notifier.dart';
import 'package:unyo/core/notification/media_list_entry_notifier.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/notification/video_info_notifier.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/media/playback_session.dart';
import 'package:unyo/core/services/torrent/torrent_service.dart';
import 'package:unyo/core/services/video/video_display_mode_store.dart';
import 'package:unyo/core/services/video/video_service.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/extension/track.dart' as track;
import 'package:unyo/domain/entities/extension/video.dart' as ext;
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/airing_episode.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/media/video_info.dart';
import 'package:unyo/domain/entities/torrent/torrent_file_stat.dart';
import 'package:unyo/domain/entities/torrent/torrent_status.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';
import 'package:unyo/domain/utils/episode_list.dart';
import 'package:unyo/presentation/drawers/episode_list_drawer.dart';
import 'package:unyo/presentation/widgets/styled/unyo_episode_button.dart';

import '../../support/localized_app.dart';

class MockExtensionRepositoryAniyomi extends Mock implements ExtensionRepositoryAniyomi {}
class MockAnimeRepository extends Mock implements AnimeRepository {}
class MockVideoDisplayModeStore extends Mock implements VideoDisplayModeStore {}
class MockHttpService extends Mock implements HttpService {}
class MockJSEpisode extends Mock implements JSEpisode {}
class MockJString extends Mock implements JString {}

JSEpisode episodeWithNumber(double number, {String? scanlator, String? name}) {
  final JSEpisode episode = MockJSEpisode();
  when(() => episode.getEpisode_number()).thenReturn(number);
  if (scanlator == null) {
    when(() => episode.getScanlator()).thenReturn(null);
  } else {
    final MockJString jString = MockJString();
    when(() => jString.toDartString()).thenReturn(scanlator);
    when(() => episode.getScanlator()).thenReturn(jString);
  }
  if (name != null) {
    final MockJString jName = MockJString();
    when(() => jName.toDartString()).thenReturn(name);
    when(() => episode.getName()).thenReturn(jName);
  }
  return episode;
}

List<JSEpisode> doubles(int from, int to) =>
    <JSEpisode>[for (int i = from; i <= to; i++) episodeWithNumber(i.toDouble())];

class FakeTorrentService implements TorrentService {
  String hash = 'ABCDEF0123456789ABCDEF0123456789ABCDEF01';
  List<TorrentFileStat> fileStats = const <TorrentFileStat>[];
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
  }) async => TorrentStatusModel(
    hash: hash,
    name: 'Show',
    title: 'Show',
    poster: '',
    category: '',
    stat: 1,
    fileStats: fileStats,
  );

  @override
  Future<TorrentStatus?> getTorrent(String hash) async => TorrentStatusModel(
    hash: this.hash,
    name: 'Show',
    title: 'Show',
    poster: '',
    category: '',
    stat: 1,
    fileStats: fileStats,
  );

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
    return null;
  }

  @override
  String getStreamUrl(String hash, int fileIndex) => 'http://stream/$hash/$fileIndex';

  @override
  Future<void> removeTorrent(String hash) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class FakePlayer implements mdk.Player {
  final List<String> mediaWrites = <String>[];
  final StreamController<({mdk.MediaStatus oldValue, mdk.MediaStatus newValue})> _mediaStatus =
      StreamController<({mdk.MediaStatus oldValue, mdk.MediaStatus newValue})>.broadcast();

  @override
  mdk.MediaInfo mediaInfo = mdk.MediaInfo();

  @override
  List<int> activeSubtitleTracks = <int>[];

  @override
  List<int> activeAudioTracks = <int>[];

  final Map<String, String> properties = <String, String>{};

  @override
  set media(String value) {
    mediaWrites.add(value);
  }

  @override
  int position = 0;

  @override
  double playbackRate = 1.0;

  @override
  mdk.PlaybackState state = mdk.PlaybackState.paused;

  @override
  Stream<({mdk.MediaStatus oldValue, mdk.MediaStatus newValue})> get onMediaStatus => _mediaStatus.stream;

  @override
  void setProperty(String name, String value) {
    properties[name] = value;
  }

  @override
  String? getProperty(String name) => properties[name];

  @override
  void setMedia(String uri, mdk.MediaType type) {}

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
  final List<(int?, int?)> textures = <(int?, int?)>[];

  @override
  final ValueNotifier<int?> textureId = ValueNotifier<int?>(null);

  @override
  Future<Size?> get textureSize async => videoSize;

  @override
  Future<int> updateTexture({int? width, int? height, bool? tunnel, bool? fit}) async {
    textures.add((width, height));
    return textureId.value = textures.length;
  }

  @override
  Future<int> prepare({
    int position = 0,
    mdk.SeekFlag flags = const mdk.SeekFlag(mdk.SeekFlag.defaultFlags),
    Future<bool> Function()? callback,
    bool reply = false,
  }) async {
    if (pendingPrepare != null) await pendingPrepare!.future;
    return 1;
  }

  /// Keeps [prepare] open, as a slow server does.
  Completer<void>? pendingPrepare;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;

  Future<void> close() => _mediaStatus.close();
}

ext.Video _videoWithUrl(String url) => ext.Video(
  url: 'server',
  title: 'Server',
  quality: '1080p',
  videoUrl: url,
  headers: null,
  initialized: true,
  audioTracks: const <track.Track>[],
  subtitleTracks: const <track.Track>[],
  bitrate: null,
  resolution: null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakePlayer player;
  late FakeTorrentService torrentService;
  late UserNotifier userNotifier;
  late VideoInfoNotifier videoInfoNotifier;
  late AnimeNotifier animeNotifier;
  late EpisodesInfoNotifier episodesInfoNotifier;
  late MediaListEntryNotifier mediaListEntryNotifier;
  late ExtensionNotifier extensionNotifier;
  late EpisodesNotifier episodesNotifier;
  late ReloadNotifier reloadNotifier;
  late MockExtensionRepositoryAniyomi extensionRepository;
  late MockAnimeRepository animeRepository;
  late MockVideoDisplayModeStore displayModeStore;
  late List<int> savedProgress;
  late List<({int index, int count, num number, num? extension})> serviceArgs;
  VideoCubit? cubitOrNull;

  const ExtensionModel testExtension = ExtensionModel(
    name: 'TestExtension',
    pkg: 'com.test.extension',
    apk: 'test.apk',
    icon: 'icon.png',
    lang: 'en',
    version: '1.0.0',
    nsfw: 0,
    type: 'aniyomi',
    repositoryUrl: '',
  );

  Anime animeWithEpisodes(int episodes) => AnimeModel.empty().copyWith(
    id: 1,
    idMal: 58514,
    episodes: episodes,
    title: const TitleModel(romaji: 'Show', english: 'Show', nativeTitle: 'Show', userPreferred: 'Show'),
    nextAiringEpisode: AiringEpisodeModel.empty(),
  );

  Future<void> startCubit({
    required List<JSEpisode> episodes,
    required Anime anime,
    required String url,
    int playlistIndex = 0,
    Set<double>? magnetEpisodes,
    Set<double> withoutVideos = const <double>{},
    bool pump = true,
  }) async {
    final EpisodeList list = EpisodeList.fromEpisodes(episodes, total: anime.episodes);
    animeNotifier.updateSelectedAnime(anime);
    episodesNotifier.updateSelectedEpisodes(list);
    extensionNotifier.updateSelectedExtension(testExtension);
    mediaListEntryNotifier.updateSelectedMediaListEntry(MediaListEntryModel.empty(), entryRead: true);
    videoInfoNotifier.updateVideoInfo(
      VideoInfoModel(
        currentVideo: _videoWithUrl(url),
        alternativeVideos: <ext.Video>[_videoWithUrl(url)],
        videoIndex: 0,
        playlistIndex: playlistIndex,
      ),
    );

    when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus'))).thenAnswer((Invocation invocation) async {
      final MediaListEntry entry = invocation.positionalArguments.first as MediaListEntry;
      savedProgress.add(entry.progress);
      return entry;
    });

    cubitOrNull = VideoCubit(
      userNotifier,
      videoInfoNotifier,
      animeNotifier,
      episodesInfoNotifier,
      mediaListEntryNotifier,
      extensionNotifier,
      episodesNotifier,
      extensionRepository,
      animeRepository,
      reloadNotifier,
      displayModeStore,
      videoServiceFactory: (VideoInfo videoInfo, int count, num number, num? extension) {
        serviceArgs.add((index: videoInfo.playlistIndex, count: count, number: number, extension: extension));
        return VideoService(
          video: videoInfo.currentVideo,
          alternativeVideos: videoInfo.alternativeVideos,
          videoIndex: videoInfo.videoIndex,
          episodeIndex: videoInfo.playlistIndex,
          episodeCount: count,
          episodeNumber: number,
          extensionNumber: extension,
          onErrorCallback: (_) {},
          player: player,
        );
      },
      videoListLoader: (Extension? extension, JSEpisode? episode) async {
        final double number = episode!.getEpisode_number();
        if (withoutVideos.contains(number)) return <ext.Video>[];
        final bool wantsMagnet = url.startsWith('magnet:') &&
            (magnetEpisodes == null || magnetEpisodes.contains(number));
        if (wantsMagnet) return <ext.Video>[_videoWithUrl(url), _videoWithUrl('https://example.com/b$number.mp4')];
        return <ext.Video>[_videoWithUrl('https://example.com/ep$number.mp4')];
      },
      playbackSessionFactory: () => NoopPlaybackSession(),
      castDevicesLoader: () async => const [],
    );
    if (pump) await pumpEventQueue();
  }

  setUpAll(() {
    registerFallbackValue(MediaListEntryModel.empty());
    registerFallbackValue(AnimeModel.empty());
    registerFallbackValue(ExtensionModel.empty());
    registerFallbackValue(UserModel.empty());
    final GetIt getIt = GetIt.instance;
    if (!getIt.isRegistered<Logger>()) {
      getIt.registerSingleton<Logger>(Logger(level: Level.off));
    }
    if (!getIt.isRegistered<HttpService>()) {
      getIt.registerSingleton<HttpService>(MockHttpService());
    }
    if (!getIt.isRegistered<TorrentService>()) {
      getIt.registerSingleton<TorrentService>(FakeTorrentService());
    }
  });

  setUp(() {
    player = FakePlayer();
    torrentService = GetIt.instance<TorrentService>() as FakeTorrentService;
    torrentService.fileStats = const <TorrentFileStat>[];
    torrentService.waitEntered = null;
    torrentService.pendingWait = null;
    torrentService.lastIsCancelled = null;
    userNotifier = UserNotifier();
    videoInfoNotifier = VideoInfoNotifier();
    animeNotifier = AnimeNotifier();
    episodesInfoNotifier = EpisodesInfoNotifier();
    mediaListEntryNotifier = MediaListEntryNotifier();
    extensionNotifier = ExtensionNotifier();
    episodesNotifier = EpisodesNotifier();
    reloadNotifier = ReloadNotifier();
    extensionRepository = MockExtensionRepositoryAniyomi();
    animeRepository = MockAnimeRepository();
    displayModeStore = MockVideoDisplayModeStore();
    savedProgress = <int>[];
    serviceArgs = <({int index, int count, num number, num? extension})>[];
  });

  tearDown(() async {
    if (cubitOrNull != null && !cubitOrNull!.isClosed) await cubitOrNull!.close();
    await player.close();
    userNotifier.dispose();
    videoInfoNotifier.dispose();
    animeNotifier.dispose();
    episodesInfoNotifier.dispose();
    mediaListEntryNotifier.dispose();
    extensionNotifier.dispose();
    episodesNotifier.dispose();
    reloadNotifier.dispose();
  });

  group('first opened episode', () {
    test('reads the loaded list and anime for [0,1,2,3,4] episode 4', () async {
      final EpisodeList list = EpisodeList.fromEpisodes(doubles(0, 4), total: 24);
      animeNotifier.updateSelectedAnime(animeWithEpisodes(24));
      episodesNotifier.updateSelectedEpisodes(list);
      videoInfoNotifier.updateVideoInfo(
        VideoInfoModel(
          currentVideo: _videoWithUrl('https://example.com/4.mp4'),
          alternativeVideos: <ext.Video>[_videoWithUrl('https://example.com/4.mp4')],
          videoIndex: 0,
          playlistIndex: 4,
        ),
      );
      await startCubit(
        episodes: doubles(0, 4),
        anime: animeWithEpisodes(24),
        url: 'https://example.com/4.mp4',
        playlistIndex: 4,
      );
      expect(serviceArgs.single.number, 4);
    });

    test('13-24 with total 24 gives the service 14', () async {
      await startCubit(episodes: doubles(13, 24), anime: animeWithEpisodes(24), url: 'https://x/14.mp4', playlistIndex: 1);
      expect(serviceArgs.single.number, 14);
    });

    test('13-24 with total 12 gives the service 2 and extension number 14', () async {
      await startCubit(episodes: doubles(13, 24), anime: animeWithEpisodes(12), url: 'https://x/14.mp4', playlistIndex: 1);
      expect(serviceArgs.single.number, 2);
      expect(serviceArgs.single.extension, 14);
    });
  });

  group('episode flow through VideoCubit', () {
    test('later season 13-24 of 12: rows, opening, header, progress and file', () async {
      torrentService.fileStats = <TorrentFileStat>[
        for (int i = 13; i <= 24; i++)
          TorrentFileStat(id: i - 12, length: 100, path: 'Show/Show - $i.mkv'),
      ];
      await startCubit(
        episodes: doubles(13, 24),
        anime: animeWithEpisodes(12),
        url: 'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01',
      );
      final EpisodeList list = cubitOrNull!.state.extensionEpisodeResults;
      expect(list.rowNumbers(count: 12), <int>[for (int i = 1; i <= 12; i++) i]);
      expect(list.numbering.indexOf(2), 1);

      await cubitOrNull!.navigateToEpisode(1);
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 2);
      expect(cubitOrNull!.episodeLabelOf(cubitOrNull!.state.videoInfo), '2');
      expect(player.mediaWrites.last, endsWith('/2'));
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, <int>[2]);
    });

    test('unknown total with a list from 13 opens but records nothing', () async {
      await startCubit(
        episodes: doubles(13, 24),
        anime: animeWithEpisodes(0),
        url: 'https://x/ep.mp4',
      );
      expect(cubitOrNull!.state.extensionEpisodeResults.numbering.indexOf(13), 0);
      await cubitOrNull!.navigateToEpisode(0);
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 13);
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, isEmpty);
    });

    test('a movie with one episode (number unset or 1) is still recorded as watched', () async {
      for (final double number in <double>[-1, 1]) {
        savedProgress.clear();
        player = FakePlayer();
        await startCubit(
          episodes: <JSEpisode>[episodeWithNumber(number)],
          anime: animeWithEpisodes(1),
          url: 'https://example.com/movie.mp4',
        );
        await cubitOrNull!.navigateToEpisode(0);
        expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 1);
        await cubitOrNull!.markEpisodeAsWatched();
        expect(savedProgress, <int>[1], reason: 'movie number $number must be recorded as watched');
        if (cubitOrNull != null && !cubitOrNull!.isClosed) await cubitOrNull!.close();
        cubitOrNull = null;
        await player.close();
      }
    });

    test('an extra numbered 0 shows its name and is not progress', () async {
      await startCubit(
        episodes: <JSEpisode>[episodeWithNumber(0, name: 'Preview'), episodeWithNumber(1)],
        anime: animeWithEpisodes(12),
        url: 'https://example.com/extra.mp4',
      );
      await cubitOrNull!.navigateToEpisode(0);
      expect(cubitOrNull!.episodeLabelOf(cubitOrNull!.state.videoInfo), 'Preview');
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, isEmpty);
    });

    test('12 never opens 12.5 and fractional progress is not written', () async {
      await startCubit(
        episodes: <JSEpisode>[episodeWithNumber(12.5), episodeWithNumber(12)],
        anime: animeWithEpisodes(12),
        url: 'https://example.com/12.mp4',
      );
      final EpisodeList list = cubitOrNull!.state.extensionEpisodeResults;
      expect(list.numbering.indexOf(12), 1);
      expect(list.numbering.indexOf(12.5), 0);
      await cubitOrNull!.navigateToEpisode(1);
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 12);
      await cubitOrNull!.navigateToEpisode(0);
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 12.5);
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, isEmpty);
    });

    test('missing episode is not found', () async {
      await startCubit(
        episodes: <JSEpisode>[episodeWithNumber(1), episodeWithNumber(2), episodeWithNumber(4)],
        anime: animeWithEpisodes(12),
        url: 'https://example.com/ep.mp4',
      );
      expect(cubitOrNull!.state.extensionEpisodeResults.numbering.indexOf(3), -1);
    });

    test('dubs: next skips another dub and prefers the same scanlator', () async {
      await startCubit(
        episodes: <JSEpisode>[
          episodeWithNumber(1, scanlator: 'SubA'),
          episodeWithNumber(1, scanlator: 'SubB'),
          episodeWithNumber(2, scanlator: 'SubA'),
          episodeWithNumber(2, scanlator: 'SubB'),
        ],
        anime: animeWithEpisodes(12),
        url: 'https://example.com/ep.mp4',
      );
      expect(cubitOrNull!.nextEpisodePlaylistIndex, 2);
      await cubitOrNull!.skipToNextEpisode();
      expect(cubitOrNull!.state.videoInfo.playlistIndex, 2);
      expect(cubitOrNull!.previousEpisodePlaylistIndex, 0);
    });

    test('abandoned navigation: slow 12 then 3 leaves 3 as header and progress', () async {
      final Completer<void> entered = Completer<void>();
      final Completer<TorrentStatus?> pending = Completer<TorrentStatus?>();
      torrentService.waitEntered = entered;
      torrentService.pendingWait = pending;
      await startCubit(
        episodes: doubles(1, 12),
        anime: animeWithEpisodes(12),
        url: 'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01',
        magnetEpisodes: <double>{12},
      );
      final EpisodeList list = cubitOrNull!.state.extensionEpisodeResults;
      final Future<void> slow = cubitOrNull!.navigateToEpisode(list.numbering.indexOf(12));
      await entered.future;
      await cubitOrNull!.navigateToEpisode(list.numbering.indexOf(3));
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 3);
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, <int>[3]);
      pending.complete(null);
      await slow;
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 3);
      expect(savedProgress, <int>[3]);
    });

    test('a batch without the chosen episode keeps the previous one and its progress', () async {
      torrentService.fileStats = <TorrentFileStat>[
        for (int i = 1; i <= 11; i++) TorrentFileStat(id: i, length: 100, path: 'Show/Show - $i.mkv'),
      ];
      await startCubit(
        episodes: doubles(1, 12),
        anime: animeWithEpisodes(12),
        url: 'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01',
        playlistIndex: 10,
        magnetEpisodes: <double>{12},
      );
      await cubitOrNull!.navigateToEpisode(11);
      expect(player.mediaWrites, isEmpty);
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 11);
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, <int>[11]);
    });

    test('switching server while an episode loads plays and records that episode', () async {
      final Completer<void> entered = Completer<void>();
      final Completer<TorrentStatus?> pending = Completer<TorrentStatus?>();
      torrentService.waitEntered = entered;
      torrentService.pendingWait = pending;
      await startCubit(
        episodes: doubles(1, 12),
        anime: animeWithEpisodes(12),
        url: 'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01',
        playlistIndex: 11,
        magnetEpisodes: <double>{3},
      );
      final Future<void> slow = cubitOrNull!.navigateToEpisode(2);
      await entered.future;
      expect(cubitOrNull!.selectableServers, hasLength(2));
      await cubitOrNull!.selectVideoServer(1);
      pending.complete(null);
      await slow;
      expect(player.mediaWrites, <String>['https://example.com/b3.0.mp4']);
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 3);
      expect(cubitOrNull!.state.videoInfo.videoIndex, 1);
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, <int>[3]);
    });

    test('a failing second server of a loading episode leaves the old episode', () async {
      final Completer<void> entered = Completer<void>();
      final Completer<TorrentStatus?> pending = Completer<TorrentStatus?>();
      torrentService.waitEntered = entered;
      torrentService.pendingWait = pending;
      await startCubit(
        episodes: doubles(1, 12),
        anime: animeWithEpisodes(12),
        url: 'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01',
        playlistIndex: 11,
        magnetEpisodes: <double>{3},
      );
      final Future<void> slow = cubitOrNull!.navigateToEpisode(2);
      await entered.future;
      final Future<void> again = cubitOrNull!.selectVideoServer(0);
      pending.complete(null);
      await Future.wait(<Future<void>>[slow, again]);
      expect(player.mediaWrites, isEmpty);
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 12);
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, <int>[12]);
    });

    test('an episode without videos chosen while 3 is prepared keeps 3', () async {
      await startCubit(
        episodes: doubles(1, 12),
        anime: animeWithEpisodes(12),
        url: 'https://x/ep.mp4',
        playlistIndex: 11,
        withoutVideos: <double>{5},
      );
      final Completer<void> prepare = Completer<void>();
      player.pendingPrepare = prepare;
      final Future<void> slow = cubitOrNull!.navigateToEpisode(2);
      await pumpEventQueue();
      final Future<void> empty = cubitOrNull!.navigateToEpisode(4);
      expect(cubitOrNull!.selectableServers, isEmpty, reason: 'its servers are not known yet');
      await empty;
      prepare.complete();
      await slow;
      expect(player.mediaWrites.last, 'https://example.com/ep3.0.mp4');
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 3);
      expect(cubitOrNull!.selectableServers, cubitOrNull!.state.videoInfo.alternativeVideos);
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, <int>[3]);
    });

    test('a failing server chosen while 3 is prepared keeps 3', () async {
      final Completer<void> entered = Completer<void>();
      final Completer<TorrentStatus?> pending = Completer<TorrentStatus?>();
      torrentService.waitEntered = entered;
      torrentService.pendingWait = pending;
      await startCubit(
        episodes: doubles(1, 12),
        anime: animeWithEpisodes(12),
        url: 'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01',
        playlistIndex: 11,
        magnetEpisodes: <double>{3},
      );
      final Future<void> slow = cubitOrNull!.navigateToEpisode(2);
      await entered.future;
      final Completer<void> prepare = Completer<void>();
      player.pendingPrepare = prepare;
      final Future<void> working = cubitOrNull!.selectVideoServer(1);
      await pumpEventQueue();
      final Future<void> failing = cubitOrNull!.selectVideoServer(0);
      pending.complete(null);
      await failing;
      prepare.complete();
      await Future.wait(<Future<void>>[slow, working]);
      expect(player.mediaWrites.last, 'https://example.com/b3.0.mp4');
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 3);
      expect(cubitOrNull!.state.videoInfo.videoIndex, 1);
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, <int>[3]);
    });

    test('a slow episode never starts after a later choice without videos', () async {
      final Completer<void> entered = Completer<void>();
      final Completer<TorrentStatus?> pending = Completer<TorrentStatus?>();
      torrentService.waitEntered = entered;
      torrentService.pendingWait = pending;
      await startCubit(
        episodes: doubles(1, 12),
        anime: animeWithEpisodes(12),
        url: 'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01',
        magnetEpisodes: <double>{12},
        withoutVideos: <double>{5},
      );
      final Future<void> slow = cubitOrNull!.navigateToEpisode(11);
      await entered.future;
      await cubitOrNull!.navigateToEpisode(4);
      pending.complete(await torrentService.getTorrent(''));
      await slow;
      expect(player.mediaWrites, isEmpty);
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 1);
    });

    testWidgets('every listed episode can be opened when the total is unknown', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1920, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await startCubit(episodes: doubles(13, 24), anime: animeWithEpisodes(0), url: 'https://x/ep.mp4', pump: false);
      await tester.pumpWidget(ScreenUtilInit(
        designSize: const Size(1920, 2400),
        child: localizedApp(home: Scaffold(body: EpisodeListDrawer(cubit: cubitOrNull!))),
      ));
      await tester.pump();
      await tester.pump();
      final List<UnyoEpisodeButton> rows =
          tester.widgetList<UnyoEpisodeButton>(find.byType(UnyoEpisodeButton)).toList();
      expect(rows.map((UnyoEpisodeButton b) => b.episodeNumber), contains(13));
      expect(rows.every((UnyoEpisodeButton b) => b.released >= b.episodeNumber), isTrue);
      await tester.pumpWidget(const SizedBox());
      await cubitOrNull!.close();
      cubitOrNull = null;
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('rows for 13-24 of 12 are labelled 1-12', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1920, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await startCubit(episodes: doubles(13, 24), anime: animeWithEpisodes(12), url: 'https://x/ep.mp4', pump: false);
      await tester.pumpWidget(ScreenUtilInit(
        designSize: const Size(1920, 2400),
        child: localizedApp(home: Scaffold(body: EpisodeListDrawer(cubit: cubitOrNull!))),
      ));
      await tester.pump();
      await tester.pump();
      final List<int> labels = tester.widgetList<UnyoEpisodeButton>(find.byType(UnyoEpisodeButton))
          .map((UnyoEpisodeButton b) => b.episodeNumber)
          .toList();
      expect(labels, <int>[for (int i = 1; i <= 12; i++) i]);
      await tester.pumpWidget(const SizedBox());
      await cubitOrNull!.close();
      cubitOrNull = null;
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('rows for a list with 12.5 never show 12.5', (WidgetTester tester) async {
      await startCubit(
        episodes: <JSEpisode>[episodeWithNumber(1), episodeWithNumber(2), episodeWithNumber(12.5)],
        anime: animeWithEpisodes(12),
        url: 'https://x/ep.mp4',
        pump: false,
      );
      tester.view.physicalSize = const Size(1920, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(ScreenUtilInit(
        designSize: const Size(1920, 2400),
        child: localizedApp(home: Scaffold(body: EpisodeListDrawer(cubit: cubitOrNull!))),
      ));
      await tester.pump();
      await tester.pump();
      final List<int> labels = tester.widgetList<UnyoEpisodeButton>(find.byType(UnyoEpisodeButton))
          .map((UnyoEpisodeButton b) => b.episodeNumber)
          .toList();
      expect(labels, isNot(contains(12.5)));
      expect(labels, containsAll(<int>[1, 2]));
      await tester.pumpWidget(const SizedBox());
      await cubitOrNull!.close();
      cubitOrNull = null;
      await tester.pump(const Duration(seconds: 1));
    });

    test('the episode-not-available notice uses the details screen message keys', () async {
      await startCubit(
        episodes: <JSEpisode>[episodeWithNumber(1), episodeWithNumber(2)],
        anime: animeWithEpisodes(12),
        url: 'https://example.com/ep.mp4',
      );
      cubitOrNull!.showEpisodeNotAvailable();
      final ShowSnackbarEffect effect = cubitOrNull!.state.effects.whereType<ShowSnackbarEffect>().last;
      expect(effect.titleKey, 'error_extension_error_title');
      expect(effect.messageKey, 'error_only_n_episodes_found');
      expect(effect.messageArgs?['count'], '2');
    });
  });
}
