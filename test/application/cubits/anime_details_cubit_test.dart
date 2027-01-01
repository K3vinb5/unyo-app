// External dependencies
import 'dart:async';
import 'package:awesome_snackbar_content/awesome_snackbar_content.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jni/jni.dart' show JString;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:unyo_lib/jmodels/jsanime.dart';
import 'package:unyo_lib/jmodels/jsepisode.dart';
// Internal dependencies
import 'package:unyo/application/cubits/anime_details_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/anime_details_state.dart';
import 'package:unyo/domain/entities/media/airing_episode.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/anime_details.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/episode_info.dart';
import 'package:unyo/domain/entities/media/media_character.dart';
import 'package:unyo/domain/entities/media/title.dart';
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
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/models/mal/media/mal_anime_model.dart';
import 'package:unyo/data/models/shikimori/media/shikimori_anime_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/data/repositories/user_repository_anilist.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';
import 'package:unyo/domain/repositories/episode_repository.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/media/media_id_service.dart';
import 'package:unyo/core/services/media/media_link_candidate.dart';
import 'package:unyo/core/services/media/media_link_exception.dart';
import 'package:unyo/domain/repositories/media_id_cache.dart';
import 'package:unyo/presentation/drawers/anime_server_selection_drawer.dart';

import '../../core/di/locator.dart' show setupTestLocator;

class MockBuildContext extends Mock implements BuildContext {}

class MockAnimeRepository extends Mock implements AnimeRepository {}

class MockEpisodeRepository extends Mock implements EpisodeRepository {}

class MockExtensionRepositoryAniyomi extends Mock
    implements ExtensionRepositoryAniyomi {}

class MockUserRepositoryAnilist extends Mock implements UserRepositoryAnilist {}

class MockUserNotifier extends Mock implements UserNotifier {}

class MockAnimeNotifier extends Mock implements AnimeNotifier {}

class MockAnimeGenresNotifier extends Mock implements AnimeGenresNotifier {}

class MockMediaListNotifier extends Mock implements MediaListNotifier {}

class MockVideoInfoNotifier extends Mock implements VideoInfoNotifier {}

class MockEpisodesInfoNotifier extends Mock implements EpisodesInfoNotifier {}

class MockMediaListEntryNotifier extends Mock
    implements MediaListEntryNotifier {}

class MockExtensionNotifier extends Mock implements ExtensionNotifier {}

class MockEpisodesNotifier extends Mock implements EpisodesNotifier {}

class MockReloadNotifier extends Mock implements ReloadNotifier {}

class _MalProbeLookup implements MediaMappingLookup {
  int calls = 0;
  Completer<void>? gate;

  @override
  Future<MediaLinkCandidate?> lookupByMalId(Service target, int malId) async {
    calls++;
    if (gate != null) await gate!.future;
    if (target != Service.mal) return null;
    return MediaLinkCandidate(
      service: Service.mal,
      nativeId: '$malId',
      malId: malId,
      title: 'x',
    );
  }

  @override
  Future<List<MediaLinkCandidate>> searchCandidates(Service target, String title) async =>
      const <MediaLinkCandidate>[];
}

class _OneShotDelayedCache extends InMemoryMediaIdCache {
  final Completer<void> gate = Completer<void>();

  @override
  Future<IdMapping?> getByNativeId(Service service, String nativeId) async {
    await gate.future;
    return super.getByNativeId(service, nativeId);
  }
}

class MockJSAnime extends Mock implements JSAnime {}

class MockJSEpisode extends Mock implements JSEpisode {}

class MockJString extends Mock implements JString {}

JSEpisode episodeWithNumber(int number) {
  final JSEpisode episode = MockJSEpisode();
  when(() => episode.getEpisode_number()).thenReturn(number.toDouble());
  return episode;
}

/// A real MAL account shape: `userService` is MAL and the token fields are
/// present, so the cubit's user-type switch sees the same object the app hands
/// it after a `/login` tap.
MalUserModel malUser() => const MalUserModel(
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

void main() {
  late AnimeDetailsCubit cubit;
  late MockAnimeRepository animeRepository;
  late MockEpisodeRepository episodeRepository;
  late MockExtensionRepositoryAniyomi extensionRepository;
  late MockUserRepositoryAnilist userRepository;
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

  final ExtensionModel testExtension = const ExtensionModel(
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

  List<ShowSnackbarEffect> snackbarsOf(AnimeDetailsState state) =>
      state.effects.whereType<ShowSnackbarEffect>().toList();

  AnimeDetailsCubit buildCubit({MediaIdService? mediaIdService}) {
    return AnimeDetailsCubit(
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
      mediaIdService ?? MediaIdService(cache: InMemoryMediaIdCache()),
    );
  }

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(UserModel.empty());
    registerFallbackValue(ExtensionModel.empty());
    registerFallbackValue(AnimeModel.empty());
    registerFallbackValue(MediaListEntryModel.empty());
    registerFallbackValue(MockJSAnime());
  });

  setUp(() async {
    await setupTestLocator();

    animeRepository = MockAnimeRepository();
    episodeRepository = MockEpisodeRepository();
    extensionRepository = MockExtensionRepositoryAniyomi();
    userRepository = MockUserRepositoryAnilist();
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

    when(() => userNotifier.userStream).thenAnswer((_) => const Stream.empty());
    when(
      () => animeNotifier.animeStream,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => mediaListNotifier.mediaListStream,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => reloadNotifier.reloadStream,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => extensionRepository.getInstalledAnimeExtensions(any()),
    ).thenAnswer((_) async => <Extension>{});
  });

  tearDown(() async {
    await cubit.close();
  });

  group('AnimeDetailsCubit.openAnimeServerSelectionDrawer', () {
    test(
      'guides to the Extensions tab when no extension is installed at all',
      () async {
        cubit = buildCubit();
        await Future<void>.delayed(Duration.zero);

        await cubit.openAnimeServerSelectionDrawer(MockBuildContext(), 0);

        final List<ShowSnackbarEffect> snackbars = snackbarsOf(cubit.state);
        expect(cubit.state.installedExtensions, isEmpty);
        expect(cubit.state.animeServerDialogLoading, isFalse);
        expect(
          snackbars.any(
            (effect) =>
                effect.titleKey == 'error_no_installed_extensions' &&
                effect.messageKey == 'error_no_extensions_open_tab',
          ),
          isTrue,
        );
        // The "select one" wording is wrong when the dropdown has no options.
        expect(
          snackbars.any(
            (effect) => effect.titleKey == 'error_no_extension_selected',
          ),
          isFalse,
        );
        expect(
          cubit.state.effects.whereType<ShowDrawerDialogEffect>(),
          isEmpty,
        );
      },
    );

    test(
      'warns about a missing extension instead of a "null Error" and clears the loading flag',
      () async {
        when(
          () => extensionRepository.getInstalledAnimeExtensions(any()),
        ).thenAnswer((_) async => <Extension>{testExtension});

        cubit = buildCubit();
        await Future<void>.delayed(Duration.zero);

        await cubit.openAnimeServerSelectionDrawer(MockBuildContext(), 0);

        final List<ShowSnackbarEffect> snackbars = snackbarsOf(cubit.state);
        expect(cubit.state.selectedExtension, isNull);
        expect(cubit.state.animeServerDialogLoading, isFalse);
        expect(
          snackbars.any(
            (effect) =>
                effect.titleKey == 'error_no_extension_selected' &&
                effect.messageKey == 'error_select_extension_episodes',
          ),
          isTrue,
        );
        expect(
          snackbars.any(
            (effect) => (effect.titleArgs?['extension'] ?? '').contains('null'),
          ),
          isFalse,
        );
        expect(
          snackbars.any(
            (effect) =>
                effect.messageKey == 'error_extension_no_results_try_again',
          ),
          isFalse,
        );
        expect(
          cubit.state.effects.whereType<ShowDrawerDialogEffect>(),
          isEmpty,
        );
      },
    );

    test(
      'warns with the extension name (never "null") when the extension found no anime results',
      () async {
        when(
          () => extensionRepository.getInstalledAnimeExtensions(any()),
        ).thenAnswer((_) async => <Extension>{testExtension});
        when(
          () => extensionRepository.getAnimeSearchResults(any(), any()),
        ).thenAnswer((_) async => []);

        cubit = buildCubit();
        await Future<void>.delayed(Duration.zero);
        await cubit.selectAnimeExtension(testExtension.name);

        expect(cubit.state.selectedExtension, same(testExtension));
        expect(cubit.state.extensionAnimeResults, isEmpty);

        await cubit.openAnimeServerSelectionDrawer(MockBuildContext(), 0);

        final List<ShowSnackbarEffect> snackbars = snackbarsOf(cubit.state);
        expect(cubit.state.animeServerDialogLoading, isFalse);
        expect(
          snackbars.any(
            (effect) =>
                effect.titleKey == 'error_extension_error_title' &&
                effect.titleArgs?['extension'] == testExtension.name &&
                effect.messageKey == 'error_extension_no_results_try_again',
          ),
          isTrue,
        );
        expect(
          snackbars.any(
            (effect) => (effect.titleArgs?['extension'] ?? '').contains('null'),
          ),
          isFalse,
        );
      },
    );

    test(
      'opens the extension episode the button was labelled with, not its list position',
      () async {
        when(
          () => extensionRepository.getInstalledAnimeExtensions(any()),
        ).thenAnswer((_) async => <Extension>{testExtension});
        final MockJSAnime extensionAnime = MockJSAnime();
        final MockJString extensionAnimeTitle = MockJString();
        when(
          () => extensionAnimeTitle.toDartString(),
        ).thenReturn('Episode Numbers');
        when(() => extensionAnime.getTitle()).thenReturn(extensionAnimeTitle);
        when(
          () => extensionRepository.getAnimeSearchResults(any(), any()),
        ).thenAnswer((_) async => <JSAnime>[extensionAnime]);
        // A continuous-season list: the first episode of this entry is episode 13.
        when(
          () => extensionRepository.getAnimeEpisodeList(any(), any()),
        ).thenAnswer(
          (_) async => <JSEpisode>[
            episodeWithNumber(13),
            episodeWithNumber(14),
          ],
        );
        when(
          () => extensionNotifier.updateSelectedExtension(any()),
        ).thenReturn(null);
        when(
          () => episodesNotifier.updateSelectedJSEpisodes(any()),
        ).thenReturn(null);
        when(
          () => mediaListEntryNotifier.updateSelectedMediaListEntry(
            any(),
            entryRead: any(named: 'entryRead'),
          ),
        ).thenReturn(null);
        when(
          () => episodesInfoNotifier.updateSelectedEpisodeInfo(any()),
        ).thenReturn(null);
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenAnswer((_) async => (true, AnimeDetailsModel.empty()));
        when(
          () => animeRepository.getTrendingAnimes(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => (false, <Anime>[]));
        when(
          () => animeRepository.getMediaCoverImages(
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => <String>[]);
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => MediaListEntryModel.empty());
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
        final StreamController<Anime> animeStreamController =
            StreamController<Anime>.broadcast();
        addTearDown(animeStreamController.close);
        when(
          () => animeNotifier.animeStream,
        ).thenAnswer((_) => animeStreamController.stream);

        cubit = buildCubit();
        await pumpEventQueue();
        animeStreamController.add(
          AnimeModel.empty().copyWith(
            id: 2,
            idMal: 0,
            title: const TitleModel(
              romaji: 'Episode Numbers',
              english: 'Episode Numbers',
              nativeTitle: 'Episode Numbers',
              userPreferred: 'Episode Numbers',
            ),
          ),
        );
        await pumpEventQueue();
        await cubit.selectAnimeExtension(testExtension.name);
        await pumpEventQueue();
        expect(cubit.state.extensionAnimeResults, hasLength(1));

        await cubit.openAnimeServerSelectionDrawer(MockBuildContext(), 14);

        final List<ShowDrawerDialogEffect> drawers = cubit.state.effects
            .whereType<ShowDrawerDialogEffect>()
            .toList();
        expect(
          drawers,
          hasLength(1),
          reason:
              'episode 14 is in the extension list, so the drawer must open',
        );
        expect(
          (drawers.single.drawerDialog as AnimeServerSelectionDrawer)
              .episodeIndex,
          1,
          reason:
              'the button labelled Episode 14 is the second extension episode, not list position 13',
        );
        expect(
          snackbarsOf(cubit.state).any(
            (effect) =>
                effect.messageKey == 'error_only_n_episodes_found' &&
                effect.messageArgs?['count'] == '2',
          ),
          isFalse,
          reason: 'an episode number must never be resolved as a list position',
        );
      },
    );
  });

  group('AnimeDetailsCubit extension prompt on open', () {
    test(
      'stays quiet on open when extensions are installed but none is selected',
      () async {
        when(
          () => extensionRepository.getInstalledAnimeExtensions(any()),
        ).thenAnswer((_) async => <Extension>{testExtension});

        cubit = buildCubit();
        await Future<void>.delayed(Duration.zero);

        expect(cubit.state.installedExtensions, contains(testExtension));
        expect(cubit.state.selectedExtension, isNull);
        expect(snackbarsOf(cubit.state), isEmpty);
      },
    );
  });

  group('AnimeDetailsCubit.selectAnimeExtension', () {
    const String userPreferredTitle = 'Kusuriya no Hitorigoto 3rd Season';
    const String englishTitle = 'The Apothecary Diaries Season 3';
    const String nativeTitle = '薬屋のひとりごと 第3期';
    const String romajiTitle = 'Kusuriya no Hitorigoto 3rd Season';

    final AnimeModel testAnime = AnimeModel.empty().copyWith(
      id: 170942,
      idMal: 58514,
      title: const TitleModel(
        romaji: romajiTitle,
        english: englishTitle,
        nativeTitle: nativeTitle,
        userPreferred: userPreferredTitle,
      ),
    );

    late StreamController<Anime> animeStreamController;

    MockJSAnime mockAnimeWithTitle(String title) {
      final MockJSAnime anime = MockJSAnime();
      final MockJString jTitle = MockJString();
      when(() => jTitle.toDartString()).thenReturn(title);
      when(() => anime.getTitle()).thenReturn(jTitle);
      return anime;
    }

    /// Puts a real anime into the cubit state the way the details page does, and
    /// stubs every repository/notifier call the stream listener fans out to, so
    /// no unrelated path can leak a MissingStubError into the effects.
    Future<void> emitAnimeIntoState() async {
      animeStreamController = StreamController<Anime>.broadcast();
      addTearDown(animeStreamController.close);
      when(
        () => animeNotifier.animeStream,
      ).thenAnswer((_) => animeStreamController.stream);
      when(
        () => animeRepository.getAnimeDetails(
          any(),
          any(),
          service: any(named: 'service'),
        ),
      ).thenAnswer((_) async => (true, AnimeDetailsModel.empty()));
      when(
        () => animeRepository.getTrendingAnimes(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => (false, <Anime>[]));
      when(
        () => animeRepository.getMediaCoverImages(
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => <String>[]);
      when(
        () => episodeRepository.getEpisodeInfo(
          malId: any(named: 'malId'),
          anilistId: any(named: 'anilistId'),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => <EpisodeInfo>[]);
      when(
        () => episodeRepository.getAlternativeImage(
          malId: any(named: 'malId'),
          anilistId: any(named: 'anilistId'),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => '');
      when(
        () => episodesInfoNotifier.updateSelectedEpisodeInfo(any()),
      ).thenReturn(null);
      when(
        () => mediaListEntryNotifier.updateSelectedMediaListEntry(
          any(),
          entryRead: any(named: 'entryRead'),
        ),
      ).thenReturn(null);
      when(
        () => extensionNotifier.updateSelectedExtension(any()),
      ).thenReturn(null);
      when(
        () => episodesNotifier.updateSelectedJSEpisodes(any()),
      ).thenReturn(null);
      when(
        () => extensionRepository.getInstalledAnimeExtensions(any()),
      ).thenAnswer((_) async => <Extension>{testExtension});

      cubit = buildCubit();
      await pumpEventQueue();
      animeStreamController.add(testAnime);
      await pumpEventQueue();
      expect(cubit.state.selectedAnime.title.userPreferred, userPreferredTitle);
    }

    test(
      'warns with the extension name when the extension has no results after all title fallbacks (no leaked Bad state)',
      () async {
        when(
          () => extensionRepository.getAnimeSearchResults(any(), any()),
        ).thenAnswer((_) async => []);
        await emitAnimeIntoState();

        await cubit.selectAnimeExtension(testExtension.name);
        await pumpEventQueue();

        final List<ShowSnackbarEffect> snackbars = snackbarsOf(cubit.state);
        final List<String> rendered = snackbars
            .map(
              (effect) =>
                  '${effect.titleKey}(${effect.titleArgs}) / ${effect.messageKey}(${effect.messageArgs})',
            )
            .toList();
        expect(
          snackbars.any(
            (effect) =>
                effect.titleKey == 'common_provider_name' &&
                effect.titleArgs?['name'] == testExtension.name &&
                effect.messageKey == 'error_no_results_in_extension' &&
                effect.messageArgs?['extension'] == testExtension.name &&
                effect.messageArgs?['title'] == userPreferredTitle &&
                effect.contentType == ContentType.warning,
          ),
          isTrue,
          reason: 'expected the designed no-results warning, got: $rendered',
        );
        expect(
          snackbars.any((effect) => effect.titleKey == 'error_generic_title'),
          isFalse,
          reason:
              'no failure snackbar should be raised for an empty result set, got: $rendered',
        );
        expect(
          snackbars.any(
            (effect) => (effect.messageKey ?? '').contains('Bad state'),
          ),
          isFalse,
          reason:
              'the empty result set must not leak StateError: Bad state, got: $rendered',
        );
        expect(
          snackbars.any(
            (effect) =>
                (effect.messageKey ?? '').contains('Error fetching Anime Info'),
          ),
          isFalse,
          reason:
              'no error path should be taken for an empty result set, got: $rendered',
        );

        expect(cubit.state.extensionAnimeResults, isEmpty);
        expect(cubit.state.selectedAnimeResultIndex, 0);

        final List<String> queries = verify(
          () => extensionRepository.getAnimeSearchResults(captureAny(), any()),
        ).captured.cast<String>();
        expect(queries, hasLength(4));
        expect(
          queries,
          containsAll(<String>[
            userPreferredTitle,
            englishTitle,
            nativeTitle,
            romajiTitle,
          ]),
        );
      },
    );

    test(
      'selects the best fuzzy match and shows Found: when results exist',
      () async {
        final MockJSAnime unrelated = mockAnimeWithTitle('Unrelated Show');
        final MockJSAnime match = mockAnimeWithTitle(userPreferredTitle);
        when(
          () => extensionRepository.getAnimeSearchResults(any(), any()),
        ).thenAnswer((_) async => <JSAnime>[unrelated, match]);
        await emitAnimeIntoState();

        await cubit.selectAnimeExtension(testExtension.name);
        await pumpEventQueue();

        final List<ShowSnackbarEffect> snackbars = snackbarsOf(cubit.state);
        final List<String> rendered = snackbars
            .map(
              (effect) =>
                  '${effect.titleKey}(${effect.titleArgs}) / ${effect.messageKey}(${effect.messageArgs})',
            )
            .toList();
        expect(
          snackbars.any(
            (effect) =>
                effect.titleKey == 'common_provider_name' &&
                effect.titleArgs?['name'] == testExtension.name &&
                effect.messageKey == 'common_results_found' &&
                (effect.messageArgs?['title'] ?? '').isNotEmpty &&
                effect.contentType == ContentType.success,
          ),
          isTrue,
          reason: 'expected a Found: success snackbar, got: $rendered',
        );
        expect(cubit.state.extensionAnimeResults, hasLength(2));
        expect(cubit.state.selectedAnimeResultIndex, 1);
        expect(
          snackbars.any((effect) => effect.titleKey == 'error_generic_title'),
          isFalse,
          reason: rendered.join('; '),
        );
      },
    );

    test(
      'persists the selection for a MyAnimeList user through the user repository',
      () async {
        final StreamController<User> userStreamController =
            StreamController<User>.broadcast();
        addTearDown(userStreamController.close);
        when(
          () => userNotifier.userStream,
        ).thenAnswer((_) => userStreamController.stream);
        when(
          () => extensionRepository.getAnimeSearchResults(any(), any()),
        ).thenAnswer((_) async => <JSAnime>[]);

        await emitAnimeIntoState();
        userStreamController.add(malUser());
        await pumpEventQueue();

        await cubit.selectAnimeExtension(testExtension.name);

        final MalUserModel saved =
            verify(
                  () => userRepository.updateUserInfo(captureAny()),
                ).captured.single
                as MalUserModel;
        expect(
          saved.settings.mediaExtensionConfigs[testAnime.id.toString()],
          same(testExtension),
        );
      },
    );

    test(
      'keeps saved extension choices working for AniList and Shikimori accounts after a metadata switch',
      () async {
        for (final User account in <User>[
          const AnilistUserModel(
            id: '1',
            name: 'ani',
            settings: SettingsModel(
              userService: Service.anilist,
              metadataService: Service.mal,
            ),
            avatarImage: '',
            bannerImage: '',
            accessCode: '',
            accessToken: 'token',
            refreshToken: 'refresh',
          ),
          const ShikimoriUserModel(
            id: '2',
            name: 'shiki',
            settings: SettingsModel(
              userService: Service.shikimori,
              metadataService: Service.mal,
            ),
            avatarImage: '',
            bannerImage: '',
            accessToken: 'token',
            refreshToken: 'refresh',
            accessTokenExpiresAt: '2099-01-01T00:00:00.000',
            profileUrl: '',
          ),
        ]) {
          final StreamController<User> userStreamController =
              StreamController<User>.broadcast();
          addTearDown(userStreamController.close);
          when(
            () => userNotifier.userStream,
          ).thenAnswer((_) => userStreamController.stream);
          when(
            () => extensionRepository.getAnimeSearchResults(any(), any()),
          ).thenAnswer((_) async => <JSAnime>[]);
          when(
            () => userRepository.updateUserInfo(any()),
          ).thenAnswer((_) async {});

          await emitAnimeIntoState();
          userStreamController.add(account);
          await pumpEventQueue();

          await cubit.selectAnimeExtension(testExtension.name);

          final User saved =
              verify(
                    () => userRepository.updateUserInfo(captureAny()),
                  ).captured.single
                  as User;
          expect(
            saved.settings.mediaExtensionConfigs[testAnime.id.toString()],
            same(testExtension),
            reason:
                'the saved choice is keyed by the record id and must persist for ${account.settings.userService.name}',
          );
          expect(
            cubit.state.selectedExtension,
            same(testExtension),
            reason:
                'the details page keeps the chosen extension after switching the metadata service to MAL',
          );
        }
      },
    );

    group('metadata-service reload', () {
      test(
        'a new episode service refetches the episode list and the alternative image',
        () async {
          final StreamController<ReloadType> reloadStreamController =
              StreamController<ReloadType>.broadcast();
          addTearDown(reloadStreamController.close);
          when(
            () => reloadNotifier.reloadStream,
          ).thenAnswer((_) => reloadStreamController.stream);
          await emitAnimeIntoState();

          // Consume the selection-time fetches so only the reload's own show up
          // (mocktail's verify consumes the calls it matches).
          verify(
            () => episodeRepository.getEpisodeInfo(
              malId: any(named: 'malId'),
              anilistId: any(named: 'anilistId'),
              ignoreCache: false,
            ),
          ).called(1);
          verify(
            () => episodeRepository.getAlternativeImage(
              malId: any(named: 'malId'),
              anilistId: any(named: 'anilistId'),
              ignoreCache: false,
            ),
          ).called(1);

          reloadStreamController.add(ReloadType.newEpisodeService);
          await pumpEventQueue();

          final List<int> episodeMalIds = verify(
            () => episodeRepository.getEpisodeInfo(
              malId: captureAny(named: 'malId'),
              anilistId: any(named: 'anilistId'),
              ignoreCache: true,
            ),
          ).captured.cast<int>();
          expect(
            episodeMalIds,
            <int>[58514],
            reason:
                'episodes are derived from the episode provider, so a switch refetches them once for the open anime — '
                'bypassing the cache the previous provider filled',
          );

          final List<int> imageMalIds = verify(
            () => episodeRepository.getAlternativeImage(
              malId: captureAny(named: 'malId'),
              anilistId: any(named: 'anilistId'),
              ignoreCache: true,
            ),
          ).captured.cast<int>();
          expect(
            imageMalIds,
            <int>[58514],
            reason:
                'the alternative image comes from the same episode provider and must not stay on the previous one',
          );
        },
      );
      test(
        'an episode fetch from the previous provider does not overwrite the new provider\'s list',
        () async {
          final StreamController<ReloadType> reloadStreamController =
              StreamController<ReloadType>.broadcast();
          addTearDown(reloadStreamController.close);
          when(
            () => reloadNotifier.reloadStream,
          ).thenAnswer((_) => reloadStreamController.stream);
          await emitAnimeIntoState();

          // The AniZip fetch for the open anime hangs while the user switches the
          // episode provider to Kitsu, whose fetch settles first with an empty list.
          final Completer<List<EpisodeInfo>> staleFetch =
              Completer<List<EpisodeInfo>>();
          when(
            () => episodeRepository.getEpisodeInfo(
              malId: any(named: 'malId'),
              anilistId: any(named: 'anilistId'),
              ignoreCache: false,
            ),
          ).thenAnswer((_) => staleFetch.future);
          when(
            () => episodeRepository.getEpisodeInfo(
              malId: any(named: 'malId'),
              anilistId: any(named: 'anilistId'),
              ignoreCache: true,
            ),
          ).thenAnswer((_) async => <EpisodeInfo>[]);

          animeStreamController.add(testAnime);
          await pumpEventQueue();
          reloadStreamController.add(ReloadType.newEpisodeService);
          await pumpEventQueue();
          expect(
            cubit.state.episodesInfo,
            isEmpty,
            reason: 'the new provider settles first with no episodes',
          );

          staleFetch.complete(<EpisodeInfo>[
            EpisodeInfoModel.empty().copyWith(id: 99, episodeNumber: 1),
          ]);
          await pumpEventQueue();

          expect(
            cubit.state.episodesInfo,
            isEmpty,
            reason:
                'the previous provider\'s late completion must be discarded, not written over the new list',
          );
          final List<List<EpisodeInfo>> pushed = verify(
            () => episodesInfoNotifier.updateSelectedEpisodeInfo(captureAny()),
          ).captured.cast<List<EpisodeInfo>>();
          expect(
            pushed
                .expand((episodes) => episodes)
                .where((episode) => episode.id == 99),
            isEmpty,
            reason: 'the stale rows must not reach EpisodesInfoNotifier either',
          );
        },
      );
    });
  });

  group('AnimeDetailsCubit.updateMediaListEntry', () {
    test(
      'surfaces an unresolved mapping as a warning and writes nothing',
      () async {
        final StreamController<Anime> animeStreamController =
            StreamController<Anime>.broadcast();
        addTearDown(animeStreamController.close);
        when(
          () => animeNotifier.animeStream,
        ).thenAnswer((_) => animeStreamController.stream);
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenAnswer((_) async => (true, AnimeDetailsModel.empty()));
        when(
          () => animeRepository.getTrendingAnimes(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => (false, <Anime>[]));
        when(
          () => animeRepository.getMediaCoverImages(
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => <String>[]);
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => MediaListEntryModel.empty());
        when(
          () => animeRepository.updateMediaListEntry(
            any(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          ),
        ).thenThrow(
          const MediaLinkUnresolvedException('no verified user-provider entry'),
        );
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
          () => mediaListEntryNotifier.updateSelectedMediaListEntry(
            any(),
            entryRead: any(named: 'entryRead'),
          ),
        ).thenReturn(null);
        when(
          () => episodesInfoNotifier.updateSelectedEpisodeInfo(any()),
        ).thenReturn(null);
        when(
          () => extensionRepository.getInstalledAnimeExtensions(any()),
        ).thenAnswer((_) async => <Extension>{});
        cubit = buildCubit();
        await pumpEventQueue();
        animeStreamController.add(
          AnimeModel.empty().copyWith(
            id: 3,
            idMal: 58514,
            title: const TitleModel(
              romaji: 'Twelve',
              english: 'Twelve',
              nativeTitle: 'Twelve',
              userPreferred: 'Twelve',
            ),
          ),
        );
        await pumpEventQueue();

        await cubit.updateMediaListEntry(MockBuildContext());

        final List<ShowSnackbarEffect> snackbars = snackbarsOf(cubit.state);
        final List<String> rendered = snackbars
            .map(
              (effect) =>
                  '${effect.titleKey}(${effect.titleArgs}) / ${effect.messageKey}(${effect.messageArgs})',
            )
            .toList();
        expect(
          snackbars.any(
            (effect) =>
                effect.titleKey == 'error_list_not_updated' &&
                effect.contentType == ContentType.warning,
          ),
          isTrue,
          reason: 'the user must learn the entry is unmatched, got: $rendered',
        );
        expect(
          snackbars.any((effect) => effect.titleKey == 'error_generic_title'),
          isFalse,
          reason:
              'an unmatched entry is an expected state, not an app error, got: $rendered',
        );
        verify(
          () => animeRepository.updateMediaListEntry(
            any(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          ),
        ).called(1);
        verifyNever(
          () =>
              reloadNotifier.emitReload(ReloadType.animeMediaListEntryUpdated),
        );
        verifyNever(
          () => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated),
        );
      },
    );

    test(
      'persists the progress the list editor displayed instead of an out-of-range entry value',
      () async {
        final StreamController<Anime> animeStreamController =
            StreamController<Anime>.broadcast();
        addTearDown(animeStreamController.close);
        when(
          () => animeNotifier.animeStream,
        ).thenAnswer((_) => animeStreamController.stream);
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenAnswer((_) async => (true, AnimeDetailsModel.empty()));
        when(
          () => animeRepository.getTrendingAnimes(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => (false, <Anime>[]));
        when(
          () => animeRepository.getMediaCoverImages(
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => <String>[]);
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => MediaListEntryModel.empty());
        when(
          () => animeRepository.updateMediaListEntry(
            any(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          ),
        ).thenAnswer((_) async => MediaListEntryModel.empty());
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
          () => mediaListEntryNotifier.updateSelectedMediaListEntry(
            any(),
            entryRead: any(named: 'entryRead'),
          ),
        ).thenReturn(null);
        when(
          () => episodesInfoNotifier.updateSelectedEpisodeInfo(any()),
        ).thenReturn(null);
        when(
          () => extensionRepository.getInstalledAnimeExtensions(any()),
        ).thenAnswer((_) async => <Extension>{});
        final MockBuildContext buildContext = MockBuildContext();
        // The dialog is already gone in this test, so the save path stops before
        // the pop effect (which needs a mounted AutoRouter).
        when(() => buildContext.mounted).thenReturn(false);

        cubit = buildCubit();
        await pumpEventQueue();
        animeStreamController.add(
          AnimeModel.empty().copyWith(
            id: 3,
            idMal: 58514,
            episodes: 12,
            title: const TitleModel(
              romaji: 'Twelve',
              english: 'Twelve',
              nativeTitle: 'Twelve',
              userPreferred: 'Twelve',
            ),
          ),
        );
        await pumpEventQueue();
        // A stale entry can hold more progress than the resolved count.
        await cubit.updateMediaListEntryProgress(40);

        await cubit.updateMediaListEntry(buildContext);

        final List<MediaListEntry> saved = verify(
          () => animeRepository.updateMediaListEntry(
            captureAny(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          ),
        ).captured.cast<MediaListEntry>();
        expect(saved, hasLength(1));
        expect(
          saved.single.progress,
          12,
          reason:
              'the slider rendered the clamped 12, so saving 40 would write a value the user never saw',
        );
      },
    );
  });

  group('AnimeDetailsCubit home reload after a list write (WP #110)', () {
    late StreamController<Anime> animeStreamController;
    late MockBuildContext buildContext;

    Future<AnimeDetailsCubit> cubitFor(MediaListEntry initialEntry) async {
      animeStreamController = StreamController<Anime>.broadcast();
      addTearDown(animeStreamController.close);
      when(
        () => animeNotifier.animeStream,
      ).thenAnswer((_) => animeStreamController.stream);
      // The details document seeds the editor when metadata and user provider are
      // the same service, so the existing entry is carried by the details payload.
      when(
        () => animeRepository.getAnimeDetails(
          any(),
          any(),
          service: any(named: 'service'),
        ),
      ).thenAnswer(
        (_) async => (
          true,
          AnimeDetailsModel.empty().copyWith(mediaListEntry: initialEntry),
        ),
      );
      when(
        () => animeRepository.getTrendingAnimes(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => (false, <Anime>[]));
      when(
        () => animeRepository.getMediaCoverImages(
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => <String>[]);
      when(
        () => animeRepository.getMediaListEntry(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => initialEntry);
      when(
        () => animeRepository.updateMediaListEntry(
          any(),
          any(),
          any(),
          previousStatus: any(named: 'previousStatus'),
        ),
      ).thenAnswer((_) async => initialEntry);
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
        () => mediaListEntryNotifier.updateSelectedMediaListEntry(
          any(),
          entryRead: any(named: 'entryRead'),
        ),
      ).thenReturn(null);
      when(
        () => episodesInfoNotifier.updateSelectedEpisodeInfo(any()),
      ).thenReturn(null);
      when(
        () => extensionRepository.getInstalledAnimeExtensions(any()),
      ).thenAnswer((_) async => <Extension>{});
      buildContext = MockBuildContext();
      when(() => buildContext.mounted).thenReturn(false);
      final AnimeDetailsCubit built = buildCubit();
      await pumpEventQueue();
      animeStreamController.add(
        AnimeModel.empty().copyWith(
          id: 3,
          idMal: 58514,
          episodes: 12,
          title: const TitleModel(
            romaji: 'Twelve',
            english: 'Twelve',
            nativeTitle: 'Twelve',
            userPreferred: 'Twelve',
          ),
        ),
      );
      await pumpEventQueue();
      return built;
    }

    test('a new entry reloads home so it appears without a restart', () async {
      cubit = await cubitFor(MediaListEntryModel.empty());
      await cubit.updateMediaListEntryStatus('CURRENT');

      await cubit.updateMediaListEntry(buildContext);

      verify(
        () => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated),
      ).called(1);
      verify(
        () => reloadNotifier.emitReload(ReloadType.animeMediaListEntryUpdated),
      ).called(1);
    });

    test(
      'a progress-only edit reloads home too, not just the details page',
      () async {
        final MediaListEntry current = MediaListEntryModel(
          progress: 2,
          progressVolumes: 0,
          score: 8,
          repeat: 0,
          status: 'CURRENT',
          startedAt: const <String>['~', '~', '~'],
          completedAt: const <String>['~', '~', '~'],
        );
        cubit = await cubitFor(current);
        await cubit.updateMediaListEntryProgress(3);

        await cubit.updateMediaListEntry(buildContext);

        verify(
          () => reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated),
        ).called(1);
        expect(
          cubit.state.newMediaListEntry.status,
          'CURRENT',
          reason:
              'the status did not change, which used to suppress the home reload entirely',
        );
      },
    );
  });

  group('AnimeDetailsCubit.episodesLoaded', () {
    test(
      'settles the episode gate for a Shikimori record with no MAL id and no episode total',
      () async {
        final StreamController<Anime> animeStreamController =
            StreamController<Anime>.broadcast();
        addTearDown(animeStreamController.close);
        when(
          () => animeNotifier.animeStream,
        ).thenAnswer((_) => animeStreamController.stream);
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenAnswer((_) async => (true, AnimeDetailsModel.empty()));
        when(
          () => animeRepository.getTrendingAnimes(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => (false, <Anime>[]));
        when(
          () => animeRepository.getMediaCoverImages(
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => <String>[]);
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => MediaListEntryModel.empty());
        when(
          () => mediaListEntryNotifier.updateSelectedMediaListEntry(
            any(),
            entryRead: any(named: 'entryRead'),
          ),
        ).thenReturn(null);
        when(
          () => extensionRepository.getInstalledAnimeExtensions(any()),
        ).thenAnswer((_) async => <Extension>{});

        // A Shikimori record whose source published no MAL id and no episode
        // total: AniZip cannot address it, so the episode metadata fetch bails.
        final ShikimoriAnimeModel shikimoriAnime = ShikimoriAnimeModel(
          id: 90,
          idMal: 0,
          title: const TitleModel(
            romaji: 'No Total',
            english: 'No Total',
            nativeTitle: '',
            userPreferred: 'No Total',
          ),
          averageScore: 0,
          bannerImage: '',
          countryOfOrigin: 'JP',
          coverImage: '',
          description: '',
          duration: 24,
          endDate: '',
          startDate: '',
          episodes: 0,
          genres: const <String>[],
          format: 'TV',
          isAdult: false,
          popularity: 0,
          meanScore: 0,
          season: '',
          status: 'RELEASING',
          isFavourite: false,
          nextAiringEpisode: AiringEpisodeModel.empty(),
        );

        cubit = buildCubit();
        await pumpEventQueue();
        animeStreamController.add(shikimoriAnime);
        await pumpEventQueue();

        expect(cubit.state.selectedAnime.episodes, 0);
        expect(
          cubit.state.episodesLoaded,
          isTrue,
          reason:
              'the no-id path must settle the gate instead of shimmering forever',
        );
        final List<ShowSnackbarEffect> snackbars = snackbarsOf(cubit.state);
        final List<String> rendered = snackbars
            .map(
              (ShowSnackbarEffect effect) =>
                  '${effect.titleKey}(${effect.titleArgs}) / ${effect.messageKey}(${effect.messageArgs})',
            )
            .toList();
        expect(
          snackbars.any(
            (ShowSnackbarEffect effect) =>
                effect.titleKey == 'error_generic_title',
          ),
          isFalse,
          reason:
              'an unaddressable record is an expected state, not an error, got: $rendered',
        );
        expect(
          snackbars.any(
            (ShowSnackbarEffect effect) =>
                (effect.messageKey ?? '').contains('episode'),
          ),
          isFalse,
          reason:
              'the episode metadata fetch must be skipped, not failed, got: $rendered',
        );
        verifyNever(
          () => episodeRepository.getEpisodeInfo(
            malId: any(named: 'malId'),
            anilistId: any(named: 'anilistId'),
          ),
        );
      },
    );

    test(
      'drops the previous record\'s episodes when the selected anime changes',
      () async {
        final StreamController<Anime> animeStreamController =
            StreamController<Anime>.broadcast();
        addTearDown(animeStreamController.close);
        when(
          () => animeNotifier.animeStream,
        ).thenAnswer((_) => animeStreamController.stream);
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenAnswer((_) async => (true, AnimeDetailsModel.empty()));
        when(
          () => animeRepository.getTrendingAnimes(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => (false, <Anime>[]));
        when(
          () => animeRepository.getMediaCoverImages(
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => <String>[]);
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => MediaListEntryModel.empty());
        when(
          () => episodeRepository.getEpisodeInfo(
            malId: any(named: 'malId'),
            anilistId: any(named: 'anilistId'),
          ),
        ).thenAnswer((_) async => <EpisodeInfo>[EpisodeInfoModel.empty()]);
        when(
          () => episodeRepository.getAlternativeImage(
            malId: any(named: 'malId'),
            anilistId: any(named: 'anilistId'),
          ),
        ).thenAnswer((_) async => '');
        when(
          () => mediaListEntryNotifier.updateSelectedMediaListEntry(
            any(),
            entryRead: any(named: 'entryRead'),
          ),
        ).thenReturn(null);
        when(
          () => episodesInfoNotifier.updateSelectedEpisodeInfo(any()),
        ).thenReturn(null);
        when(
          () => extensionRepository.getInstalledAnimeExtensions(any()),
        ).thenAnswer((_) async => <Extension>{});

        final Anime addressable = AnimeModel.empty().copyWith(
          id: 1,
          idMal: 58514,
          title: const TitleModel(
            romaji: 'First',
            english: 'First',
            nativeTitle: 'First',
            userPreferred: 'First',
          ),
        );
        final ShikimoriAnimeModel unaddressable = ShikimoriAnimeModel(
          id: 91,
          idMal: 0,
          title: const TitleModel(
            romaji: 'Second',
            english: 'Second',
            nativeTitle: '',
            userPreferred: 'Second',
          ),
          averageScore: 0,
          bannerImage: '',
          countryOfOrigin: 'JP',
          coverImage: '',
          description: '',
          duration: 24,
          endDate: '',
          startDate: '',
          episodes: 0,
          genres: const <String>[],
          format: 'TV',
          isAdult: false,
          popularity: 0,
          meanScore: 0,
          season: '',
          status: 'RELEASING',
          isFavourite: false,
          nextAiringEpisode: AiringEpisodeModel.empty(),
        );

        cubit = buildCubit();
        await pumpEventQueue();
        animeStreamController.add(addressable);
        await pumpEventQueue();
        expect(
          cubit.state.episodesInfo,
          hasLength(1),
          reason: 'setup: the first record loaded its episode metadata',
        );

        animeStreamController.add(unaddressable);
        await pumpEventQueue();

        expect(cubit.state.selectedAnime.title.userPreferred, 'Second');
        expect(
          cubit.state.episodesInfo,
          isEmpty,
          reason:
              'the first record\'s episodes must not be rendered — or counted by EpisodeCount.resolve — for the new one',
        );
        expect(cubit.state.extensionEpisodeResults, isEmpty);
        expect(
          cubit.state.episodesLoaded,
          isTrue,
          reason: 'the new record still settles its own gate',
        );
      },
    );
  });

  group('AnimeDetailsCubit switching to another anime', () {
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

    final AnimeModel firstAnime = AnimeModel.empty().copyWith(
      id: 170942,
      idMal: 58514,
      title: firstTitle,
    );
    final AnimeModel secondAnime = AnimeModel.empty().copyWith(
      id: 154587,
      idMal: 52991,
      title: secondTitle,
    );

    late StreamController<Anime> animeStreamController;
    late StreamController<User> userStreamController;
    late List<String> searchQueries;

    MockJSAnime jsAnimeWithTitle(String title) {
      final MockJSAnime anime = MockJSAnime();
      final MockJString jTitle = MockJString();
      when(() => jTitle.toDartString()).thenReturn(title);
      when(() => anime.getTitle()).thenReturn(jTitle);
      return anime;
    }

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
      MediaIdService? mediaIdService,
    }) async {
      animeStreamController = StreamController<Anime>.broadcast();
      addTearDown(animeStreamController.close);
      userStreamController = StreamController<User>.broadcast();
      addTearDown(userStreamController.close);
      searchQueries = <String>[];
      when(
        () => animeNotifier.animeStream,
      ).thenAnswer((_) => animeStreamController.stream);
      when(
        () => userNotifier.userStream,
      ).thenAnswer((_) => userStreamController.stream);
      when(
        () => animeRepository.getAnimeDetails(
          any(),
          any(),
          service: any(named: 'service'),
        ),
      ).thenAnswer((_) async => (true, AnimeDetailsModel.empty()));
      when(
        () => animeRepository.getTrendingAnimes(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => (false, <Anime>[]));
      when(
        () => animeRepository.getMediaCoverImages(
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => <String>[]);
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
      when(
        () => mediaListEntryNotifier.updateSelectedMediaListEntry(
          any(),
          entryRead: any(named: 'entryRead'),
        ),
      ).thenReturn(null);
      when(
        () => extensionNotifier.updateSelectedExtension(any()),
      ).thenReturn(null);
      when(
        () => episodesNotifier.updateSelectedJSEpisodes(any()),
      ).thenReturn(null);
      when(() => userRepository.updateUserInfo(any())).thenAnswer((_) async {});
      when(
        () => extensionRepository.getInstalledAnimeExtensions(any()),
      ).thenAnswer(
        (_) =>
            pendingExtensions?.future ??
            Future.value(installedExtensions ?? <Extension>{testExtension}),
      );
      when(
        () => extensionRepository.getAnimeSearchResults(any(), any()),
      ).thenAnswer((invocation) async {
        final String query = invocation.positionalArguments.first as String;
        searchQueries.add(query);
        return <JSAnime>[jsAnimeWithTitle(query)];
      });

      cubit = buildCubit(mediaIdService: mediaIdService);
      await pumpEventQueue();
      userStreamController.add(loggedUser ?? anilistUserWith(savedMappings));
      await pumpEventQueue();
    }

    /// Opens the details page on [firstAnime] with [testExtension] selected, so a
    /// test starts from a page that already holds the first title's extension
    /// results — exactly the state the switch has to invalidate.
    Future<void> openDetailsPageWithFirstAnime(
      Map<String, Extension> savedMappings,
    ) async {
      await startDetailsPage(savedMappings);
      animeStreamController.add(firstAnime);
      await pumpEventQueue();
      await cubit.selectAnimeExtension(testExtension.name);
      await pumpEventQueue();

      expect(cubit.state.selectedAnime.id, firstAnime.id);
      expect(cubit.state.extensionAnimeResults, isNotEmpty);
    }

    int noExtensionPrompts() => snackbarsOf(cubit.state)
        .where((effect) => effect.titleKey == 'error_no_extension_selected')
        .length;

    test(
      'restores a saved mapping for a MyAnimeList user instead of prompting',
      () async {
        final Map<String, Extension> mapping = <String, Extension>{
          secondAnime.id.toString(): testExtension,
        };
        await startDetailsPage(mapping, loggedUser: malUserWith(mapping));

        animeStreamController.add(secondAnime);
        await pumpEventQueue();

        expect(cubit.state.selectedExtension, same(testExtension));
        expect(searchQueries, contains(secondTitle.userPreferred));
        expect(noExtensionPrompts(), 0);
        verifyNever(() => userRepository.updateUserInfo(any()));
      },
    );

    test(
      'a saved mapping for the new title re-resolves the extension on the cleared state',
      () async {
        await openDetailsPageWithFirstAnime(<String, Extension>{
          secondAnime.id.toString(): testExtension,
        });

        AnimeDetailsState? stateDuringSwitchFetch;
        bool switchedToSecondAnime = false;
        final List<AnimeDetailsState> emittedStates = <AnimeDetailsState>[];
        final StreamSubscription<AnimeDetailsState> stateSubscription = cubit
            .stream
            .listen(emittedStates.add);
        addTearDown(stateSubscription.cancel);
        when(
          () => extensionRepository.getAnimeSearchResults(any(), any()),
        ).thenAnswer((invocation) async {
          final String query = invocation.positionalArguments.first as String;
          if (switchedToSecondAnime) stateDuringSwitchFetch ??= cubit.state;
          searchQueries.add(query);
          return <JSAnime>[jsAnimeWithTitle(query)];
        });

        switchedToSecondAnime = true;
        animeStreamController.add(secondAnime);
        await pumpEventQueue();

        expect(cubit.state.selectedAnime.id, secondAnime.id);
        expect(
          stateDuringSwitchFetch,
          isNotNull,
          reason:
              'the saved mapping of the new title must trigger an extension search',
        );
        // (b) the first title's per-title extension state must be gone before the fetch runs.
        expect(stateDuringSwitchFetch!.selectedAnime.id, secondAnime.id);
        expect(stateDuringSwitchFetch!.extensionAnimeResults, isEmpty);
        expect(stateDuringSwitchFetch!.selectedAnimeResultIndex, 0);
        expect(stateDuringSwitchFetch!.extensionEpisodeResults, isEmpty);
        expect(stateDuringSwitchFetch!.extensionVideoResults, isEmpty);
        final AnimeDetailsState resetState = emittedStates.firstWhere(
          (state) => state.selectedAnime.id == secondAnime.id,
        );
        expect(
          resetState.selectedExtension,
          isNull,
          reason: 'the previous title extension is dropped on the switch',
        );
        expect(resetState.animeServerDialogReady, isFalse);
        // (a) the fetch itself targets the new title.
        expect(searchQueries.last, secondTitle.userPreferred);
        expect(cubit.state.selectedExtension, same(testExtension));
        expect(
          cubit.state.extensionAnimeResults.map(
            (result) => result.getTitle().toDartString(),
          ),
          <String>[secondTitle.userPreferred],
          reason:
              'the new title must end up with its own extension results, not the old ones',
        );
        final List<int> episodeFetchIds = verify(
          () => episodeRepository.getEpisodeInfo(
            malId: captureAny(named: 'malId'),
            anilistId: any(named: 'anilistId'),
          ),
        ).captured.cast<int>();
        expect(
          episodeFetchIds,
          contains(secondAnime.idMal),
          reason: 'the episode metadata fetch must run for the new title too',
        );
      },
    );

    test(
      'carries the selected extension over to the new title when the new title has no saved mapping',
      () async {
        await openDetailsPageWithFirstAnime(<String, Extension>{});
        final int promptsBeforeSwitch = noExtensionPrompts();

        animeStreamController.add(secondAnime);
        await pumpEventQueue();

        expect(cubit.state.selectedAnime.id, secondAnime.id);
        expect(
          cubit.state.selectedExtension,
          same(testExtension),
          reason: 'the open page was already in that extension',
        );
        expect(searchQueries.last, secondTitle.userPreferred);
        expect(cubit.state.extensionAnimeResults, isNotEmpty);
        expect(
          noExtensionPrompts(),
          promptsBeforeSwitch,
          reason:
              'a switch must not prompt for an extension (WP #87 keeps the open path quiet)',
        );
      },
    );

    test(
      're-emitting the same anime id does not resolve the extension again',
      () async {
        await openDetailsPageWithFirstAnime(<String, Extension>{
          secondAnime.id.toString(): testExtension,
        });
        animeStreamController.add(secondAnime);
        await pumpEventQueue();
        final List<String> queriesAfterSwitch = List<String>.of(searchQueries);

        animeStreamController.add(secondAnime);
        await pumpEventQueue();

        expect(
          searchQueries,
          queriesAfterSwitch,
          reason: 'a same-id echo must not re-fetch from the extension',
        );
        expect(
          cubit.state.extensionAnimeResults,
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
        animeStreamController.add(firstAnime);
        await pumpEventQueue();
        expect(
          cubit.state.installedExtensions,
          isEmpty,
          reason: 'the load is still pending',
        );

        animeStreamController.add(secondAnime);
        await pumpEventQueue();
        expect(cubit.state.selectedAnime.id, secondAnime.id);

        pendingExtensions.complete(<Extension>{testExtension});
        await pumpEventQueue();

        expect(cubit.state.installedExtensions, isNotEmpty);
        expect(cubit.state.selectedAnime.id, secondAnime.id);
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
          secondAnime.id.toString(): testExtension,
        }, pendingExtensions: pendingExtensions);
        animeStreamController.add(firstAnime);
        await pumpEventQueue();

        animeStreamController.add(secondAnime);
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
        expect(cubit.state.extensionAnimeResults, isNotEmpty);
        expect(noExtensionPrompts(), 0);
      },
    );

    test(
      'a late search for the previous title does not overwrite the new title results',
      () async {
        await openDetailsPageWithFirstAnime(<String, Extension>{
          secondAnime.id.toString(): testExtension,
        });
        final Completer<List<JSAnime>> firstTitleSearch =
            Completer<List<JSAnime>>();
        when(
          () => extensionRepository.getAnimeSearchResults(any(), any()),
        ).thenAnswer((invocation) {
          final String query = invocation.positionalArguments.first as String;
          searchQueries.add(query);
          if (query == firstTitle.userPreferred) return firstTitleSearch.future;
          return Future.value(<JSAnime>[jsAnimeWithTitle(query)]);
        });

        final Future<void> firstTitleFetch = cubit.selectAnimeExtension(
          testExtension.name,
        );
        await pumpEventQueue();

        animeStreamController.add(secondAnime);
        await pumpEventQueue();
        expect(
          cubit.state.extensionAnimeResults.map(
            (result) => result.getTitle().toDartString(),
          ),
          <String>[secondTitle.userPreferred],
        );

        firstTitleSearch.complete(<JSAnime>[
          jsAnimeWithTitle('Stale result from the previous title'),
        ]);
        await firstTitleFetch;
        await pumpEventQueue();

        expect(
          cubit.state.extensionAnimeResults.map(
            (result) => result.getTitle().toDartString(),
          ),
          <String>[secondTitle.userPreferred],
          reason:
              'results fetched for the previous title must be discarded, not emitted onto the new one',
        );
        expect(
          snackbarsOf(cubit.state).where(
            (effect) =>
                (effect.messageArgs?['title'] ?? '').contains('Stale result'),
          ),
          isEmpty,
          reason:
              'a discarded fetch must not snackbar a result the page does not show',
        );
      },
    );

    test(
      'a saved choice picks the matching package among same-name language editions',
      () async {
        const ExtensionModel arEdition = ExtensionModel(
          name: 'MangaCloud',
          pkg: 'eu.kanade.tachiyomi.extension.ar.mangacloud',
          apk: 'ar.apk',
          icon: 'ar.png',
          lang: 'ar',
          version: '1.6.4',
          nsfw: 0,
          type: 'aniyomi',
          repositoryUrl: 'https://dead.test/index.min.json',
        );
        const ExtensionModel enEdition = ExtensionModel(
          name: 'MangaCloud',
          pkg: 'eu.kanade.tachiyomi.extension.en.mangacloud',
          apk: 'en.apk',
          icon: 'en.png',
          lang: 'en',
          version: '1.6.4',
          nsfw: 0,
          type: 'aniyomi',
          repositoryUrl: 'https://live.test/index.json',
        );
        const ExtensionModel savedOldEn = ExtensionModel(
          name: 'MangaCloud',
          pkg: 'eu.kanade.tachiyomi.extension.en.mangacloud',
          apk: 'old-en.apk',
          icon: 'en.png',
          lang: 'en',
          version: '1.6.3',
          nsfw: 0,
          type: 'aniyomi',
          repositoryUrl: 'https://dead.test/index.min.json',
        );
        await startDetailsPage(
          <String, Extension>{firstAnime.id.toString(): savedOldEn},
          installedExtensions: <Extension>{arEdition, enEdition},
        );
        animeStreamController.add(firstAnime);
        await pumpEventQueue();

        expect(cubit.state.selectedExtension, same(enEdition));
        expect(searchQueries.last, firstTitle.userPreferred);
      },
    );

    test(
      'a saved choice stored only by name still resolves after the relink',
      () async {
        const ExtensionModel savedByName = ExtensionModel(
          name: 'TestExtension',
          pkg: '',
          apk: 'old.apk',
          icon: 'icon.png',
          lang: 'en',
          version: '0.1.0',
          nsfw: 0,
          type: 'aniyomi',
          repositoryUrl: 'https://dead.test/index.min.json',
        );
        await startDetailsPage(<String, Extension>{
          firstAnime.id.toString(): savedByName,
        });
        animeStreamController.add(firstAnime);
        await pumpEventQueue();

        expect(cubit.state.selectedExtension, same(testExtension));
        expect(searchQueries.last, firstTitle.userPreferred);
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
          type: 'aniyomi',
          repositoryUrl: 'https://dead.test/index.min.json',
        );
        await startDetailsPage(<String, Extension>{
          firstAnime.id.toString(): savedWrongLanguage,
        });
        animeStreamController.add(firstAnime);
        await pumpEventQueue();

        expect(cubit.state.selectedExtension, isNull);
        expect(searchQueries, isEmpty);
        verifyNever(() => userRepository.updateUserInfo(any()));
      },
    );
    test('looks once more for a saved extension after the mapping resolves', () async {
      final ExtensionModel savedExtension = testExtension;
      final Map<String, Extension> saved = <String, Extension>{
        'mal:anime:58514': savedExtension,
      };
      final MediaIdService mediaIdService = MediaIdService(
        cache: InMemoryMediaIdCache(),
        mappingLookup: _MalProbeLookup(),
      );
      final Anime record = AnimeModel.empty().copyWith(
        id: 170942,
        idMal: 58514,
        title: firstTitle,
      );
      final MalUserModel user = malUserWith(saved).copyWith(
        settings: SettingsModel.empty().copyWith(
          userService: Service.mal,
          metadataService: Service.mal,
          mediaExtensionConfigs: saved,
        ),
      );
      await startDetailsPage(
        saved,
        loggedUser: user,
        mediaIdService: mediaIdService,
      );

      animeStreamController.add(record);
      await pumpEventQueue();

      expect(cubit.state.selectedExtension, same(savedExtension),
          reason: 'the second look finds the saved key once detailsSource cached the mapping');
      verifyNever(() => userRepository.updateUserInfo(any()));
    });

    test('does not override an extension the user picked while the mapping resolved', () async {
      final ExtensionModel savedExtension = testExtension;
      const ExtensionModel pickedExtension = ExtensionModel(
        name: 'OtherExt',
        pkg: 'com.other.extension',
        apk: 'other.apk',
        icon: 'icon.png',
        lang: 'en',
        version: '1.0.0',
        nsfw: 0,
        type: 'aniyomi',
        repositoryUrl: '',
      );
      final Map<String, Extension> saved = <String, Extension>{
        'mal:anime:58514': savedExtension,
      };
      final _MalProbeLookup lookup = _MalProbeLookup()..gate = Completer<void>();
      final MediaIdService mediaIdService = MediaIdService(
        cache: InMemoryMediaIdCache(),
        mappingLookup: lookup,
      );
      final Anime record = AnimeModel.empty().copyWith(
        id: 170942,
        idMal: 58514,
        title: firstTitle,
      );
      final MalUserModel user = malUserWith(saved).copyWith(
        settings: SettingsModel.empty().copyWith(
          userService: Service.mal,
          metadataService: Service.mal,
          mediaExtensionConfigs: saved,
        ),
      );
      await startDetailsPage(
        saved,
        loggedUser: user,
        installedExtensions: <Extension>{testExtension, pickedExtension},
        mediaIdService: mediaIdService,
      );

      animeStreamController.add(record);
      await pumpEventQueue();
      await cubit.selectAnimeExtension(pickedExtension.name);
      lookup.gate!.complete();
      await pumpEventQueue();

      expect(cubit.state.selectedExtension, same(pickedExtension),
          reason: 'a saved choice must not overwrite the extension the user just picked');
    });

    test('a title switch during the save lookup never saves the old extension under the new title', () async {
      final _OneShotDelayedCache cache = _OneShotDelayedCache();
      final MediaIdService mediaIdService = MediaIdService(cache: cache);
      final MalUserModel user = malUserWith(<String, Extension>{});
      await startDetailsPage(
        <String, Extension>{},
        loggedUser: user,
        mediaIdService: mediaIdService,
      );

      animeStreamController.add(firstAnime);
      await pumpEventQueue();
      final Future<void> pending = cubit.selectAnimeExtension(testExtension.name);
      await pumpEventQueue();
      animeStreamController.add(secondAnime);
      await pumpEventQueue();
      cache.gate.complete();
      await pending;
      await pumpEventQueue();

      verifyNever(() => userRepository.updateUserInfo(any()));
    });

  });

  group('logTitleFor', () {
    setUp(() {
      // The outer tearDown closes the cubit, so give it one to close.
      cubit = buildCubit();
    });

    test('prefers userPreferred over every other title field', () {
      const TitleModel title = TitleModel(
        romaji: 'Romaji Title',
        english: 'English Title',
        nativeTitle: 'Native Title',
        userPreferred: 'Preferred Title',
      );

      expect(logTitleFor(title), 'Preferred Title');
    });

    test(
      'falls back through english, romaji and nativeTitle when earlier fields are empty',
      () {
        expect(
          logTitleFor(
            const TitleModel(
              romaji: 'Romaji Title',
              english: 'English Title',
              nativeTitle: 'Native Title',
              userPreferred: '',
            ),
          ),
          'English Title',
          reason: 'userPreferred empty -> english',
        );
        expect(
          logTitleFor(
            const TitleModel(
              romaji: 'Romaji Title',
              english: '',
              nativeTitle: 'Native Title',
              userPreferred: '',
            ),
          ),
          'Romaji Title',
          reason: 'userPreferred and english empty -> romaji',
        );
        expect(
          logTitleFor(
            const TitleModel(
              romaji: '',
              english: '',
              nativeTitle: 'Native Title',
              userPreferred: '',
            ),
          ),
          'Native Title',
          reason: 'only nativeTitle left',
        );
      },
    );

    test('returns an empty string when every title field is empty', () {
      expect(logTitleFor(TitleModel.empty()), '');
    });
  });

  group('AnimeDetailsCubit list entry read safety (WP #156 review)', () {
    late StreamController<Anime> animeStreamController;
    late StreamController<User> userStreamController;

    const TitleModel firstTitle = TitleModel(
      romaji: 'First',
      english: 'First',
      nativeTitle: 'First',
      userPreferred: 'First',
    );
    const TitleModel secondTitle = TitleModel(
      romaji: 'Second',
      english: 'Second',
      nativeTitle: 'Second',
      userPreferred: 'Second',
    );
    final Anime firstAnime = AnimeModel.empty().copyWith(
      id: 1,
      idMal: 101,
      title: firstTitle,
    );
    final Anime secondAnime = AnimeModel.empty().copyWith(
      id: 2,
      idMal: 102,
      title: secondTitle,
    );

    MediaListEntry entryWith({int progress = 0, String status = 'CURRENT'}) =>
        MediaListEntryModel(
          progress: progress,
          progressVolumes: 0,
          score: 0,
          repeat: 0,
          status: status,
          startedAt: const <String>['~', '~', '~'],
          completedAt: const <String>['~', '~', '~'],
        );

    void stubCommon() {
      animeStreamController = StreamController<Anime>.broadcast();
      addTearDown(animeStreamController.close);
      userStreamController = StreamController<User>.broadcast();
      addTearDown(userStreamController.close);
      when(
        () => animeNotifier.animeStream,
      ).thenAnswer((_) => animeStreamController.stream);
      when(
        () => userNotifier.userStream,
      ).thenAnswer((_) => userStreamController.stream);
      when(
        () => animeRepository.getAnimeDetails(
          any(),
          any(),
          service: any(named: 'service'),
        ),
      ).thenAnswer((_) async => (true, AnimeDetailsModel.empty()));
      when(
        () => animeRepository.getTrendingAnimes(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => (false, <Anime>[]));
      when(
        () => animeRepository.getMediaCoverImages(
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => <String>[]);
      when(
        () => animeRepository.getMediaListEntry(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => MediaListEntryModel.empty());
      when(
        () => animeRepository.updateMediaListEntry(
          any(),
          any(),
          any(),
          previousStatus: any(named: 'previousStatus'),
        ),
      ).thenAnswer((_) async => MediaListEntryModel.empty());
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
      when(
        () => mediaListEntryNotifier.updateSelectedMediaListEntry(
          any(),
          entryRead: any(named: 'entryRead'),
        ),
      ).thenReturn(null);
      when(
        () => extensionRepository.getInstalledAnimeExtensions(any()),
      ).thenAnswer((_) async => <Extension>{});
    }

    Future<void> expectRetriedSavePreservesUntouchedFields(User user) async {
      stubCommon();
      when(
        () => animeRepository.getAnimeDetails(
          any(),
          any(),
          service: any(named: 'service'),
        ),
      ).thenThrow(Exception('metadata down'));
      when(
        () => animeRepository.getMediaListEntry(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenThrow(Exception('read down'));
      cubit = buildCubit();
      await pumpEventQueue();
      userStreamController.add(user);
      await pumpEventQueue();
      animeStreamController.add(firstAnime);
      await pumpEventQueue();
      await cubit.updateMediaListEntryStatus('COMPLETED');
      await cubit.updateMediaListEntryScore(9);

      const MediaListEntry live = MediaListEntryModel(
        progress: 11,
        progressVolumes: 3,
        score: 5,
        repeat: 1,
        status: 'PAUSED',
        startedAt: const <String>['1', '1', '2020'],
        completedAt: const <String>['2', '2', '2021'],
      );
      when(
        () => animeRepository.getMediaListEntry(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => live);
      when(
        () => animeRepository.updateMediaListEntry(
          any(),
          any(),
          any(),
          previousStatus: any(named: 'previousStatus'),
        ),
      ).thenAnswer(
        (Invocation invocation) async =>
            invocation.positionalArguments.first as MediaListEntry,
      );

      final MockBuildContext buildContext = MockBuildContext();
      when(() => buildContext.mounted).thenReturn(false);
      await cubit.updateMediaListEntry(buildContext);

      final List<dynamic> captured = verify(
        () => animeRepository.updateMediaListEntry(
          captureAny(),
          any(),
          any(),
          previousStatus: captureAny(named: 'previousStatus'),
        ),
      ).captured;
      final MediaListEntry actualEntry = captured[0] as MediaListEntry;
      final String previousStatus = captured[1] as String;
      expect(
        actualEntry.progress,
        11,
        reason: 'untouched progress must survive the retried read',
      );
      expect(
        actualEntry.progressVolumes,
        3,
        reason: 'untouched volumes must survive the retried read',
      );
      expect(
        actualEntry.repeat,
        1,
        reason: 'untouched repeat must survive the retried read',
      );
      expect(actualEntry.startedAt, <String>[
        '1',
        '1',
        '2020',
      ], reason: 'untouched start date must survive');
      expect(actualEntry.completedAt, <String>[
        '2',
        '2',
        '2021',
      ], reason: 'untouched finish date must survive');
      expect(actualEntry.status, 'COMPLETED');
      expect(actualEntry.score, 9);
      expect(previousStatus, 'PAUSED');
    }

    test(
      'a second save after a failed write still preserves untouched fields',
      () async {
        stubCommon();
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenThrow(Exception('metadata down'));
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenThrow(Exception('read down'));
        cubit = buildCubit();
        await pumpEventQueue();
        userStreamController.add(
          malUser().copyWith(
            settings: (malUser().settings as SettingsModel).copyWith(
              metadataService: Service.anilist,
            ),
          ),
        );
        await pumpEventQueue();
        animeStreamController.add(firstAnime);
        await pumpEventQueue();
        await cubit.updateMediaListEntryScore(9);

        const MediaListEntry live = MediaListEntryModel(
          progress: 11,
          progressVolumes: -1,
          score: 5,
          repeat: 2,
          status: 'PAUSED',
          startedAt: <String>['1', '1', '2020'],
          completedAt: <String>['', '', ''],
        );
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => live);
        when(
          () => animeRepository.updateMediaListEntry(
            any(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          ),
        ).thenThrow(HttpServerException(500, 'boom'));
        final MockBuildContext buildContext = MockBuildContext();
        when(() => buildContext.mounted).thenReturn(false);
        await cubit.updateMediaListEntry(buildContext);

        when(
          () => animeRepository.updateMediaListEntry(
            any(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          ),
        ).thenAnswer(
          (Invocation invocation) async =>
              invocation.positionalArguments.first as MediaListEntry,
        );
        await cubit.updateMediaListEntry(buildContext);

        final List<dynamic> written = verify(
          () => animeRepository.updateMediaListEntry(
            captureAny(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          ),
        ).captured;
        expect(written, hasLength(2));
        for (final MediaListEntry entry in written.cast<MediaListEntry>()) {
          expect(entry, (live as MediaListEntryModel).copyWith(score: 9));
        }
      },
    );

    test(
      'a saved status is the baseline of the next save even when the reload fails',
      () async {
        stubCommon();
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => entryWith(progress: 3, status: 'PAUSED'));
        cubit = buildCubit();
        await pumpEventQueue();
        userStreamController.add(
          malUser().copyWith(
            settings: (malUser().settings as SettingsModel).copyWith(
              metadataService: Service.anilist,
            ),
          ),
        );
        await pumpEventQueue();
        animeStreamController.add(firstAnime);
        await pumpEventQueue();
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenThrow(Exception('reload down'));
        when(
          () => animeRepository.updateMediaListEntry(
            any(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          ),
        ).thenAnswer(
          (Invocation invocation) async =>
              invocation.positionalArguments.first as MediaListEntry,
        );
        final MockBuildContext buildContext = MockBuildContext();
        when(() => buildContext.mounted).thenReturn(false);

        await cubit.updateMediaListEntryStatus('CURRENT');
        await cubit.updateMediaListEntry(buildContext);
        await cubit.updateMediaListEntryStatus('PAUSED');
        await cubit.updateMediaListEntry(buildContext);

        final List<dynamic> previous = verify(
          () => animeRepository.updateMediaListEntry(
            any(),
            any(),
            any(),
            previousStatus: captureAny(named: 'previousStatus'),
          ),
        ).captured;
        expect(previous, <String>['PAUSED', 'CURRENT']);
      },
    );

    test(
      'switching titles resets both mediaListEntry and newMediaListEntry',
      () async {
        stubCommon();
        final Completer<(bool, AnimeDetails)> secondDetails =
            Completer<(bool, AnimeDetails)>();
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenAnswer((Invocation invocation) {
          final Anime anime = invocation.positionalArguments.first as Anime;
          if (anime.id == firstAnime.id) {
            return Future.value((
              true,
              AnimeDetailsModel.empty().copyWith(
                mediaListEntry: entryWith(progress: 5, status: 'CURRENT'),
              ),
            ));
          }
          return secondDetails.future;
        });
        cubit = buildCubit();
        await pumpEventQueue();

        animeStreamController.add(firstAnime);
        await pumpEventQueue();
        expect(cubit.state.mediaListEntry.progress, 5);
        expect(cubit.state.newMediaListEntry.progress, 5);

        animeStreamController.add(secondAnime);
        await pumpEventQueue();
        expect(cubit.state.selectedAnime.id, secondAnime.id);
        expect(
          cubit.state.mediaListEntry.status,
          MediaListEntryModel.empty().status,
        );
        expect(
          cubit.state.newMediaListEntry.status,
          MediaListEntryModel.empty().status,
        );

        secondDetails.complete((true, AnimeDetailsModel.empty()));
        await pumpEventQueue();
      },
    );

    test(
      'a late entry response for the previous title is ignored after a switch',
      () async {
        stubCommon();
        final Map<int, Completer<MediaListEntry>> entries =
            <int, Completer<MediaListEntry>>{
              firstAnime.id: Completer<MediaListEntry>(),
              secondAnime.id: Completer<MediaListEntry>(),
            };
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((Invocation invocation) {
          final Anime anime = invocation.positionalArguments.first as Anime;
          return entries[anime.id]!.future;
        });
        cubit = buildCubit();
        await pumpEventQueue();
        userStreamController.add(
          malUser().copyWith(
            settings: (malUser().settings as SettingsModel).copyWith(
              metadataService: Service.anilist,
            ),
          ),
        );
        await pumpEventQueue();

        animeStreamController.add(firstAnime);
        await pumpEventQueue();
        animeStreamController.add(secondAnime);
        await pumpEventQueue();

        entries[secondAnime.id]!.complete(
          entryWith(progress: 2, status: 'COMPLETED'),
        );
        await pumpEventQueue();
        expect(cubit.state.newMediaListEntry.progress, 2);

        entries[firstAnime.id]!.complete(
          entryWith(progress: 1, status: 'PLANNING'),
        );
        await pumpEventQueue();
        expect(
          cubit.state.mediaListEntry.progress,
          2,
          reason:
              'the previous title entry must not overwrite the current title',
        );
        expect(cubit.state.newMediaListEntry.progress, 2);
        expect(cubit.state.newMediaListEntry.status, 'COMPLETED');
      },
    );

    test('a save is refused until the entry was read successfully', () async {
      stubCommon();
      when(
        () => animeRepository.getMediaListEntry(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenThrow(Exception('read failed'));
      cubit = buildCubit();
      await pumpEventQueue();
      userStreamController.add(
        malUser().copyWith(
          settings: (malUser().settings as SettingsModel).copyWith(
            metadataService: Service.anilist,
          ),
        ),
      );
      await pumpEventQueue();
      animeStreamController.add(firstAnime);
      await pumpEventQueue();

      await cubit.updateMediaListEntry(MockBuildContext());

      verifyNever(
        () => animeRepository.updateMediaListEntry(
          any(),
          any(),
          any(),
          previousStatus: any(named: 'previousStatus'),
        ),
      );
      expect(
        snackbarsOf(cubit.state).any(
          (ShowSnackbarEffect effect) =>
              effect.titleKey == 'error_list_not_updated',
        ),
        isTrue,
      );
    });

    test(
      'a metadata details failure still reads the list entry independently',
      () async {
        stubCommon();
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenThrow(Exception('metadata down'));
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => entryWith(progress: 5, status: 'CURRENT'));
        cubit = buildCubit();
        await pumpEventQueue();
        userStreamController.add(
          malUser().copyWith(
            settings: (malUser().settings as SettingsModel).copyWith(
              metadataService: Service.anilist,
            ),
          ),
        );
        await pumpEventQueue();
        animeStreamController.add(firstAnime);
        await pumpEventQueue();

        verify(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: false,
          ),
        ).called(1);
        expect(cubit.state.mediaListEntry.progress, 5);
        expect(cubit.state.newMediaListEntry.progress, 5);
      },
    );

    test(
      'a retried save preserves untouched fields for a MAL account',
      () async {
        await expectRetriedSavePreservesUntouchedFields(
          malUser().copyWith(
            settings: (malUser().settings as SettingsModel).copyWith(
              metadataService: Service.anilist,
            ),
          ),
        );
      },
    );

    test(
      'a retried save preserves untouched fields for an AniList account',
      () async {
        const AnilistUserModel anilist = AnilistUserModel(
          id: '1',
          name: 'ani',
          settings: SettingsModel(metadataService: Service.anilist),
          avatarImage: '',
          bannerImage: '',
          accessCode: '',
          accessToken: 'token',
          refreshToken: 'refresh',
        );
        await expectRetriedSavePreservesUntouchedFields(anilist);
      },
    );

    test(
      'a save retries the unread entry once and keeps the user draft',
      () async {
        stubCommon();
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenThrow(Exception('metadata down'));
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenThrow(Exception('read down'));
        cubit = buildCubit();
        await pumpEventQueue();
        userStreamController.add(
          malUser().copyWith(
            settings: (malUser().settings as SettingsModel).copyWith(
              metadataService: Service.anilist,
            ),
          ),
        );
        await pumpEventQueue();
        animeStreamController.add(firstAnime);
        await pumpEventQueue();
        await cubit.updateMediaListEntryStatus('COMPLETED');
        await cubit.updateMediaListEntryProgress(7);

        final MockBuildContext buildContext = MockBuildContext();
        when(() => buildContext.mounted).thenReturn(false);
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => entryWith(progress: 5, status: 'CURRENT'));
        when(
          () => animeRepository.updateMediaListEntry(
            any(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          ),
        ).thenAnswer((_) async => entryWith(progress: 7, status: 'COMPLETED'));

        await cubit.updateMediaListEntry(buildContext);

        final MediaListEntry written =
            verify(
                  () => animeRepository.updateMediaListEntry(
                    captureAny(),
                    any(),
                    any(),
                    previousStatus: any(named: 'previousStatus'),
                  ),
                ).captured.single
                as MediaListEntry;
        expect(
          written.progress,
          7,
          reason:
              'the retried read must not replace the progress the user typed',
        );
        expect(
          written.status,
          'COMPLETED',
          reason: 'the retried read must not replace the status the user typed',
        );
      },
    );

    test(
      'a save refused after a failed retry leaves the editor open with the draft intact',
      () async {
        stubCommon();
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenThrow(Exception('metadata down'));
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenThrow(Exception('read down'));
        cubit = buildCubit();
        await pumpEventQueue();
        userStreamController.add(
          malUser().copyWith(
            settings: (malUser().settings as SettingsModel).copyWith(
              metadataService: Service.anilist,
            ),
          ),
        );
        await pumpEventQueue();
        animeStreamController.add(firstAnime);
        await pumpEventQueue();
        await cubit.updateMediaListEntryProgress(7);

        final MockBuildContext buildContext = MockBuildContext();
        when(() => buildContext.mounted).thenReturn(true);
        await cubit.updateMediaListEntry(buildContext);

        verifyNever(
          () => animeRepository.updateMediaListEntry(
            any(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          ),
        );
        expect(cubit.state.newMediaListEntry.progress, 7);
        expect(
          snackbarsOf(cubit.state).any(
            (ShowSnackbarEffect effect) =>
                effect.titleKey == 'error_list_not_updated',
          ),
          isTrue,
        );
      },
    );

    test('a failed server save does not close the editor', () async {
      stubCommon();
      when(
        () => animeRepository.getMediaListEntry(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => entryWith(progress: 0, status: 'CURRENT'));
      when(
        () => animeRepository.updateMediaListEntry(
          any(),
          any(),
          any(),
          previousStatus: any(named: 'previousStatus'),
        ),
      ).thenThrow(HttpServerException(500, 'boom'));
      cubit = buildCubit();
      await pumpEventQueue();
      userStreamController.add(
        malUser().copyWith(
          settings: (malUser().settings as SettingsModel).copyWith(
            metadataService: Service.anilist,
          ),
        ),
      );
      await pumpEventQueue();
      animeStreamController.add(firstAnime);
      await pumpEventQueue();
      await cubit.updateMediaListEntryStatus('COMPLETED');

      final MockBuildContext buildContext = MockBuildContext();
      when(() => buildContext.mounted).thenReturn(true);
      await cubit.updateMediaListEntry(buildContext);

      expect(
        snackbarsOf(cubit.state).isNotEmpty,
        isTrue,
        reason: 'the failure is surfaced',
      );
      expect(
        cubit.state.newMediaListEntry.status,
        'COMPLETED',
        reason: 'the editor stays open with the draft',
      );
    });

    test(
      'a late details response for the previous title does not overwrite the new title',
      () async {
        stubCommon();
        final Completer<(bool, AnimeDetails)> firstDetails =
            Completer<(bool, AnimeDetails)>();
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenAnswer((Invocation invocation) {
          final Anime anime = invocation.positionalArguments.first as Anime;
          if (anime.id == firstAnime.id) return firstDetails.future;
          return Future.value((true, AnimeDetailsModel.empty()));
        });
        cubit = buildCubit();
        await pumpEventQueue();

        animeStreamController.add(firstAnime);
        await pumpEventQueue();
        animeStreamController.add(secondAnime);
        await pumpEventQueue();
        firstDetails.complete((
          true,
          AnimeDetailsModel.empty().copyWith(
            characters: const <MediaCharacter>[],
          ),
        ));
        await pumpEventQueue();

        expect(cubit.state.selectedAnime.id, secondAnime.id);
        expect(cubit.state.characters.$1, isFalse);
      },
    );
    AnilistUserModel anilistAccount(Service metadata) => AnilistUserModel(
      id: '1',
      name: 'ani',
      settings: SettingsModel.empty().copyWith(
        userService: Service.anilist,
        metadataService: metadata,
      ),
      avatarImage: '',
      bannerImage: '',
      accessCode: '',
      accessToken: 'token',
      refreshToken: 'refresh',
    );

    ShikimoriUserModel shikimoriAccount(Service metadata) => ShikimoriUserModel(
      id: '2',
      name: 'shiki',
      settings: SettingsModel.empty().copyWith(
        userService: Service.shikimori,
        metadataService: metadata,
      ),
      avatarImage: '',
      bannerImage: '',
      accessToken: 'token',
      refreshToken: 'refresh',
      accessTokenExpiresAt: '2099-01-01T00:00:00.000',
      profileUrl: '',
    );

    MalUserModel malAccount(Service metadata) => malUser().copyWith(
      settings: SettingsModel.empty().copyWith(
        userService: Service.mal,
        metadataService: metadata,
      ),
    );

    MalAnimeModel malRecord({int id = 58514}) => MalAnimeModel(
      id: id,
      idMal: id,
      title: firstTitle,
      averageScore: 0,
      bannerImage: '',
      countryOfOrigin: 'JP',
      coverImage: '',
      description: '',
      duration: 0,
      endDate: '0/0/0',
      startDate: '0/0/0',
      episodes: 0,
      genres: const <String>[],
      format: 'TV',
      isAdult: false,
      popularity: 0,
      meanScore: 0,
      season: '',
      status: 'RELEASING',
      isFavourite: false,
      nextAiringEpisode: AiringEpisodeModel.empty(),
    );

    ShikimoriAnimeModel shikimoriRecord({int id = 30002}) =>
        ShikimoriAnimeModel(
          id: id,
          idMal: 58514,
          title: firstTitle,
          averageScore: 0,
          bannerImage: '',
          countryOfOrigin: 'JP',
          coverImage: '',
          description: '',
          duration: 24,
          endDate: '',
          startDate: '',
          episodes: 0,
          genres: const <String>[],
          format: 'TV',
          isAdult: false,
          popularity: 0,
          meanScore: 0,
          season: '',
          status: 'RELEASING',
          isFavourite: false,
          nextAiringEpisode: AiringEpisodeModel.empty(),
        );

    test('a MAL details reply never seeds an AniList account entry', () async {
      stubCommon();
      when(
        () => animeRepository.getAnimeDetails(
          any(),
          any(),
          service: any(named: 'service'),
        ),
      ).thenAnswer(
        (_) async => (
          true,
          AnimeDetailsModel.empty().copyWith(
            mediaListEntry: entryWith(progress: 7),
          ),
        ),
      );
      when(
        () => animeRepository.getMediaListEntry(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => entryWith(progress: 2));
      cubit = buildCubit();
      await pumpEventQueue();
      userStreamController.add(anilistAccount(Service.mal));
      await pumpEventQueue();
      animeStreamController.add(malRecord());
      await pumpEventQueue();

      final List<Service?> services = verify(
        () => animeRepository.getAnimeDetails(
          any(),
          any(),
          service: captureAny(named: 'service'),
        ),
      ).captured.cast<Service?>();
      expect(services.last, Service.mal);
      expect(
        cubit.state.mediaListEntry.progress,
        2,
        reason:
            'the AniList account entry comes from its own provider, not the MAL details reply',
      );
      verify(
        () =>
            animeRepository.getMediaListEntry(any(), any(), ignoreCache: false),
      ).called(1);
    });

    test('a MAL details reply never seeds a Shikimori account entry', () async {
      stubCommon();
      when(
        () => animeRepository.getAnimeDetails(
          any(),
          any(),
          service: any(named: 'service'),
        ),
      ).thenAnswer(
        (_) async => (
          true,
          AnimeDetailsModel.empty().copyWith(
            mediaListEntry: entryWith(progress: 7),
          ),
        ),
      );
      when(
        () => animeRepository.getMediaListEntry(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => entryWith(progress: 3));
      cubit = buildCubit();
      await pumpEventQueue();
      userStreamController.add(shikimoriAccount(Service.mal));
      await pumpEventQueue();
      animeStreamController.add(malRecord());
      await pumpEventQueue();

      verify(
        () =>
            animeRepository.getMediaListEntry(any(), any(), ignoreCache: false),
      ).called(1);
      expect(cubit.state.mediaListEntry.progress, 3);
    });

    test('an AniList details reply never seeds a MAL account entry', () async {
      stubCommon();
      when(
        () => animeRepository.getAnimeDetails(
          any(),
          any(),
          service: any(named: 'service'),
        ),
      ).thenAnswer(
        (_) async => (
          true,
          AnimeDetailsModel.empty().copyWith(
            mediaListEntry: entryWith(progress: 9),
          ),
        ),
      );
      when(
        () => animeRepository.getMediaListEntry(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => entryWith(progress: 4));
      cubit = buildCubit();
      await pumpEventQueue();
      userStreamController.add(malAccount(Service.anilist));
      await pumpEventQueue();
      animeStreamController.add(firstAnime);
      await pumpEventQueue();

      final List<Service?> services = verify(
        () => animeRepository.getAnimeDetails(
          any(),
          any(),
          service: captureAny(named: 'service'),
        ),
      ).captured.cast<Service?>();
      expect(services.last, Service.anilist);
      verify(
        () =>
            animeRepository.getMediaListEntry(any(), any(), ignoreCache: false),
      ).called(1);
      expect(
        cubit.state.mediaListEntry.progress,
        4,
        reason:
            'the MAL account entry comes from its own provider, not the AniList details reply',
      );
    });

    test('a Shikimori details reply never seeds a MAL account entry', () async {
      stubCommon();
      when(
        () => animeRepository.getAnimeDetails(
          any(),
          any(),
          service: any(named: 'service'),
        ),
      ).thenAnswer(
        (_) async => (
          true,
          AnimeDetailsModel.empty().copyWith(
            mediaListEntry: entryWith(progress: 9),
          ),
        ),
      );
      when(
        () => animeRepository.getMediaListEntry(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer((_) async => entryWith(progress: 5));
      cubit = buildCubit();
      await pumpEventQueue();
      userStreamController.add(malAccount(Service.shikimori));
      await pumpEventQueue();
      animeStreamController.add(shikimoriRecord());
      await pumpEventQueue();

      verify(
        () =>
            animeRepository.getMediaListEntry(any(), any(), ignoreCache: false),
      ).called(1);
      expect(cubit.state.mediaListEntry.progress, 5);
    });

    test(
      'a MAL details reply seeds a MAL account entry without a second read',
      () async {
        stubCommon();
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenAnswer(
          (_) async => (
            true,
            AnimeDetailsModel.empty().copyWith(
              mediaListEntry: entryWith(progress: 7),
            ),
          ),
        );
        cubit = buildCubit();
        await pumpEventQueue();
        userStreamController.add(malAccount(Service.mal));
        await pumpEventQueue();
        animeStreamController.add(malRecord());
        await pumpEventQueue();

        expect(cubit.state.mediaListEntry.progress, 7);
        verifyNever(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        );
      },
    );

    test(
      'a failed details reply does not publish an empty entry as read',
      () async {
        stubCommon();
        when(
          () => animeRepository.getAnimeDetails(
            any(),
            any(),
            service: any(named: 'service'),
          ),
        ).thenAnswer((_) async => (false, AnimeDetailsModel.empty()));
        when(
          () => animeRepository.getMediaListEntry(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenThrow(Exception('entry read down'));
        cubit = buildCubit();
        await pumpEventQueue();
        userStreamController.add(malAccount(Service.mal));
        await pumpEventQueue();
        animeStreamController.add(malRecord());
        await pumpEventQueue();

        verifyNever(
          () => mediaListEntryNotifier.updateSelectedMediaListEntry(
            any(),
            entryRead: true,
          ),
        );
        await cubit.updateMediaListEntry(MockBuildContext());
        verifyNever(
          () => animeRepository.updateMediaListEntry(
            any(),
            any(),
            any(),
            previousStatus: any(named: 'previousStatus'),
          ),
        );
        expect(
          snackbarsOf(cubit.state).any(
            (ShowSnackbarEffect effect) =>
                effect.titleKey == 'error_list_not_updated',
          ),
          isTrue,
        );
      },
    );


  });
}
