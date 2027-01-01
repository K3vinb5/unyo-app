// External dependencies
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/anime_cubit.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/anime_genres_notifier.dart';
import 'package:unyo/core/notification/anime_notifier.dart';
import 'package:unyo/core/notification/media_list_notifier.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';

class MockAnimeRepository extends Mock implements AnimeRepository {}

class MockUserNotifier extends Mock implements UserNotifier {}

class MockAnimeNotifier extends Mock implements AnimeNotifier {}

class MockAnimeGenresNotifier extends Mock implements AnimeGenresNotifier {}

class MockMediaListNotifier extends Mock implements MediaListNotifier {}

class MockReloadNotifier extends Mock implements ReloadNotifier {}

void main() {
  late AnimeCubit cubit;
  late MockAnimeRepository animeRepository;
  late MockUserNotifier userNotifier;
  late MockAnimeNotifier animeNotifier;
  late MockAnimeGenresNotifier animeGenresNotifier;
  late MockMediaListNotifier mediaListNotifier;
  late MockReloadNotifier reloadNotifier;
  late StreamController<User> userStreamController;
  late StreamController<ReloadType> reloadStreamController;

  AnilistUserModel userWith(Service metadataService) {
    return AnilistUserModel(
      id: '1',
      name: 'test',
      settings: SettingsModel.empty().copyWith(
        metadataService: metadataService,
      ),
      avatarImage: '',
      bannerImage: '',
      accessCode: '',
      accessToken: '',
      refreshToken: '',
    );
  }

  /// A row that says which provider produced it, so assertions can tell the
  /// previous provider's data from the new provider's.
  List<Anime> rowsFrom(User user) => <Anime>[
    AnimeModel.empty().copyWith(id: user.settings.metadataService.index),
  ];

  AnimeCubit buildCubit() {
    return AnimeCubit(
      animeRepository,
      userNotifier,
      animeNotifier,
      animeGenresNotifier,
      mediaListNotifier,
      reloadNotifier,
    );
  }

  void stubLists() {
    when(
      () => animeRepository.getRecentlyReleasedAnimes(
        any(),
        any(),
        ignoreCache: any(named: 'ignoreCache'),
      ),
    ).thenAnswer(
      (Invocation invocation) async =>
          (true, rowsFrom(invocation.positionalArguments[1] as User)),
    );
    when(
      () => animeRepository.getTrendingAnimes(
        any(),
        any(),
        ignoreCache: any(named: 'ignoreCache'),
      ),
    ).thenAnswer(
      (Invocation invocation) async =>
          (true, rowsFrom(invocation.positionalArguments[1] as User)),
    );
    when(
      () => animeRepository.getRecentlyCompletedAnimes(
        any(),
        any(),
        ignoreCache: any(named: 'ignoreCache'),
      ),
    ).thenAnswer(
      (Invocation invocation) async =>
          (true, rowsFrom(invocation.positionalArguments[1] as User)),
    );
    when(
      () => animeRepository.getPopularAnimes(
        any(),
        any(),
        ignoreCache: any(named: 'ignoreCache'),
      ),
    ).thenAnswer(
      (Invocation invocation) async =>
          (true, rowsFrom(invocation.positionalArguments[1] as User)),
    );
    when(
      () => animeRepository.getUpcomingAnimes(
        any(),
        any(),
        ignoreCache: any(named: 'ignoreCache'),
      ),
    ).thenAnswer(
      (Invocation invocation) async =>
          (true, rowsFrom(invocation.positionalArguments[1] as User)),
    );
  }

  /// Gates only the first `getRecentlyReleasedAnimes` call that matches
  /// [gatedOnIgnoreCache], so the rest of the fetches still resolve.
  void stubRecentlyReleased({
    required bool gatedOnIgnoreCache,
    required Completer<(bool, List<Anime>)> gate,
  }) {
    bool gated = false;
    when(
      () => animeRepository.getRecentlyReleasedAnimes(
        any(),
        any(),
        ignoreCache: any(named: 'ignoreCache'),
      ),
    ).thenAnswer((Invocation invocation) {
      bool ignoreCache = invocation.namedArguments[#ignoreCache] as bool;
      User user = invocation.positionalArguments[1] as User;
      if (ignoreCache == gatedOnIgnoreCache && !gated) {
        gated = true;
        return gate.future;
      }
      return Future<(bool, List<Anime>)>.value((true, rowsFrom(user)));
    });
  }

  void verifyEachListCalledOnce({required bool ignoreCache}) {
    verify(
      () => animeRepository.getRecentlyReleasedAnimes(
        1,
        any(),
        ignoreCache: ignoreCache,
      ),
    ).called(1);
    verify(
      () =>
          animeRepository.getTrendingAnimes(1, any(), ignoreCache: ignoreCache),
    ).called(1);
    verify(
      () => animeRepository.getRecentlyCompletedAnimes(
        1,
        any(),
        ignoreCache: ignoreCache,
      ),
    ).called(1);
    verify(
      () =>
          animeRepository.getPopularAnimes(1, any(), ignoreCache: ignoreCache),
    ).called(1);
    verify(
      () =>
          animeRepository.getUpcomingAnimes(1, any(), ignoreCache: ignoreCache),
    ).called(1);
  }

  setUpAll(() {
    registerFallbackValue(UserModel.empty());
  });

  setUp(() async {
    await sl.reset();
    sl.registerSingleton<Logger>(Logger(level: Level.off));

    animeRepository = MockAnimeRepository();
    userNotifier = MockUserNotifier();
    animeNotifier = MockAnimeNotifier();
    animeGenresNotifier = MockAnimeGenresNotifier();
    mediaListNotifier = MockMediaListNotifier();
    reloadNotifier = MockReloadNotifier();

    userStreamController = StreamController<User>.broadcast();
    reloadStreamController = StreamController<ReloadType>.broadcast();
    addTearDown(userStreamController.close);
    addTearDown(reloadStreamController.close);
    when(
      () => userNotifier.userStream,
    ).thenAnswer((_) => userStreamController.stream);
    when(
      () => reloadNotifier.reloadStream,
    ).thenAnswer((_) => reloadStreamController.stream);

    stubLists();
  });

  tearDown(() async {
    await cubit.close();
  });

  group('AnimeCubit metadata-service reload', () {
    test(
      'a reload on a loaded screen refetches the five lists with ignoreCache: true',
      () async {
        cubit = buildCubit();
        userStreamController.add(userWith(Service.anilist));
        await pumpEventQueue();

        expect(cubit.state.userLoaded, isTrue);
        verifyEachListCalledOnce(ignoreCache: false);

        reloadStreamController.add(ReloadType.newMetadataService);
        await pumpEventQueue();

        verifyEachListCalledOnce(ignoreCache: true);
        expect(cubit.state.trending.$2.single.id, Service.anilist.index);
      },
    );

    test(
      'a provider switch during the initial load refetches with the new provider',
      () async {
        final Completer<(bool, List<Anime>)> initialFetch =
            Completer<(bool, List<Anime>)>();
        stubRecentlyReleased(gatedOnIgnoreCache: false, gate: initialFetch);

        cubit = buildCubit();
        userStreamController.add(userWith(Service.anilist));
        await pumpEventQueue();
        expect(
          cubit.state.userLoaded,
          isFalse,
          reason: 'the initial load is still awaiting its first fetch',
        );

        // Shikimori is persisted while that first fetch is still in flight.
        userStreamController.add(userWith(Service.shikimori));
        await pumpEventQueue();
        reloadStreamController.add(ReloadType.newMetadataService);
        await pumpEventQueue();

        initialFetch.complete((true, rowsFrom(userWith(Service.anilist))));
        await pumpEventQueue();

        expect(cubit.state.userLoaded, isTrue);
        expect(
          cubit.state.recentlyReleased.$2.single.id,
          Service.shikimori.index,
          reason:
              'the queued switch must refetch the list the previous provider already answered',
        );
        expect(cubit.state.trending.$2.single.id, Service.shikimori.index);
        final List<User> switchFetches = verify(
          () => animeRepository.getTrendingAnimes(
            1,
            captureAny(),
            ignoreCache: true,
          ),
        ).captured.cast<User>();
        expect(
          switchFetches.map((User user) => user.settings.metadataService),
          <Service>[Service.shikimori],
          reason:
              'the replay must run against the newest provider, not the one the load captured',
        );
      },
    );

    test(
      'a second provider switch during a refetch still ends on the newest provider',
      () async {
        final Completer<(bool, List<Anime>)> firstSwitchFetch =
            Completer<(bool, List<Anime>)>();
        stubRecentlyReleased(gatedOnIgnoreCache: true, gate: firstSwitchFetch);

        cubit = buildCubit();
        userStreamController.add(userWith(Service.anilist));
        await pumpEventQueue();

        reloadStreamController.add(ReloadType.newMetadataService);
        await pumpEventQueue();
        expect(
          cubit.state.trending.$1,
          isFalse,
          reason: 'the refetch cleared the previous rows',
        );

        // A second switch arrives while that refetch is still running: the rows
        // are already empty, so nothing may be dropped here.
        userStreamController.add(userWith(Service.shikimori));
        await pumpEventQueue();
        reloadStreamController.add(ReloadType.newMetadataService);
        await pumpEventQueue();

        firstSwitchFetch.complete((true, rowsFrom(userWith(Service.anilist))));
        await pumpEventQueue();

        expect(
          cubit.state.recentlyReleased.$2.single.id,
          Service.shikimori.index,
        );
        expect(cubit.state.trending.$2.single.id, Service.shikimori.index);
        verify(
          () => animeRepository.getRecentlyReleasedAnimes(
            1,
            any(),
            ignoreCache: true,
          ),
        ).called(2);
        final List<User> ignoreCacheFetches = verify(
          () => animeRepository.getTrendingAnimes(
            1,
            captureAny(),
            ignoreCache: true,
          ),
        ).captured.cast<User>();
        expect(
          ignoreCacheFetches.map((User user) => user.settings.metadataService),
          <Service>[Service.anilist, Service.shikimori],
          reason: 'the wiped rows must be refetched for the newest provider',
        );
      },
    );
  });

  group('AnimeCubit browse banners', () {
    test(
      'prefers titles with a real banner, falling back to covers only without any',
      () async {
        when(
          () => animeRepository.getTrendingAnimes(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer(
          (_) async => (
            true,
            <Anime>[
              AnimeModel.empty().copyWith(
                id: 1,
                bannerImage: '',
                coverImage: 'https://cdn.example.test/cover-1.jpg',
              ),
              AnimeModel.empty().copyWith(
                id: 2,
                bannerImage: 'https://cdn.example.test/banner-2.jpg',
                coverImage: 'https://cdn.example.test/cover-2.jpg',
              ),
              AnimeModel.empty().copyWith(
                id: 3,
                bannerImage: '',
                coverImage: '',
              ),
            ],
          ),
        );

        cubit = buildCubit();
        userStreamController.add(userWith(Service.anilist));
        await pumpEventQueue();

        expect(cubit.state.banners.map((Anime anime) => anime.id), <int>[
          2,
        ], reason: 'the carousel prefers a real banner when the page has one');
      },
    );

    test('a MAL-shaped page with no banners falls back to covers', () async {
      when(
        () => animeRepository.getTrendingAnimes(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenAnswer(
        (_) async => (
          true,
          <Anime>[
            AnimeModel.empty().copyWith(
              id: 1,
              bannerImage: '',
              coverImage: 'https://cdn.example.test/cover-1.jpg',
            ),
            AnimeModel.empty().copyWith(id: 3, bannerImage: '', coverImage: ''),
          ],
        ),
      );

      cubit = buildCubit();
      userStreamController.add(userWith(Service.mal));
      await pumpEventQueue();

      expect(cubit.state.banners.map((Anime anime) => anime.id), <int>[1]);
    });
  });

  group('AnimeCubit catalogue failures', () {
    test(
      'a failed browse read sets the failed flag and retry refetches with ignoreCache',
      () async {
        when(
          () => animeRepository.getRecentlyReleasedAnimes(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => (false, <Anime>[]));
        cubit = buildCubit();
        userStreamController.add(userWith(Service.mal));
        await pumpEventQueue();

        expect(cubit.state.recentlyReleased.$1, isFalse);
        expect(
          cubit.state.recentlyReleasedFailed,
          isTrue,
          reason:
              'a failed read must show an error with retry, not an endless skeleton',
        );

        when(
          () => animeRepository.getRecentlyReleasedAnimes(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer(
          (_) async => (true, <Anime>[AnimeModel.empty().copyWith(id: 9)]),
        );
        await cubit.retryRecentlyReleased();
        await pumpEventQueue();

        expect(cubit.state.recentlyReleasedFailed, isFalse);
        expect(cubit.state.recentlyReleased.$1, isTrue);
        expect(cubit.state.recentlyReleased.$2.single.id, 9);
        verify(
          () => animeRepository.getRecentlyReleasedAnimes(
            1,
            any(),
            ignoreCache: true,
          ),
        ).called(1);
      },
    );

    test('a thrown transport error also marks the row failed', () async {
      when(
        () => animeRepository.getPopularAnimes(
          any(),
          any(),
          ignoreCache: any(named: 'ignoreCache'),
        ),
      ).thenThrow(Exception('timeout'));
      cubit = buildCubit();
      userStreamController.add(userWith(Service.mal));
      await pumpEventQueue();

      expect(cubit.state.popularFailed, isTrue);
      expect(cubit.state.popular.$1, isFalse);
    });
  });

  group('AnimeCubit retry and switch safety', () {
    test(
      'a retry result is dropped when the metadata service changed meanwhile',
      () async {
        when(
          () => animeRepository.getRecentlyReleasedAnimes(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) async => (false, <Anime>[]));
        cubit = buildCubit();
        userStreamController.add(userWith(Service.mal));
        await pumpEventQueue();
        expect(cubit.state.recentlyReleasedFailed, isTrue);

        final Completer<(bool, List<Anime>)> retryResult =
            Completer<(bool, List<Anime>)>();
        when(
          () => animeRepository.getRecentlyReleasedAnimes(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((_) => retryResult.future);
        final Future<void> pendingRetry = cubit.retryRecentlyReleased();
        await pumpEventQueue();

        // The metadata service switches while the retry is in flight.
        userStreamController.add(userWith(Service.anilist));
        await pumpEventQueue();
        retryResult.complete((
          true,
          <Anime>[AnimeModel.empty().copyWith(id: 777)],
        ));
        await pendingRetry;
        await pumpEventQueue();

        expect(
          cubit.state.recentlyReleased.$2.any((Anime a) => a.id == 777),
          isFalse,
          reason:
              'the old provider retry result must not overwrite the new provider',
        );
      },
    );

    test(
      'a metadata-service switch shows the carousel skeleton while refetching',
      () async {
        final Completer<(bool, List<Anime>)> gated =
            Completer<(bool, List<Anime>)>();
        bool gatedOnce = false;
        when(
          () => animeRepository.getTrendingAnimes(
            any(),
            any(),
            ignoreCache: any(named: 'ignoreCache'),
          ),
        ).thenAnswer((Invocation invocation) {
          final bool ignoreCache =
              invocation.namedArguments[#ignoreCache] as bool;
          if (ignoreCache && !gatedOnce) {
            gatedOnce = true;
            return gated.future;
          }
          return Future<(bool, List<Anime>)>.value((
            true,
            rowsFrom(invocation.positionalArguments[1] as User),
          ));
        });
        cubit = buildCubit();
        userStreamController.add(userWith(Service.anilist));
        await pumpEventQueue();
        expect(cubit.state.isLoading, isFalse);

        userStreamController.add(userWith(Service.mal));
        await pumpEventQueue();
        reloadStreamController.add(ReloadType.newMetadataService);
        await pumpEventQueue();

        expect(cubit.state.banners, isEmpty);
        expect(
          cubit.state.isLoading,
          isTrue,
          reason:
              'the banner slot shows the skeleton during a service switch, not a collapsed band',
        );

        gated.complete((true, rowsFrom(userWith(Service.mal))));
        await pumpEventQueue();
        expect(cubit.state.isLoading, isFalse);
      },
    );
  });
}
