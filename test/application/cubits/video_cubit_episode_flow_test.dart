// External dependencies
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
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
import 'package:unyo/core/notification/reload/reload_type.dart';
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
import 'package:unyo/domain/entities/media/episode_info.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/media/video_info.dart';
import 'package:unyo/domain/entities/torrent/torrent_file_stat.dart';
import 'package:unyo/domain/entities/torrent/torrent_status.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';

class MockUserNotifier extends Mock implements UserNotifier {}
class MockVideoInfoNotifier extends Mock implements VideoInfoNotifier {}
class MockAnimeNotifier extends Mock implements AnimeNotifier {}
class MockEpisodesInfoNotifier extends Mock implements EpisodesInfoNotifier {}
class MockMediaListEntryNotifier extends Mock implements MediaListEntryNotifier {}
class MockExtensionNotifier extends Mock implements ExtensionNotifier {}
class MockEpisodesNotifier extends Mock implements EpisodesNotifier {}
class MockReloadNotifier extends Mock implements ReloadNotifier {}
class MockExtensionRepositoryAniyomi extends Mock implements ExtensionRepositoryAniyomi {}
class MockAnimeRepository extends Mock implements AnimeRepository {}
class MockVideoDisplayModeStore extends Mock implements VideoDisplayModeStore {}
class MockHttpService extends Mock implements HttpService {}
class MockJSEpisode extends Mock implements JSEpisode {}
class MockJString extends Mock implements JString {}

JSEpisode episodeWithNumber(num number, {String? scanlator}) {
  final JSEpisode episode = MockJSEpisode();
  when(() => episode.getEpisode_number()).thenReturn(number.toDouble());
  if (scanlator == null) {
    when(() => episode.getScanlator()).thenReturn(null);
  } else {
    final MockJString jString = MockJString();
    when(() => jString.toDartString()).thenReturn(scanlator);
    when(() => episode.getScanlator()).thenReturn(jString);
  }
  return episode;
}

class FakeTorrentService implements TorrentService {
  String hash = 'ABCDEF0123456789ABCDEF0123456789ABCDEF01';
  List<TorrentFileStat> fileStats = const <TorrentFileStat>[];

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
  }) async => null;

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

  @override
  Future<int> prepare({
    int position = 0,
    mdk.SeekFlag flags = const mdk.SeekFlag(mdk.SeekFlag.defaultFlags),
    Future<bool> Function()? callback,
    bool reply = false,
  }) async => 1;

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
  late MockUserNotifier userNotifier;
  late MockVideoInfoNotifier videoInfoNotifier;
  late MockAnimeNotifier animeNotifier;
  late MockEpisodesInfoNotifier episodesInfoNotifier;
  late MockMediaListEntryNotifier mediaListEntryNotifier;
  late MockExtensionNotifier extensionNotifier;
  late MockEpisodesNotifier episodesNotifier;
  late MockReloadNotifier reloadNotifier;
  late MockExtensionRepositoryAniyomi extensionRepository;
  late MockAnimeRepository animeRepository;
  late MockVideoDisplayModeStore displayModeStore;
  late StreamController<VideoInfo> videoInfoController;
  late StreamController<Anime> animeController;
  late StreamController<List<JSEpisode>> episodesController;
  late StreamController<MediaListEntry> mediaListEntryController;
  late List<int> savedProgress;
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

  Anime animeWithEpisodes(int episodes, {int nextAiring = -1}) => AnimeModel.empty().copyWith(
    id: 1,
    idMal: 58514,
    episodes: episodes,
    title: const TitleModel(romaji: 'Show', english: 'Show', nativeTitle: 'Show', userPreferred: 'Show'),
    nextAiringEpisode: AiringEpisodeModel(episode: nextAiring, airingAt: '0'),
  );

  Future<void> startCubit({
    required List<JSEpisode> episodes,
    required Anime anime,
    required List<ext.Video> videos,
    String magnetUrl = 'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01',
  }) async {
    when(() => userNotifier.userStream).thenAnswer((_) => const Stream<User>.empty());
    when(() => videoInfoNotifier.videoInfoStream).thenAnswer((_) => videoInfoController.stream);
    when(() => animeNotifier.animeStream).thenAnswer((_) => animeController.stream);
    when(() => episodesInfoNotifier.episodeInfoStream).thenAnswer((_) => const Stream<List<EpisodeInfo>>.empty());
    when(() => mediaListEntryNotifier.mediaListEntryStream).thenAnswer((_) => mediaListEntryController.stream);
    when(() => extensionNotifier.extensionStream).thenAnswer((_) => Stream<Extension>.value(testExtension));
    when(() => episodesNotifier.episodesStream).thenAnswer((_) => episodesController.stream);
    when(() => reloadNotifier.reloadStream).thenAnswer((_) => const Stream<ReloadType>.empty());
    when(() => reloadNotifier.emitReload(any())).thenReturn(null);
    when(() => animeRepository.updateMediaListEntry(any(), any(), any())).thenAnswer((Invocation invocation) async {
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
      videoServiceFactory: (VideoInfo videoInfo, num episodeNumber) => VideoService(
        video: videoInfo.currentVideo,
        alternativeVideos: videoInfo.alternativeVideos,
        videoIndex: videoInfo.videoIndex,
        episodeIndex: videoInfo.playlistIndex,
        episodeNumber: episodeNumber,
        onErrorCallback: (_) {},
        player: player,
      ),
      videoListLoader: (Extension? extension, JSEpisode? episode) async {
        final String url = magnetUrl;
        return <ext.Video>[_videoWithUrl(url)];
      },
      playbackSessionFactory: () => NoopPlaybackSession(),
      castDevicesLoader: () async => const [],
    );

    animeController.add(anime);
    episodesController.add(episodes);
    mediaListEntryController.add(MediaListEntryModel.empty());
    await pumpEventQueue();
    videoInfoController.add(
      VideoInfoModel(
        currentVideo: _videoWithUrl(magnetUrl),
        alternativeVideos: videos.isNotEmpty ? videos : <ext.Video>[_videoWithUrl(magnetUrl)],
        videoIndex: 0,
        playlistIndex: 0,
      ),
    );
    await pumpEventQueue();
  }

  setUpAll(() {
    registerFallbackValue(MediaListEntryModel.empty());
    registerFallbackValue(AnimeModel.empty());
    registerFallbackValue(ExtensionModel.empty());
    registerFallbackValue(UserModel.empty());
    registerFallbackValue(ReloadType.empty);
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
    userNotifier = MockUserNotifier();
    videoInfoNotifier = MockVideoInfoNotifier();
    animeNotifier = MockAnimeNotifier();
    episodesInfoNotifier = MockEpisodesInfoNotifier();
    mediaListEntryNotifier = MockMediaListEntryNotifier();
    extensionNotifier = MockExtensionNotifier();
    episodesNotifier = MockEpisodesNotifier();
    reloadNotifier = MockReloadNotifier();
    extensionRepository = MockExtensionRepositoryAniyomi();
    animeRepository = MockAnimeRepository();
    displayModeStore = MockVideoDisplayModeStore();
    videoInfoController = StreamController<VideoInfo>.broadcast();
    animeController = StreamController<Anime>.broadcast();
    episodesController = StreamController<List<JSEpisode>>.broadcast();
    mediaListEntryController = StreamController<MediaListEntry>.broadcast();
    savedProgress = <int>[];
  });

  tearDown(() async {
    if (cubitOrNull != null && !cubitOrNull!.isClosed) await cubitOrNull!.close();
    await player.close();
    await videoInfoController.close();
    await animeController.close();
    await episodesController.close();
    await mediaListEntryController.close();
  });

  group('episode flow through VideoCubit', () {
    test('chosen episode 4 in a 0..4 list plays file 04, shows header 4 and records 4', () async {
      torrentService.fileStats = <TorrentFileStat>[
        for (int i = 1; i <= 4; i++)
          TorrentFileStat(id: i, length: 1, path: 'Show/Show - 0$i.mkv'),
      ];
      await startCubit(
        episodes: <JSEpisode>[
          for (int i = 0; i <= 4; i++) episodeWithNumber(i),
        ],
        anime: animeWithEpisodes(24),
        videos: <ext.Video>[_videoWithUrl('magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01')],
      );

      await cubitOrNull!.navigateToEpisode(4);

      expect(player.mediaWrites.last, endsWith('/4'), reason: 'episode 4 must select file 04, not position 5');
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 4);
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, <int>[4]);
    });

    test('episode 4 in a gappy 1,2,4 list plays file 04 and records 4', () async {
      torrentService.fileStats = <TorrentFileStat>[
        for (int i = 1; i <= 4; i++)
          TorrentFileStat(id: i, length: 1, path: 'Show/Show - 0$i.mkv'),
      ];
      await startCubit(
        episodes: <JSEpisode>[
          episodeWithNumber(1),
          episodeWithNumber(2),
          episodeWithNumber(4),
        ],
        anime: animeWithEpisodes(24),
        videos: <ext.Video>[_videoWithUrl('magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01')],
      );

      await cubitOrNull!.navigateToEpisode(2);

      expect(player.mediaWrites.last, endsWith('/4'));
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 4);
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, <int>[4]);
    });

    test('a movie with one episode (number unset or 1) is still recorded as watched', () async {
      for (final num number in <num>[-1, 1]) {
        savedProgress.clear();
        player = FakePlayer();
        await startCubit(
          episodes: <JSEpisode>[episodeWithNumber(number)],
          anime: animeWithEpisodes(1),
          videos: <ext.Video>[_videoWithUrl('https://example.com/movie.mp4')],
        );
        torrentService.fileStats = const <TorrentFileStat>[];

        await cubitOrNull!.navigateToEpisode(0);

        expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 1);
        await cubitOrNull!.markEpisodeAsWatched();
        expect(savedProgress, <int>[1], reason: 'movie number $number must be recorded as watched');
        if (cubitOrNull != null && !cubitOrNull!.isClosed) await cubitOrNull!.close();
        cubitOrNull = null;
        await player.close();
      }
    });

    test('an extra numbered 0 is not recorded as progress', () async {
      await startCubit(
        episodes: <JSEpisode>[episodeWithNumber(0), episodeWithNumber(1)],
        anime: animeWithEpisodes(12),
        videos: <ext.Video>[_videoWithUrl('https://example.com/extra.mp4')],
      );

      await cubitOrNull!.navigateToEpisode(0);
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 0);
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, isEmpty);
    });

    test('a fractional episode shows its number and never writes progress', () async {
      await startCubit(
        episodes: <JSEpisode>[episodeWithNumber(1), episodeWithNumber(12.5)],
        anime: animeWithEpisodes(12),
        videos: <ext.Video>[_videoWithUrl('https://example.com/recap.mp4')],
      );

      await cubitOrNull!.navigateToEpisode(1);
      expect(cubitOrNull!.episodeNumberOf(cubitOrNull!.state.videoInfo), 12.5);
      await cubitOrNull!.markEpisodeAsWatched();
      expect(savedProgress, isEmpty);
    });

    test('next skips another dub of the same episode and prefers the same scanlator', () async {
      await startCubit(
        episodes: <JSEpisode>[
          episodeWithNumber(1, scanlator: 'SubA'),
          episodeWithNumber(1, scanlator: 'SubB'),
          episodeWithNumber(2, scanlator: 'SubA'),
          episodeWithNumber(2, scanlator: 'SubB'),
        ],
        anime: animeWithEpisodes(12),
        videos: <ext.Video>[_videoWithUrl('https://example.com/ep.mp4')],
      );

      expect(cubitOrNull!.nextEpisodePlaylistIndex, 2);
      await cubitOrNull!.skipToNextEpisode();
      expect(cubitOrNull!.state.videoInfo.playlistIndex, 2);
      expect(cubitOrNull!.previousEpisodePlaylistIndex, 0);
    });

    test('the episode-not-available notice uses the details screen message keys', () async {
      await startCubit(
        episodes: <JSEpisode>[episodeWithNumber(1), episodeWithNumber(2)],
        anime: animeWithEpisodes(12),
        videos: <ext.Video>[_videoWithUrl('https://example.com/ep.mp4')],
      );

      cubitOrNull!.showEpisodeNotAvailable();

      final effect = cubitOrNull!.state.effects.whereType<ShowSnackbarEffect>().last;
      expect(effect.titleKey, 'error_extension_error_title');
      expect(effect.messageKey, 'error_only_n_episodes_found');
      expect(effect.messageArgs?['count'], '2');
    });
  });
}
