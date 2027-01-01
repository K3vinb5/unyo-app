// External dependencies
import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/anime_advanced_search_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/anime_advanced_search_state.dart';
import 'package:unyo/core/notification/anime_genres_notifier.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/user/user.dart';

import '../../support/fakes.dart';
import '../../support/fixtures.dart';
import '../../support/test_deps.dart';

void main() {
  late TestDeps deps;
  late MockAnimeRepository animeRepository;
  late StreamController<User> loggedUsers;

  setUp(() async {
    loggedUsers = StreamController<User>.broadcast();
    deps = await TestDeps.setUp();
    animeRepository = MockAnimeRepository();
    deps.animeRepository = animeRepository;
    when(() => deps.loggedUserNotifier.userStream).thenAnswer(
      (_) => loggedUsers.stream,
    );
    when(
      () => animeRepository.getUserAnimeAdvancedSearchFilters(any()),
    ).thenAnswer(
      (_) async => <String, (bool, List<String>)>{
        'genres': (true, <String>['Action']),
        'seasons': (false, <String>['WINTER']),
        'formats': (true, <String>['TV']),
        'airingStatuses': (true, <String>['RELEASING']),
        'years': (true, <String>['2026']),
        'sortOptions': (true, <String>['Popularity']),
        'sortOrders': (true, <String>['Descending']),
      },
    );
    when(
      () => animeRepository.performAnimeAdvancedSearch(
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
    ).thenAnswer((_) async => <Anime>[Fixtures.anime(id: 42)]);
  });

  tearDown(() async {
    await loggedUsers.close();
    await TestDeps.tearDown();
  });

  setUpAll(() {
    registerFallbackValue(Fixtures.emptyUser());
    registerFallbackValue(<String>[]);
  });

  Future<void> signIn(AnimeAdvancedSearchCubit cubit) async {
    loggedUsers.add(Fixtures.anilistUser());
    await pumpEventQueue();
  }

  blocTest<AnimeAdvancedSearchCubit, AnimeAdvancedSearchState>(
    'maps the account capability filters and runs the first search',
    build: () => deps.cubit<AnimeAdvancedSearchCubit>(),
    act: signIn,
    verify: (AnimeAdvancedSearchCubit cubit) {
      expect(cubit.state.genresFilters.$1, isTrue);
      expect(cubit.state.genresFilters.$2, <String>['Action']);
      expect(cubit.state.selectedSearchSortOption, 'Popularity');
      expect(cubit.state.searchResults.single.id, 42);
      expect(cubit.state.isSearching, isFalse);
    },
  );

  blocTest<AnimeAdvancedSearchCubit, AnimeAdvancedSearchState>(
    'a query change re-runs the search with the new text',
    build: () => deps.cubit<AnimeAdvancedSearchCubit>(),
    act: (AnimeAdvancedSearchCubit cubit) async {
      await signIn(cubit);
      await cubit.updateSearchQuery('frieren');
      await pumpEventQueue();
    },
    verify: (AnimeAdvancedSearchCubit cubit) {
      expect(cubit.state.searchQuery, 'frieren');
      verify(
        () => animeRepository.performAnimeAdvancedSearch(
          'frieren',
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
        ),
      ).called(1);
      expect(cubit.state.isSearching, isFalse);
    },
  );

  blocTest<AnimeAdvancedSearchCubit, AnimeAdvancedSearchState>(
    'a failing search surfaces an error and clears the loading flag',
    build: () => deps.cubit<AnimeAdvancedSearchCubit>(),
    setUp: () {
      when(
        () => animeRepository.performAnimeAdvancedSearch(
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
      ).thenThrow(Exception('offline'));
    },
    act: signIn,
    verify: (AnimeAdvancedSearchCubit cubit) {
      expect(cubit.state.effects.whereType<ShowSnackbarEffect>(), isNotEmpty);
      expect(cubit.state.isSearching, isFalse);
    },
  );

  test('updating genres emits them and searches with the new selection', () async {
    final AnimeAdvancedSearchCubit cubit = deps.cubit<AnimeAdvancedSearchCubit>();
    addTearDown(cubit.close);
    await signIn(cubit);
    clearInteractions(animeRepository);

    cubit.updateGenres(<String>['Comedy']);
    await pumpEventQueue();

    expect(cubit.state.selectedGenres, <String>['Comedy']);
    verify(
      () => animeRepository.performAnimeAdvancedSearch(
        any(),
        <String>['Comedy'],
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
      ),
    ).called(1);
  });

  test('maps the sort option and order into the API sort string', () async {
    final AnimeAdvancedSearchCubit cubit = deps.cubit<AnimeAdvancedSearchCubit>();
    addTearDown(cubit.close);
    await signIn(cubit);

    cubit.updateSearchSortOption('Score');
    await pumpEventQueue();
    clearInteractions(animeRepository);
    cubit.updateSearchSortOrder('Asc');
    await pumpEventQueue();

    expect(cubit.state.selectedSearchSortOption, 'Score');
    expect(cubit.state.selectedSearchOrder, 'Asc');
    verify(
      () => animeRepository.performAnimeAdvancedSearch(
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
        'SCORE_ASC',
        1,
        any(),
      ),
    ).called(1);
  });

  test('maps year, season, format and airing status into the search', () async {
    final AnimeAdvancedSearchCubit cubit = deps.cubit<AnimeAdvancedSearchCubit>();
    addTearDown(cubit.close);
    await signIn(cubit);
    clearInteractions(animeRepository);

    await cubit.updateSelectedYear('2024');
    await pumpEventQueue();
    await cubit.updateSelectedSeason('WINTER');
    await pumpEventQueue();
    await cubit.updateSelectedFormat('TV');
    await pumpEventQueue();
    await cubit.updateSelectedAiringStatus('RELEASING');
    await pumpEventQueue();

    verify(
      () => animeRepository.performAnimeAdvancedSearch(
        any(),
        any(),
        'WINTER',
        'TV',
        2024,
        'RELEASING',
        any(),
        any(),
        any(),
      ),
    ).called(1);
  });

  test('the genre stream selects the genre and searches', () async {
    final StreamController<String> genres = StreamController<String>.broadcast();
    addTearDown(genres.close);
    deps.animeGenresNotifier = MockAnimeGenresNotifier();
    when(
      () => deps.animeGenresNotifier.animeGenreStream,
    ).thenAnswer((_) => genres.stream);
    final AnimeAdvancedSearchCubit cubit = deps.cubit<AnimeAdvancedSearchCubit>();
    addTearDown(cubit.close);
    await signIn(cubit);
    clearInteractions(animeRepository);

    genres.add('Comedy');
    await pumpEventQueue();

    expect(cubit.state.selectedGenres, <String>['Comedy']);
    verify(
      () => animeRepository.performAnimeAdvancedSearch(
        any(),
        <String>['Comedy'],
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
      ),
    ).called(1);
  });

  test('the genre stream ignores empty strings', () async {
    final StreamController<String> genres = StreamController<String>.broadcast();
    addTearDown(genres.close);
    deps.animeGenresNotifier = MockAnimeGenresNotifier();
    when(
      () => deps.animeGenresNotifier.animeGenreStream,
    ).thenAnswer((_) => genres.stream);
    final AnimeAdvancedSearchCubit cubit = deps.cubit<AnimeAdvancedSearchCubit>();
    addTearDown(cubit.close);
    await signIn(cubit);
    clearInteractions(animeRepository);

    genres.add('');
    await pumpEventQueue();

    expect(cubit.state.selectedGenres, isEmpty);
    verifyNever(
      () => animeRepository.performAnimeAdvancedSearch(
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
    );
  });
}
