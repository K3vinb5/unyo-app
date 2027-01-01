// External dependencies
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:unyo_lib/jmodels/jsmanga.dart';
// Internal dependencies
import 'package:unyo/application/cubits/manga_details_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/manga_details_state.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/services/media/media_link_exception.dart';
import 'package:unyo/core/notification/manga_genres_notifier.dart';
import 'package:unyo/core/notification/manga_notifier.dart';
import 'package:unyo/core/notification/media_list_notifier.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/mal/media/mal_manga_details_model.dart';
import 'package:unyo/data/models/mal/media/mal_manga_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/data/repositories/user_repository_anilist.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/manga.dart';
import 'package:unyo/domain/entities/media/manga_details.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/manga_repository.dart';
import '../../core/di/locator.dart' show setupTestLocator;

class MockBuildContext extends Mock implements BuildContext {}

class MockJSManga extends Mock implements JSManga {}

class MockMangaRepository extends Mock implements MangaRepository {}

class MockExtensionRepositoryAniyomi extends Mock
    implements ExtensionRepositoryAniyomi {}

class MockUserRepositoryAnilist extends Mock implements UserRepositoryAnilist {}

class MockUserNotifier extends Mock implements UserNotifier {}

class MockMangaNotifier extends Mock implements MangaNotifier {}

class MockMangaGenresNotifier extends Mock implements MangaGenresNotifier {}

class MockMediaListNotifier extends Mock implements MediaListNotifier {}

void main() {
  late MangaDetailsCubit cubit;
  late MockMangaRepository mangaRepository;
  late MockUserRepositoryAnilist userRepository;
  late MockExtensionRepositoryAniyomi extensionRepository;
  late MockUserNotifier userNotifier;
  late MockMangaNotifier mangaNotifier;
  late MockMangaGenresNotifier mangaGenresNotifier;
  late MockMediaListNotifier mediaListNotifier;
  late StreamController<User> userStreamController;
  // Second cubit with nothing installed, built in `setUp` on purpose: get_it 9
  // defers `sl.reset()`, so the `sl<Logger>()` registration is gone by the time
  // a test body builds a cubit itself.
  late MangaDetailsCubit cubitWithoutInstalledExtensions;

  const ExtensionModel testExtension = ExtensionModel(
    name: 'TestExtension',
    pkg: 'com.test.extension',
    apk: 'test.apk',
    icon: 'icon.png',
    lang: 'en',
    version: '1.0.0',
    nsfw: 0,
    type: 'tachiyomi',
    repositoryUrl: '',
  );

  const AnilistUserModel anilistUser = AnilistUserModel(
    id: '1',
    name: 'Test User',
    settings: SettingsModel(),
    avatarImage: 'avatar.png',
    bannerImage: 'banner.png',
    accessCode: '',
    accessToken: '',
    refreshToken: '',
  );

  /// A real MAL account shape: `userService` is MAL and the token fields are
  /// present, so the cubit's user-type switch sees the same object the app hands
  /// it after a `/login` tap.
  final MalUserModel malUser = const MalUserModel(
    id: '56789',
    name: 'tester',
    settings: SettingsModel(userService: Service.mal),
    avatarImage: '',
    bannerImage: '',
    accessToken: 'access-token',
    refreshToken: 'stored-refresh',
    accessTokenExpiresAt: '2099-01-01T00:00:00.000',
    profileUrl: '',
  );

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(UserModel.empty());
    registerFallbackValue(ExtensionModel.empty());
    registerFallbackValue(MangaModel.empty());
  });

  setUp(() async {
    await setupTestLocator();

    mangaRepository = MockMangaRepository();
    userRepository = MockUserRepositoryAnilist();
    extensionRepository = MockExtensionRepositoryAniyomi();
    userNotifier = MockUserNotifier();
    mangaNotifier = MockMangaNotifier();
    mangaGenresNotifier = MockMangaGenresNotifier();
    mediaListNotifier = MockMediaListNotifier();
    userStreamController = StreamController<User>.broadcast();

    when(
      () => userNotifier.userStream,
    ).thenAnswer((_) => userStreamController.stream);
    when(
      () => mangaNotifier.mangaStream,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => mediaListNotifier.mediaListStream,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => extensionRepository.getInstalledMangaExtensions(any()),
    ).thenAnswer((_) async => <Extension>{testExtension});
    when(
      () => mangaRepository.getMediaCoverImages(any()),
    ).thenAnswer((_) async => []);

    cubit = MangaDetailsCubit(
      mangaRepository,
      userNotifier,
      mangaNotifier,
      mangaGenresNotifier,
      mediaListNotifier,
      extensionRepository,
      userRepository,
    );
    final MockExtensionRepositoryAniyomi emptyExtensionRepository =
        MockExtensionRepositoryAniyomi();
    when(
      () => emptyExtensionRepository.getInstalledMangaExtensions(any()),
    ).thenAnswer((_) async => <Extension>{});
    cubitWithoutInstalledExtensions = MangaDetailsCubit(
      mangaRepository,
      userNotifier,
      mangaNotifier,
      mangaGenresNotifier,
      mediaListNotifier,
      emptyExtensionRepository,
      userRepository,
    );
    await Future<void>.delayed(Duration.zero);
  });

  tearDown(() async {
    await cubit.close();
    await cubitWithoutInstalledExtensions.close();
    await userStreamController.close();
  });

  group('MangaDetailsCubit.selectMangaExtension', () {
    test(
      'emits the selected extension so the dropdown reflects the choice',
      () async {
        when(
          () => userRepository.updateUserInfo(any()),
        ).thenAnswer((_) async {});
        when(
          () => extensionRepository.getMangaSearchResults(any(), any()),
        ).thenAnswer((_) async => []);

        userStreamController.add(anilistUser);
        await Future<void>.delayed(Duration.zero);

        await cubit.selectMangaExtension(testExtension.name);

        expect(cubit.state.selectedExtension, same(testExtension));
        expect(cubit.state.installedExtensions, contains(testExtension));
        verify(
          () => extensionRepository.getMangaSearchResults(any(), any()),
        ).called(1);
      },
    );

    test(
      'still fetches from the extension when persisting the selection fails',
      () async {
        when(
          () => userRepository.updateUserInfo(any()),
        ).thenThrow(Exception('persistence down'));
        when(
          () => extensionRepository.getMangaSearchResults(any(), any()),
        ).thenAnswer((_) async => []);

        userStreamController.add(anilistUser);
        await Future<void>.delayed(Duration.zero);

        await cubit.selectMangaExtension(testExtension.name);

        verify(() => userRepository.updateUserInfo(any())).called(1);
        verify(
          () => extensionRepository.getMangaSearchResults(any(), any()),
        ).called(1);
        expect(cubit.state.selectedExtension, same(testExtension));
      },
    );

    test(
      'persists the selection for a MyAnimeList user through the user repository',
      () async {
        when(
          () => userRepository.updateUserInfo(any()),
        ).thenAnswer((_) async {});
        when(
          () => extensionRepository.getMangaSearchResults(any(), any()),
        ).thenAnswer((_) async => []);

        userStreamController.add(malUser);
        await Future<void>.delayed(Duration.zero);

        await cubit.selectMangaExtension(testExtension.name);

        final MalUserModel saved =
            verify(
                  () => userRepository.updateUserInfo(captureAny()),
                ).captured.single
                as MalUserModel;
        expect(
          saved.settings.mediaExtensionConfigs[cubit.state.selectedManga.id
              .toString()],
          same(testExtension),
        );
      },
    );
  });

  group('MangaDetailsCubit.openMangaServerSelectionDrawer', () {
    test(
      'guides to the Extensions tab when no extension is installed at all',
      () {
        cubitWithoutInstalledExtensions.openMangaServerSelectionDrawer(
          MockBuildContext(),
          0,
        );

        final List<ShowSnackbarEffect> snackbars =
            cubitWithoutInstalledExtensions.state.effects
                .whereType<ShowSnackbarEffect>()
                .toList();
        expect(
          cubitWithoutInstalledExtensions.state.installedExtensions,
          isEmpty,
        );
        expect(
          snackbars.any(
            (effect) =>
                effect.titleKey == 'error_no_installed_extensions' &&
                effect.messageKey == 'error_no_extensions_open_tab',
          ),
          isTrue,
        );
        expect(
          snackbars.any(
            (effect) => effect.titleKey == 'error_no_extension_selected',
          ),
          isFalse,
        );
      },
    );

    test('warns that a chapter needs an extension when none is selected', () {
      cubit.openMangaServerSelectionDrawer(MockBuildContext(), 0);

      final List<ShowSnackbarEffect> snackbars = cubit.state.effects
          .whereType<ShowSnackbarEffect>()
          .toList();
      expect(
        snackbars.any(
          (effect) =>
              effect.titleKey == 'error_no_extension_selected' &&
              effect.messageKey == 'error_select_extension_chapters',
        ),
        isTrue,
      );
    });

    test(
      'explains that the manga reader is not available with an extension selected',
      () async {
        when(
          () => userRepository.updateUserInfo(any()),
        ).thenAnswer((_) async {});
        when(
          () => extensionRepository.getMangaSearchResults(any(), any()),
        ).thenAnswer((_) async => []);
        await cubit.selectMangaExtension(testExtension.name);

        cubit.openMangaServerSelectionDrawer(MockBuildContext(), 0);

        final List<ShowSnackbarEffect> snackbars = cubit.state.effects
            .whereType<ShowSnackbarEffect>()
            .toList();
        expect(
          snackbars.any(
            (effect) =>
                effect.titleKey == 'common_manga_reader' &&
                effect.messageKey == 'error_manga_reader_unavailable',
          ),
          isTrue,
        );
      },
    );
  });

  group('MangaDetailsCubit extension prompt on open', () {
    test(
      'stays quiet on open when extensions are installed but none is selected',
      () async {
        await Future<void>.delayed(Duration.zero);

        final List<ShowSnackbarEffect> snackbars = cubit.state.effects
            .whereType<ShowSnackbarEffect>()
            .toList();
        expect(cubit.state.installedExtensions, contains(testExtension));
        expect(snackbars, isEmpty);
      },
    );
  });

  group('MangaDetailsCubit switching to another manga', () {
    const TitleModel firstTitle = TitleModel(
      romaji: 'Kusuriya no Hitorigoto',
      english: 'The Apothecary Diaries',
      nativeTitle: '薬屋のひとりごと',
      userPreferred: 'Kusuriya no Hitorigoto',
    );
    const TitleModel secondTitle = TitleModel(
      romaji: 'Sousou no Frieren',
      english: 'Frieren: Beyond Journey\'s End',
      nativeTitle: '葬送のフリーレン',
      userPreferred: 'Sousou no Frieren',
    );

    final MangaModel firstManga = MangaModel.empty().copyWith(
      id: 170942,
      title: firstTitle,
    );
    final MangaModel secondManga = MangaModel.empty().copyWith(
      id: 154587,
      title: secondTitle,
    );

    late StreamController<Manga> mangaStreamController;
    late StreamController<User> userStreamController;
    late List<String> searchQueries;

    AnilistUserModel anilistUserWith(
      Map<String, Extension> mediaExtensionConfigs,
    ) {
      return AnilistUserModel(
        id: '1',
        name: 'Test User',
        settings: SettingsModel(mediaExtensionConfigs: mediaExtensionConfigs),
        avatarImage: 'avatar.png',
        bannerImage: 'banner.png',
        accessCode: '',
        accessToken: '',
        refreshToken: '',
      );
    }

    MalUserModel malUserWith(Map<String, Extension> mediaExtensionConfigs) {
      return MalUserModel(
        id: '56789',
        name: 'tester',
        settings: SettingsModel(
          userService: Service.mal,
          mediaExtensionConfigs: mediaExtensionConfigs,
        ),
        avatarImage: '',
        bannerImage: '',
        accessToken: 'access-token',
        refreshToken: 'stored-refresh',
        accessTokenExpiresAt: '2099-01-01T00:00:00.000',
        profileUrl: '',
      );
    }

    /// Wires the streams/repository stubs and pushes [savedMappings] as the
    /// logged user, leaving the page without a selected title. Pass
    /// [pendingExtensions] to hold the installed-extension load open.
    Future<void> startDetailsPage(
      Map<String, Extension> savedMappings, {
      Completer<Set<Extension>>? pendingExtensions,
      User? loggedUser,
      Set<Extension>? installedExtensions,
      ReloadNotifier? reloadNotifier,
    }) async {
      await cubit.close();
      mangaStreamController = StreamController<Manga>.broadcast();
      addTearDown(mangaStreamController.close);
      userStreamController = StreamController<User>.broadcast();
      addTearDown(userStreamController.close);
      searchQueries = <String>[];
      when(
        () => mangaNotifier.mangaStream,
      ).thenAnswer((_) => mangaStreamController.stream);
      when(
        () => userNotifier.userStream,
      ).thenAnswer((_) => userStreamController.stream);
      when(
        () => mangaRepository.getMangaDetails(any(), any()),
      ).thenAnswer((_) async => (true, MangaDetailsModel.empty()));
      when(
        () => mangaRepository.getTrendingMangas(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => (false, <Manga>[]));
      when(
        () => mangaRepository.getMediaCoverImages(any()),
      ).thenAnswer((_) async => <String>[]);
      when(() => userRepository.updateUserInfo(any())).thenAnswer((_) async {});
      when(
        () => extensionRepository.getInstalledMangaExtensions(any()),
      ).thenAnswer(
        (_) =>
            pendingExtensions?.future ??
            Future.value(installedExtensions ?? <Extension>{testExtension}),
      );
      when(
        () => extensionRepository.getMangaSearchResults(any(), any()),
      ).thenAnswer((invocation) async {
        final String query = invocation.positionalArguments.first as String;
        searchQueries.add(query);
        return <JSManga>[MockJSManga()];
      });

      cubit = MangaDetailsCubit(
        mangaRepository,
        userNotifier,
        mangaNotifier,
        mangaGenresNotifier,
        mediaListNotifier,
        extensionRepository,
        userRepository,
        reloadNotifier: reloadNotifier,
      );
      await pumpEventQueue();
      userStreamController.add(loggedUser ?? anilistUserWith(savedMappings));
      await pumpEventQueue();
    }

    /// Opens the details page on [firstManga] with [testMangaExtension] selected,
    /// so the switch starts from a page that already holds the first title's
    /// extension results.
    Future<void> openDetailsPageWithFirstManga(
      Map<String, Extension> savedMappings,
    ) async {
      await startDetailsPage(savedMappings);
      mangaStreamController.add(firstManga);
      await pumpEventQueue();
      await cubit.selectMangaExtension(testExtension.name);
      await pumpEventQueue();

      expect(cubit.state.selectedManga.id, firstManga.id);
      expect(cubit.state.extensionMangaResults, isNotEmpty);
    }

    int noExtensionPrompts() => cubit.state.effects
        .whereType<ShowSnackbarEffect>()
        .where((effect) => effect.titleKey == 'error_no_extension_selected')
        .length;

    test(
      'restores a saved mapping for a MyAnimeList user instead of prompting',
      () async {
        final Map<String, Extension> mapping = <String, Extension>{
          secondManga.id.toString(): testExtension,
        };
        await startDetailsPage(mapping, loggedUser: malUserWith(mapping));

        mangaStreamController.add(secondManga);
        await pumpEventQueue();

        expect(cubit.state.selectedExtension, same(testExtension));
        expect(searchQueries, contains(secondTitle.userPreferred));
        expect(noExtensionPrompts(), 0);
        verifyNever(() => userRepository.updateUserInfo(any()));
      },
    );

    test(
      'details defer to the repository, which routes by metadata provider and record provenance',
      () async {
        // The cubit used to force `service: MediaProvenance.ofManga(...)`,
        // bypassing the user's metadataService setting (and duplicating the
        // factory's provenance routing). MangaRepositoryFactory already resolves
        // the target through MediaIdService.mangaNativeIdFor (never the anime id
        // cache), so the cubit must call the plain two-argument API.
        await startDetailsPage(
          <String, Extension>{},
          loggedUser: malUserWith(<String, Extension>{}),
        );

        mangaStreamController.add(secondManga);
        await pumpEventQueue();

        verify(
          () => mangaRepository.getMangaDetails(any(), any()),
        ).called(greaterThanOrEqualTo(1));
      },
    );

    test('a MAL details record never seeds an AniList account entry', () async {
      await startDetailsPage(
        <String, Extension>{},
        loggedUser: anilistUserWith(<String, Extension>{}).copyWith(
          settings: SettingsModel.empty().copyWith(
            userService: Service.anilist,
            metadataService: Service.mal,
          ),
        ),
      );
      when(() => mangaRepository.getMangaDetails(any(), any())).thenAnswer(
        (_) async => (
          true,
          MangaDetailsModel.empty().copyWith(
            mediaListEntry: MediaListEntryModel(
              progress: 7,
              progressVolumes: 0,
              score: 0,
              repeat: 0,
              status: 'CURRENT',
              startedAt: const <String>['~', '~', '~'],
              completedAt: const <String>['~', '~', '~'],
            ),
          ),
        ),
      );

      mangaStreamController.add(secondManga);
      await pumpEventQueue();

      expect(
        cubit.state.mediaListEntry.progress,
        MediaListEntryModel.empty().progress,
        reason: 'a MAL details record must not seed an AniList account entry',
      );
    });

    test('an AniList details record never seeds a MAL account entry', () async {
      await startDetailsPage(
        <String, Extension>{},
        loggedUser: malUserWith(<String, Extension>{}).copyWith(
          settings: SettingsModel.empty().copyWith(
            userService: Service.mal,
            metadataService: Service.anilist,
          ),
        ),
      );
      when(() => mangaRepository.getMangaDetails(any(), any())).thenAnswer(
        (_) async => (
          true,
          MangaDetailsModel.empty().copyWith(
            mediaListEntry: MediaListEntryModel(
              progress: 7,
              progressVolumes: 0,
              score: 0,
              repeat: 0,
              status: 'CURRENT',
              startedAt: const <String>['~', '~', '~'],
              completedAt: const <String>['~', '~', '~'],
            ),
          ),
        ),
      );

      mangaStreamController.add(secondManga);
      await pumpEventQueue();

      expect(
        cubit.state.mediaListEntry.progress,
        MediaListEntryModel.empty().progress,
        reason: 'an AniList details record must not seed a MAL account entry',
      );
    });

    test(
      'the user provider details record seeds the entry, and a failed one never does',
      () async {
        await startDetailsPage(
          <String, Extension>{},
          loggedUser: malUserWith(<String, Extension>{}).copyWith(
            settings: SettingsModel.empty().copyWith(
              userService: Service.mal,
              metadataService: Service.mal,
            ),
          ),
        );
        final MangaDetails entryDetails = MangaDetailsModel.empty().copyWith(
          mediaListEntry: MediaListEntryModel(
            progress: 7,
            progressVolumes: 0,
            score: 0,
            repeat: 0,
            status: 'CURRENT',
            startedAt: const <String>['~', '~', '~'],
            completedAt: const <String>['~', '~', '~'],
          ),
        );
        when(
          () => mangaRepository.getMangaDetails(any(), any()),
        ).thenAnswer((_) async => (true, entryDetails));

        mangaStreamController.add(secondManga);
        await pumpEventQueue();
        expect(cubit.state.mediaListEntry.progress, 7);

        when(
          () => mangaRepository.getMangaDetails(any(), any()),
        ).thenAnswer((_) async => (false, entryDetails));
        mangaStreamController.add(firstManga);
        await pumpEventQueue();
        expect(
          cubit.state.mediaListEntry.progress,
          MediaListEntryModel.empty().progress,
          reason: 'a failed details read must not publish an entry as read',
        );
      },
    );

    test(
      'a saved mapping for the new title re-resolves the extension on the cleared state',
      () async {
        await openDetailsPageWithFirstManga(<String, Extension>{
          secondManga.id.toString(): testExtension,
        });

        MangaDetailsState? stateDuringSwitchFetch;
        bool switchedToSecondManga = false;
        final List<MangaDetailsState> emittedStates = <MangaDetailsState>[];
        final StreamSubscription<MangaDetailsState> stateSubscription = cubit
            .stream
            .listen(emittedStates.add);
        addTearDown(stateSubscription.cancel);
        when(
          () => extensionRepository.getMangaSearchResults(any(), any()),
        ).thenAnswer((invocation) async {
          final String query = invocation.positionalArguments.first as String;
          if (switchedToSecondManga) stateDuringSwitchFetch ??= cubit.state;
          searchQueries.add(query);
          return <JSManga>[MockJSManga()];
        });

        switchedToSecondManga = true;
        mangaStreamController.add(secondManga);
        await pumpEventQueue();

        expect(cubit.state.selectedManga.id, secondManga.id);
        expect(
          stateDuringSwitchFetch,
          isNotNull,
          reason:
              'the saved mapping of the new title must trigger an extension search',
        );
        expect(stateDuringSwitchFetch!.selectedManga.id, secondManga.id);
        expect(stateDuringSwitchFetch!.extensionMangaResults, isEmpty);
        expect(stateDuringSwitchFetch!.extensionEpisodeResults, isEmpty);
        expect(stateDuringSwitchFetch!.extensionVideoResults, isEmpty);
        final MangaDetailsState resetState = emittedStates.firstWhere(
          (state) => state.selectedManga.id == secondManga.id,
        );
        expect(
          resetState.selectedExtension,
          isNull,
          reason: 'the previous title extension is dropped on the switch',
        );
        expect(searchQueries.last, secondTitle.userPreferred);
        expect(cubit.state.selectedExtension, same(testExtension));
        expect(cubit.state.extensionMangaResults, hasLength(1));
      },
    );

    test(
      'carries the selected extension over to the new title when the new title has no saved mapping',
      () async {
        await openDetailsPageWithFirstManga(<String, Extension>{});
        final int promptsBeforeSwitch = noExtensionPrompts();

        mangaStreamController.add(secondManga);
        await pumpEventQueue();

        expect(cubit.state.selectedManga.id, secondManga.id);
        expect(
          cubit.state.selectedExtension,
          same(testExtension),
          reason: 'the open page was already in that extension',
        );
        expect(searchQueries.last, secondTitle.userPreferred);
        expect(cubit.state.extensionMangaResults, isNotEmpty);
        expect(
          noExtensionPrompts(),
          promptsBeforeSwitch,
          reason:
              'a switch must not prompt for an extension (WP #87 keeps the open path quiet)',
        );
      },
    );

    test(
      're-emitting the same manga id does not resolve the extension again',
      () async {
        await openDetailsPageWithFirstManga(<String, Extension>{
          secondManga.id.toString(): testExtension,
        });
        mangaStreamController.add(secondManga);
        await pumpEventQueue();
        final List<String> queriesAfterSwitch = List<String>.of(searchQueries);

        mangaStreamController.add(secondManga);
        await pumpEventQueue();

        expect(
          searchQueries,
          queriesAfterSwitch,
          reason: 'a same-id echo must not re-fetch from the extension',
        );
        expect(
          cubit.state.extensionMangaResults,
          isNotEmpty,
          reason: 'the echo must not clear the resolved results',
        );
      },
    );

    test(
      'a switch landing before the extensions load stays silent when they arrive',
      () async {
        final Completer<Set<Extension>> pendingExtensions =
            Completer<Set<Extension>>();
        await startDetailsPage(
          <String, Extension>{},
          pendingExtensions: pendingExtensions,
        );
        mangaStreamController.add(firstManga);
        await pumpEventQueue();
        expect(
          cubit.state.installedExtensions,
          isEmpty,
          reason: 'the load is still pending',
        );

        mangaStreamController.add(secondManga);
        await pumpEventQueue();
        expect(cubit.state.selectedManga.id, secondManga.id);

        pendingExtensions.complete(<Extension>{testExtension});
        await pumpEventQueue();

        expect(cubit.state.installedExtensions, isNotEmpty);
        expect(cubit.state.selectedManga.id, secondManga.id);
        expect(
          noExtensionPrompts(),
          0,
          reason:
              'the deferred switch must resolve like an immediate one, not like the initial page load',
        );
        expect(
          cubit.state.selectedExtension,
          isNull,
          reason: 'no saved mapping and nothing carried over to resolve with',
        );
        expect(searchQueries, isEmpty);
      },
    );

    test(
      'a switch landing before the extensions load resolves the saved mapping once they arrive',
      () async {
        final Completer<Set<Extension>> pendingExtensions =
            Completer<Set<Extension>>();
        await startDetailsPage(<String, Extension>{
          secondManga.id.toString(): testExtension,
        }, pendingExtensions: pendingExtensions);
        mangaStreamController.add(firstManga);
        await pumpEventQueue();

        mangaStreamController.add(secondManga);
        await pumpEventQueue();

        pendingExtensions.complete(<Extension>{testExtension});
        await pumpEventQueue();

        expect(
          searchQueries.last,
          secondTitle.userPreferred,
          reason:
              'the deferred switch must search the extension for the title that is open now',
        );
        expect(cubit.state.selectedExtension, same(testExtension));
        expect(cubit.state.extensionMangaResults, isNotEmpty);
        expect(noExtensionPrompts(), 0);
      },
    );

    test(
      'a late search for the previous title does not overwrite the new title results',
      () async {
        await openDetailsPageWithFirstManga(<String, Extension>{
          secondManga.id.toString(): testExtension,
        });
        final Completer<List<JSManga>> firstTitleSearch =
            Completer<List<JSManga>>();
        final JSManga secondTitleResult = MockJSManga();
        when(
          () => extensionRepository.getMangaSearchResults(any(), any()),
        ).thenAnswer((invocation) {
          final String query = invocation.positionalArguments.first as String;
          searchQueries.add(query);
          if (query == firstTitle.userPreferred) return firstTitleSearch.future;
          return Future.value(<JSManga>[secondTitleResult]);
        });

        final Future<void> firstTitleFetch = cubit.selectMangaExtension(
          testExtension.name,
        );
        await pumpEventQueue();

        mangaStreamController.add(secondManga);
        await pumpEventQueue();
        expect(cubit.state.extensionMangaResults, <JSManga>[secondTitleResult]);

        firstTitleSearch.complete(<JSManga>[MockJSManga()]);
        await firstTitleFetch;
        await pumpEventQueue();

        expect(
          cubit.state.extensionMangaResults,
          <JSManga>[secondTitleResult],
          reason:
              'results fetched for the previous title must be discarded, not emitted onto the new one',
        );
      },
    );

    test(
      'a saved choice picks the matching package among same-name language editions',
      () async {
        const ExtensionModel arEdition = ExtensionModel(
          name: 'MangaCloud',
          pkg: 'eu.kanade.tachiyomi.extension.ar.mangacloud',
          apk: 'ar.jar',
          icon: 'ar.png',
          lang: 'ar',
          version: '1.6.4',
          nsfw: 0,
          type: 'tachiyomi',
          repositoryUrl: 'https://dead.test/index.min.json',
        );
        const ExtensionModel enEdition = ExtensionModel(
          name: 'MangaCloud',
          pkg: 'eu.kanade.tachiyomi.extension.en.mangacloud',
          apk: 'en.jar',
          icon: 'en.png',
          lang: 'en',
          version: '1.6.4',
          nsfw: 0,
          type: 'tachiyomi',
          repositoryUrl: 'https://live.test/index.json',
        );
        const ExtensionModel savedOldEn = ExtensionModel(
          name: 'MangaCloud',
          pkg: 'eu.kanade.tachiyomi.extension.en.mangacloud',
          apk: 'old-en.jar',
          icon: 'en.png',
          lang: 'en',
          version: '1.6.3',
          nsfw: 0,
          type: 'tachiyomi',
          repositoryUrl: 'https://dead.test/index.min.json',
        );
        await startDetailsPage(
          <String, Extension>{firstManga.id.toString(): savedOldEn},
          installedExtensions: <Extension>{arEdition, enEdition},
        );
        mangaStreamController.add(firstManga);
        await pumpEventQueue();

        expect(cubit.state.selectedExtension, same(enEdition));
        expect(searchQueries.last, firstTitle.userPreferred);
      },
    );

    test(
      'an installed-extensions reload event refreshes the list and selected row',
      () async {
        final ReloadNotifier reloadNotifier = ReloadNotifier();
        addTearDown(reloadNotifier.dispose);
        await startDetailsPage(
          <String, Extension>{},
          reloadNotifier: reloadNotifier,
        );
        mangaStreamController.add(firstManga);
        await pumpEventQueue();
        await cubit.selectMangaExtension(testExtension.name);
        await pumpEventQueue();

        const ExtensionModel updated = ExtensionModel(
          name: 'TestExtension',
          pkg: 'com.test.extension',
          apk: 'https://live.test/test-2.apk',
          icon: 'icon.png',
          lang: 'en',
          version: '2.0.0',
          nsfw: 0,
          type: 'tachiyomi',
          repositoryUrl: 'https://live.test/index.json',
        );
        when(
          () => extensionRepository.getInstalledMangaExtensions(any()),
        ).thenAnswer((_) async => <Extension>{updated});
        reloadNotifier.emitReload(ReloadType.installedExtensionsChanged);
        await pumpEventQueue();

        expect(cubit.state.installedExtensions, contains(updated));
        expect(cubit.state.selectedExtension, same(updated));
      },
    );

    test(
      'an unresolvable saved choice is treated as unsaved and never overwritten',
      () async {
        const ExtensionModel savedWrongLanguage = ExtensionModel(
          name: 'TestExtension',
          pkg: 'other.pkg',
          apk: 'old.apk',
          icon: 'icon.png',
          lang: 'ja',
          version: '0.1.0',
          nsfw: 0,
          type: 'tachiyomi',
          repositoryUrl: 'https://dead.test/index.min.json',
        );
        await startDetailsPage(<String, Extension>{
          firstManga.id.toString(): savedWrongLanguage,
        });
        mangaStreamController.add(firstManga);
        await pumpEventQueue();

        expect(cubit.state.selectedExtension, isNull);
        expect(searchQueries, isEmpty);
        verifyNever(() => userRepository.updateUserInfo(any()));
      },
    );

    test(
      'shows the unlinked state without an error when the manga has no verified mapping',
      () async {
        await startDetailsPage(<String, Extension>{}, loggedUser: malUser);
        when(() => mangaRepository.getMangaDetails(any(), any())).thenThrow(
          const MediaLinkUnresolvedException('no verified AniList entry'),
        );

        mangaStreamController.add(secondManga);
        await pumpEventQueue();

        expect(
          cubit.state.effects.whereType<ShowSnackbarEffect>().where(
            (ShowSnackbarEffect effect) =>
                effect.titleKey == 'error_generic_title' ||
                effect.titleKey == 'error_connectivity_title',
          ),
          isEmpty,
          reason: 'unlinked is an expected state, not an error snackbar',
        );
      },
    );

    test(
      'a late details response for the previous title does not overwrite the new title',
      () async {
        await startDetailsPage(<String, Extension>{});
        final Completer<(bool, MangaDetails)> firstDetails =
            Completer<(bool, MangaDetails)>();
        when(() => mangaRepository.getMangaDetails(any(), any())).thenAnswer((
          Invocation invocation,
        ) {
          final Manga manga = invocation.positionalArguments.first as Manga;
          if (manga.id == firstManga.id) return firstDetails.future;
          return Future.value((true, MangaDetailsModel.empty()));
        });

        mangaStreamController.add(firstManga);
        await pumpEventQueue();
        mangaStreamController.add(secondManga);
        await pumpEventQueue();
        firstDetails.complete((
          true,
          MangaDetailsModel.empty().copyWith(
            recommendedMangas: <Manga>[MangaModel.empty().copyWith(id: 999)],
          ),
        ));
        await pumpEventQueue();

        expect(cubit.state.selectedManga.id, secondManga.id);
        expect(
          cubit.state.recommendations.$2.any((Manga m) => m.id == 999),
          isFalse,
          reason: 'late details for the old title must be discarded',
        );
      },
    );

    test(
      'a MAL manga choice is saved under mal:manga:<id> and leaves mal:anime:<id> intact',
      () async {
        const ExtensionModel animeExtension = ExtensionModel(
          name: 'AnimeExt',
          pkg: 'anime.pkg',
          apk: 'anime.apk',
          icon: '',
          lang: 'en',
          version: '1',
          nsfw: 0,
          type: 'tachiyomi',
          repositoryUrl: '',
        );
        final Map<String, Extension> existing = <String, Extension>{
          'mal:anime:21': animeExtension,
        };
        final MalMangaModel malManga21 = MalMangaModel(
          id: 21,
          idMal: 21,
          title: firstTitle,
          averageScore: 0,
          bannerImage: '',
          chapters: 1,
          countryOfOrigin: 'JP',
          coverImage: '',
          description: '',
          endDate: '0/0/0',
          startDate: '0/0/0',
          genres: const <String>[],
          format: 'MANGA',
          isAdult: false,
          popularity: 0,
          meanScore: 0,
          status: 'FINISHED',
          isFavourite: false,
        );
        await startDetailsPage(
          existing,
          loggedUser: malUserWith(existing).copyWith(
            settings: SettingsModel.empty().copyWith(
              userService: Service.mal,
              metadataService: Service.mal,
              mediaExtensionConfigs: existing,
            ),
          ),
        );
        when(
          () => extensionRepository.getMangaSearchResults(any(), any()),
        ).thenAnswer((_) async => <JSManga>[]);

        mangaStreamController.add(malManga21);
        await pumpEventQueue();
        await cubit.selectMangaExtension(testExtension.name);
        await pumpEventQueue();

        final User saved =
            verify(
                  () => userRepository.updateUserInfo(captureAny()),
                ).captured.single
                as User;
        expect(
          saved.settings.mediaExtensionConfigs['mal:anime:21'],
          same(animeExtension),
          reason:
              'the anime choice must not be overwritten by a MAL manga with the same numeric id',
        );
        expect(
          saved.settings.mediaExtensionConfigs['mal:manga:21'],
          same(testExtension),
        );
      },
    );

    test(
      'an unauthenticated MAL details reply never seeds the entry as read',
      () async {
        await startDetailsPage(
          <String, Extension>{},
          loggedUser: malUserWith(<String, Extension>{}).copyWith(
            settings: SettingsModel.empty().copyWith(
              userService: Service.mal,
              metadataService: Service.mal,
            ),
          ),
        );
        when(() => mangaRepository.getMangaDetails(any(), any())).thenAnswer(
          (_) async => (
            true,
            MalMangaDetailsModel(
              mediaListEntry: MediaListEntryModel(
                progress: 7,
                progressVolumes: 0,
                score: 0,
                repeat: 0,
                status: 'CURRENT',
                startedAt: const <String>['~', '~', '~'],
                completedAt: const <String>['~', '~', '~'],
              ),
              recommendedMangas: const <Manga>[],
              characters: const [],
              entryAuthenticated: false,
            ),
          ),
        );

        mangaStreamController.add(secondManga);
        await pumpEventQueue();

        expect(
          cubit.state.mediaListEntry.progress,
          MediaListEntryModel.empty().progress,
          reason:
              'an anonymous (failed-refresh) details reply must not seed the entry',
        );
      },
    );
  });
}
