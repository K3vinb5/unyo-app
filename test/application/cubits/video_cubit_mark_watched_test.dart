// External dependencies
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo_lib/jmodels/jsepisode.dart';
import 'package:unyo/application/cubits/anime_details_cubit.dart';
import 'package:unyo/application/cubits/video_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/video_state.dart';
import 'package:unyo/core/di/locator.dart' show sl;
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/anime_genres_notifier.dart';
import 'package:unyo/core/notification/anime_notifier.dart';
import 'package:unyo/core/notification/episode_info_notifier.dart';
import 'package:unyo/core/notification/episodes_notifier.dart';
import 'package:unyo/core/notification/extension_notifier.dart';
import 'package:unyo/core/notification/media_list_entry_notifier.dart';
import 'package:unyo/core/notification/media_list_notifier.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/notification/video_info_notifier.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/api/dto/aniskip/aniskip_times_entity.dart';
import 'package:unyo/core/services/media/media_id_service.dart';
import 'package:unyo/core/services/video/video_display_mode_store.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/extension/video.dart' as ext;
import 'package:unyo/domain/entities/list/media_list.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/anime_details.dart';
import 'package:unyo/domain/entities/media/episode_info.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/media/video_info.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/episode_repository.dart';
import 'package:unyo/domain/repositories/media_id_cache.dart';
import 'package:unyo/domain/repositories/user_repository.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';
import 'package:logger/logger.dart';
import 'package:unyo/domain/utils/episode_list.dart';

class MockLogger extends Mock implements Logger {}

class MockHttpService extends Mock implements HttpService {}

class MockUserNotifier extends Mock implements UserNotifier {}

class MockVideoInfoNotifier extends Mock implements VideoInfoNotifier {}

class MockAnimeNotifier extends Mock implements AnimeNotifier {}

class MockEpisodesInfoNotifier extends Mock implements EpisodesInfoNotifier {}

class MockExtensionNotifier extends Mock implements ExtensionNotifier {}

class MockEpisodesNotifier extends Mock implements EpisodesNotifier {}

class MockAnimeRepository extends Mock implements AnimeRepository {}

class MockEpisodeRepository extends Mock implements EpisodeRepository {}

class MockAnimeGenresNotifier extends Mock implements AnimeGenresNotifier {}

class MockMediaListNotifier extends Mock implements MediaListNotifier {}

class MockUserRepository extends Mock implements UserRepository {}

class MockExtensionRepositoryAniyomi extends Mock implements ExtensionRepositoryAniyomi {}

class MockJSEpisode extends Mock implements JSEpisode {}

class MockReloadNotifier extends Mock implements ReloadNotifier {}

class MockVideoDisplayModeStore extends Mock implements VideoDisplayModeStore {}

class TestableVideoCubit extends VideoCubit {
  TestableVideoCubit(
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

JSEpisode _numbered(double number) {
  final JSEpisode episode = MockJSEpisode();
  when(() => episode.getEpisode_number()).thenReturn(number);
  return episode;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MockUserNotifier userNotifier;
  late MockVideoInfoNotifier videoInfoNotifier;
  late MockAnimeNotifier animeNotifier;
  late MockEpisodesInfoNotifier episodesInfoNotifier;
  late MediaListEntryNotifier mediaListEntryNotifier;
  late MockExtensionNotifier extensionNotifier;
  late MockEpisodesNotifier episodesNotifier;
  late MockExtensionRepositoryAniyomi extensionRepository;
  late MockAnimeRepository animeRepository;
  late MockReloadNotifier reloadNotifier;
  late MockVideoDisplayModeStore displayModeStore;
  late TestableVideoCubit cubit;

  MalUserModel malUser() => MalUserModel(
        id: '1',
        name: 'tester',
        settings: SettingsModel.empty().copyWith(userService: Service.mal),
        avatarImage: '',
        bannerImage: '',
        accessToken: 'token',
        refreshToken: 'refresh',
        accessTokenExpiresAt: '2099-01-01T00:00:00.000',
        profileUrl: '',
      );

  Anime selectedAnime() => AnimeModel.empty().copyWith(
        id: 100,
        idMal: 100,
        episodes: 24,
        title: const TitleModel(romaji: 'Show', english: 'Show', nativeTitle: '', userPreferred: 'Show'),
      );

  MediaListEntry entry({int progress = 0, String status = 'CURRENT'}) => MediaListEntryModel(
        progress: progress,
        progressVolumes: 0,
        score: 0,
        repeat: 0,
        status: status,
        startedAt: const <String>['~', '~', '~'],
        completedAt: const <String>['~', '~', '~'],
      );

  EpisodeList episodeList(List<double> numbers) => EpisodeList.fromEpisodes(<JSEpisode>[
        for (final double number in numbers) _numbered(number),
      ]);

  VideoState videoState({required MediaListEntry entry, int episodeIndex = 0}) => VideoState(
        loggedUser: malUser(),
        videoInfo: VideoInfoModel(
          currentVideo: VideoInfoModel.empty().currentVideo,
          alternativeVideos: const [],
          videoIndex: 0,
          playlistIndex: episodeIndex,
        ),
        selectedAnime: selectedAnime(),
        episodesInfo: const [],
        episodesLoaded: false,
        selectedExtension: ExtensionModel.empty(),
        extensionEpisodeResults: episodeList(<double>[for (int i = 1; i <= 24; i++) i.toDouble()]),
        mediaListEntry: entry,
        availableCastDevices: const [],
        openingSkipTimes: AniskipTimesResults(),
        endingSkipTimes: AniskipTimesResults(),
        isLoading: false,
      );

  setUpAll(() {
    registerFallbackValue(MediaListEntryModel.empty());
    registerFallbackValue(AnimeModel.empty());
    registerFallbackValue(ExtensionModel.empty());
    registerFallbackValue(UserModel.empty());
  });

  setUp(() async {
    await sl.reset();
    sl.registerSingleton<Logger>(MockLogger());
    sl.registerSingleton<HttpService>(MockHttpService());
    userNotifier = MockUserNotifier();
    videoInfoNotifier = MockVideoInfoNotifier();
    animeNotifier = MockAnimeNotifier();
    episodesInfoNotifier = MockEpisodesInfoNotifier();
    mediaListEntryNotifier = MediaListEntryNotifier();
    extensionNotifier = MockExtensionNotifier();
    episodesNotifier = MockEpisodesNotifier();
    extensionRepository = MockExtensionRepositoryAniyomi();
    animeRepository = MockAnimeRepository();
    reloadNotifier = MockReloadNotifier();
    displayModeStore = MockVideoDisplayModeStore();
    when(() => userNotifier.userStream).thenAnswer((_) => const Stream<User>.empty());
    when(() => videoInfoNotifier.videoInfoStream).thenAnswer((_) => const Stream<VideoInfo>.empty());
    when(() => animeNotifier.animeStream).thenAnswer((_) => const Stream<Anime>.empty());
    when(() => episodesInfoNotifier.episodeInfoStream).thenAnswer((_) => const Stream.empty());
    when(() => extensionNotifier.extensionStream).thenAnswer((_) => const Stream<Extension>.empty());
    when(() => episodesNotifier.episodesStream).thenAnswer((_) => const Stream.empty());
    cubit = TestableVideoCubit(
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
    );
  });

  tearDown(() async {
    await cubit.close();
  });

  group('VideoCubit.markEpisodeAsWatched read safety', () {
    test('skips the write and shows the existing notice when the entry re-read fails', () async {
      mediaListEntryNotifier.updateSelectedMediaListEntry(MediaListEntryModel.empty(), entryRead: false);
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenThrow(Exception('list read failed'));
      cubit.seed(videoState(entry: MediaListEntryModel.empty()));

      await cubit.markEpisodeAsWatched();

      verifyNever(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      final ShowSnackbarEffect notice = cubit.state.effects
          .whereType<ShowSnackbarEffect>()
          .firstWhere((ShowSnackbarEffect effect) => effect.titleKey == 'error_progress_not_saved');
      expect(notice.messageKey, 'error_progress_entry_not_matched');
    });

    test('re-reads before writing when the entry was not read', () async {
      mediaListEntryNotifier.updateSelectedMediaListEntry(MediaListEntryModel.empty(), entryRead: false);
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => entry(progress: 0, status: 'CURRENT'));
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) async => entry(progress: 1, status: 'CURRENT'));
      cubit.seed(videoState(entry: MediaListEntryModel.empty()));

      await cubit.markEpisodeAsWatched();

      verify(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: true)).called(1);
      final MediaListEntry written = verify(() => animeRepository.updateMediaListEntry(captureAny(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .captured
          .single as MediaListEntry;
      expect(written.progress, 1);
      expect(written.status, 'Current');
    });


    test('a delayed re-read writes the captured episode, not the episode switched to meanwhile', () async {
      mediaListEntryNotifier.updateSelectedMediaListEntry(MediaListEntryModel.empty(), entryRead: false);
      final Completer<MediaListEntry> delayedRead = Completer<MediaListEntry>();
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) => delayedRead.future);
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) async => entry(progress: 1, status: 'CURRENT'));
      cubit.seed(videoState(entry: MediaListEntryModel.empty()));

      final Future<void> pending = cubit.markEpisodeAsWatched();
      await pumpEventQueue();
      cubit.seed(cubit.state.copyWith(
        videoInfo: VideoInfoModel(
          currentVideo: VideoInfoModel.empty().currentVideo,
          alternativeVideos: const [],
          videoIndex: 0,
          playlistIndex: 1,
        ),
      ));
      delayedRead.complete(entry(progress: 0, status: 'CURRENT'));
      await pending;

      final MediaListEntry written =
          verify(() => animeRepository.updateMediaListEntry(captureAny(), any(), any(), previousStatus: any(named: 'previousStatus')))
              .captured
              .single as MediaListEntry;
      expect(written.progress, 1, reason: 'the write must use the episode captured before the read, not episode 2');
    });

    test('a title switch during the re-read writes nothing', () async {
      mediaListEntryNotifier.updateSelectedMediaListEntry(MediaListEntryModel.empty(), entryRead: false);
      final Completer<MediaListEntry> delayedRead = Completer<MediaListEntry>();
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) => delayedRead.future);
      cubit.seed(videoState(entry: MediaListEntryModel.empty()));

      final Future<void> pending = cubit.markEpisodeAsWatched();
      await pumpEventQueue();
      cubit.seed(cubit.state.copyWith(
        selectedAnime: AnimeModel.empty().copyWith(
          id: 999,
          idMal: 999,
          title: const TitleModel(romaji: 'Other', english: 'Other', nativeTitle: '', userPreferred: 'Other'),
        ),
      ));
      delayedRead.complete(entry(progress: 0, status: 'CURRENT'));
      await pending;

      verifyNever(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
    });


    test('marking an episode during a rewatch passes the previous Repeating status', () async {
      mediaListEntryNotifier.updateSelectedMediaListEntry(
        entry(progress: 0, status: 'REPEATING'),
        entryRead: true,
      );
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((Invocation invocation) async => invocation.positionalArguments.first as MediaListEntry);
      cubit.seed(videoState(entry: entry(progress: 0, status: 'REPEATING')));

      await cubit.markEpisodeAsWatched();

      final List<dynamic> captured = verify(() => animeRepository.updateMediaListEntry(
            captureAny(),
            any(),
            any(),
            previousStatus: captureAny(named: 'previousStatus'),
          )).captured;
      final MediaListEntry written = captured[0] as MediaListEntry;
      expect(written.progress, 1);
      expect(written.status, 'Repeating');
      expect(captured[1], 'REPEATING',
          reason: 'MAL compares this with the unchanged Repeating status and omits status/flag');
    });

    test('a failed write does not claim the episode was marked complete', () async {
      mediaListEntryNotifier.updateSelectedMediaListEntry(entry(progress: 0), entryRead: true);
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenThrow(HttpServerException(500, 'boom'));
      cubit.seed(videoState(entry: entry(progress: 0)));

      await cubit.markEpisodeAsWatched();

      final Iterable<String> titles =
          cubit.state.effects.whereType<ShowSnackbarEffect>().map((ShowSnackbarEffect e) => e.titleKey);
      expect(titles, isNotEmpty);
      expect(titles, isNot(contains('common_episode_marked_complete')));
      expect(mediaListEntryNotifier.currentMediaListEntry.progress, 0);
    });

    test('a saved episode is published for the details page', () async {
      mediaListEntryNotifier.updateSelectedMediaListEntry(entry(progress: 0), entryRead: true);
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((Invocation invocation) async => invocation.positionalArguments.first as MediaListEntry);
      cubit.seed(videoState(entry: entry(progress: 0)));

      await cubit.markEpisodeAsWatched();

      expect(mediaListEntryNotifier.currentMediaListEntry.progress, 1);
      expect(mediaListEntryNotifier.currentEntryRead, isTrue);
      verify(() => reloadNotifier.emitReload(ReloadType.videoMediaListEntryUpdated)).called(1);
    });

    test('closing the player during the write still reloads the pages', () async {
      mediaListEntryNotifier.updateSelectedMediaListEntry(entry(progress: 0), entryRead: true);
      final Completer<MediaListEntry> write = Completer<MediaListEntry>();
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) => write.future);
      cubit.seed(videoState(entry: entry(progress: 0)));

      final Future<void> pending = cubit.markEpisodeAsWatched();
      await cubit.close();
      write.complete(entry(progress: 1));
      await pending;

      verify(() => reloadNotifier.emitReload(ReloadType.videoMediaListEntryUpdated)).called(1);
      expect(mediaListEntryNotifier.currentMediaListEntry.progress, 0,
          reason: 'another title may own the notifier once the player is gone');
    });

    test('a preview in the extension list does not shift the saved progress', () async {
      mediaListEntryNotifier.updateSelectedMediaListEntry(MediaListEntryModel.empty(), entryRead: true);
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((Invocation invocation) async => invocation.positionalArguments.first as MediaListEntry);
      final EpisodeList episodes = episodeList(<double>[0, 1, 2]);

      cubit.seed(videoState(entry: MediaListEntryModel.empty()).copyWith(extensionEpisodeResults: episodes));
      await cubit.markEpisodeAsWatched();
      verifyNever(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));

      cubit.seed(videoState(entry: MediaListEntryModel.empty(), episodeIndex: 1).copyWith(extensionEpisodeResults: episodes));
      await cubit.markEpisodeAsWatched();
      final MediaListEntry written = verify(() => animeRepository.updateMediaListEntry(captureAny(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .captured
          .single as MediaListEntry;
      expect(written.progress, 1);
    });

    test('a failed re-read does not downgrade a completed show', () async {
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenThrow(HttpServerException(500));
      cubit.seed(videoState(entry: MediaListEntryModel.empty()));

      await cubit.markEpisodeAsWatched();

      verifyNever(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
    });
  });

  group('VideoCubit shared notifier read guard', () {
    test('a failed read in AnimeDetailsCubit makes the player re-read and not lower a completed entry', () async {
      final StreamController<User> userStream = StreamController<User>.broadcast();
      final StreamController<Anime> animeStream = StreamController<Anime>.broadcast();
      addTearDown(userStream.close);
      addTearDown(animeStream.close);
      when(() => userNotifier.userStream).thenAnswer((_) => userStream.stream);
      when(() => animeNotifier.animeStream).thenAnswer((_) => animeStream.stream);

      final MockEpisodeRepository episodeRepository = MockEpisodeRepository();
      final MockAnimeGenresNotifier genresNotifier = MockAnimeGenresNotifier();
      final MockMediaListNotifier mediaListNotifier = MockMediaListNotifier();
      final MockUserRepository userRepository = MockUserRepository();
      when(() => extensionRepository.getInstalledAnimeExtensions(any())).thenAnswer((_) async => <Extension>{});
      when(() => mediaListNotifier.mediaListStream).thenAnswer((_) => const Stream<MediaList>.empty());
      when(() => reloadNotifier.reloadStream).thenAnswer((_) => const Stream<ReloadType>.empty());
      when(() => animeRepository.getAnimeDetails(any(), any(), service: any(named: 'service')))
          .thenAnswer((_) async => (true, AnimeDetailsModel.empty()));
      when(() => animeRepository.getTrendingAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (false, <Anime>[]));
      when(() => animeRepository.getMediaCoverImages(any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => <String>[]);
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenThrow(Exception('initial read failed'));
      when(() => episodeRepository.getEpisodeInfo(malId: any(named: 'malId'), anilistId: any(named: 'anilistId')))
          .thenAnswer((_) async => <EpisodeInfo>[]);
      when(() => episodeRepository.getAlternativeImage(malId: any(named: 'malId'), anilistId: any(named: 'anilistId')))
          .thenAnswer((_) async => '');
      final AnimeDetailsCubit detailsCubit = AnimeDetailsCubit(
        animeRepository,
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
      userStream.add(malUser());
      await pumpEventQueue();
      animeStream.add(selectedAnime());
      await pumpEventQueue();

      await detailsCubit.navigateToVideoPlayer(ext.Video.empty(), 0, 0);
      expect(mediaListEntryNotifier.currentEntryRead, isFalse,
          reason: 'the failed entry read must be carried through the shared notifier');
      cubit.seed(videoState(entry: MediaListEntryModel.empty()));

      final MediaListEntry completed = entry(progress: 24, status: 'COMPLETED');
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => completed);
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) async => completed);

      await cubit.markEpisodeAsWatched();

      verifyNever(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      expect(cubit.state.mediaListEntry.progress, 24,
          reason: 'the re-read completed entry is what the player holds; nothing lower is written');
    });

    test('when the player re-read fails too, nothing is written', () async {
      mediaListEntryNotifier.updateSelectedMediaListEntry(MediaListEntryModel.empty(), entryRead: false);
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenThrow(Exception('read failed'));
      cubit.seed(videoState(entry: MediaListEntryModel.empty()));

      await cubit.markEpisodeAsWatched();

      verifyNever(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
    });
  });
}
