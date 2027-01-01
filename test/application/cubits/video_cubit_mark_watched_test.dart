// External dependencies
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/video_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/video_state.dart';
import 'package:unyo/core/di/locator.dart' show sl;
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/anime_notifier.dart';
import 'package:unyo/core/notification/episode_info_notifier.dart';
import 'package:unyo/core/notification/episodes_notifier.dart';
import 'package:unyo/core/notification/extension_notifier.dart';
import 'package:unyo/core/notification/media_list_entry_notifier.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/notification/video_info_notifier.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/api/dto/aniskip/aniskip_times_entity.dart';
import 'package:unyo/core/services/video/video_display_mode_store.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/media/video_info.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';
import 'package:logger/logger.dart';

class MockLogger extends Mock implements Logger {}

class MockHttpService extends Mock implements HttpService {}

class MockUserNotifier extends Mock implements UserNotifier {}

class MockVideoInfoNotifier extends Mock implements VideoInfoNotifier {}

class MockAnimeNotifier extends Mock implements AnimeNotifier {}

class MockEpisodesInfoNotifier extends Mock implements EpisodesInfoNotifier {}

class MockExtensionNotifier extends Mock implements ExtensionNotifier {}

class MockEpisodesNotifier extends Mock implements EpisodesNotifier {}

class MockAnimeRepository extends Mock implements AnimeRepository {}

class MockExtensionRepositoryAniyomi extends Mock implements ExtensionRepositoryAniyomi {}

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

  VideoState videoState({required MediaListEntry entry}) => VideoState(
        loggedUser: malUser(),
        videoInfo: VideoInfoModel(
          currentVideo: VideoInfoModel.empty().currentVideo,
          alternativeVideos: const [],
          videoIndex: 0,
          playlistIndex: 0,
        ),
        selectedAnime: selectedAnime(),
        episodesInfo: const [],
        episodesLoaded: false,
        selectedExtension: ExtensionModel.empty(),
        extensionEpisodeResults: const [],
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

      verifyNever(() => animeRepository.updateMediaListEntry(any(), any(), any()));
      final ShowSnackbarEffect notice = cubit.state.effects
          .whereType<ShowSnackbarEffect>()
          .firstWhere((ShowSnackbarEffect effect) => effect.titleKey == 'error_progress_not_saved');
      expect(notice.messageKey, 'error_progress_entry_not_matched');
    });

    test('re-reads before writing when the entry was not read', () async {
      mediaListEntryNotifier.updateSelectedMediaListEntry(MediaListEntryModel.empty(), entryRead: false);
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => entry(progress: 0, status: 'CURRENT'));
      when(() => animeRepository.updateMediaListEntry(any(), any(), any()))
          .thenAnswer((_) async => entry(progress: 1, status: 'CURRENT'));
      cubit.seed(videoState(entry: MediaListEntryModel.empty()));

      await cubit.markEpisodeAsWatched();

      verify(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: true)).called(1);
      final MediaListEntry written = verify(() => animeRepository.updateMediaListEntry(captureAny(), any(), any()))
          .captured
          .single as MediaListEntry;
      expect(written.progress, 1);
      expect(written.status, 'Current');
    });

    test('a failed re-read does not downgrade a completed show', () async {
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenThrow(HttpServerException(500));
      cubit.seed(videoState(entry: MediaListEntryModel.empty()));

      await cubit.markEpisodeAsWatched();

      verifyNever(() => animeRepository.updateMediaListEntry(any(), any(), any()));
    });
  });
}
