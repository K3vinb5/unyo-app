import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:retry/retry.dart';

import 'package:unyo_lib/jmodels/jsepisode.dart';
import 'package:unyo/application/cubits/video_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/video_state.dart';
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/di/locator.dart' show sl;
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/factories/anime_repository_factory.dart';
import 'package:unyo/core/notification/anime_notifier.dart';
import 'package:unyo/core/notification/episode_info_notifier.dart';
import 'package:unyo/core/notification/episodes_notifier.dart';
import 'package:unyo/core/notification/extension_notifier.dart';
import 'package:unyo/core/notification/media_list_entry_notifier.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/notification/video_info_notifier.dart';
import 'package:unyo/core/services/api/dto/aniskip/aniskip_times_entity.dart';
import 'package:unyo/core/services/api/graphql/graphql_service.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/api/http/response_cache_scope.dart';
import 'package:unyo/core/services/media/media_id_service.dart';
import 'package:unyo/core/services/video/video_display_mode_store.dart';
import 'package:unyo/data/models/mal/media/mal_anime_model.dart';
import 'package:unyo/data/repositories/anime_repository_anilist.dart';
import 'package:unyo/data/repositories/anime_repository_mal.dart';
import 'package:unyo/data/repositories/anime_repository_shikimori.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/data/repositories/media_mapping_repository_anizip.dart';
import 'package:unyo/data/repositories/media_mapping_repository_mal.dart';
import 'package:unyo/data/repositories/media_mapping_repository_shikimori.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/airing_episode.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/media/video_info.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/media_id_cache.dart';
import 'package:unyo/domain/utils/episode_list.dart';

class MockUserNotifier extends Mock implements UserNotifier {}
class MockVideoInfoNotifier extends Mock implements VideoInfoNotifier {}
class MockAnimeNotifier extends Mock implements AnimeNotifier {}
class MockEpisodesInfoNotifier extends Mock implements EpisodesInfoNotifier {}
class MockExtensionNotifier extends Mock implements ExtensionNotifier {}
class MockEpisodesNotifier extends Mock implements EpisodesNotifier {}
class MockReloadNotifier extends Mock implements ReloadNotifier {}
class MockExtensionRepository extends Mock implements ExtensionRepositoryAniyomi {}
class MockVideoDisplayModeStore extends Mock implements VideoDisplayModeStore {}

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

  const TitleModel title = TitleModel(
    romaji: 'Show',
    english: 'Show',
    nativeTitle: '',
    userPreferred: 'Show',
  );

  MalAnimeModel malRecord() => MalAnimeModel(
        id: 21,
        idMal: 21,
        title: title,
        averageScore: 0,
        bannerImage: '',
        countryOfOrigin: 'JP',
        coverImage: '',
        description: '',
        duration: 0,
        endDate: '0/0/0',
        startDate: '0/0/0',
        episodes: 24,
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

  test('one timeout leaves the entry unread; the next attempt reads progress 12 and writes no lower progress', () async {
    await sl.reset();
    sl.registerSingleton<Logger>(Logger(level: Level.off));
    sl.registerSingleton<ResponseCacheScope>(ResponseCacheScope());
    sl.registerSingleton<MediaIdCache>(InMemoryMediaIdCache());

    bool aniZipTimesOut = true;
    int aniZipCalls = 0;
    int anilistCalls = 0;
    final List<http.Request> writes = <http.Request>[];
    final Uri anilistUri = Uri.parse(config.anilistGraphQLEndpoint);

    final http.Client mockClient = MockClient((http.Request request) async {
      if (request.url.host == anilistUri.host &&
          request.method == 'POST' &&
          request.body.contains('mutation')) {
        writes.add(request);
      }
      if (request.url.host == 'api.ani.zip') {
        aniZipCalls++;
        if (aniZipTimesOut) throw TimeoutException('ani.zip timeout');
        return http.Response(
          jsonEncode(<String, dynamic>{
            'mappings': <String, dynamic>{'mal_id': 21, 'anilist_id': 170942},
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      }
      if (request.url.host == anilistUri.host && request.method == 'POST') {
        anilistCalls++;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'data': <String, dynamic>{
              'Media': <String, dynamic>{
                'mediaListEntry': <String, dynamic>{
                  'progress': 12,
                  'score': 0,
                  'repeat': 0,
                  'status': 'CURRENT',
                  'startedAt': <String, dynamic>{'day': 1, 'month': 1, 'year': 2024},
                  'completedAt': <String, dynamic>{'day': 0, 'month': 0, 'year': 0},
                  'customLists': <Object>[],
                  'progressVolumes': 0,
                },
              },
            },
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    final HttpService httpService = HttpService(
      client: mockClient,
      timeout: const Duration(seconds: 1),
      retryOptions: const RetryOptions(maxAttempts: 1),
    );
    sl.registerSingleton<HttpService>(httpService);
    sl.registerSingleton<GraphQLService>(
      GraphQLService(httpService: httpService, endpoint: config.anilistGraphQLEndpoint),
      instanceName: config.anilistGraphQlService,
    );
    sl.registerSingleton<GraphQLService>(
      GraphQLService(httpService: httpService, endpoint: config.shikimoriGraphQLEndpoint),
      instanceName: config.shikimoriGraphQlService,
    );
    sl.registerSingleton<MediaMappingRepositoryAnizip>(MediaMappingRepositoryAnizip());
    sl.registerSingleton<MediaMappingRepositoryShikimori>(MediaMappingRepositoryShikimori());
    sl.registerSingleton<MediaMappingRepositoryMal>(MediaMappingRepositoryMal());
    sl.registerSingleton<MediaIdService>(
      MediaIdService(
        cache: sl<MediaIdCache>(),
        aniZipLookup: sl<MediaMappingRepositoryAnizip>(),
        mappingLookup: CompositeMediaMappingLookup(<MediaMappingLookup>[
          sl<MediaMappingRepositoryShikimori>(),
          sl<MediaMappingRepositoryMal>(),
        ]),
      ),
    );
    sl.registerSingleton<AnimeRepositoryAnilist>(AnimeRepositoryAnilist());
    sl.registerSingleton<AnimeRepositoryShikimori>(AnimeRepositoryShikimori());
    sl.registerSingleton<AnimeRepositoryMal>(AnimeRepositoryMal());
    final AnimeRepositoryFactory factory = AnimeRepositoryFactory();

    final User user = const UserModel(
      id: '1',
      name: 'ani',
      settings: SettingsModel(userService: Service.anilist, metadataService: Service.anilist),
      avatarImage: '',
      bannerImage: '',
    );
    final MediaListEntryNotifier entryNotifier = MediaListEntryNotifier();
    addTearDown(entryNotifier.dispose);
    final MockUserNotifier userNotifier = MockUserNotifier();
    final MockVideoInfoNotifier videoInfoNotifier = MockVideoInfoNotifier();
    final MockAnimeNotifier animeNotifier = MockAnimeNotifier();
    final MockEpisodesInfoNotifier episodesInfoNotifier = MockEpisodesInfoNotifier();
    final MockExtensionNotifier extensionNotifier = MockExtensionNotifier();
    final MockEpisodesNotifier episodesNotifier = MockEpisodesNotifier();
    final MockReloadNotifier reloadNotifier = MockReloadNotifier();
    final MockExtensionRepository extensionRepository = MockExtensionRepository();
    final MockVideoDisplayModeStore displayModeStore = MockVideoDisplayModeStore();
    when(() => userNotifier.userStream).thenAnswer((_) => const Stream<User>.empty());
    when(() => videoInfoNotifier.videoInfoStream).thenAnswer((_) => const Stream<VideoInfo>.empty());
    when(() => animeNotifier.animeStream).thenAnswer((_) => const Stream<Anime>.empty());
    when(() => episodesInfoNotifier.episodeInfoStream).thenAnswer((_) => const Stream.empty());
    when(() => extensionNotifier.extensionStream).thenAnswer((_) => const Stream<Extension>.empty());
    when(() => episodesNotifier.episodesStream).thenAnswer((_) => const Stream.empty());
    when(() => reloadNotifier.reloadStream).thenAnswer((_) => const Stream.empty());

    final _TestableVideoCubit videoCubit = _TestableVideoCubit(
      userNotifier,
      videoInfoNotifier,
      animeNotifier,
      episodesInfoNotifier,
      entryNotifier,
      extensionNotifier,
      episodesNotifier,
      extensionRepository,
      factory,
      reloadNotifier,
      displayModeStore,
    );
    addTearDown(videoCubit.close);
    videoCubit.seed(VideoState(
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
    ));

    // First attempt: the mapping transport times out -> the entry read throws
    // -> the cubit keeps the entry unread and sends no write.
    await videoCubit.markEpisodeAsWatched();
    expect(aniZipCalls, greaterThan(0));
    expect(entryNotifier.currentEntryRead, isFalse,
        reason: 'a timeout entry read must leave the entry unread');
    expect(writes, isEmpty, reason: 'a failed entry read must send no list write');
    expect(
      videoCubit.state.effects.whereType<ShowSnackbarEffect>().any(
            (ShowSnackbarEffect e) => e.titleKey == 'error_progress_not_saved',
          ),
      isTrue,
    );

    // Next attempt: mapping succeeds, the entry read returns progress 12, and
    // marking episode 3 must not write a lower progress.
    aniZipTimesOut = false;
    await videoCubit.markEpisodeAsWatched();
    expect(entryNotifier.currentEntryRead, isTrue);
    expect(entryNotifier.currentMediaListEntry.progress, 12);
    expect(anilistCalls, 1);
    expect(writes, isEmpty, reason: 'progress 12 is ahead of episode 3, so nothing lower is written');
  });
}
