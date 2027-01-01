import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import 'package:unyo/application/cubits/anime_advanced_search_cubit.dart';
import 'package:unyo/application/cubits/manga_advanced_search_cubit.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/anime_genres_notifier.dart';
import 'package:unyo/core/notification/anime_notifier.dart';
import 'package:unyo/core/notification/manga_genres_notifier.dart';
import 'package:unyo/core/notification/manga_notifier.dart';
import 'package:unyo/core/notification/media_list_notifier.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/manga.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';
import 'package:unyo/domain/repositories/manga_repository.dart';

class MockAnimeRepository extends Mock implements AnimeRepository {}

class MockMangaRepository extends Mock implements MangaRepository {}

class MockUserNotifier extends Mock implements UserNotifier {}

class MockAnimeNotifier extends Mock implements AnimeNotifier {}

class MockAnimeGenresNotifier extends Mock implements AnimeGenresNotifier {}

class MockMangaNotifier extends Mock implements MangaNotifier {}

class MockMangaGenresNotifier extends Mock implements MangaGenresNotifier {}

class MockMediaListNotifier extends Mock implements MediaListNotifier {}

class MockLogger extends Mock implements Logger {}

void main() {
  late StreamController<User> users;
  final User user = const UserModel(
    id: '1',
    name: 'tester',
    settings: SettingsModel(
      userService: Service.mal,
      metadataService: Service.mal,
    ),
    avatarImage: '',
    bannerImage: '',
  );

  setUpAll(() {
    registerFallbackValue(UserModel.empty());
    registerFallbackValue(AnimeModel.empty());
    registerFallbackValue(MangaModel.empty());
  });

  setUp(() async {
    await sl.reset();
    sl.registerSingleton<Logger>(MockLogger());
    users = StreamController<User>.broadcast();
    addTearDown(users.close);
  });

  test(
    'an anime search failure sets searchFailed and retry runs it again',
    () async {
      final MockAnimeRepository repository = MockAnimeRepository();
      final MockUserNotifier userNotifier = MockUserNotifier();
      final MockAnimeGenresNotifier genresNotifier = MockAnimeGenresNotifier();
      when(
        () => genresNotifier.animeGenreStream,
      ).thenAnswer((_) => const Stream<String>.empty());
      when(() => userNotifier.userStream).thenAnswer((_) => users.stream);
      when(
        () => repository.getUserAnimeAdvancedSearchFilters(any()),
      ).thenAnswer((_) async => <String, (bool, List<String>)>{});
      int calls = 0;
      when(
        () => repository.performAnimeAdvancedSearch(
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
        ),
      ).thenAnswer((_) async {
        calls++;
        if (calls == 1) throw Exception('429');
        return <Anime>[AnimeModel.empty().copyWith(id: 1)];
      });
      final AnimeAdvancedSearchCubit cubit = AnimeAdvancedSearchCubit(
        userNotifier,
        MockMediaListNotifier(),
        MockAnimeNotifier(),
        genresNotifier,
        repository,
      );
      addTearDown(cubit.close);

      users.add(user);
      await pumpEventQueue();
      expect(
        cubit.state.searchFailed,
        isTrue,
        reason: 'a failed search must not look like an empty result',
      );
      expect(cubit.state.isSearching, isFalse);

      await cubit.retrySearch();
      expect(cubit.state.searchFailed, isFalse);
      expect(cubit.state.searchResults, hasLength(1));
      expect(calls, 2);
    },
  );

  test(
    'a manga search failure sets searchFailed and retry runs it again',
    () async {
      final MockMangaRepository repository = MockMangaRepository();
      final MockUserNotifier userNotifier = MockUserNotifier();
      final MockMangaGenresNotifier genresNotifier = MockMangaGenresNotifier();
      when(
        () => genresNotifier.mangaGenreStream,
      ).thenAnswer((_) => const Stream<String>.empty());
      when(() => userNotifier.userStream).thenAnswer((_) => users.stream);
      when(
        () => repository.getUserMangaAdvancedSearchFilters(any()),
      ).thenAnswer((_) async => <String, (bool, List<String>)>{});
      int calls = 0;
      when(
        () => repository.performMangaAdvancedSearch(
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
        ),
      ).thenAnswer((_) async {
        calls++;
        if (calls == 1) throw Exception('503');
        return <Manga>[MangaModel.empty().copyWith(id: 2)];
      });
      final MangaAdvancedSearchCubit cubit = MangaAdvancedSearchCubit(
        userNotifier,
        MockMediaListNotifier(),
        MockMangaNotifier(),
        genresNotifier,
        repository,
      );
      addTearDown(cubit.close);

      users.add(user);
      await pumpEventQueue();
      expect(cubit.state.searchFailed, isTrue);
      expect(cubit.state.isSearching, isFalse);

      await cubit.retrySearch();
      expect(cubit.state.searchFailed, isFalse);
      expect(cubit.state.searchResults, hasLength(1));
      expect(calls, 2);
    },
  );

  test('an older anime reply or failure never replaces a newer result', () async {
    final MockAnimeRepository repository = MockAnimeRepository();
    final MockUserNotifier userNotifier = MockUserNotifier();
    final MockAnimeGenresNotifier genresNotifier = MockAnimeGenresNotifier();
    when(() => genresNotifier.animeGenreStream).thenAnswer((_) => const Stream<String>.empty());
    when(() => userNotifier.userStream).thenAnswer((_) => users.stream);
    when(() => repository.getUserAnimeAdvancedSearchFilters(any()))
        .thenAnswer((_) async => <String, (bool, List<String>)>{});
    final List<Completer<List<Anime>>> calls = <Completer<List<Anime>>>[
      Completer<List<Anime>>(),
      Completer<List<Anime>>(),
      Completer<List<Anime>>(),
      Completer<List<Anime>>(),
    ];
    int call = 0;
    when(() => repository.performAnimeAdvancedSearch(
          any(), any(), any(), any(), any(), any(), any(), any(), any(),
        )).thenAnswer((_) => calls[call++].future);
    final AnimeAdvancedSearchCubit cubit = AnimeAdvancedSearchCubit(
      userNotifier,
      MockMediaListNotifier(),
      MockAnimeNotifier(),
      genresNotifier,
      repository,
    );
    addTearDown(cubit.close);

    users.add(user);
    await pumpEventQueue(); // call 1 in flight
    await cubit.updateSearchQuery('newer');
    await pumpEventQueue(); // call 2 in flight
    calls[1].complete(<Anime>[AnimeModel.empty().copyWith(id: 2)]);
    await pumpEventQueue();
    expect(cubit.state.searchResults.single.id, 2);

    calls[0].complete(<Anime>[AnimeModel.empty().copyWith(id: 1)]);
    await pumpEventQueue();
    expect(cubit.state.searchResults.single.id, 2, reason: 'older reply must be dropped');
    expect(cubit.state.isSearching, isFalse);

    // Older failure must not flip a newer result to failed either.
    await cubit.updateSearchQuery('old-fail'); // call 3
    await pumpEventQueue();
    await cubit.updateSearchQuery('newest'); // call 4
    await pumpEventQueue();
    calls[3].complete(<Anime>[AnimeModel.empty().copyWith(id: 4)]);
    await pumpEventQueue();
    calls[2].completeError(Exception('old timeout'));
    await pumpEventQueue();
    expect(cubit.state.searchResults.single.id, 4);
    expect(cubit.state.searchFailed, isFalse);
  });

  test('an older manga reply never replaces a newer result', () async {
    final MockMangaRepository repository = MockMangaRepository();
    final MockUserNotifier userNotifier = MockUserNotifier();
    final MockMangaGenresNotifier genresNotifier = MockMangaGenresNotifier();
    when(() => genresNotifier.mangaGenreStream).thenAnswer((_) => const Stream<String>.empty());
    when(() => userNotifier.userStream).thenAnswer((_) => users.stream);
    when(() => repository.getUserMangaAdvancedSearchFilters(any()))
        .thenAnswer((_) async => <String, (bool, List<String>)>{});
    final List<Completer<List<Manga>>> calls = <Completer<List<Manga>>>[
      Completer<List<Manga>>(),
      Completer<List<Manga>>(),
    ];
    int call = 0;
    when(() => repository.performMangaAdvancedSearch(
          any(), any(), any(), any(), any(), any(), any(), any(),
        )).thenAnswer((_) => calls[call++].future);
    final MangaAdvancedSearchCubit cubit = MangaAdvancedSearchCubit(
      userNotifier,
      MockMediaListNotifier(),
      MockMangaNotifier(),
      genresNotifier,
      repository,
    );
    addTearDown(cubit.close);

    users.add(user);
    await pumpEventQueue();
    await cubit.updateSearchQuery('newer');
    await pumpEventQueue();
    calls[1].complete(<Manga>[MangaModel.empty().copyWith(id: 2)]);
    await pumpEventQueue();
    calls[0].complete(<Manga>[MangaModel.empty().copyWith(id: 1)]);
    await pumpEventQueue();

    expect(cubit.state.searchResults.single.id, 2);
  });

}
