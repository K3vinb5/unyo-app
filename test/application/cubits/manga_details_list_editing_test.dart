// External dependencies
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/manga_details_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import '../../core/di/locator.dart' show setupTestLocator;
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/manga_genres_notifier.dart';
import 'package:unyo/core/notification/manga_notifier.dart';
import 'package:unyo/core/notification/media_list_notifier.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/media/media_link_exception.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/mal/media/mal_manga_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/manga.dart';
import 'package:unyo/domain/entities/media/manga_details.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/manga_repository.dart';
import 'package:unyo/domain/repositories/user_repository.dart';
import 'package:unyo/presentation/dialogs/manga_details_media_entry_dialog.dart';

class MockBuildContext extends Mock implements BuildContext {}

class MockMangaRepository extends Mock implements MangaRepository {}
class MockExtensionRepositoryAniyomi extends Mock implements ExtensionRepositoryAniyomi {}
class MockUserRepository extends Mock implements UserRepository {}
class MockUserNotifier extends Mock implements UserNotifier {}
class MockMangaNotifier extends Mock implements MangaNotifier {}
class MockMangaGenresNotifier extends Mock implements MangaGenresNotifier {}
class MockMediaListNotifier extends Mock implements MediaListNotifier {}
class MockReloadNotifier extends Mock implements ReloadNotifier {}

void main() {
  late MangaDetailsCubit cubit;
  late MockMangaRepository mangaRepository;
  late MockExtensionRepositoryAniyomi extensionRepository;
  late MockUserRepository userRepository;
  late MockUserNotifier userNotifier;
  late MockMangaNotifier mangaNotifier;
  late MockMangaGenresNotifier mangaGenresNotifier;
  late MockMediaListNotifier mediaListNotifier;
  late MockReloadNotifier reloadNotifier;
  late StreamController<Manga> mangaStreamController;
  late StreamController<User> userStreamController;
  late MockBuildContext buildContext;

  final MangaModel firstManga = MangaModel.empty().copyWith(
    id: 30001,
    idMal: 101,
    chapters: 12,
    title: const TitleModel(
      romaji: 'First Manga',
      english: 'First Manga',
      nativeTitle: 'First Manga',
      userPreferred: 'First Manga',
    ),
  );
  final MangaModel secondManga = MangaModel.empty().copyWith(
    id: 30002,
    idMal: 102,
    chapters: 24,
    title: const TitleModel(
      romaji: 'Second Manga',
      english: 'Second Manga',
      nativeTitle: 'Second Manga',
      userPreferred: 'Second Manga',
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

  ShikimoriUserModel shikimoriUser() => ShikimoriUserModel(
        id: '23456789',
        name: 'tester',
        settings: SettingsModel(userService: Service.shikimori, metadataService: Service.shikimori),
        avatarImage: '',
        bannerImage: '',
        accessToken: 'stored-access',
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

  MangaDetailsCubit buildCubit() => MangaDetailsCubit(
        mangaRepository,
        userNotifier,
        mangaNotifier,
        mangaGenresNotifier,
        mediaListNotifier,
        extensionRepository,
        userRepository,
        reloadNotifier: reloadNotifier,
      );

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(UserModel.empty());
    registerFallbackValue(ExtensionModel.empty());
    registerFallbackValue(MangaModel.empty());
    registerFallbackValue(MediaListEntryModel.empty());
    registerFallbackValue(ReloadType.empty);
  });

  setUp(() async {
    await setupTestLocator();
    mangaRepository = MockMangaRepository();
    extensionRepository = MockExtensionRepositoryAniyomi();
    userRepository = MockUserRepository();
    userNotifier = MockUserNotifier();
    mangaNotifier = MockMangaNotifier();
    mangaGenresNotifier = MockMangaGenresNotifier();
    mediaListNotifier = MockMediaListNotifier();
    reloadNotifier = MockReloadNotifier();
    mangaStreamController = StreamController<Manga>.broadcast();
    userStreamController = StreamController<User>.broadcast();
    addTearDown(mangaStreamController.close);
    addTearDown(userStreamController.close);
    buildContext = MockBuildContext();
    when(() => buildContext.mounted).thenReturn(false);

    when(() => userNotifier.userStream).thenAnswer((_) => userStreamController.stream);
    when(() => mangaNotifier.mangaStream).thenAnswer((_) => mangaStreamController.stream);
    when(() => mediaListNotifier.mediaListStream).thenAnswer((_) => const Stream.empty());
    when(() => reloadNotifier.reloadStream).thenAnswer((_) => const Stream.empty());
    when(() => extensionRepository.getInstalledMangaExtensions(any())).thenAnswer((_) async => <Extension>{});
    when(() => mangaRepository.getMangaDetails(any(), any(), service: any(named: 'service')))
        .thenAnswer((_) async => (true, MangaDetailsModel.empty().copyWith(mediaListEntry: entryWith())));
    when(() => mangaRepository.getTrendingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
        .thenAnswer((_) async => (false, <Manga>[]));
    when(() => mangaRepository.getMediaCoverImages(any(), ignoreCache: any(named: 'ignoreCache')))
        .thenAnswer((_) async => <String>[]);
    when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
        .thenAnswer((_) async => entryWith());
    when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
        .thenAnswer((Invocation invocation) async => invocation.positionalArguments.first as MediaListEntry);
    when(() => mangaRepository.deleteMediaListEntry(any(), any()))
        .thenAnswer((_) async => MediaListEntryModel.empty());
    when(() => userRepository.updateUserInfo(any())).thenAnswer((_) async {});
  });

  tearDown(() async {
    if (!cubit.isClosed) await cubit.close();
  });

  Future<void> startCubit(User user, Manga manga) async {
    cubit = buildCubit();
    await pumpEventQueue();
    userStreamController.add(user);
    await pumpEventQueue();
    mangaStreamController.add(manga);
    await pumpEventQueue();
  }

  group('MangaDetailsCubit list editing review fixes', () {
    test('a save after a failed first read retries the read once and rebases untouched fields', () async {
      when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenThrow(Exception('initial read failed'));
      await startCubit(malUserWithMetadata(Service.anilist), firstManga);

      const MediaListEntry live = MediaListEntryModel(
        progress: 9,
        progressVolumes: 2,
        score: 5,
        repeat: 1,
        status: 'PAUSED',
        startedAt: <String>['1', '1', '2020'],
        completedAt: <String>['2', '2', '2021'],
      );
      when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => live);
      await cubit.updateMediaListEntryScore(9);

      await cubit.updateMediaListEntry(buildContext);

      final List<dynamic> captured = verify(() => mangaRepository.updateMediaListEntry(
            captureAny(),
            any(),
            any(),
            previousStatus: captureAny(named: 'previousStatus'),
          )).captured;
      final MediaListEntry written = captured[0] as MediaListEntry;
      expect(written, (live as MediaListEntryModel).copyWith(score: 9));
      expect(captured[1], 'PAUSED');
    });

    test('a failed write keeps the editor open; a second save writes the same rebased entry', () async {
      const MediaListEntry live = MediaListEntryModel(
        progress: 9,
        progressVolumes: 2,
        score: 5,
        repeat: 1,
        status: 'PAUSED',
        startedAt: <String>['1', '1', '2020'],
        completedAt: <String>['2', '2', '2021'],
      );
      when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => live);
      await startCubit(malUserWithMetadata(Service.anilist), firstManga);
      when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenThrow(HttpServerException(500, 'boom'));
      await cubit.updateMediaListEntryScore(9);

      await cubit.updateMediaListEntry(buildContext);
      expect(cubit.state.newMediaListEntry.score, 9);
      expect(cubit.state.isSaving, isFalse);
      verifyNever(() => reloadNotifier.emitReload(any()));

      when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((Invocation invocation) async => invocation.positionalArguments.first as MediaListEntry);
      await cubit.updateMediaListEntry(buildContext);

      final List<MediaListEntry> written = verify(() => mangaRepository.updateMediaListEntry(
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
      await startCubit(anilistUser, firstManga);
      final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
      when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) => saveCompleter.future);

      final Future<void> save = cubit.updateMediaListEntry(buildContext);
      await pumpEventQueue();
      mangaStreamController.add(secondManga);
      await pumpEventQueue();

      saveCompleter.complete(entryWith(progress: 9, status: 'COMPLETED'));
      await save;
      await pumpEventQueue();

      expect(cubit.state.selectedManga.id, secondManga.id);
      expect(cubit.state.mediaListEntry.progress, isNot(9));
      expect(cubit.state.newMediaListEntry.progress, isNot(9));
      verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
    });

    test('a title switch while a delete is running drops the late reply', () async {
      await startCubit(anilistUser, firstManga);
      final Completer<MediaListEntry> deleteCompleter = Completer<MediaListEntry>();
      when(() => mangaRepository.deleteMediaListEntry(any(), any())).thenAnswer((_) => deleteCompleter.future);

      final Future<void> remove = cubit.removeMediaListEntry(buildContext);
      await pumpEventQueue();
      mangaStreamController.add(secondManga);
      await pumpEventQueue();

      deleteCompleter.complete(MediaListEntryModel.empty());
      await remove;
      await pumpEventQueue();

      expect(cubit.state.selectedManga.id, secondManga.id);
      expect(cubit.state.mediaListEntry.progress, isNot(9));
      expect(cubit.state.newMediaListEntry.progress, isNot(9));
      verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
    });

    test('a double tap on save sends one request', () async {
      await startCubit(anilistUser, firstManga);
      final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
      when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) => saveCompleter.future);

      final Future<void> first = cubit.updateMediaListEntry(buildContext);
      final Future<void> second = cubit.updateMediaListEntry(buildContext);
      expect(cubit.state.isSaving, isTrue);
      await pumpEventQueue();
      saveCompleter.complete(entryWith(progress: 4, status: 'CURRENT'));
      await Future.wait(<Future<void>>[first, second]);

      verify(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .called(1);
      expect(cubit.state.isSaving, isFalse);
    });

    test('a double tap on delete sends one request', () async {
      await startCubit(anilistUser, firstManga);
      final Completer<MediaListEntry> deleteCompleter = Completer<MediaListEntry>();
      when(() => mangaRepository.deleteMediaListEntry(any(), any())).thenAnswer((_) => deleteCompleter.future);

      final Future<void> first = cubit.removeMediaListEntry(buildContext);
      final Future<void> second = cubit.removeMediaListEntry(buildContext);
      expect(cubit.state.isSaving, isTrue);
      await pumpEventQueue();
      deleteCompleter.complete(MediaListEntryModel.empty());
      await Future.wait(<Future<void>>[first, second]);

      verify(() => mangaRepository.deleteMediaListEntry(any(), any())).called(1);
      expect(cubit.state.isSaving, isFalse);
    });

    test('deleting success empties entry and draft, marks read/no-entry and refetches with ignoreCache', () async {
      when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => entryWith(progress: 3, status: 'CURRENT'));
      await startCubit(anilistUser, firstManga);
      clearInteractions(mangaRepository);

      await cubit.removeMediaListEntry(buildContext);

      expect(MediaListEntryModel.isNoStatus(cubit.state.mediaListEntry.status), isTrue);
      expect(MediaListEntryModel.isNoStatus(cubit.state.newMediaListEntry.status), isTrue);
      verify(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: true)).called(1);
      verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
    });

    test('a failed delete keeps the editor open and the current entry intact', () async {
      await startCubit(anilistUser, firstManga);
      when(() => mangaRepository.deleteMediaListEntry(any(), any()))
          .thenThrow(HttpServerException(500, 'boom'));

      await cubit.removeMediaListEntry(buildContext);

      expect(MediaListEntryModel.isNoStatus(cubit.state.newMediaListEntry.status), isFalse);
      expect(cubit.state.isSaving, isFalse);
      verifyNever(() => reloadNotifier.emitReload(any()));
    });

    test('Shikimori manga seeds from the REST read so a score edit keeps chapters and volumes', () async {
      when(() => mangaRepository.getMangaDetails(any(), any(), service: any(named: 'service')))
          .thenAnswer((_) async => (true, MangaDetailsModel.empty().copyWith(
                mediaListEntry: entryWith(progress: 0, progressVolumes: 0, status: 'ADD TO LIST'),
              )));
      when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => entryWith(progress: 12, progressVolumes: 3, score: 7, status: 'CURRENT'));
      await startCubit(shikimoriUser(), firstManga);

      expect(cubit.state.mediaListEntry.progress, 12);
      expect(cubit.state.mediaListEntry.progressVolumes, 3);
      expect(cubit.state.newMediaListEntry.progress, 12);
      expect(cubit.state.newMediaListEntry.progressVolumes, 3);

      await cubit.updateMediaListEntryScore(8);
      await cubit.updateMediaListEntry(buildContext);

      final MediaListEntry written = verify(() => mangaRepository.updateMediaListEntry(
            captureAny(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          )).captured.single as MediaListEntry;
      expect(written.progress, 12);
      expect(written.progressVolumes, 3);
      expect(written.score, 8);
      expect(written.status, 'CURRENT');
    });

    test('a MAL account with AniList metadata saves and deletes a MAL manga that has no AniList id', () async {
      final MalUserModel user = malUserWithMetadata(Service.anilist);
      final MalMangaModel malManga = MalMangaModel(
        id: 105,
        idMal: 105,
        title: const TitleModel(
          romaji: 'MAL Manga',
          english: 'MAL Manga',
          nativeTitle: '',
          userPreferred: 'MAL Manga',
        ),
        averageScore: 0,
        bannerImage: '',
        chapters: 12,
        countryOfOrigin: 'JP',
        coverImage: '',
        description: '',
        endDate: '',
        startDate: '',
        genres: const <String>[],
        format: 'MANGA',
        isAdult: false,
        popularity: 0,
        meanScore: 0,
        status: '',
        isFavourite: false,
      );
      when(() => mangaRepository.getMangaDetails(any(), any(), service: any(named: 'service')))
          .thenThrow(const MediaLinkUnresolvedException('no verified AniList mapping'));
      when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => entryWith(progress: 2, status: 'CURRENT'));
      await startCubit(user, malManga);
      expect(cubit.state.mediaLinkUnresolved, isTrue);

      await cubit.updateMediaListEntryStatus('Current');
      clearInteractions(mangaRepository);
      await cubit.updateMediaListEntry(buildContext);
      await cubit.removeMediaListEntry(buildContext);

      verify(() => mangaRepository.updateMediaListEntry(
            any(),
            malManga,
            user,
            previousStatus: any(named: 'previousStatus'),
          )).called(1);
      verify(() => mangaRepository.deleteMediaListEntry(malManga, user)).called(1);
      final List<ShowSnackbarEffect> notices = cubit.state.effects
          .whereType<ShowSnackbarEffect>()
          .where((ShowSnackbarEffect effect) => effect.titleKey == 'error_list_not_updated')
          .toList();
      expect(notices, isEmpty);
    });

    test('a title without an id at the user\'s provider sends nothing and shows the notice', () async {
      when(() => mangaRepository.getMangaDetails(any(), any(), service: any(named: 'service')))
          .thenThrow(const MediaLinkUnresolvedException('no verified mapping'));
      when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenThrow(const MediaLinkUnresolvedException('no verified user-provider id'));
      when(() => mangaRepository.deleteMediaListEntry(any(), any()))
          .thenThrow(const MediaLinkUnresolvedException('no verified user-provider id'));
      await startCubit(anilistUser, firstManga);
      expect(cubit.state.mediaLinkUnresolved, isTrue);

      await cubit.updateMediaListEntryStatus('Current');
      clearInteractions(mangaRepository);
      clearInteractions(reloadNotifier);
      await cubit.updateMediaListEntry(buildContext);
      await cubit.removeMediaListEntry(buildContext);

      verify(() => mangaRepository.updateMediaListEntry(
            any(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          )).called(1);
      verify(() => mangaRepository.deleteMediaListEntry(any(), any())).called(1);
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
      when(() => mangaRepository.getMangaDetails(any(), any(), service: any(named: 'service')))
          .thenAnswer((_) async => (true, MangaDetailsModel.empty().copyWith(
                mediaListEntry: entryWith(progress: 5, status: 'CURRENT'),
              )));
      await startCubit(anilistUser, firstManga);
      await cubit.updateMediaListEntryProgress(9);
      expect(cubit.state.newMediaListEntry.progress, 9);

      cubit.openMangaDetailsMediaEntryDialog(buildContext);

      expect(cubit.state.newMediaListEntry.progress, 5);
      final List<ShowWidgetDialogEffect> dialogs = cubit.state.effects.whereType<ShowWidgetDialogEffect>().toList();
      expect(dialogs.last.dialog, isA<MangaDetailsMediaEntryDialog>());
    });

    test('an unknown chapters total never clamps a saved progress to 0', () async {
      when(() => mangaRepository.getMangaDetails(any(), any(), service: any(named: 'service')))
          .thenAnswer((_) async => (true, MangaDetailsModel.empty().copyWith(
                mediaListEntry: entryWith(progress: 5, status: 'CURRENT'),
              )));
      await startCubit(anilistUser, firstManga.copyWith(chapters: 0));

      await cubit.updateMediaListEntry(buildContext);

      final MediaListEntry written = verify(() => mangaRepository.updateMediaListEntry(
            captureAny(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          )).captured.single as MediaListEntry;
      expect(written.progress, 5);
    });

    test('an AniList score of 7.5 survives an untouched save through the cubit', () async {
      when(() => mangaRepository.getMangaDetails(any(), any(), service: any(named: 'service')))
          .thenAnswer((_) async => (true, MangaDetailsModel.empty().copyWith(
                mediaListEntry: entryWith(progress: 2, score: 7.5, status: 'CURRENT'),
              )));
      await startCubit(anilistUser, firstManga);

      await cubit.updateMediaListEntry(buildContext);

      final MediaListEntry written = verify(() => mangaRepository.updateMediaListEntry(
            captureAny(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          )).captured.single as MediaListEntry;
      expect(written.score, 7.5);
    });

    group('home reload emission before closed/title checks', () {
      test('closing the page during a save still emits the home reload', () async {
        await startCubit(anilistUser, firstManga);
        final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
      when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) => saveCompleter.future);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        await cubit.close();
        saveCompleter.complete(entryWith(progress: 4, status: 'CURRENT'));
        await save;

        verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
      });

      test('closing the page during a delete still emits the home reload', () async {
        await startCubit(anilistUser, firstManga);
        final Completer<MediaListEntry> deleteCompleter = Completer<MediaListEntry>();
      when(() => mangaRepository.deleteMediaListEntry(any(), any()))
          .thenAnswer((_) => deleteCompleter.future);
        final Future<void> remove = cubit.removeMediaListEntry(buildContext);
        await pumpEventQueue();
        await cubit.close();
        deleteCompleter.complete(MediaListEntryModel.empty());
        await remove;

        verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
      });

      test('switching the title during a save still emits the home reload', () async {
        await startCubit(anilistUser, firstManga);
        final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
      when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) => saveCompleter.future);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        mangaStreamController.add(secondManga);
        await pumpEventQueue();
        saveCompleter.complete(entryWith(progress: 9, status: 'COMPLETED'));
        await save;
        await pumpEventQueue();

        verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
        expect(cubit.state.selectedManga.id, secondManga.id);
        expect(cubit.state.newMediaListEntry.progress, isNot(9));
      });

      test('switching the title during a delete still emits the home reload', () async {
        await startCubit(anilistUser, firstManga);
        final Completer<MediaListEntry> deleteCompleter = Completer<MediaListEntry>();
      when(() => mangaRepository.deleteMediaListEntry(any(), any()))
          .thenAnswer((_) => deleteCompleter.future);
        final Future<void> remove = cubit.removeMediaListEntry(buildContext);
        await pumpEventQueue();
        mangaStreamController.add(secondManga);
        await pumpEventQueue();
        deleteCompleter.complete(MediaListEntryModel.empty());
        await remove;
        await pumpEventQueue();

        verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
        expect(cubit.state.selectedManga.id, secondManga.id);
      });

      test('switching away and back during a save emits the home reload and drops the late save reply', () async {
        when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async => entryWith(progress: 9, status: 'COMPLETED'));
        await startCubit(anilistUser, firstManga);
        final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
      when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) => saveCompleter.future);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        mangaStreamController.add(secondManga);
        await pumpEventQueue();
        mangaStreamController.add(firstManga);
        await pumpEventQueue();
        saveCompleter.complete(entryWith(progress: 9, status: 'COMPLETED'));
        await save;
        await pumpEventQueue();

        verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
        expect(cubit.state.selectedManga.id, firstManga.id);
        expect(cubit.state.mediaListEntry.progress, 9);
        expect(cubit.state.newMediaListEntry.progress, 9);
        await cubit.updateMediaListEntryScore(8);
        await cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        final List<MediaListEntry> written = verify(() => mangaRepository.updateMediaListEntry(
              captureAny(),
              any(),
              any(),
              previousStatus: any(named: 'previousStatus'),
            )).captured.cast<MediaListEntry>();
        expect(written, hasLength(2));
        expect(written.last, entryWith(progress: 9, score: 8, status: 'COMPLETED'));
      });

      test('switching away and back during a delete emits the home reload and drops the late delete reply', () async {
        await startCubit(anilistUser, firstManga);
        final Completer<MediaListEntry> deleteCompleter = Completer<MediaListEntry>();
      when(() => mangaRepository.deleteMediaListEntry(any(), any()))
          .thenAnswer((_) => deleteCompleter.future);
        final Future<void> remove = cubit.removeMediaListEntry(buildContext);
        await pumpEventQueue();
        mangaStreamController.add(secondManga);
        await pumpEventQueue();
        mangaStreamController.add(firstManga);
        await pumpEventQueue();
        deleteCompleter.complete(MediaListEntryModel.empty());
        await remove;
        await pumpEventQueue();

        verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
        expect(cubit.state.selectedManga.id, firstManga.id);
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
        when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async {
          reads++;
          if (reads == 1) return slowRead.future;
          return live;
        });
        when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
            .thenAnswer((Invocation invocation) async {
          writes++;
          return invocation.positionalArguments.first as MediaListEntry;
        });
        await startCubit(malUserWithMetadata(Service.anilist), firstManga);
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
        when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async {
          reads++;
          if (reads == 1) return slowRead.future;
          return MediaListEntryModel.empty();
        });
        when(() => mangaRepository.deleteMediaListEntry(any(), any())).thenAnswer((_) async {
          deletes++;
          return MediaListEntryModel.empty();
        });
        await startCubit(malUserWithMetadata(Service.anilist), firstManga);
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
      MediaListEntry liveOf(Manga title) => entryWith(progress: title.id == firstManga.id ? 5 : 20);

      void answerPerTitle() {
        when(() => mangaRepository.getMangaDetails(any(), any(), service: any(named: 'service'))).thenAnswer(
          (Invocation i) async =>
              (true, MangaDetailsModel.empty().copyWith(mediaListEntry: liveOf(i.positionalArguments.first as Manga))),
        );
        when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((Invocation i) async => liveOf(i.positionalArguments.first as Manga));
      }

      for (final bool fails in <bool>[false, true]) {
        test('a title opened during another title\'s ${fails ? 'failing' : 'running'} save gets its entry', () async {
          answerPerTitle();
          final Completer<MediaListEntry> firstSave = Completer<MediaListEntry>();
          when(() => mangaRepository.updateMediaListEntry(any(), any(), any(),
              previousStatus: any(named: 'previousStatus'))).thenAnswer((Invocation i) {
            final Manga title = i.positionalArguments[1] as Manga;
            return title.id == firstManga.id
                ? firstSave.future
                : Future<MediaListEntry>.value(i.positionalArguments.first as MediaListEntry);
          });
          await startCubit(anilistUser, firstManga);
          final Future<void> save = cubit.updateMediaListEntry(buildContext);
          await pumpEventQueue();
          mangaStreamController.add(secondManga);
          await pumpEventQueue();
          expect(cubit.state.mediaListEntry.progress, 20);

          // The second title can be saved while the first is still running.
          await cubit.updateMediaListEntryScore(8);
          await cubit.updateMediaListEntry(buildContext);
          verify(() => mangaRepository.updateMediaListEntry(
                entryWith(progress: 20, score: 8),
                any(that: isA<Manga>().having((Manga t) => t.id, 'id', secondManga.id)),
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
          expect(cubit.state.selectedManga.id, secondManga.id);
          expect(cubit.state.mediaListEntry.progress, 20);
          expect(cubit.state.isSaving, isFalse);
        });
      }

      test('leaving and coming back during a failing save ends with the real entry', () async {
        answerPerTitle();
        final Completer<MediaListEntry> failingSave = Completer<MediaListEntry>();
        when(() => mangaRepository.updateMediaListEntry(any(), any(), any(),
            previousStatus: any(named: 'previousStatus'))).thenAnswer((_) => failingSave.future);
        await startCubit(anilistUser, firstManga);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        mangaStreamController.add(secondManga);
        await pumpEventQueue();
        mangaStreamController.add(firstManga);
        await pumpEventQueue();
        failingSave.completeError(HttpServerException(500, 'boom'));
        await save;
        await pumpEventQueue();
        expect(cubit.state.mediaListEntry, entryWith(progress: 5));
        expect(cubit.state.newMediaListEntry, entryWith(progress: 5));
      });

      test('a late first read keeps what was typed', () async {
        final Completer<(bool, MangaDetails)> details = Completer<(bool, MangaDetails)>();
        when(() => mangaRepository.getMangaDetails(any(), any(), service: any(named: 'service')))
            .thenAnswer((_) => details.future);
        await startCubit(anilistUser, firstManga);
        await cubit.updateMediaListEntryScore(8);
        details.complete((true, MangaDetailsModel.empty().copyWith(mediaListEntry: entryWith(progress: 5))));
        await pumpEventQueue();
        expect(cubit.state.mediaListEntry, entryWith(progress: 5));
        expect(cubit.state.newMediaListEntry, entryWith(progress: 5, score: 8));
      });
    });

    group('captured logged user', () {
      test('a save uses the logged user captured when it started for its read and write', () async {
        final User userA = malUserWithMetadata(Service.anilist);
        final AnilistUserModel otherUser = anilistUser.copyWith(id: '2', name: 'other');
        final Completer<MediaListEntry> retriedRead = Completer<MediaListEntry>();
        when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((Invocation invocation) {
          final User user = invocation.positionalArguments[1] as User;
          if (user == userA) return retriedRead.future;
          return Future.value(MediaListEntryModel.empty());
        });
        await startCubit(userA, firstManga);
        await cubit.updateMediaListEntryStatus('Current');
        await cubit.updateMediaListEntryScore(9);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        userStreamController.add(otherUser);
        await pumpEventQueue();
        retriedRead.complete(entryWith(progress: 3, status: 'CURRENT'));
        await save;
        await pumpEventQueue();

        verify(() => mangaRepository.updateMediaListEntry(
              any(),
              any(),
              userA,
              previousStatus: any(named: 'previousStatus'),
            )).called(1);
        verifyNever(() => mangaRepository.updateMediaListEntry(
              any(),
              any(),
              otherUser,
              previousStatus: any(named: 'previousStatus'),
            ));
        final List<User> readUsers = verify(
          () => mangaRepository.getMediaListEntry(any(), captureAny(), ignoreCache: any(named: 'ignoreCache')),
        ).captured.cast<User>();
        expect(readUsers, contains(userA));
        expect(readUsers.where((User u) => u == otherUser), isEmpty);
      });

      test('a delete uses the logged user captured when it started for its refresh read', () async {
        final User userA = malUserWithMetadata(Service.anilist);
        final AnilistUserModel otherUser = anilistUser.copyWith(id: '2', name: 'other');
        final Completer<MediaListEntry> deleteCompleter = Completer<MediaListEntry>();
        when(() => mangaRepository.deleteMediaListEntry(any(), any()))
            .thenAnswer((_) => deleteCompleter.future);
        await startCubit(userA, firstManga);
        final Future<void> remove = cubit.removeMediaListEntry(buildContext);
        await pumpEventQueue();
        userStreamController.add(otherUser);
        await pumpEventQueue();
        deleteCompleter.complete(MediaListEntryModel.empty());
        await remove;
        await pumpEventQueue();

        verify(() => mangaRepository.deleteMediaListEntry(any(), userA)).called(1);
        verifyNever(() => mangaRepository.deleteMediaListEntry(any(), otherUser));
        final List<User> readUsers = verify(
          () => mangaRepository.getMediaListEntry(any(), captureAny(), ignoreCache: any(named: 'ignoreCache')),
        ).captured.cast<User>();
        expect(readUsers, contains(userA));
        expect(readUsers.where((User u) => u == otherUser), isEmpty);
      });
    });

    group('stale details and refresh replies after a write', () {
      test('a slow details reply with progress 5 after saving 9 keeps 9 and the next write sends 9', () async {
        final Completer<(bool, MangaDetails)> detailsCompleter = Completer<(bool, MangaDetails)>();
        when(() => mangaRepository.getMangaDetails(any(), any(), service: any(named: 'service')))
            .thenAnswer((_) => detailsCompleter.future);
        int reads = 0;
        when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async {
          reads++;
          return entryWith(progress: reads == 1 ? 5 : 9, status: 'CURRENT');
        });
        final List<MediaListEntry> writes = <MediaListEntry>[];
        when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
            .thenAnswer((Invocation invocation) async {
          final MediaListEntry entry = invocation.positionalArguments.first as MediaListEntry;
          writes.add(entry);
          return entry;
        });
        await startCubit(anilistUser, firstManga);
        await cubit.updateMediaListEntryProgress(9);
        await cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        expect(cubit.state.mediaListEntry.progress, 9);

        detailsCompleter.complete((true, MangaDetailsModel.empty().copyWith(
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
        final Completer<(bool, MangaDetails)> detailsCompleter = Completer<(bool, MangaDetails)>();
        when(() => mangaRepository.getMangaDetails(any(), any(), service: any(named: 'service')))
            .thenAnswer((_) => detailsCompleter.future);
        when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async => MediaListEntryModel.empty());
        when(() => mangaRepository.deleteMediaListEntry(any(), any()))
            .thenAnswer((_) async => MediaListEntryModel.empty());
        await startCubit(anilistUser, firstManga);
        await cubit.removeMediaListEntry(buildContext);
        expect(MediaListEntryModel.isNoStatus(cubit.state.mediaListEntry.status), isTrue);

        detailsCompleter.complete((true, MangaDetailsModel.empty().copyWith(
          mediaListEntry: entryWith(progress: 5, status: 'CURRENT'),
        )));
        await pumpEventQueue();

        expect(MediaListEntryModel.isNoStatus(cubit.state.mediaListEntry.status), isTrue);
        expect(MediaListEntryModel.isNoStatus(cubit.state.newMediaListEntry.status), isTrue);
      });

      test('saving 9 then leaving and coming back before the reply ends at 9 and the next write sends 9', () async {
        final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
        when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
            .thenAnswer((_) => saveCompleter.future);
        when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async => entryWith(progress: 9, status: 'CURRENT'));
        await startCubit(anilistUser, firstManga);
        await cubit.updateMediaListEntryProgress(9);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        mangaStreamController.add(secondManga);
        await pumpEventQueue();
        mangaStreamController.add(firstManga);
        await pumpEventQueue();
        saveCompleter.complete(entryWith(progress: 9, status: 'CURRENT'));
        await save;
        await pumpEventQueue();

        expect(cubit.state.selectedManga.id, firstManga.id);
        expect(cubit.state.mediaListEntry.progress, 9);
        expect(cubit.state.newMediaListEntry.progress, 9);
        final List<MediaListEntry> writes = <MediaListEntry>[];
        when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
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
        final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
        when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
            .thenAnswer((_) => saveCompleter.future);
        final Completer<MediaListEntry> staleRefresh = Completer<MediaListEntry>();
        int reads = 0;
        when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
            .thenAnswer((_) async {
          reads++;
          if (reads == 1) return entryWith(progress: 5, status: 'CURRENT');
          if (reads == 2) return staleRefresh.future;
          return entryWith(progress: 9, status: 'CURRENT');
        });
        final List<MediaListEntry> writes = <MediaListEntry>[];
        await startCubit(malUserWithMetadata(Service.anilist), firstManga);
        await cubit.updateMediaListEntryProgress(9);
        final Future<void> save = cubit.updateMediaListEntry(buildContext);
        await pumpEventQueue();
        mangaStreamController.add(firstManga);
        await pumpEventQueue();
        saveCompleter.complete(entryWith(progress: 9, status: 'CURRENT'));
        await save;
        await pumpEventQueue();
        staleRefresh.complete(entryWith(progress: 5, status: 'CURRENT'));
        await pumpEventQueue();

        expect(cubit.state.mediaListEntry.progress, 9);
        expect(cubit.state.newMediaListEntry.progress, 9);
        when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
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
      when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((Invocation invocation) async {
        final bool ignoreCache = invocation.namedArguments[#ignoreCache] as bool? ?? false;
        if (ignoreCache) cached = provider;
        return cached;
      });
      final Completer<MediaListEntry> saveCompleter = Completer<MediaListEntry>();
      when(() => mangaRepository.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((Invocation invocation) {
        provider = invocation.positionalArguments.first as MediaListEntry;
        return saveCompleter.future;
      });
      await startCubit(user, firstManga);
      expect(cubit.state.mediaListEntry.progress, 5);
      await cubit.updateMediaListEntryProgress(9);
      final Future<void> save = cubit.updateMediaListEntry(buildContext);
      await pumpEventQueue();
      await cubit.close();
      saveCompleter.complete(entryWith(progress: 9, status: 'CURRENT'));
      await save;
      await pumpEventQueue();

      verify(() => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated)).called(1);
      verify(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: true)).called(1);

      await startCubit(user, firstManga);
      expect(cubit.state.mediaListEntry.progress, 9);
      expect(cubit.state.newMediaListEntry.progress, 9);
    });

    test('a failed delete after a dropped first read reads the real entry again', () async {
      final Completer<MediaListEntry> slowRead = Completer<MediaListEntry>();
      int reads = 0;
      when(() => mangaRepository.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async {
        reads++;
        if (reads == 1) return slowRead.future;
        return entryWith(progress: 5, status: 'CURRENT');
      });
      when(() => mangaRepository.deleteMediaListEntry(any(), any()))
          .thenThrow(HttpServerException(500, 'boom'));
      await startCubit(malUserWithMetadata(Service.anilist), firstManga);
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
