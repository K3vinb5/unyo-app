// External dependencies
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo_lib/jmodels/jsepisode.dart';
import 'package:unyo/core/di/locator.dart' show sl;
import 'package:unyo/application/cubits/anime_details_cubit.dart';
import 'package:unyo/application/cubits/video_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/video_state.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/anime_genres_notifier.dart';
import 'package:unyo/core/notification/anime_notifier.dart';
import 'package:unyo/core/notification/episode_info_notifier.dart';
import 'package:unyo/core/notification/episodes_notifier.dart';
import 'package:unyo/core/notification/extension_notifier.dart';
import 'package:unyo/core/notification/media_list_entry_notifier.dart';
import 'package:unyo/core/notification/media_list_notifier.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/notification/video_info_notifier.dart';
import 'package:unyo/core/services/api/dto/aniskip/aniskip_times_entity.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/api/dto/mal/mal_anime_node.dart';
import 'package:unyo/core/services/api/mal/mal_auth_service.dart';
import 'package:unyo/core/services/api/mal/mal_metadata_service.dart';
import 'package:unyo/core/services/api/mal/mal_rate_limiter.dart';
import 'package:unyo/core/services/api/mal/mal_user_rate_service.dart';
import 'package:unyo/core/services/media/media_id_service.dart';
import 'package:unyo/core/services/video/video_display_mode_store.dart';
import 'package:unyo/data/adapters/type_adapters/color_adapter.dart';
import 'package:unyo/data/models/mal/media/mal_anime_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/repositories/anime_repository_mal.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/data/repositories/user_repository_mal.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/list/media_list.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/airing_episode.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/anime_details.dart';
import 'package:unyo/domain/entities/media/episode_info.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/media/video_info.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/entities/extension/video.dart' as ext;
import 'package:unyo/domain/repositories/episode_repository.dart';
import 'package:unyo/domain/repositories/media_id_cache.dart';
import 'package:unyo/domain/repositories/user_repository.dart';
import 'package:unyo/domain/utils/episode_list.dart';
import 'package:unyo/hive_registrar.g.dart';

import '../../core/services/api/shikimori/support/fake_rate_limiter_clock.dart';
import '../../data/repositories/support/fake_mal_wire.dart';

class MockLogger extends Mock implements Logger {}

class MockEpisodeRepository extends Mock implements EpisodeRepository {}

class MockUserRepository extends Mock implements UserRepository {}

class MockUserNotifier extends Mock implements UserNotifier {}

class MockAnimeNotifier extends Mock implements AnimeNotifier {}

class MockAnimeGenresNotifier extends Mock implements AnimeGenresNotifier {}

class MockMediaListNotifier extends Mock implements MediaListNotifier {}

class MockVideoInfoNotifier extends Mock implements VideoInfoNotifier {}

class MockEpisodesInfoNotifier extends Mock implements EpisodesInfoNotifier {}

class MockExtensionNotifier extends Mock implements ExtensionNotifier {}

class MockEpisodesNotifier extends Mock implements EpisodesNotifier {}

class MockReloadNotifier extends Mock implements ReloadNotifier {}

class MockExtensionRepository extends Mock
    implements ExtensionRepositoryAniyomi {}

class MockVideoDisplayModeStore extends Mock implements VideoDisplayModeStore {}

class MockHttpService extends Mock implements HttpService {}

class _TestableVideoCubit extends VideoCubit {
  _TestableVideoCubit(
    super.loggedUserNotifier,
    super.videoInfoNotifier,
    super.selectedAnimeNotifier,
    super.episodesInfoNotifier,
    super.mediaListEntryNotifier,
    super.selectedExtensionNotifier,
    super.selectedEpisodesNotifier,
    super.extensionRepository,
    super.animeRepository,
    super.reloadNotifier,
    super.videoDisplayModeStore,
  );

  void seed(VideoState state) => emit(state);
}

class MockJSEpisode extends Mock implements JSEpisode {}

EpisodeList _episodesOneToThree() => EpisodeList.fromEpisodes(<JSEpisode>[
      for (final double number in <double>[1, 2, 3]) _episode(number),
    ]);

JSEpisode _episode(double number) {
  final MockJSEpisode episode = MockJSEpisode();
  when(() => episode.getEpisode_number()).thenReturn(number);
  return episode;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  bool adaptersRegistered = false;
  late MalWireDouble wire;
  late List<String> authBodies;
  late int tokenStatus;
  late String tokenBody;

  MalUserModel account({String expiresAt = '2000-01-01T00:00:00.000'}) =>
      MalUserModel(
        id: '56789',
        name: 'tester',
        settings: SettingsModel.empty().copyWith(
          userService: Service.mal,
          metadataService: Service.mal,
        ),
        avatarImage: '',
        bannerImage: '',
        accessToken: 'stored-access',
        refreshToken: 'stored-refresh',
        accessTokenExpiresAt: expiresAt,
        profileUrl: '',
      );

  Anime malRecord() => MalAnimeModel(
    id: 58514,
    idMal: 58514,
    title: const TitleModel(
      romaji: 'Show',
      english: 'Show',
      nativeTitle: '',
      userPreferred: 'Show',
    ),
    averageScore: 0,
    bannerImage: '',
    countryOfOrigin: 'JP',
    coverImage: '',
    description: '',
    duration: 0,
    endDate: '0/0/0',
    startDate: '0/0/0',
    episodes: 12,
    genres: const <String>[],
    format: 'TV',
    isAdult: false,
    popularity: 0,
    meanScore: 0,
    season: '',
    status: 'FINISHED',
    isFavourite: false,
    nextAiringEpisode: AiringEpisodeModel.empty(),
  );

  Map<String, dynamic> detailsJson({bool withStatus = false}) =>
      <String, dynamic>{
        'id': 58514,
        'title': 'Show',
        'main_picture': <String, dynamic>{'medium': 'm', 'large': 'l'},
        'media_type': 'tv',
        'status': 'finished_airing',
        'num_episodes': 12,
        if (withStatus)
          'my_list_status': <String, dynamic>{
            'status': 'watching',
            'num_episodes_watched': 1,
            'score': 0,
          },
      };

  setUpAll(() {
    registerFallbackValue(UserModel.empty());
    registerFallbackValue(AnimeModel.empty());
    registerFallbackValue(ExtensionModel.empty());
    registerFallbackValue(MediaListEntryModel.empty());
  });

  setUp(() async {
    await sl.reset();
    sl.registerSingleton<Logger>(Logger(level: Level.off));
    final FakeRateLimiterClock clock = FakeRateLimiterClock();
    sl.registerLazySingleton<MalRateLimiter>(
      () => MalRateLimiter(clock: clock.now, wait: clock.wait),
    );
    tempDir = await Directory.systemTemp.createTemp('unyo_mal_flow_');
    Hive.init(tempDir.path);
    if (!adaptersRegistered) {
      Hive
        ..registerAdapter(ColorAdapter())
        ..registerAdapters();
      adaptersRegistered = true;
    }
    authBodies = <String>[];
    tokenStatus = 400;
    tokenBody = jsonEncode(<String, dynamic>{'error': 'invalid_grant'});
    final http.Client authClient = MockClient((http.Request request) async {
      authBodies.add(request.body);
      return http.Response(
        tokenBody,
        tokenStatus,
        headers: <String, String>{
          'content-type': 'application/json; charset=utf-8',
        },
      );
    });
    sl.registerLazySingleton<MalAuthService>(
      () => MalAuthService(client: authClient),
    );
    final UserRepositoryMal userRepository = UserRepositoryMal(
      UserNotifier(),
      UserNotifier(),
      client: MockClient(
        (http.Request request) async => http.Response('{}', 200),
      ),
    );
    sl.registerSingleton<UserRepositoryMal>(userRepository);
    wire = MalWireDouble();
    sl.registerSingleton<MalMetadataService>(
      MalMetadataService(client: wire.createClient()),
    );
    sl.registerSingleton<MalUserRateService>(
      MalUserRateService(client: wire.createClient()),
    );
  });

  tearDown(() async {
    await Hive.close();
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  Future<void> seedAccount(MalUserModel user) async {
    final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(
      UserRepositoryMal.usersBoxName,
    );
    await box.put(user.name, user);
  }

  test(
    'refresh fails: details shown, entry stays unread, marking episode 3 watched sends no write',
    () async {
      final MalUserModel user = account();
      await seedAccount(user);
      wire.answers = <Object>[
        (200, jsonEncode(detailsJson())),
        (200, jsonEncode(detailsJson())),
      ];

      final MediaListEntryNotifier mediaListEntryNotifier =
          MediaListEntryNotifier();
      addTearDown(mediaListEntryNotifier.dispose);
      final MockUserNotifier userNotifier = MockUserNotifier();
      final MockAnimeNotifier animeNotifier = MockAnimeNotifier();
      final MockAnimeGenresNotifier genresNotifier = MockAnimeGenresNotifier();
      final MockMediaListNotifier mediaListNotifier = MockMediaListNotifier();
      final MockVideoInfoNotifier videoInfoNotifier = MockVideoInfoNotifier();
      final MockEpisodesInfoNotifier episodesInfoNotifier =
          MockEpisodesInfoNotifier();
      final MockExtensionNotifier extensionNotifier = MockExtensionNotifier();
      final MockEpisodesNotifier episodesNotifier = MockEpisodesNotifier();
      final MockReloadNotifier reloadNotifier = MockReloadNotifier();
      final MockEpisodeRepository episodeRepository = MockEpisodeRepository();
      final MockUserRepository userRepository = MockUserRepository();
      final MockExtensionRepository extensionRepository =
          MockExtensionRepository();
      when(
        () => userNotifier.userStream,
      ).thenAnswer((_) => const Stream<User>.empty());
      when(
        () => animeNotifier.animeStream,
      ).thenAnswer((_) => const Stream<Anime>.empty());
      when(
        () => mediaListNotifier.mediaListStream,
      ).thenAnswer((_) => const Stream<MediaList>.empty());
      when(
        () => reloadNotifier.reloadStream,
      ).thenAnswer((_) => const Stream.empty());
      when(
        () => extensionRepository.getInstalledAnimeExtensions(any()),
      ).thenAnswer((_) async => <Extension>{});
      when(
        () => episodeRepository.getEpisodeInfo(
          malId: any(named: 'malId'),
          anilistId: any(named: 'anilistId'),
        ),
      ).thenAnswer((_) async => <EpisodeInfo>[]);
      when(
        () => episodeRepository.getAlternativeImage(
          malId: any(named: 'malId'),
          anilistId: any(named: 'anilistId'),
        ),
      ).thenAnswer((_) async => '');
      when(
        () => episodesInfoNotifier.updateSelectedEpisodeInfo(any()),
      ).thenReturn(null);

      final AnimeRepositoryMal repository = AnimeRepositoryMal();
      final AnimeDetailsCubit detailsCubit = AnimeDetailsCubit(
        repository,
        episodeRepository,
        userNotifier,
        animeNotifier,
        genresNotifier,
        mediaListNotifier,
        videoInfoNotifier,
        extensionRepository,
        userRepository,
        episodesInfoNotifier,
        mediaListEntryNotifier,
        extensionNotifier,
        episodesNotifier,
        reloadNotifier,
        MediaIdService(cache: InMemoryMediaIdCache()),
      );
      addTearDown(detailsCubit.close);
      await pumpEventQueue();

      // Through the real details path: the refresh fails, so the reply is
      // anonymous (`authenticated: false`) and its missing my_list_status must
      // not seed the entry as read.
      final (bool ok, AnimeDetails details) = await repository.getAnimeDetails(
        malRecord(),
        user,
      );
      expect(ok, isTrue);
      expect(
        details.mediaListEntry.progress,
        MediaListEntryModel.empty().progress,
      );

      // Use the cubit with the same real repository + failing auth.
      final StreamController<User> userStream =
          StreamController<User>.broadcast();
      final StreamController<Anime> animeStream =
          StreamController<Anime>.broadcast();
      addTearDown(userStream.close);
      addTearDown(animeStream.close);
      when(() => userNotifier.userStream).thenAnswer((_) => userStream.stream);
      when(
        () => animeNotifier.animeStream,
      ).thenAnswer((_) => animeStream.stream);
      await detailsCubit.close();
      final AnimeDetailsCubit cubit = AnimeDetailsCubit(
        repository,
        episodeRepository,
        userNotifier,
        animeNotifier,
        genresNotifier,
        mediaListNotifier,
        videoInfoNotifier,
        extensionRepository,
        userRepository,
        episodesInfoNotifier,
        mediaListEntryNotifier,
        extensionNotifier,
        episodesNotifier,
        reloadNotifier,
        MediaIdService(cache: InMemoryMediaIdCache()),
      );
      addTearDown(cubit.close);
      await pumpEventQueue();
      userStream.add(user);
      await pumpEventQueue();
      animeStream.add(malRecord());
      await pumpEventQueue();

      // Details are shown (the raw anonymous reply was mapped), but the entry is
      // not marked read because the entry read failed.
      expect(cubit.state.selectedAnime.id, 58514);
      expect(
        mediaListEntryNotifier.currentEntryRead,
        isFalse,
        reason:
            'a failed refresh must leave the entry unread, not publish an empty read',
      );
      await cubit.navigateToVideoPlayer(ext.Video.empty(), 0, 0);

      final MockUserNotifier vUserNotifier = MockUserNotifier();
      final MockVideoInfoNotifier vVideoInfoNotifier = MockVideoInfoNotifier();
      final MockAnimeNotifier vAnimeNotifier = MockAnimeNotifier();
      final MockEpisodesInfoNotifier vEpisodesInfoNotifier =
          MockEpisodesInfoNotifier();
      final MockExtensionNotifier vExtensionNotifier = MockExtensionNotifier();
      final MockEpisodesNotifier vEpisodesNotifier = MockEpisodesNotifier();
      final MockReloadNotifier vReloadNotifier = MockReloadNotifier();
      final MockVideoDisplayModeStore displayModeStore =
          MockVideoDisplayModeStore();
      when(
        () => vUserNotifier.userStream,
      ).thenAnswer((_) => const Stream<User>.empty());
      when(
        () => vVideoInfoNotifier.videoInfoStream,
      ).thenAnswer((_) => const Stream<VideoInfo>.empty());
      when(
        () => vAnimeNotifier.animeStream,
      ).thenAnswer((_) => const Stream<Anime>.empty());
      when(
        () => vEpisodesInfoNotifier.episodeInfoStream,
      ).thenAnswer((_) => const Stream.empty());
      when(
        () => vExtensionNotifier.extensionStream,
      ).thenAnswer((_) => const Stream<Extension>.empty());
      when(
        () => vEpisodesNotifier.episodesStream,
      ).thenAnswer((_) => const Stream.empty());
      when(
        () => vReloadNotifier.reloadStream,
      ).thenAnswer((_) => const Stream.empty());
      sl.registerSingleton<HttpService>(MockHttpService());
      final _TestableVideoCubit videoCubit = _TestableVideoCubit(
        vUserNotifier,
        vVideoInfoNotifier,
        vAnimeNotifier,
        vEpisodesInfoNotifier,
        mediaListEntryNotifier,
        vExtensionNotifier,
        vEpisodesNotifier,
        extensionRepository,
        repository,
        vReloadNotifier,
        displayModeStore,
      );
      addTearDown(videoCubit.close);
      videoCubit.seed(
        VideoState(
          loggedUser: user,
          videoInfo: VideoInfoModel(
            currentVideo: VideoInfoModel.empty().currentVideo,
            alternativeVideos: const [],
            videoIndex: 0,
            playlistIndex: 2,
          ),
          selectedAnime: malRecord(),
          episodesInfo: const [],
          episodesLoaded: false,
          selectedExtension: ExtensionModel.empty(),
          extensionEpisodeResults: _episodesOneToThree(),
          mediaListEntry: MediaListEntryModel.empty(),
          availableCastDevices: const [],
          openingSkipTimes: AniskipTimesResults(),
          endingSkipTimes: AniskipTimesResults(),
          isLoading: false,
        ),
      );

      await videoCubit.markEpisodeAsWatched();

      final Iterable<RecordedMalRequest> writes = wire.requests.where(
        (RecordedMalRequest r) => r.method != 'GET',
      );
      expect(
        writes,
        isEmpty,
        reason:
            'a failed entry read must never send a list write (no data loss)',
      );
      expect(
        videoCubit.state.effects.whereType<ShowSnackbarEffect>().any(
          (ShowSnackbarEffect e) => e.titleKey == 'error_progress_not_saved',
        ),
        isTrue,
      );
    },
  );

  test(
    'a 401 forces a real refresh through UserRepositoryMal with force: true and retries',
    () async {
      final MalUserModel user = account(expiresAt: '2099-01-01T00:00:00.000');
      await seedAccount(user);
      tokenStatus = 200;
      tokenBody = jsonEncode(<String, dynamic>{
        'token_type': 'Bearer',
        'expires_in': 3600,
        'access_token': 'fresh-access',
        'refresh_token': 'fresh-refresh',
      });
      wire.answers = <Object>[
        (401, '{"error":"invalid_token"}'),
        (200, jsonEncode(detailsJson(withStatus: true))),
      ];

      final MalMetadataService service = MalMetadataService(
        client: wire.createClient(),
      );

      final ({MalAnimeNode node, bool authenticated}) reply = await service
          .getAnimeDetails(58514, user);

      expect(
        authBodies,
        hasLength(1),
        reason: 'the 401 must force exactly one token refresh',
      );
      expect(wire.requests, hasLength(2));
      expect(
        wire.requests.first.headers['authorization'],
        'Bearer stored-access',
      );
      expect(
        wire.requests.last.headers['authorization'],
        'Bearer fresh-access',
        reason:
            'force: true must rotate even though the stored expiry is in 2099',
      );
      expect(reply.authenticated, isTrue);
      expect(reply.node.id, 58514);
    },
  );
}
