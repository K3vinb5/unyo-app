// External dependencies
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/manga_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/manga_genres_notifier.dart';
import 'package:unyo/core/notification/manga_notifier.dart';
import 'package:unyo/core/notification/media_list_notifier.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/domain/entities/media/manga.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/manga_repository.dart';

class MockMangaRepository extends Mock implements MangaRepository {}

class MockUserNotifier extends Mock implements UserNotifier {}

class MockMangaNotifier extends Mock implements MangaNotifier {}

class MockMangaGenresNotifier extends Mock implements MangaGenresNotifier {}

class MockMediaListNotifier extends Mock implements MediaListNotifier {}

class MockReloadNotifier extends Mock implements ReloadNotifier {}

void main() {
  late MangaCubit cubit;
  late MockMangaRepository mangaRepository;
  late MockUserNotifier userNotifier;
  late MockMangaNotifier mangaNotifier;
  late MockMangaGenresNotifier mangaGenresNotifier;
  late MockMediaListNotifier mediaListNotifier;
  late MockReloadNotifier reloadNotifier;
  late StreamController<User> userStreamController;
  late StreamController<ReloadType> reloadStreamController;

  AnilistUserModel userWith(Service metadataService) {
    return AnilistUserModel(
      id: '1',
      name: 'test',
      settings: SettingsModel.empty().copyWith(metadataService: metadataService),
      avatarImage: '',
      bannerImage: '',
      accessCode: '',
      accessToken: '',
      refreshToken: '',
    );
  }

  MangaCubit buildCubit() {
    return MangaCubit(
      mangaRepository,
      userNotifier,
      mangaNotifier,
      mangaGenresNotifier,
      mediaListNotifier,
      reloadNotifier,
    );
  }

  void stubLists() {
    when(() => mangaRepository.getTrendingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
        .thenAnswer((_) async => (true, <Manga>[]));
    when(() => mangaRepository.getRecentlyCompletedMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
        .thenAnswer((_) async => (true, <Manga>[]));
    when(() => mangaRepository.getPopularMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
        .thenAnswer((_) async => (true, <Manga>[]));
    when(() => mangaRepository.getUpcomingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
        .thenAnswer((_) async => (true, <Manga>[]));
  }

  setUpAll(() {
    registerFallbackValue(UserModel.empty());
  });

  setUp(() async {
    await sl.reset();
    sl.registerSingleton<Logger>(Logger(level: Level.off));

    mangaRepository = MockMangaRepository();
    userNotifier = MockUserNotifier();
    mangaNotifier = MockMangaNotifier();
    mangaGenresNotifier = MockMangaGenresNotifier();
    mediaListNotifier = MockMediaListNotifier();
    reloadNotifier = MockReloadNotifier();

    userStreamController = StreamController<User>.broadcast();
    reloadStreamController = StreamController<ReloadType>.broadcast();
    addTearDown(userStreamController.close);
    addTearDown(reloadStreamController.close);
    when(() => userNotifier.userStream).thenAnswer((_) => userStreamController.stream);
    when(() => reloadNotifier.reloadStream).thenAnswer((_) => reloadStreamController.stream);

    stubLists();
  });

  tearDown(() async {
    await cubit.close();
  });

  group('MangaCubit unsupported metadata provider', () {
    test('an unimplemented provider settles into the explicit unavailable state instead of an empty list', () async {
      cubit = buildCubit();
      userStreamController.add(userWith(Service.kitsu));
      await pumpEventQueue();

      expect(cubit.state.metadataServiceSupported, isFalse);
      expect(cubit.state.userLoaded, isTrue, reason: 'the screen must stop shimmering');
      expect(cubit.state.trending.$2, isEmpty);
      verifyNever(() => mangaRepository.getTrendingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => mangaRepository.getPopularMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      expect(
        cubit.state.effects.whereType<ShowWidgetDialogEffect>(),
        isEmpty,
        reason: 'the Manga screen renders the unsupported-provider message itself, so no dialog is queued',
      );
    });

    test('a reload after switching back to AniList clears the unavailable state and fetches', () async {
      cubit = buildCubit();
      userStreamController.add(userWith(Service.kitsu));
      await pumpEventQueue();
      expect(cubit.state.metadataServiceSupported, isFalse);

      userStreamController.add(userWith(Service.anilist));
      await pumpEventQueue();
      reloadStreamController.add(ReloadType.newMetadataService);
      await pumpEventQueue();

      expect(cubit.state.metadataServiceSupported, isTrue);
      verify(() => mangaRepository.getTrendingMangas(1, any(), ignoreCache: true)).called(1);
      verify(() => mangaRepository.getRecentlyCompletedMangas(1, any(), ignoreCache: true)).called(1);
      verify(() => mangaRepository.getPopularMangas(1, any(), ignoreCache: true)).called(1);
      verify(() => mangaRepository.getUpcomingMangas(1, any(), ignoreCache: true)).called(1);
    });

    test('a provider switch during the initial load lands on the new provider', () async {
      final Completer<(bool, List<Manga>)> initialFetch = Completer<(bool, List<Manga>)>();
      bool gated = false;
      when(() => mangaRepository.getTrendingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((Invocation invocation) {
        bool ignoreCache = invocation.namedArguments[#ignoreCache] as bool;
        if (!ignoreCache && !gated) {
          gated = true;
          return initialFetch.future;
        }
        return Future<(bool, List<Manga>)>.value((true, <Manga>[MangaModel.empty()]));
      });

      cubit = buildCubit();
      userStreamController.add(userWith(Service.anilist));
      await pumpEventQueue();
      expect(cubit.state.userLoaded, isFalse, reason: 'the initial load is still awaiting its first fetch');

      // Kitsu has no manga implementation, and it is picked mid-load.
      userStreamController.add(userWith(Service.kitsu));
      await pumpEventQueue();
      reloadStreamController.add(ReloadType.newMetadataService);
      await pumpEventQueue();

      initialFetch.complete((true, <Manga>[MangaModel.empty()]));
      await pumpEventQueue();

      expect(cubit.state.userLoaded, isTrue);
      expect(
        cubit.state.metadataServiceSupported,
        isFalse,
        reason: 'the queued switch must re-run against Kitsu, not the provider the load captured',
      );
      expect(cubit.state.trending.$2, isEmpty, reason: 'the previous provider\'s rows must not survive the switch');
      verifyNever(() => mangaRepository.getPopularMangas(1, any(), ignoreCache: true));
    });

  });

  group('MangaCubit browse banners', () {
    test('a page with real banners keeps only banner titles in the carousel', () async {
      when(
        () => mangaRepository.getTrendingMangas(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer(
        (_) async => (
          true,
          <Manga>[
            MangaModel.empty().copyWith(
              id: 1,
              bannerImage: '',
              coverImage: 'https://cdn.example.test/manga-1.jpg',
            ),
            MangaModel.empty().copyWith(
              id: 2,
              bannerImage: 'https://cdn.example.test/banner-2.jpg',
              coverImage: '',
            ),
            MangaModel.empty().copyWith(id: 3, bannerImage: '', coverImage: ''),
          ],
        ),
      );

      cubit = buildCubit();
      userStreamController.add(userWith(Service.mal));
      await pumpEventQueue();

      expect(
        cubit.state.banners.map((Manga manga) => manga.id),
        <int>[2],
        reason: 'the home carousel prefers titles that ship a real banner',
      );
    });

    test('a MAL-shaped page with no banners falls back to covers', () async {
      when(
        () => mangaRepository.getTrendingMangas(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer(
        (_) async => (
          true,
          <Manga>[
            // Jikan v4 has no banner asset: the MAL models set
            // `bannerImage: ''` and only carry a cover (WP #166 evidence §1
            // 3a). With no real banner on the page the cover is the hero fallback.
            MangaModel.empty().copyWith(
              id: 1,
              bannerImage: '',
              coverImage: 'https://cdn.example.test/manga-1.jpg',
            ),
            MangaModel.empty().copyWith(id: 3, bannerImage: '', coverImage: ''),
          ],
        ),
      );

      cubit = buildCubit();
      userStreamController.add(userWith(Service.mal));
      await pumpEventQueue();

      expect(
        cubit.state.banners.map((Manga manga) => manga.id),
        <int>[1],
        reason: 'banner or cover is hero art; a card with neither cannot fill '
            'the slot (the screen collapses it instead)',
      );
    });
  });

  group('MangaCubit catalogue failures', () {
    test('a failed browse read sets the failed flag and retry refetches with ignoreCache', () async {
      when(() => mangaRepository.getPopularMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (false, <Manga>[]));
      cubit = buildCubit();
      userStreamController.add(userWith(Service.mal));
      await pumpEventQueue();

      expect(cubit.state.popularFailed, isTrue);
      expect(cubit.state.popular.$1, isFalse);

      when(() => mangaRepository.getPopularMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Manga>[MangaModel.empty().copyWith(id: 4)]));
      await cubit.retryPopular();
      await pumpEventQueue();

      expect(cubit.state.popularFailed, isFalse);
      expect(cubit.state.popular.$1, isTrue);
      expect(cubit.state.popular.$2.single.id, 4);
      verify(() => mangaRepository.getPopularMangas(1, any(), ignoreCache: true)).called(1);
    });

    test('a thrown transport error also marks the row failed', () async {
      when(() => mangaRepository.getUpcomingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenThrow(Exception('503'));
      cubit = buildCubit();
      userStreamController.add(userWith(Service.mal));
      await pumpEventQueue();

      expect(cubit.state.upcomingFailed, isTrue);
      expect(cubit.state.upcoming.$1, isFalse);
    });
  });

}
