// External dependencies
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/anime_details_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import '../../core/di/locator.dart' show setupTestLocator;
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
import 'package:unyo/core/services/media/media_id_service.dart';
import 'package:unyo/core/services/media/media_link_exception.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/anime_details.dart';
import 'package:unyo/domain/entities/media/episode_info.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';
import 'package:unyo/domain/repositories/episode_repository.dart';
import 'package:unyo/domain/repositories/media_id_cache.dart';
import 'package:unyo/domain/repositories/user_repository.dart';
import 'package:unyo/presentation/dialogs/anime_details_media_entry_dialog.dart';

class MockBuildContext extends Mock implements BuildContext {}

class MockAnimeRepository extends Mock implements AnimeRepository {}
class MockEpisodeRepository extends Mock implements EpisodeRepository {}
class MockExtensionRepositoryAniyomi extends Mock implements ExtensionRepositoryAniyomi {}
class MockUserRepository extends Mock implements UserRepository {}
class MockUserNotifier extends Mock implements UserNotifier {}
class MockAnimeNotifier extends Mock implements AnimeNotifier {}
class MockAnimeGenresNotifier extends Mock implements AnimeGenresNotifier {}
class MockMediaListNotifier extends Mock implements MediaListNotifier {}
class MockVideoInfoNotifier extends Mock implements VideoInfoNotifier {}
class MockEpisodesInfoNotifier extends Mock implements EpisodesInfoNotifier {}
class MockMediaListEntryNotifier extends Mock implements MediaListEntryNotifier {}
class MockExtensionNotifier extends Mock implements ExtensionNotifier {}
class MockEpisodesNotifier extends Mock implements EpisodesNotifier {}
class MockReloadNotifier extends Mock implements ReloadNotifier {}

void main() {
  late AnimeDetailsCubit cubit;
  late MockAnimeRepository animeRepository;
  late MockEpisodeRepository episodeRepository;
  late MockExtensionRepositoryAniyomi extensionRepository;
  late MockUserRepository userRepository;
  late MockUserNotifier userNotifier;
  late MockAnimeNotifier animeNotifier;
  late MockAnimeGenresNotifier animeGenresNotifier;
  late MockMediaListNotifier mediaListNotifier;
  late MockVideoInfoNotifier videoInfoNotifier;
  late MockEpisodesInfoNotifier episodesInfoNotifier;
  late MockMediaListEntryNotifier mediaListEntryNotifier;
  late MockExtensionNotifier extensionNotifier;
  late MockEpisodesNotifier episodesNotifier;
  late MockReloadNotifier reloadNotifier;
  late StreamController<Anime> animeStreamController;
  late StreamController<User> userStreamController;
  late MockBuildContext buildContext;

  final AnimeModel firstAnime = AnimeModel.empty().copyWith(
    id: 1,
    idMal: 101,
    episodes: 12,
    title: const TitleModel(
      romaji: 'First',
      english: 'First',
      nativeTitle: 'First',
      userPreferred: 'First',
    ),
  );
  final AnimeModel secondAnime = AnimeModel.empty().copyWith(
    id: 2,
    idMal: 102,
    episodes: 24,
    title: const TitleModel(
      romaji: 'Second',
      english: 'Second',
      nativeTitle: 'Second',
      userPreferred: 'Second',
    ),
  );

  const AnilistUserModel anilistUser = AnilistUserModel(
    id: '1',
    name: 'tester',
    settings: SettingsModel(userService: Service.anilist, metadataService: Service.anilist),
    avatarImage: '',
    bannerImage: '',
    accessCode: '',
    accessToken: 'access',
    refreshToken: '',
  );

  MalUserModel malUserWithMetadata(Service metadataService) => MalUserModel(
        id: '56789',
        name: 'tester',
        settings: SettingsModel.empty().copyWith(
          userService: Service.mal,
          metadataService: metadataService,
        ),
        avatarImage: '',
        bannerImage: '',
        accessToken: 'access-token',
        refreshToken: 'stored-refresh',
        accessTokenExpiresAt: '2099-01-01T00:00:00.000',
        profileUrl: '',
      );

  MediaListEntry entryWith({
    int progress = 0,
    int progressVolumes = 0,
    double score = 7.5,
    int repeat = 0,
    String status = 'CURRENT',
  }) =>
      MediaListEntryModel(
        progress: progress,
        progressVolumes: progressVolumes,
        score: score,
        repeat: repeat,
        status: status,
        startedAt: const <String>['~', '~', '~'],
        completedAt: const <String>['~', '~', '~'],
      );

  AnimeDetailsCubit buildCubit() => AnimeDetailsCubit(
        animeRepository,
        episodeRepository,
        userNotifier,
        animeNotifier,
        animeGenresNotifier,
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

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(UserModel.empty());
    registerFallbackValue(ExtensionModel.empty());
    registerFallbackValue(AnimeModel.empty());
    registerFallbackValue(MediaListEntryModel.empty());
    registerFallbackValue(ReloadType.empty);
  });

  setUp(() async {
    await setupTestLocator();
    animeRepository = MockAnimeRepository();
    episodeRepository = MockEpisodeRepository();
    extensionRepository = MockExtensionRepositoryAniyomi();
    userRepository = MockUserRepository();
    userNotifier = MockUserNotifier();
    animeNotifier = MockAnimeNotifier();
    animeGenresNotifier = MockAnimeGenresNotifier();
    mediaListNotifier = MockMediaListNotifier();
    videoInfoNotifier = MockVideoInfoNotifier();
    episodesInfoNotifier = MockEpisodesInfoNotifier();
    mediaListEntryNotifier = MockMediaListEntryNotifier();
    extensionNotifier = MockExtensionNotifier();
    episodesNotifier = MockEpisodesNotifier();
    reloadNotifier = MockReloadNotifier();
    animeStreamController = StreamController<Anime>.broadcast();
    userStreamController = StreamController<User>.broadcast();
    addTearDown(animeStreamController.close);
    addTearDown(userStreamController.close);
    buildContext = MockBuildContext();
    when(() => buildContext.mounted).thenReturn(false);

    when(() => userNotifier.userStream).thenAnswer((_) => userStreamController.stream);
    when(() => animeNotifier.animeStream).thenAnswer((_) => animeStreamController.stream);
    when(() => mediaListNotifier.mediaListStream).thenAnswer((_) => const Stream.empty());
    when(() => reloadNotifier.reloadStream).thenAnswer((_) => const Stream.empty());
    when(() => extensionRepository.getInstalledAnimeExtensions(any())).thenAnswer((_) async => <Extension>{});
    when(() => animeRepository.getAnimeDetails(any(), any(), service: any(named: 'service')))
        .thenAnswer((_) async => (true, AnimeDetailsModel.empty().copyWith(mediaListEntry: entryWith())));
    when(() => animeRepository.getTrendingAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')))
        .thenAnswer((_) async => (false, <Anime>[]));
    when(() => animeRepository.getMediaCoverImages(any(), ignoreCache: any(named: 'ignoreCache')))
        .thenAnswer((_) async => <String>[]);
    when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
        .thenAnswer((_) async => entryWith());
    when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
        .thenAnswer((Invocation invocation) async => invocation.positionalArguments.first as MediaListEntry);
    when(() => episodeRepository.getEpisodeInfo(malId: any(named: 'malId'), anilistId: any(named: 'anilistId')))
        .thenAnswer((_) async => <EpisodeInfo>[]);
    when(() => episodeRepository.getAlternativeImage(malId: any(named: 'malId'), anilistId: any(named: 'anilistId')))
        .thenAnswer((_) async => '');
    when(() => episodesInfoNotifier.updateSelectedEpisodeInfo(any())).thenReturn(null);
    when(() => mediaListEntryNotifier.updateSelectedMediaListEntry(any(), entryRead: any(named: 'entryRead')))
        .thenReturn(null);
  });

  tearDown(() async {
    if (!cubit.isClosed) await cubit.close();
  });

  Future<void> startCubit(User user, Anime anime) async {
    cubit = buildCubit();
    await pumpEventQueue();
    userStreamController.add(user);
    await pumpEventQueue();
    animeStreamController.add(anime);
    await pumpEventQueue();
  }

  group('AnimeDetailsCubit list editing review fixes', () {
    test('a save after a failed first read retries the read once and rebases untouched fields', () async {
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenThrow(Exception('initial read failed'));
      await startCubit(malUserWithMetadata(Service.anilist), firstAnime);

      const MediaListEntry live = MediaListEntryModel(
        progress: 11,
        progressVolumes: 3,
        score: 5,
        repeat: 1,
        status: 'PAUSED',
        startedAt: <String>['1', '1', '2020'],
        completedAt: <String>['2', '2', '2021'],
      );
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => live);
      await cubit.updateMediaListEntryScore(9);

      await cubit.updateMediaListEntry(buildContext);

      final List<dynamic> captured = verify(() => animeRepository.updateMediaListEntry(
            captureAny(),
            any(),
            any(),
            previousStatus: captureAny(named: 'previousStatus'),
          )).captured;
      final MediaListEntry written = captured[0] as MediaListEntry;
      expect(written, (live as MediaListEntryModel).copyWith(score: 9));
      expect(captured[1], 'PAUSED');
    });

    test('a failed write keeps the editor open with its edits; a second save writes the same rebased entry', () async {
      const MediaListEntry live = MediaListEntryModel(
        progress: 11,
        progressVolumes: 3,
        score: 5,
        repeat: 1,
        status: 'PAUSED',
        startedAt: <String>['1', '1', '2020'],
        completedAt: <String>['2', '2', '2021'],
      );
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => live);
      await startCubit(malUserWithMetadata(Service.anilist), firstAnime);
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenThrow(HttpServerException(500, 'boom'));
      await cubit.updateMediaListEntryScore(9);

      await cubit.updateMediaListEntry(buildContext);
      expect(cubit.state.newMediaListEntry.score, 9);
      expect(cubit.state.isSaving, isFalse);
      verifyNever(() => reloadNotifier.emitReload(any()));

      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((Invocation invocation) async => invocation.positionalArguments.first as MediaListEntry);
      await cubit.updateMediaListEntry(buildContext);

      final List<MediaListEntry> written = verify(() => animeRepository.updateMediaListEntry(
            captureAny(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          )).captured.cast<MediaListEntry>();
      expect(written, hasLength(2));
      for (final MediaListEntry entry in written) {
        expect(entry, (live as MediaListEntryModel).copyWith(score: 9));
      }
    });

    test('a title switch while a save is running drops the late reply', () async {
      await startCubit(anilistUser, firstAnime);
      final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) => saveCompleter.future);

      final Future<void> save = cubit.updateMediaListEntry(buildContext);
      await pumpEventQueue();
      animeStreamController.add(secondAnime);
      await pumpEventQueue();

      saveCompleter.complete(entryWith(progress: 9, status: 'COMPLETED'));
      await save;
      await pumpEventQueue();

      expect(cubit.state.selectedAnime.id, secondAnime.id);
      expect(cubit.state.mediaListEntry.progress, isNot(9));
      expect(cubit.state.newMediaListEntry.progress, isNot(9));
      verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
      verifyNever(() => reloadNotifier.emitReload(ReloadType.animeMediaListEntryUpdated));
    });

    test('a title switch while a delete is running drops the late reply', () async {
      await startCubit(anilistUser, firstAnime);
      final Completer<MediaListEntry> deleteCompleter = Completer<MediaListEntry>();
      when(() => animeRepository.deleteMediaListEntry(any(), any())).thenAnswer((_) => deleteCompleter.future);

      final Future<void> remove = cubit.removeMediaListEntry(buildContext);
      await pumpEventQueue();
      animeStreamController.add(secondAnime);
      await pumpEventQueue();

      deleteCompleter.complete(MediaListEntryModel.empty());
      await remove;
      await pumpEventQueue();

      expect(cubit.state.selectedAnime.id, secondAnime.id);
      expect(cubit.state.mediaListEntry.progress, isNot(9));
      expect(cubit.state.newMediaListEntry.progress, isNot(9));
      verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
      verifyNever(() => reloadNotifier.emitReload(ReloadType.animeMediaListEntryUpdated));
    });

    test('a double tap on save sends one request', () async {
      await startCubit(anilistUser, firstAnime);
      final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) => saveCompleter.future);

      final Future<void> first = cubit.updateMediaListEntry(buildContext);
      final Future<void> second = cubit.updateMediaListEntry(buildContext);
      expect(cubit.state.isSaving, isTrue);
      await pumpEventQueue();
      saveCompleter.complete(entryWith(progress: 4, status: 'CURRENT'));
      await Future.wait(<Future<void>>[first, second]);

      verify(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .called(1);
      expect(cubit.state.isSaving, isFalse);
    });

    test('a double tap on delete sends one request', () async {
      await startCubit(anilistUser, firstAnime);
      final Completer<MediaListEntry> deleteCompleter = Completer<MediaListEntry>();
      when(() => animeRepository.deleteMediaListEntry(any(), any())).thenAnswer((_) => deleteCompleter.future);

      final Future<void> first = cubit.removeMediaListEntry(buildContext);
      final Future<void> second = cubit.removeMediaListEntry(buildContext);
      expect(cubit.state.isSaving, isTrue);
      await pumpEventQueue();
      deleteCompleter.complete(MediaListEntryModel.empty());
      await Future.wait(<Future<void>>[first, second]);

      verify(() => animeRepository.deleteMediaListEntry(any(), any())).called(1);
      expect(cubit.state.isSaving, isFalse);
    });

    test('deleting success empties entry and draft, marks read/no-entry and refetches with ignoreCache', () async {
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => entryWith(progress: 3, status: 'CURRENT'));
      when(() => animeRepository.deleteMediaListEntry(any(), any()))
          .thenAnswer((_) async => MediaListEntryModel.empty());
      await startCubit(anilistUser, firstAnime);
      clearInteractions(animeRepository);

      await cubit.removeMediaListEntry(buildContext);

      expect(MediaListEntryModel.isNoStatus(cubit.state.mediaListEntry.status), isTrue);
      expect(MediaListEntryModel.isNoStatus(cubit.state.newMediaListEntry.status), isTrue);
      verify(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: true)).called(1);
      verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
      final List<bool> readFlags = verify(
        () => mediaListEntryNotifier.updateSelectedMediaListEntry(any(), entryRead: captureAny(named: 'entryRead')),
      ).captured.cast<bool>();
      expect(readFlags.last, isTrue);
    });

    test('a failed delete keeps the editor open and the current entry intact', () async {
      await startCubit(anilistUser, firstAnime);
      when(() => animeRepository.deleteMediaListEntry(any(), any()))
          .thenThrow(HttpServerException(500, 'boom'));

      await cubit.removeMediaListEntry(buildContext);

      expect(MediaListEntryModel.isNoStatus(cubit.state.newMediaListEntry.status), isFalse);
      expect(cubit.state.isSaving, isFalse);
      verifyNever(() => reloadNotifier.emitReload(any()));
    });

    test('an AniList account with Shikimori metadata still saves a title without a metadata link', () async {
      final AnilistUserModel user = anilistUser.copyWith(
        settings: const SettingsModel(userService: Service.anilist, metadataService: Service.shikimori),
      );
      await startCubit(user, firstAnime);
      expect(cubit.state.mediaLinkUnresolved, isTrue);

      await cubit.updateMediaListEntryStatus('Current');
      clearInteractions(animeRepository);
      await cubit.updateMediaListEntry(buildContext);

      verify(() => animeRepository.updateMediaListEntry(
            any(),
            firstAnime,
            user,
            previousStatus: any(named: 'previousStatus'),
          )).called(1);
      verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
    });

    test('a title without an id at the user\'s provider sends nothing and shows the notice', () async {
      final AnilistUserModel user = anilistUser.copyWith(
        settings: const SettingsModel(userService: Service.anilist, metadataService: Service.shikimori),
      );
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenThrow(const MediaLinkUnresolvedException('no verified user-provider id'));
      when(() => animeRepository.deleteMediaListEntry(any(), any()))
          .thenThrow(const MediaLinkUnresolvedException('no verified user-provider id'));
      await startCubit(user, firstAnime);
      expect(cubit.state.mediaLinkUnresolved, isTrue);

      await cubit.updateMediaListEntryStatus('Current');
      clearInteractions(animeRepository);
      clearInteractions(reloadNotifier);
      await cubit.updateMediaListEntry(buildContext);
      await cubit.removeMediaListEntry(buildContext);

      verify(() => animeRepository.updateMediaListEntry(
            any(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          )).called(1);
      verify(() => animeRepository.deleteMediaListEntry(any(), any())).called(1);
      verifyNever(() => reloadNotifier.emitReload(any()));
      final List<ShowSnackbarEffect> notices = cubit.state.effects
          .whereType<ShowSnackbarEffect>()
          .where((ShowSnackbarEffect effect) =>
              effect.titleKey == 'error_list_not_updated' &&
              effect.messageKey == 'error_entry_not_matched_account')
          .toList();
      expect(notices, hasLength(2));
    });

    test('opening the editor resets the draft to the current entry', () async {
      when(() => animeRepository.getAnimeDetails(any(), any(), service: any(named: 'service')))
          .thenAnswer((_) async => (true, AnimeDetailsModel.empty().copyWith(
                mediaListEntry: entryWith(progress: 5, status: 'CURRENT'),
              )));
      await startCubit(anilistUser, firstAnime);
      await cubit.updateMediaListEntryProgress(9);
      expect(cubit.state.newMediaListEntry.progress, 9);

      cubit.openAnimeDetailsMediaEntryDialog(buildContext);

      expect(cubit.state.newMediaListEntry.progress, 5);
      final List<ShowWidgetDialogEffect> dialogs = cubit.state.effects.whereType<ShowWidgetDialogEffect>().toList();
      expect(dialogs.last.dialog, isA<AnimeDetailsMediaEntryDialog>());
    });

    test('an unknown total count never clamps a saved progress to 0', () async {
      when(() => animeRepository.getAnimeDetails(any(), any(), service: any(named: 'service')))
          .thenAnswer((_) async => (true, AnimeDetailsModel.empty().copyWith(
                mediaListEntry: entryWith(progress: 5, status: 'CURRENT'),
              )));
      await startCubit(anilistUser, firstAnime.copyWith(episodes: 0));

      await cubit.updateMediaListEntry(buildContext);

      final MediaListEntry written = verify(() => animeRepository.updateMediaListEntry(
            captureAny(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          )).captured.single as MediaListEntry;
      expect(written.progress, 5);
    });

    test('an AniList score of 7.5 survives an untouched save through the cubit', () async {
      when(() => animeRepository.getAnimeDetails(any(), any(), service: any(named: 'service')))
          .thenAnswer((_) async => (true, AnimeDetailsModel.empty().copyWith(
                mediaListEntry: entryWith(progress: 2, score: 7.5, status: 'CURRENT'),
              )));
      await startCubit(anilistUser, firstAnime);

      await cubit.updateMediaListEntry(buildContext);

      final MediaListEntry written = verify(() => animeRepository.updateMediaListEntry(
            captureAny(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          )).captured.single as MediaListEntry;
      expect(written.score, 7.5);
    });

    group('home reload emission before closed/title checks', () {
      test('closing the page during a save still emits the home reload', () async {
        await startCubit(anilistUser, firstAnime);
        final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) => saveCompleter.future);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        await cubit.close();
        saveCompleter.complete(entryWith(progress: 4, status: 'CURRENT'));
        await save;

        verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
      });

      test('closing the page during a delete still emits the home reload', () async {
        await startCubit(anilistUser, firstAnime);
        final Completer<MediaListEntry> deleteCompleter = Completer<MediaListEntry>();
      when(() => animeRepository.deleteMediaListEntry(any(), any()))
          .thenAnswer((_) => deleteCompleter.future);
        final Future<void> remove = cubit.removeMediaListEntry(buildContext);
        await pumpEventQueue();
        await cubit.close();
        deleteCompleter.complete(MediaListEntryModel.empty());
        await remove;

        verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
      });

      test('switching the title during a save still emits the home reload', () async {
        await startCubit(anilistUser, firstAnime);
        final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) => saveCompleter.future);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        animeStreamController.add(secondAnime);
        await pumpEventQueue();
        saveCompleter.complete(entryWith(progress: 9, status: 'COMPLETED'));
        await save;
        await pumpEventQueue();

        verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
        expect(cubit.state.selectedAnime.id, secondAnime.id);
        expect(cubit.state.newMediaListEntry.progress, isNot(9));
      });

      test('switching the title during a delete still emits the home reload', () async {
        await startCubit(anilistUser, firstAnime);
        final Completer<MediaListEntry> deleteCompleter = Completer<MediaListEntry>();
      when(() => animeRepository.deleteMediaListEntry(any(), any()))
          .thenAnswer((_) => deleteCompleter.future);
        final Future<void> remove = cubit.removeMediaListEntry(buildContext);
        await pumpEventQueue();
        animeStreamController.add(secondAnime);
        await pumpEventQueue();
        deleteCompleter.complete(MediaListEntryModel.empty());
        await remove;
        await pumpEventQueue();

        verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
        expect(cubit.state.selectedAnime.id, secondAnime.id);
      });

      test('switching away and back during a save emits the home reload and drops the late save reply', () async {
        when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async => entryWith(progress: 9, status: 'COMPLETED'));
        await startCubit(anilistUser, firstAnime);
        final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) => saveCompleter.future);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        animeStreamController.add(secondAnime);
        await pumpEventQueue();
        animeStreamController.add(firstAnime);
        await pumpEventQueue();
        saveCompleter.complete(entryWith(progress: 9, status: 'COMPLETED'));
        await save;
        await pumpEventQueue();

        verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
        expect(cubit.state.selectedAnime.id, firstAnime.id);
        expect(cubit.state.mediaListEntry.progress, 9);
        expect(cubit.state.newMediaListEntry.progress, 9);
        await cubit.updateMediaListEntryScore(8);
        await cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        final List<MediaListEntry> written = verify(() => animeRepository.updateMediaListEntry(
              captureAny(),
              any(),
              any(),
              previousStatus: any(named: 'previousStatus'),
            )).captured.cast<MediaListEntry>();
        expect(written, hasLength(2));
        expect(written.last, entryWith(progress: 9, score: 8, status: 'COMPLETED'));
      });

      test('switching away and back during a delete emits the home reload and drops the late delete reply', () async {
        await startCubit(anilistUser, firstAnime);
        final Completer<MediaListEntry> deleteCompleter = Completer<MediaListEntry>();
      when(() => animeRepository.deleteMediaListEntry(any(), any()))
          .thenAnswer((_) => deleteCompleter.future);
        final Future<void> remove = cubit.removeMediaListEntry(buildContext);
        await pumpEventQueue();
        animeStreamController.add(secondAnime);
        await pumpEventQueue();
        animeStreamController.add(firstAnime);
        await pumpEventQueue();
        deleteCompleter.complete(MediaListEntryModel.empty());
        await remove;
        await pumpEventQueue();

        verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
        expect(cubit.state.selectedAnime.id, firstAnime.id);
        expect(MediaListEntryModel.isNoStatus(cubit.state.mediaListEntry.status), isTrue);
        expect(MediaListEntryModel.isNoStatus(cubit.state.newMediaListEntry.status), isTrue);
      });
    });

    group('stale reads after a save or delete', () {
      test('a slow first read that lands after a save is dropped', () async {
        final Completer<MediaListEntry> slowRead = Completer<MediaListEntry>();
        int reads = 0;
        int writes = 0;
        const MediaListEntry live = MediaListEntryModel(
          progress: 11,
          progressVolumes: 2,
          score: 5,
          repeat: 1,
          status: 'PAUSED',
          startedAt: <String>['1', '1', '2020'],
          completedAt: <String>['2', '2', '2021'],
        );
        when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async {
          reads++;
          if (reads == 1) return slowRead.future;
          return live;
        });
        when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
            .thenAnswer((Invocation invocation) async {
          writes++;
          return invocation.positionalArguments.first as MediaListEntry;
        });
        await startCubit(malUserWithMetadata(Service.anilist), firstAnime);
        await cubit.updateMediaListEntryStatus('Current');
        await cubit.updateMediaListEntryScore(9);
        await cubit.updateMediaListEntry(buildContext);
        expect(writes, 1);
        final int savedProgress = cubit.state.mediaListEntry.progress;

        slowRead.complete(MediaListEntryModel.empty().copyWith(
          progress: 1,
          score: 1,
          status: 'PLANNING',
        ));
        await pumpEventQueue();

        expect(reads, greaterThanOrEqualTo(2));
        expect(cubit.state.mediaListEntry.progress, savedProgress,
            reason: 'the read started before the save must not bring old values back');
        expect(cubit.state.newMediaListEntry.progress, savedProgress);
      });

      test('a slow first read that lands after a delete is dropped', () async {
        final Completer<MediaListEntry> slowRead = Completer<MediaListEntry>();
        int reads = 0;
        int deletes = 0;
        when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async {
          reads++;
          if (reads == 1) return slowRead.future;
          return MediaListEntryModel.empty();
        });
        when(() => animeRepository.deleteMediaListEntry(any(), any())).thenAnswer((_) async {
          deletes++;
          return MediaListEntryModel.empty();
        });
        await startCubit(malUserWithMetadata(Service.anilist), firstAnime);
        await cubit.removeMediaListEntry(buildContext);
        expect(deletes, 1);

        slowRead.complete(MediaListEntryModel.empty().copyWith(
          progress: 1,
          score: 1,
          status: 'PLANNING',
        ));
        await pumpEventQueue();

        expect(reads, greaterThanOrEqualTo(2));
        expect(MediaListEntryModel.isNoStatus(cubit.state.mediaListEntry.status), isTrue,
            reason: 'the read started before the delete must not bring the old entry back');
        expect(MediaListEntryModel.isNoStatus(cubit.state.newMediaListEntry.status), isTrue);
      });
    });

    group('freshness per title', () {
      MediaListEntry liveOf(Anime title) => entryWith(progress: title.id == firstAnime.id ? 5 : 20);

      void answerPerTitle() {
        when(() => animeRepository.getAnimeDetails(any(), any(), service: any(named: 'service'))).thenAnswer(
          (Invocation i) async =>
              (true, AnimeDetailsModel.empty().copyWith(mediaListEntry: liveOf(i.positionalArguments.first as Anime))),
        );
        when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((Invocation i) async => liveOf(i.positionalArguments.first as Anime));
      }

      for (final bool fails in <bool>[false, true]) {
        test('a title opened during another title\'s ${fails ? 'failing' : 'running'} save gets its entry', () async {
          answerPerTitle();
          final Completer<MediaListEntry> firstSave = Completer<MediaListEntry>();
          when(() => animeRepository.updateMediaListEntry(any(), any(), any(),
              previousStatus: any(named: 'previousStatus'))).thenAnswer((Invocation i) {
            final Anime title = i.positionalArguments[1] as Anime;
            return title.id == firstAnime.id
                ? firstSave.future
                : Future<MediaListEntry>.value(i.positionalArguments.first as MediaListEntry);
          });
          await startCubit(anilistUser, firstAnime);
          final Future<void> save = cubit.updateMediaListEntry(buildContext);
          await pumpEventQueue();
          animeStreamController.add(secondAnime);
          await pumpEventQueue();
          expect(cubit.state.mediaListEntry.progress, 20);

          // The second title can be saved while the first is still running.
          await cubit.updateMediaListEntryScore(8);
          await cubit.updateMediaListEntry(buildContext);
          verify(() => animeRepository.updateMediaListEntry(
                entryWith(progress: 20, score: 8),
                any(that: isA<Anime>().having((Anime t) => t.id, 'id', secondAnime.id)),
                any(),
                previousStatus: any(named: 'previousStatus'),
              )).called(1);

          if (fails) {
            firstSave.completeError(HttpServerException(500, 'boom'));
          } else {
            firstSave.complete(entryWith(progress: 9));
          }
          await save;
          await pumpEventQueue();
          expect(cubit.state.selectedAnime.id, secondAnime.id);
          expect(cubit.state.mediaListEntry.progress, 20);
          expect(cubit.state.isSaving, isFalse);
        });
      }

      test('leaving and coming back during a failing save ends with the real entry', () async {
        answerPerTitle();
        final Completer<MediaListEntry> failingSave = Completer<MediaListEntry>();
        when(() => animeRepository.updateMediaListEntry(any(), any(), any(),
            previousStatus: any(named: 'previousStatus'))).thenAnswer((_) => failingSave.future);
        await startCubit(anilistUser, firstAnime);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        animeStreamController.add(secondAnime);
        await pumpEventQueue();
        animeStreamController.add(firstAnime);
        await pumpEventQueue();
        failingSave.completeError(HttpServerException(500, 'boom'));
        await save;
        await pumpEventQueue();
        expect(cubit.state.mediaListEntry, entryWith(progress: 5));
        expect(cubit.state.newMediaListEntry, entryWith(progress: 5));
      });

      test('a late first read keeps what was typed', () async {
        final Completer<(bool, AnimeDetails)> details = Completer<(bool, AnimeDetails)>();
        when(() => animeRepository.getAnimeDetails(any(), any(), service: any(named: 'service')))
            .thenAnswer((_) => details.future);
        await startCubit(anilistUser, firstAnime);
        await cubit.updateMediaListEntryScore(8);
        details.complete((true, AnimeDetailsModel.empty().copyWith(mediaListEntry: entryWith(progress: 5))));
        await pumpEventQueue();
        expect(cubit.state.mediaListEntry, entryWith(progress: 5));
        expect(cubit.state.newMediaListEntry, entryWith(progress: 5, score: 8));
      });

      test('old details landing after a save by the player keep the player\'s progress', () async {
        final StreamController<ReloadType> reloads = StreamController<ReloadType>.broadcast();
        addTearDown(reloads.close);
        when(() => reloadNotifier.reloadStream).thenAnswer((_) => reloads.stream);
        when(() => mediaListEntryNotifier.currentEntryRead).thenReturn(true);
        when(() => mediaListEntryNotifier.currentMediaListEntry).thenReturn(entryWith(progress: 6));
        final Completer<(bool, AnimeDetails)> details = Completer<(bool, AnimeDetails)>();
        when(() => animeRepository.getAnimeDetails(any(), any(), service: any(named: 'service')))
            .thenAnswer((_) => details.future);
        when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenThrow(HttpServerException(500, 'boom'));
        await startCubit(anilistUser, firstAnime);
        reloads.add(ReloadType.videoMediaListEntryUpdated);
        await pumpEventQueue();
        details.complete((true, AnimeDetailsModel.empty().copyWith(mediaListEntry: entryWith(progress: 5))));
        await pumpEventQueue();
        expect(cubit.state.mediaListEntry.progress, 6);
        expect(cubit.state.newMediaListEntry.progress, 6);
      });
    });

    group('captured logged user', () {
      test('a save uses the logged user captured when it started for its read and write', () async {
        final User userA = malUserWithMetadata(Service.anilist);
        final AnilistUserModel otherUser = anilistUser.copyWith(id: '2', name: 'other');
        final Completer<MediaListEntry> retriedRead = Completer<MediaListEntry>();
        when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((Invocation invocation) {
          final User user = invocation.positionalArguments[1] as User;
          if (user == userA) return retriedRead.future;
          return Future.value(MediaListEntryModel.empty());
        });
        await startCubit(userA, firstAnime);
        await cubit.updateMediaListEntryStatus('Current');
        await cubit.updateMediaListEntryScore(9);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        userStreamController.add(otherUser);
        await pumpEventQueue();
        retriedRead.complete(entryWith(progress: 3, status: 'CURRENT'));
        await save;
        await pumpEventQueue();

        verify(() => animeRepository.updateMediaListEntry(
              any(),
              any(),
              userA,
              previousStatus: any(named: 'previousStatus'),
            )).called(1);
        verifyNever(() => animeRepository.updateMediaListEntry(
              any(),
              any(),
              otherUser,
              previousStatus: any(named: 'previousStatus'),
            ));
        final List<User> readUsers = verify(
          () => animeRepository.getMediaListEntry(any(), captureAny(), ignoreCache: any(named: 'ignoreCache')),
        ).captured.cast<User>();
        expect(readUsers, contains(userA));
        expect(readUsers.where((User u) => u == otherUser), isEmpty);
      });

      test('a delete uses the logged user captured when it started for its refresh read', () async {
        final User userA = malUserWithMetadata(Service.anilist);
        final AnilistUserModel otherUser = anilistUser.copyWith(id: '2', name: 'other');
        final Completer<MediaListEntry> deleteCompleter = Completer<MediaListEntry>();
        when(() => animeRepository.deleteMediaListEntry(any(), any()))
            .thenAnswer((_) => deleteCompleter.future);
        await startCubit(userA, firstAnime);
        final Future<void> remove = cubit.removeMediaListEntry(buildContext);
        await pumpEventQueue();
        userStreamController.add(otherUser);
        await pumpEventQueue();
        deleteCompleter.complete(MediaListEntryModel.empty());
        await remove;
        await pumpEventQueue();

        verify(() => animeRepository.deleteMediaListEntry(any(), userA)).called(1);
        verifyNever(() => animeRepository.deleteMediaListEntry(any(), otherUser));
        final List<User> readUsers = verify(
          () => animeRepository.getMediaListEntry(any(), captureAny(), ignoreCache: any(named: 'ignoreCache')),
        ).captured.cast<User>();
        expect(readUsers, contains(userA));
        expect(readUsers.where((User u) => u == otherUser), isEmpty);
      });
    });

    group('stale details and refresh replies after a write', () {
      test('a slow details reply with progress 5 after saving 9 keeps 9 and the next write sends 9', () async {
        final Completer<(bool, AnimeDetails)> detailsCompleter = Completer<(bool, AnimeDetails)>();
        when(() => animeRepository.getAnimeDetails(any(), any(), service: any(named: 'service')))
            .thenAnswer((_) => detailsCompleter.future);
        int reads = 0;
        when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async {
          reads++;
          return entryWith(progress: reads == 1 ? 5 : 9, status: 'CURRENT');
        });
        final List<MediaListEntry> writes = <MediaListEntry>[];
        when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
            .thenAnswer((Invocation invocation) async {
          final MediaListEntry entry = invocation.positionalArguments.first as MediaListEntry;
          writes.add(entry);
          return entry;
        });
        await startCubit(anilistUser, firstAnime);
        await cubit.updateMediaListEntryProgress(9);
        await cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        expect(cubit.state.mediaListEntry.progress, 9);

        detailsCompleter.complete((true, AnimeDetailsModel.empty().copyWith(
          mediaListEntry: entryWith(progress: 5, status: 'CURRENT'),
        )));
        await pumpEventQueue();

        expect(cubit.state.mediaListEntry.progress, 9);
        expect(cubit.state.newMediaListEntry.progress, 9);
        await cubit.updateMediaListEntryScore(8);
        await cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        expect(writes.last.progress, 9);
      });

      test('a slow details reply after a delete keeps the entry away', () async {
        final Completer<(bool, AnimeDetails)> detailsCompleter = Completer<(bool, AnimeDetails)>();
        when(() => animeRepository.getAnimeDetails(any(), any(), service: any(named: 'service')))
            .thenAnswer((_) => detailsCompleter.future);
        when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async => MediaListEntryModel.empty());
        when(() => animeRepository.deleteMediaListEntry(any(), any()))
            .thenAnswer((_) async => MediaListEntryModel.empty());
        await startCubit(anilistUser, firstAnime);
        await cubit.removeMediaListEntry(buildContext);
        expect(MediaListEntryModel.isNoStatus(cubit.state.mediaListEntry.status), isTrue);

        detailsCompleter.complete((true, AnimeDetailsModel.empty().copyWith(
          mediaListEntry: entryWith(progress: 5, status: 'CURRENT'),
        )));
        await pumpEventQueue();

        expect(MediaListEntryModel.isNoStatus(cubit.state.mediaListEntry.status), isTrue);
        expect(MediaListEntryModel.isNoStatus(cubit.state.newMediaListEntry.status), isTrue);
      });

      test('saving 9 then leaving and coming back before the reply ends at 9 and the next write sends 9', () async {
        final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
        when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
            .thenAnswer((_) => saveCompleter.future);
        when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async => entryWith(progress: 9, status: 'CURRENT'));
        await startCubit(anilistUser, firstAnime);
        await cubit.updateMediaListEntryProgress(9);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        animeStreamController.add(secondAnime);
        await pumpEventQueue();
        animeStreamController.add(firstAnime);
        await pumpEventQueue();
        saveCompleter.complete(entryWith(progress: 9, status: 'CURRENT'));
        await save;
        await pumpEventQueue();

        expect(cubit.state.selectedAnime.id, firstAnime.id);
        expect(cubit.state.mediaListEntry.progress, 9);
        expect(cubit.state.newMediaListEntry.progress, 9);
        final List<MediaListEntry> writes = <MediaListEntry>[];
        when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
            .thenAnswer((Invocation invocation) async {
          final MediaListEntry entry = invocation.positionalArguments.first as MediaListEntry;
          writes.add(entry);
          return entry;
        });
        await cubit.updateMediaListEntryScore(8);
        await cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        expect(writes.single.progress, 9);
      });

      test('refreshing the same title during a save ends at 9', () async {
        final StreamController<ReloadType> reloadController = StreamController<ReloadType>.broadcast();
        addTearDown(reloadController.close);
        when(() => reloadNotifier.reloadStream).thenAnswer((_) => reloadController.stream);
        when(() => animeRepository.getAnimeDetails(any(), any(), service: any(named: 'service')))
            .thenAnswer((_) async => (true, AnimeDetailsModel.empty().copyWith(
                  mediaListEntry: entryWith(progress: 5, status: 'CURRENT'),
                )));
        final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
        when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
            .thenAnswer((_) => saveCompleter.future);
        final Completer<MediaListEntry> staleRefresh = Completer<MediaListEntry>();
        int reads = 0;
        when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async {
          reads++;
          if (reads == 1) return staleRefresh.future;
          return entryWith(progress: 9, status: 'CURRENT');
        });
        final List<MediaListEntry> writes = <MediaListEntry>[];
        await startCubit(anilistUser, firstAnime);
        await cubit.updateMediaListEntryProgress(9);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        reloadController.add(ReloadType.animeMediaListEntryUpdated);
        await pumpEventQueue();
        saveCompleter.complete(entryWith(progress: 9, status: 'CURRENT'));
        await save;
        await pumpEventQueue();
        staleRefresh.complete(entryWith(progress: 5, status: 'CURRENT'));
        await pumpEventQueue();

        expect(cubit.state.mediaListEntry.progress, 9);
        expect(cubit.state.newMediaListEntry.progress, 9);
        when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
            .thenAnswer((Invocation invocation) async {
          final MediaListEntry entry = invocation.positionalArguments.first as MediaListEntry;
          writes.add(entry);
          return entry;
        });
        await cubit.updateMediaListEntryScore(8);
        await cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        expect(writes.single.progress, 9);
      });
    });

    test('closing during a save still refreshes the cache for a new cubit showing the title', () async {
      final User user = malUserWithMetadata(Service.anilist);
      MediaListEntry cached = entryWith(progress: 5, status: 'CURRENT');
      MediaListEntry provider = entryWith(progress: 5, status: 'CURRENT');
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((Invocation invocation) async {
        final bool ignoreCache = invocation.namedArguments[#ignoreCache] as bool? ?? false;
        if (ignoreCache) cached = provider;
        return cached;
      });
      final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
      when(() => animeRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((Invocation invocation) {
        provider = invocation.positionalArguments.first as MediaListEntry;
        return saveCompleter.future;
      });
      await startCubit(user, firstAnime);
      expect(cubit.state.mediaListEntry.progress, 5);
      await cubit.updateMediaListEntryProgress(9);
      final Future<void> save = cubit.updateMediaListEntry(buildContext);
      await pumpEventQueue();
      await cubit.close();
      saveCompleter.complete(entryWith(progress: 9, status: 'CURRENT'));
      await save;
      await pumpEventQueue();

      verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
      verify(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: true)).called(1);

      await startCubit(user, firstAnime);
      expect(cubit.state.mediaListEntry.progress, 9);
      expect(cubit.state.newMediaListEntry.progress, 9);
    });

    test('a failed delete after a dropped first read reads the real entry again', () async {
      final Completer<MediaListEntry> slowRead = Completer<MediaListEntry>();
      int reads = 0;
      when(() => animeRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async {
        reads++;
        if (reads == 1) return slowRead.future;
        return entryWith(progress: 5, status: 'CURRENT');
      });
      when(() => animeRepository.deleteMediaListEntry(any(), any()))
          .thenThrow(HttpServerException(500, 'boom'));
      await startCubit(malUserWithMetadata(Service.anilist), firstAnime);
      await cubit.removeMediaListEntry(buildContext);
      await pumpEventQueue();

      expect(reads, greaterThanOrEqualTo(2));
      expect(cubit.state.mediaListEntry.progress, 5);
      expect(MediaListEntryModel.isNoStatus(cubit.state.mediaListEntry.status), isFalse);

      slowRead.complete(MediaListEntryModel.empty().copyWith(progress: 1, status: 'PLANNING'));
      await pumpEventQueue();
      expect(cubit.state.mediaListEntry.progress, 5);
      expect(MediaListEntryModel.isNoStatus(cubit.state.mediaListEntry.status), isFalse);
    });
  });
}
