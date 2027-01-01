// External dependencies
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/factories/anime_repository_factory.dart';
import 'package:unyo/core/factories/manga_repository_factory.dart';
import 'package:unyo/core/factories/user_repository_factory.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/mal/media/mal_manga_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/models/shikimori/media/shikimori_manga_model.dart';
import 'package:unyo/data/models/shikimori/media/shikimori_anime_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/repositories/user_repository_anilist.dart';
import 'package:unyo/data/repositories/user_repository_mal.dart';
import 'package:unyo/data/repositories/user_repository_shikimori.dart';
import 'package:unyo/data/repositories/anime_repository_anilist.dart';
import 'package:unyo/data/repositories/anime_repository_mal.dart';
import 'package:unyo/data/repositories/anime_repository_shikimori.dart';
import 'package:unyo/data/repositories/manga_repository_anilist.dart';
import 'package:unyo/data/repositories/manga_repository_mal.dart';
import 'package:unyo/data/repositories/manga_repository_shikimori.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/anime_details.dart';
import 'package:unyo/domain/entities/media/manga.dart';
import 'package:unyo/domain/entities/media/airing_episode.dart';
import 'package:unyo/domain/entities/media/manga_details.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/core/di/locator.dart' show sl;
import 'package:unyo/domain/repositories/media_id_cache.dart';
import 'package:unyo/core/services/media/media_id_service.dart';
import 'package:unyo/core/services/media/media_link_candidate.dart';
import 'package:unyo/core/services/media/media_link_exception.dart';

class MockLogger extends Mock implements Logger {}

class MockAnimeRepositoryAnilist extends Mock implements AnimeRepositoryAnilist {}

class MockAnimeRepositoryShikimori extends Mock implements AnimeRepositoryShikimori {}

class MockMangaRepositoryAnilist extends Mock implements MangaRepositoryAnilist {}

class MockMangaRepositoryMal extends Mock implements MangaRepositoryMal {}

class MockMangaRepositoryShikimori extends Mock implements MangaRepositoryShikimori {}

class MockUserRepositoryShikimori extends Mock implements UserRepositoryShikimori {}

class MockUserRepositoryAnilist extends Mock implements UserRepositoryAnilist {}

class MockUserRepositoryMal extends Mock implements UserRepositoryMal {}

class MockAnimeRepositoryMal extends Mock implements AnimeRepositoryMal {}

/// Target-provider leg of the MAL-pivot chain, stubbed per test.
class FakeMediaMappingLookup implements MediaMappingLookup {
  MediaLinkCandidate? probeResult;
  List<MediaLinkCandidate> searchResults = <MediaLinkCandidate>[];
  int probeCalls = 0;
  int searchCalls = 0;

  @override
  Future<MediaLinkCandidate?> lookupByMalId(Service target, int malId) async {
    probeCalls++;
    return probeResult;
  }

  @override
  Future<List<MediaLinkCandidate>> searchCandidates(Service target, String title) async {
    searchCalls++;
    return searchResults;
  }
}

void main() {
  late AnimeRepositoryFactory animeFactory;
  late MangaRepositoryFactory mangaFactory;
  late UserRepositoryFactory userFactory;
  late MockAnimeRepositoryAnilist anilistAnime;
  late MockAnimeRepositoryShikimori shikimoriAnime;
  late MockMangaRepositoryAnilist anilistManga;
  late MockMangaRepositoryShikimori shikimoriManga;
  late MockMangaRepositoryMal malManga;
  late MockUserRepositoryShikimori shikimoriUser;
  late MockUserRepositoryAnilist anilistUser;
  late MockUserRepositoryMal malUser;
  late MockAnimeRepositoryMal malAnime;
  late FakeMediaMappingLookup mappingLookup;

  AnilistUserModel userWith({Service userService = Service.anilist, Service metadataService = Service.anilist}) {
    return AnilistUserModel(
      id: '1',
      name: 'test',
      settings: SettingsModel.empty().copyWith(userService: userService, metadataService: metadataService),
      avatarImage: '',
      bannerImage: '',
      accessCode: '',
      accessToken: '',
      refreshToken: '',
    );
  }


  Manga malMangaRecord({int id = 105}) => MalMangaModel(
        id: id,
        idMal: id,
        title: TitleModel.empty(),
        averageScore: 0,
        bannerImage: '',
        chapters: 1,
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

  MalUserModel malAccount({Service metadataService = Service.anilist}) {
    return MalUserModel(
      id: '34567890',
      name: 'mal-tester',
      settings: SettingsModel.empty().copyWith(
        userService: Service.mal,
        metadataService: metadataService,
      ),
      avatarImage: '',
      bannerImage: '',
      accessToken: 'stored-access',
      refreshToken: 'stored-refresh',
      accessTokenExpiresAt: '2099-01-01T00:00:00.000',
      profileUrl: 'https://myanimelist.net/profile/mal-tester',
    );
  }

  setUpAll(() {
    registerFallbackValue(AnimeModel.empty());
    registerFallbackValue(MangaModel.empty());
    registerFallbackValue(MediaListEntryModel.empty());
    registerFallbackValue(UserModel.empty());
  });

  setUp(() {
    sl.reset();
    sl.registerSingleton<Logger>(MockLogger());
    anilistAnime = MockAnimeRepositoryAnilist();
    shikimoriAnime = MockAnimeRepositoryShikimori();
    anilistManga = MockMangaRepositoryAnilist();
    shikimoriManga = MockMangaRepositoryShikimori();
    sl.registerSingleton<AnimeRepositoryAnilist>(anilistAnime);
    sl.registerSingleton<AnimeRepositoryShikimori>(shikimoriAnime);
    sl.registerSingleton<MangaRepositoryAnilist>(anilistManga);
    sl.registerSingleton<MangaRepositoryShikimori>(shikimoriManga);
    malManga = MockMangaRepositoryMal();
    sl.registerSingleton<MangaRepositoryMal>(malManga);
    shikimoriUser = MockUserRepositoryShikimori();
    anilistUser = MockUserRepositoryAnilist();
    sl.registerSingleton<UserRepositoryShikimori>(shikimoriUser);
    sl.registerSingleton<UserRepositoryAnilist>(anilistUser);
    malUser = MockUserRepositoryMal();
    malAnime = MockAnimeRepositoryMal();
    sl.registerSingleton<UserRepositoryMal>(malUser);
    sl.registerSingleton<AnimeRepositoryMal>(malAnime);
    mappingLookup = FakeMediaMappingLookup();
    sl.registerLazySingleton<MediaIdService>(
      () => MediaIdService(cache: InMemoryMediaIdCache(), mappingLookup: mappingLookup),
    );
    animeFactory = AnimeRepositoryFactory();
    mangaFactory = MangaRepositoryFactory();
    userFactory = UserRepositoryFactory();
  });

  group('AnimeRepositoryFactory routing', () {
    test('browse reads follow the metadata provider, not the account provider', () async {
      when(() => shikimoriAnime.getTrendingAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Anime>[AnimeModel.empty()]));

      final (bool ok, List<Anime> animes) = await animeFactory.getTrendingAnimes(
        1,
        userWith(metadataService: Service.shikimori),
      );

      expect(ok, isTrue);
      expect(animes, hasLength(1));
      verify(() => shikimoriAnime.getTrendingAnimes(1, any(), ignoreCache: false)).called(1);
      verifyNever(() => anilistAnime.getTrendingAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')));
    });

    test('details reads follow the metadata provider', () async {
      when(() => shikimoriAnime.getAnimeDetails(any(), any()))
          .thenAnswer((_) async => (true, AnimeDetailsModel.empty()));

      final (bool ok, AnimeDetails details) = await animeFactory.getAnimeDetails(
        AnimeModel.empty(),
        userWith(metadataService: Service.shikimori),
      );

      expect(ok, isTrue);
      expect(details, isNotNull);
      verify(() => shikimoriAnime.getAnimeDetails(any(), any())).called(1);
      verifyNever(() => anilistAnime.getAnimeDetails(any(), any()));
    });

    test('list entry reads and writes follow the user provider', () async {
      when(() => anilistAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => MediaListEntryModel.empty());
      when(() => anilistAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) async => MediaListEntryModel.empty());

      // Shikimori supplies the details, AniList still owns the list.
      final AnilistUserModel user = userWith(metadataService: Service.shikimori);
      final Anime record = AnimeModel.empty().copyWith(id: 1);
      await animeFactory.getMediaListEntry(record, user);
      await animeFactory.updateMediaListEntry(MediaListEntryModel.empty(), record, user);

      verify(() => anilistAnime.getMediaListEntry(any(), any(), ignoreCache: false)).called(1);
      verify(() => anilistAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus'))).called(1);
      verifyNever(() => shikimoriAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => shikimoriAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
    });

    test('account and metadata on the same provider takes the identity path', () async {
      when(() => anilistAnime.getAnimeDetails(any(), any()))
          .thenAnswer((_) async => (true, AnimeDetailsModel.empty()));

      await animeFactory.getAnimeDetails(AnimeModel.empty(), userWith());

      verify(() => anilistAnime.getAnimeDetails(any(), any())).called(1);
      verifyNever(() => shikimoriAnime.getAnimeDetails(any(), any()));
    });
  });

  group('MangaRepositoryFactory routing', () {
    ShikimoriMangaModel shikimoriMangaRecord() => ShikimoriMangaModel(
          id: 16001,
          idMal: 16001,
          title: TitleModel.empty(),
          averageScore: 0,
          bannerImage: '',
          chapters: 12,
          countryOfOrigin: 'JP',
          coverImage: '',
          description: '',
          endDate: '',
          startDate: '',
          genres: const <String>[],
          format: 'manga',
          isAdult: false,
          popularity: 0,
          meanScore: 0,
          status: 'RELEASING',
          isFavourite: false,
        );

    ShikimoriUserModel shikimoriAccount({Service metadataService = Service.shikimori}) => ShikimoriUserModel(
          id: '23456789',
          name: 'shikimori-tester',
          settings: SettingsModel.empty().copyWith(
            userService: Service.shikimori,
            metadataService: metadataService,
          ),
          avatarImage: '',
          bannerImage: '',
          accessToken: 'stored-access',
          refreshToken: 'stored-refresh',
          accessTokenExpiresAt: '2099-01-01T00:00:00.000',
          profileUrl: '',
        );

    test('the delete route reaches the AniList repository and the save route stays untouched', () async {
      when(() => anilistManga.deleteMediaListEntry(any(), any()))
          .thenAnswer((_) async => MediaListEntryModel.empty());

      await mangaFactory.deleteMediaListEntry(MangaModel.empty().copyWith(id: 30001), userWith());

      verify(() => anilistManga.deleteMediaListEntry(any(), any())).called(1);
      verifyNever(() => anilistManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
    });

    test('list writes reach the AniList repository when the record is AniList-sourced', () async {
      when(() => anilistManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus'))).thenAnswer(
        (_) async => MediaListEntryModel.empty().copyWith(status: 'CURRENT'),
      );
      final AnilistUserModel user = userWith();

      final MediaListEntry written = await mangaFactory.updateMediaListEntry(
        MediaListEntryModel.empty().copyWith(status: 'Current'),
        MangaModel.empty().copyWith(id: 30001),
        user,
      );

      expect(written.status, 'CURRENT');
      verify(() => anilistManga.updateMediaListEntry(any(), any(), user, previousStatus: any(named: 'previousStatus'))).called(1);
      verifyNever(() => shikimoriManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
    });

    test('list writes reach the Shikimori repository for a Shikimori record and account', () async {
      when(() => shikimoriManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) async => MediaListEntryModel.empty());

      await mangaFactory.updateMediaListEntry(
        MediaListEntryModel.empty().copyWith(status: 'Current'),
        shikimoriMangaRecord(),
        shikimoriAccount(),
      );

      verify(() => shikimoriManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus'))).called(1);
      verifyNever(() => anilistManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
    });

    test('a foreign-provenance record is refused instead of written to a guessed id', () async {
      final AnilistUserModel user = userWith();

      await expectLater(
        mangaFactory.updateMediaListEntry(
          MediaListEntryModel.empty().copyWith(status: 'Current'),
          shikimoriMangaRecord(),
          user,
        ),
        throwsA(isA<MediaLinkUnresolvedException>()),
      );
      verifyNever(() => anilistManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => shikimoriManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
    });

    test('a foreign-provenance record reads as the empty entry', () async {
      final MediaListEntry entry = await mangaFactory.getMediaListEntry(shikimoriMangaRecord(), userWith());

      expect(MediaListEntryModel.isNoStatus(entry.status), isTrue);
      verifyNever(() => anilistManga.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => shikimoriManga.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')));
    });

    test('details reads follow the metadata provider', () async {
      when(() => shikimoriManga.getMangaDetails(any(), any()))
          .thenAnswer((_) async => (true, MangaDetailsModel.empty()));

      final (bool ok, MangaDetails details) = await mangaFactory.getMangaDetails(
        shikimoriMangaRecord(),
        userWith(metadataService: Service.shikimori),
      );

      expect(ok, isTrue);
      expect(details, isNotNull);
      verify(() => shikimoriManga.getMangaDetails(any(), any())).called(1);
      verifyNever(() => anilistManga.getMangaDetails(any(), any()));
    });

    test('a MAL manga under AniList metadata resolves to the unlinked fallback without anime pivots', () async {
      mappingLookup.probeResult = const MediaLinkCandidate(
        service: Service.anilist,
        nativeId: '30002',
        malId: 105,
        title: 'Kusuriya',
      );

      final (bool ok, MangaDetails details) = await mangaFactory.getMangaDetails(
        malMangaRecord(id: 105),
        userWith(metadataService: Service.anilist),
      );

      expect(ok, isFalse);
      expect(details.mediaListEntry.status, MediaListEntryModel.empty().status);
      expect(mappingLookup.probeCalls, 0, reason: 'manga resolution has no network pivot');
      verifyNever(() => anilistManga.getMangaDetails(any(), any()));
    });

    test('an AniList manga under Shikimori metadata is unlinked, never sent as a Shikimori id', () async {
      final (bool ok, MangaDetails details) = await mangaFactory.getMangaDetails(
        MangaModel.empty().copyWith(id: 30025, idMal: 25),
        userWith(metadataService: Service.shikimori),
      );

      expect(ok, isFalse);
      expect(details, isNotNull);
      verifyNever(() => shikimoriManga.getMangaDetails(any(), any()));
    });

    test('browse reads and covers reach the Shikimori repository', () async {
      when(() => shikimoriManga.getPopularMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Manga>[MangaModel.empty()]));
      when(() => shikimoriManga.getMediaCoverImages(any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => <String>['cover']);

      final (bool ok, List<Manga> mangas) = await mangaFactory.getPopularMangas(
        1,
        userWith(metadataService: Service.shikimori),
      );
      final List<String> covers = await mangaFactory.getMediaCoverImages(
        userWith(metadataService: Service.shikimori),
      );

      expect(ok, isTrue);
      expect(mangas, hasLength(1));
      expect(covers, <String>['cover']);
      verify(() => shikimoriManga.getPopularMangas(1, any(), ignoreCache: false)).called(1);
      verify(() => shikimoriManga.getMediaCoverImages(any(), ignoreCache: false)).called(1);
      verifyNever(() => anilistManga.getPopularMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')));
    });

    test('trending reads follow the metadata provider', () async {
      when(() => anilistManga.getTrendingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Manga>[MangaModel.empty()]));

      final (bool ok, List<Manga> mangas) = await mangaFactory.getTrendingMangas(1, userWith());

      expect(ok, isTrue);
      expect(mangas, hasLength(1));
      verify(() => anilistManga.getTrendingMangas(1, any(), ignoreCache: false)).called(1);
    });

    test('browse lists route to the AniList repository when AniList is the metadata provider', () async {
      when(() => anilistManga.getPopularMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Manga>[MangaModel.empty()]));

      final (bool ok, List<Manga> mangas) = await mangaFactory.getPopularMangas(1, userWith());

      expect(ok, isTrue);
      expect(mangas, hasLength(1));
      verify(() => anilistManga.getPopularMangas(1, any(), ignoreCache: false)).called(1);
    });

    test('kitsu and simkl are explicitly unsupported metadata providers', () async {
      const List<Service> unsupported = <Service>[
        Service.kitsu,
        Service.simkl,
      ];
      expect(MangaRepositoryFactory.supportsMetadataService(Service.anilist), isTrue);
      expect(MangaRepositoryFactory.supportsMetadataService(Service.shikimori), isTrue);

      for (final Service service in unsupported) {
        expect(
          MangaRepositoryFactory.supportsMetadataService(service),
          isFalse,
          reason: '${service.name} has no manga implementation',
        );
        final AnilistUserModel user = userWith(metadataService: service);

        for (final (bool ok, List<Manga> mangas) in <(bool, List<Manga>)>[
          await mangaFactory.getTrendingMangas(1, user),
          await mangaFactory.getPopularMangas(1, user),
          await mangaFactory.getRecentlyCompletedMangas(1, user),
          await mangaFactory.getUpcomingMangas(1, user),
        ]) {
          expect(ok, isFalse, reason: '${service.name} must not look like a successful load');
          expect(mangas, isEmpty);
        }
      }

      verifyNever(() => anilistManga.getTrendingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => anilistManga.getPopularMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(
        () => anilistManga.getRecentlyCompletedMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')),
      );
      verifyNever(() => anilistManga.getUpcomingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')));
    });
  });

  group('Shikimori as the user provider', () {
    ShikimoriUserModel shikimoriAccount({Service metadataService = Service.anilist}) {
      return ShikimoriUserModel(
        id: '23456789',
        name: 'shikimori-tester',
        settings: SettingsModel.empty().copyWith(
          userService: Service.shikimori,
          metadataService: metadataService,
        ),
        avatarImage: '',
        bannerImage: '',
        accessToken: 'stored-access',
        refreshToken: 'stored-refresh',
        accessTokenExpiresAt: '2099-01-01T00:00:00.000',
        profileUrl: '',
      );
    }

    ShikimoriAnimeModel shikimoriRecord() => ShikimoriAnimeModel(
          id: 16001,
          idMal: 16001,
          title: const TitleModel(
            romaji: 'Kokoro Connect',
            english: 'Kokoro Connect',
            nativeTitle: '',
            userPreferred: 'Kokoro Connect',
          ),
          averageScore: 75,
          bannerImage: '',
          countryOfOrigin: 'JP',
          coverImage: '',
          description: '',
          duration: 24,
          endDate: '',
          startDate: '',
          episodes: 13,
          genres: const <String>[],
          format: 'tv',
          isAdult: false,
          popularity: 0,
          meanScore: 75,
          season: 'summer',
          status: 'FINISHED',
          isFavourite: false,
          nextAiringEpisode: AiringEpisodeModel.empty(),
        );

    test('the delete route reaches the AniList repository and the save route stays untouched', () async {
      when(() => anilistAnime.deleteMediaListEntry(any(), any()))
          .thenAnswer((_) async => MediaListEntryModel.empty());

      await animeFactory.deleteMediaListEntry(AnimeModel.empty().copyWith(id: 1), userWith());

      verify(() => anilistAnime.deleteMediaListEntry(any(), any())).called(1);
      verifyNever(() => anilistAnime.updateMediaListEntry(any(), any(), any()));
    });

    test('list entry writes reach the Shikimori repository instead of an empty stub', () async {
      when(() => shikimoriAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) async => MediaListEntryModel.empty());

      await animeFactory.updateMediaListEntry(
        MediaListEntryModel.empty(),
        shikimoriRecord(),
        shikimoriAccount(),
      );

      verify(() => shikimoriAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus'))).called(1);
      verifyNever(() => anilistAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
    });

    test('list entry reads reach the Shikimori repository too', () async {
      when(() => shikimoriAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => MediaListEntryModel.empty());

      final MediaListEntry entry = await animeFactory.getMediaListEntry(shikimoriRecord(), shikimoriAccount());

      expect(entry.status, MediaListEntryModel.empty().status);
      verify(() => shikimoriAnime.getMediaListEntry(any(), any(), ignoreCache: false)).called(1);
      verifyNever(() => anilistAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')));
    });

    test('account reads follow settings.userService', () async {
      when(() => shikimoriUser.getUserWatchingList(any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => <Anime>[AnimeModel.empty()]);
      when(() => shikimoriUser.getUserAnimeLists(any()))
          .thenAnswer((_) async => <String, List<Anime>>{'Watching': <Anime>[AnimeModel.empty()]});
      when(() => shikimoriUser.getUserMangaLists(any()))
          .thenAnswer((_) async => <String, List<Manga>>{'Reading': <Manga>[MangaModel.empty()]});

      final List<Anime> watching = await userFactory.getUserWatchingList(shikimoriAccount());
      final Map<String, List<Anime>> animeLists = await userFactory.getUserAnimeLists(shikimoriAccount());
      final Map<String, List<Manga>> mangaLists = await userFactory.getUserMangaLists(shikimoriAccount());

      expect(watching, hasLength(1));
      expect(animeLists.keys, <String>['Watching']);
      expect(mangaLists.keys, <String>['Reading']);
      verify(() => shikimoriUser.getUserWatchingList(any(), ignoreCache: false)).called(1);
      verify(() => shikimoriUser.getUserAnimeLists(any())).called(1);
      verify(() => shikimoriUser.getUserMangaLists(any())).called(1);
      verifyNever(() => anilistUser.getUserWatchingList(any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => anilistUser.getUserAnimeLists(any()));
    });

    test('an AniList account still routes to the AniList repository', () async {
      when(() => anilistUser.getUserMangaLists(any()))
          .thenAnswer((_) async => <String, List<Manga>>{});

      await userFactory.getUserMangaLists(userWith());

      verify(() => anilistUser.getUserMangaLists(any())).called(1);
      verifyNever(() => shikimoriUser.getUserMangaLists(any()));
    });
  });

  group('cross-provider list entry translation', () {
    ShikimoriAnimeModel shikimoriRecord({int id = 65261, int idMal = 58514}) => ShikimoriAnimeModel(
          id: id,
          idMal: idMal,
          title: const TitleModel(
            romaji: 'Kusuriya no Hitorigoto',
            english: 'The Apothecary Diaries',
            nativeTitle: '',
            userPreferred: 'Kusuriya no Hitorigoto',
          ),
          averageScore: 85,
          bannerImage: '',
          countryOfOrigin: 'JP',
          coverImage: '',
          description: '',
          duration: 24,
          endDate: '',
          startDate: '21/10/2023',
          episodes: 24,
          genres: const <String>[],
          format: 'tv',
          isAdult: false,
          popularity: 0,
          meanScore: 85,
          season: 'fall',
          status: 'releasing',
          isFavourite: false,
          nextAiringEpisode: AiringEpisodeModel.empty(),
        );

    const MediaLinkCandidate anilistCandidate = MediaLinkCandidate(
      service: Service.anilist,
      nativeId: '170942',
      malId: 58514,
      title: 'Kusuriya no Hitorigoto',
      year: 2023,
      format: 'tv',
    );

    test('a metadata-provider record is re-addressed to the user provider before the write', () async {
      mappingLookup.probeResult = anilistCandidate;
      when(() => anilistAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) async => MediaListEntryModel.empty());

      await animeFactory.updateMediaListEntry(
        MediaListEntryModel.empty(),
        shikimoriRecord(),
        userWith(metadataService: Service.shikimori),
      );

      final Anime written = verify(() => anilistAnime.updateMediaListEntry(any(), captureAny(), any(), previousStatus: any(named: 'previousStatus'))).captured.single as Anime;
      expect(written.id, 170942,
          reason: 'the AniList repository must receive the AniList id, never the Shikimori native id');
      expect(written.idMal, 58514);
      expect(mappingLookup.probeCalls, 1, reason: 'the MAL pivot is what translated the id');
      verifyNever(() => shikimoriAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
    });

    test('a metadata-provider record is re-addressed for entry reads too', () async {
      mappingLookup.probeResult = anilistCandidate;
      when(() => anilistAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => MediaListEntryModel.empty());

      await animeFactory.getMediaListEntry(
        shikimoriRecord(),
        userWith(metadataService: Service.shikimori),
      );

      final Anime read = verify(
        () => anilistAnime.getMediaListEntry(captureAny(), any(), ignoreCache: any(named: 'ignoreCache')),
      ).captured.single as Anime;
      expect(read.id, 170942);
      verifyNever(() => shikimoriAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')));
    });

    test('a record already owned by the user provider is passed through untouched', () async {
      final Anime record = AnimeModel.empty().copyWith(id: 170942, idMal: 58514);
      when(() => anilistAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) async => MediaListEntryModel.empty());

      await animeFactory.updateMediaListEntry(
        MediaListEntryModel.empty(),
        record,
        userWith(metadataService: Service.shikimori),
      );

      final Anime written = verify(() => anilistAnime.updateMediaListEntry(any(), captureAny(), any(), previousStatus: any(named: 'previousStatus'))).captured.single as Anime;
      expect(written, same(record), reason: 'the identity path must not re-address or copy the record');
      expect(mappingLookup.probeCalls, 0);
      expect(mappingLookup.searchCalls, 0);
    });

    test('an unverifiable record performs no write at all', () async {
      await expectLater(
        animeFactory.updateMediaListEntry(
          MediaListEntryModel.empty(),
          shikimoriRecord(idMal: 0),
          userWith(metadataService: Service.shikimori),
        ),
        throwsA(isA<MediaLinkUnresolvedException>()),
      );

      verifyNever(() => anilistAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => shikimoriAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
    });

    test('an unverifiable record degrades an entry read to the empty entry', () async {
      final MediaListEntry entry = await animeFactory.getMediaListEntry(
        shikimoriRecord(idMal: 0),
        userWith(metadataService: Service.shikimori),
      );

      expect(entry.status, MediaListEntryModel.empty().status);
      expect(entry.progress, MediaListEntryModel.empty().progress);
      verifyNever(() => anilistAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => shikimoriAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')));
    });
  });

  group('calendar and advanced search follow the metadata provider', () {
    test('the calendar route is not short-circuited for Shikimori', () async {
      when(() => shikimoriAnime.getCalendarReleases(any(), any()))
          .thenAnswer((_) async => <String, List<Anime>>{});

      await animeFactory.getCalendarReleases(1, userWith(metadataService: Service.shikimori));

      verify(() => shikimoriAnime.getCalendarReleases(1, any())).called(1);
      verifyNever(() => anilistAnime.getCalendarReleases(any(), any()));
    });

    test('advanced search and its filters reach the Shikimori repository', () async {
      when(() => shikimoriAnime.getUserAnimeAdvancedSearchFilters(any()))
          .thenAnswer((_) async => <String, (bool, List<String>)>{
                'genres': (true, <String>['Action']),
              });
      when(() => shikimoriAnime.performAnimeAdvancedSearch(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          )).thenAnswer((_) async => <Anime>[AnimeModel.empty()]);

      final AnilistUserModel user = userWith(metadataService: Service.shikimori);
      final Map<String, (bool, List<String>)> filters =
          await animeFactory.getUserAnimeAdvancedSearchFilters(user);
      final List<Anime> results = await animeFactory.performAnimeAdvancedSearch(
        'Frieren',
        <String>['Action'],
        null,
        null,
        null,
        null,
        'Popularity_Desc',
        1,
        user,
      );

      expect(filters['genres']!.$2, <String>['Action']);
      expect(results, hasLength(1));
      verify(() => shikimoriAnime.getUserAnimeAdvancedSearchFilters(any())).called(1);
      verify(() => shikimoriAnime.performAnimeAdvancedSearch(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          )).called(1);
      verifyNever(() => anilistAnime.getUserAnimeAdvancedSearchFilters(any()));
      verifyNever(() => anilistAnime.performAnimeAdvancedSearch(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          ));
    });

    test('manga advanced search and filters reach the Shikimori repository', () async {
      when(() => shikimoriManga.getUserMangaAdvancedSearchFilters(any()))
          .thenAnswer((_) async => <String, (bool, List<String>)>{
                'genres': (true, <String>['Shounen']),
              });
      when(() => shikimoriManga.performMangaAdvancedSearch(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          )).thenAnswer((_) async => <Manga>[MangaModel.empty()]);

      final AnilistUserModel user = userWith(metadataService: Service.shikimori);
      final Map<String, (bool, List<String>)> filters =
          await mangaFactory.getUserMangaAdvancedSearchFilters(user);
      final List<Manga> results = await mangaFactory.performMangaAdvancedSearch(
        'Berserk',
        <String>['Shounen'],
        null,
        null,
        null,
        'Popularity_Desc',
        1,
        user,
      );

      expect(filters['genres']!.$2, <String>['Shounen']);
      expect(results, hasLength(1));
      verify(() => shikimoriManga.getUserMangaAdvancedSearchFilters(any())).called(1);
      verify(() => shikimoriManga.performMangaAdvancedSearch(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          )).called(1);
      verifyNever(() => anilistManga.getUserMangaAdvancedSearchFilters(any()));
    });
  });

  group('MyAnimeList as the user provider (WP #156)', () {
    Anime anilistRecord({int id = 170942, int idMal = 58514}) =>
        AnimeModel.empty().copyWith(id: id, idMal: idMal);

    const MediaLinkCandidate malCandidate = MediaLinkCandidate(
      service: Service.mal,
      nativeId: '58514',
      malId: 58514,
      title: 'Kusuriya no Hitorigoto',
    );

    test('userService=mal with metadataService=anilist splits list ops to MAL and metadata to AniList', () async {
      mappingLookup.probeResult = malCandidate;
      when(() => malAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) async => MediaListEntryModel.empty());
      when(() => malAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => MediaListEntryModel.empty());
      when(() => malUser.getUserAnimeLists(any()))
          .thenAnswer((_) async => <String, List<Anime>>{'Watching': <Anime>[AnimeModel.empty()]});
      when(() => anilistAnime.getTrendingAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Anime>[AnimeModel.empty()]));
      when(() => anilistAnime.getAnimeDetails(any(), any()))
          .thenAnswer((_) async => (true, AnimeDetailsModel.empty()));

      final MalUserModel user = malAccount();
      final Anime record = anilistRecord();

      await animeFactory.updateMediaListEntry(MediaListEntryModel.empty(), record, user);
      await animeFactory.getMediaListEntry(record, user);
      final Map<String, List<Anime>> animeLists = await userFactory.getUserAnimeLists(user);
      await animeFactory.getTrendingAnimes(1, user);
      await animeFactory.getAnimeDetails(record, user);

      expect(animeLists.keys, <String>['Watching']);
      final Anime written =
          verify(() => malAnime.updateMediaListEntry(any(), captureAny(), any(), previousStatus: any(named: 'previousStatus'))).captured.single as Anime;
      expect(written.id, 58514,
          reason: 'the MAL repository must receive the MAL id, never the AniList native id');
      verify(() => malAnime.getMediaListEntry(any(), any(), ignoreCache: false)).called(1);
      verify(() => malUser.getUserAnimeLists(any())).called(1);
      verify(() => anilistAnime.getTrendingAnimes(1, any(), ignoreCache: false)).called(1);
      verify(() => anilistAnime.getAnimeDetails(any(), any())).called(1);
      verifyNever(() => anilistAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => anilistAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => shikimoriAnime.getTrendingAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => shikimoriAnime.getAnimeDetails(any(), any()));
      verifyNever(() => anilistUser.getUserAnimeLists(any()));
      verifyNever(() => shikimoriUser.getUserAnimeLists(any()));
    });

    test('userService=anilist with metadataService=shikimori keeps the pre-MAL split (regression)', () async {
      when(() => anilistAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) async => MediaListEntryModel.empty());
      when(() => anilistAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => MediaListEntryModel.empty());
      when(() => anilistUser.getUserMangaLists(any()))
          .thenAnswer((_) async => <String, List<Manga>>{});
      when(() => shikimoriAnime.getAnimeDetails(any(), any()))
          .thenAnswer((_) async => (true, AnimeDetailsModel.empty()));

      final AnilistUserModel user = userWith(metadataService: Service.shikimori);
      final Anime record = anilistRecord();

      await animeFactory.updateMediaListEntry(MediaListEntryModel.empty(), record, user);
      await animeFactory.getMediaListEntry(record, user);
      await userFactory.getUserMangaLists(user);
      await animeFactory.getAnimeDetails(record, user);

      verify(() => anilistAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus'))).called(1);
      verify(() => anilistAnime.getMediaListEntry(any(), any(), ignoreCache: false)).called(1);
      verify(() => anilistUser.getUserMangaLists(any())).called(1);
      verify(() => shikimoriAnime.getAnimeDetails(any(), any())).called(1);
      verifyNever(() => malAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => malAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => malUser.getUserMangaLists(any()));
    });

    test('userService=mal with metadataService=shikimori splits list ops to MAL and metadata to Shikimori', () async {
      mappingLookup.probeResult = malCandidate;
      when(() => malAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => MediaListEntryModel.empty());
      when(() => malUser.getUserMangaLists(any()))
          .thenAnswer((_) async => <String, List<Manga>>{'Reading': <Manga>[MangaModel.empty()]});
      when(() => shikimoriAnime.getTrendingAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Anime>[AnimeModel.empty()]));

      final MalUserModel user = malAccount(metadataService: Service.shikimori);
      final Anime record = anilistRecord();

      final MediaListEntry entry = await animeFactory.getMediaListEntry(record, user);
      final Map<String, List<Manga>> mangaLists = await userFactory.getUserMangaLists(user);
      await animeFactory.getTrendingAnimes(1, user);

      expect(entry.status, MediaListEntryModel.empty().status);
      expect(mangaLists.keys, <String>['Reading']);
      verify(() => malAnime.getMediaListEntry(any(), any(), ignoreCache: false)).called(1);
      verify(() => malUser.getUserMangaLists(any())).called(1);
      verify(() => shikimoriAnime.getTrendingAnimes(1, any(), ignoreCache: false)).called(1);
      verifyNever(() => shikimoriAnime.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => anilistAnime.getTrendingAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')));
    });

    test('metadataService=mal counts as a metadata provider (WP #166)', () async {
      expect(ProviderCapabilities.isUser(Service.mal), isTrue);
      expect(ProviderCapabilities.isMetadata(Service.mal), isTrue);
      expect(ProviderCapabilities.userProviders, <Service>[Service.anilist, Service.shikimori, Service.mal]);
      expect(ProviderCapabilities.metadataProviders, <Service>[Service.anilist, Service.shikimori, Service.mal]);
      expect(MangaRepositoryFactory.supportsMetadataService(Service.mal), isTrue,
          reason: 'MAL serves manga metadata since WP #166');
      expect(MangaRepositoryFactory.supportsMetadataService(Service.kitsu), isFalse);
      expect(MangaRepositoryFactory.supportsMetadataService(Service.simkl), isFalse);
    });


    test('manga list ops route to MyAnimeList for a MAL account and an AniList record with idMal', () async {
      final MalUserModel user = malAccount();
      final Manga record = MangaModel.empty().copyWith(id: 30025, idMal: 105);
      when(() => malManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')))
          .thenAnswer((_) async => MediaListEntryModel.empty().copyWith(status: 'CURRENT'));
      when(() => malManga.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => MediaListEntryModel.empty());
      when(() => malManga.deleteMediaListEntry(any(), any()))
          .thenAnswer((_) async => MediaListEntryModel.empty());

      await mangaFactory.updateMediaListEntry(
        MediaListEntryModel.empty().copyWith(status: 'Current'),
        record,
        user,
        previousStatus: 'PAUSED',
      );
      await mangaFactory.getMediaListEntry(record, user, ignoreCache: true);
      await mangaFactory.deleteMediaListEntry(record, user);

      verify(() => malManga.updateMediaListEntry(
            any(),
            any(),
            user,
            previousStatus: 'PAUSED',
          )).called(1);
      verify(() => malManga.getMediaListEntry(record, user, ignoreCache: true)).called(1);
      verify(() => malManga.deleteMediaListEntry(record, user)).called(1);
      verifyNever(() => anilistManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => shikimoriManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => anilistManga.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')));
    });

    test('a MAL manga record without any MAL id is refused before writing, deleting or reading', () async {
      final MalUserModel user = malAccount();
      final Manga record = MangaModel.empty().copyWith(id: 30025, idMal: 0);

      await expectLater(
        mangaFactory.updateMediaListEntry(MediaListEntryModel.empty(), record, user),
        throwsA(isA<MediaLinkUnresolvedException>()),
      );
      await expectLater(
        mangaFactory.deleteMediaListEntry(record, user),
        throwsA(isA<MediaLinkUnresolvedException>()),
      );
      final MediaListEntry read = await mangaFactory.getMediaListEntry(record, user);
      expect(MediaListEntryModel.isNoStatus(read.status), isTrue);
      verifyNever(() => malManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => malManga.deleteMediaListEntry(any(), any()));
      verifyNever(() => malManga.getMediaListEntry(any(), any(), ignoreCache: any(named: 'ignoreCache')));
    });

    test('anime delete routes to MyAnimeList for a MAL account', () async {
      final MalUserModel user = malAccount();
      final Anime record = anilistRecord();
      final MediaLinkCandidate candidate = malCandidate;
      mappingLookup.probeResult = candidate;
      when(() => malAnime.deleteMediaListEntry(any(), any()))
          .thenAnswer((_) async => MediaListEntryModel.empty());

      await animeFactory.deleteMediaListEntry(record, user);

      final Anime deleted = verify(() => malAnime.deleteMediaListEntry(captureAny(), user)).captured.single as Anime;
      expect(deleted.id, 58514);
      verifyNever(() => anilistAnime.deleteMediaListEntry(any(), any()));
      verifyNever(() => shikimoriAnime.deleteMediaListEntry(any(), any()));
    });

    test('removeUser dispatches a MyAnimeList account to the MAL repository', () async {
      when(() => malUser.removeUser(any())).thenAnswer((_) async {});
      final MalUserModel user = malAccount();

      await userFactory.removeUser(user);

      verify(() => malUser.removeUser(user)).called(1);
      verifyNever(() => anilistUser.removeUser(any()));
      verifyNever(() => shikimoriUser.removeUser(any()));
    });
  });

  group('MyAnimeList as the metadata provider (WP #166)', () {
    Anime malRecord({int id = 58514}) => AnimeModel.empty().copyWith(id: id, idMal: id);

    test('every anime browse read, the calendar and the covers reach the MyAnimeList repository', () async {
      when(() => malAnime.getRecentlyReleasedAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Anime>[AnimeModel.empty()]));
      when(() => malAnime.getTrendingAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Anime>[AnimeModel.empty()]));
      when(() => malAnime.getPopularAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Anime>[AnimeModel.empty()]));
      when(() => malAnime.getRecentlyCompletedAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Anime>[AnimeModel.empty()]));
      when(() => malAnime.getUpcomingAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Anime>[AnimeModel.empty()]));
      when(() => malAnime.getCalendarReleases(any(), any()))
          .thenAnswer((_) async => <String, List<Anime>>{'monday': <Anime>[AnimeModel.empty()]});
      when(() => malAnime.getMediaCoverImages(any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => <String>['mal-cover']);

      final MalUserModel user = malAccount(metadataService: Service.mal);
      final (bool trendingOk, List<Anime> trending) = await animeFactory.getTrendingAnimes(1, user);
      final (bool releasedOk, List<Anime> released) = await animeFactory.getRecentlyReleasedAnimes(1, user);
      final (bool popularOk, List<Anime> popular) = await animeFactory.getPopularAnimes(1, user);
      final (bool completedOk, List<Anime> completed) = await animeFactory.getRecentlyCompletedAnimes(1, user);
      final (bool upcomingOk, List<Anime> upcoming) = await animeFactory.getUpcomingAnimes(1, user);
      final Map<String, List<Anime>> calendar = await animeFactory.getCalendarReleases(1, user);
      final List<String> covers = await animeFactory.getMediaCoverImages(user);

      // The whole point of the routing: MAL answers, it is never an empty default.
      expect(<bool>[trendingOk, releasedOk, popularOk, completedOk, upcomingOk], everyElement(isTrue));
      expect(<List<Anime>>[trending, released, popular, completed, upcoming], everyElement(hasLength(1)));
      expect(calendar.keys, <String>['monday']);
      expect(covers, <String>['mal-cover']);

      verify(() => malAnime.getTrendingAnimes(1, any(), ignoreCache: false)).called(1);
      verify(() => malAnime.getRecentlyReleasedAnimes(1, any(), ignoreCache: false)).called(1);
      verify(() => malAnime.getPopularAnimes(1, any(), ignoreCache: false)).called(1);
      verify(() => malAnime.getRecentlyCompletedAnimes(1, any(), ignoreCache: false)).called(1);
      verify(() => malAnime.getUpcomingAnimes(1, any(), ignoreCache: false)).called(1);
      verify(() => malAnime.getCalendarReleases(1, any())).called(1);
      verify(() => malAnime.getMediaCoverImages(any(), ignoreCache: false)).called(1);
      verifyNever(() => shikimoriAnime.getTrendingAnimes(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => shikimoriAnime.getCalendarReleases(any(), any()));
      verifyNever(() => anilistAnime.getMediaCoverImages(any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => shikimoriAnime.getMediaCoverImages(any(), ignoreCache: any(named: 'ignoreCache')));
    });

    test('anime details, filters and advanced search reach the MyAnimeList repository', () async {
      when(() => malAnime.getAnimeDetails(any(), any()))
          .thenAnswer((_) async => (true, AnimeDetailsModel.empty()));
      when(() => malAnime.getUserAnimeAdvancedSearchFilters(any()))
          .thenAnswer((_) async => <String, (bool, List<String>)>{
                'genres': (true, <String>['Action']),
              });
      when(() => malAnime.performAnimeAdvancedSearch(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          )).thenAnswer((_) async => <Anime>[AnimeModel.empty()]);

      final MalUserModel user = malAccount(metadataService: Service.mal);
      final (bool ok, AnimeDetails details) = await animeFactory.getAnimeDetails(malRecord(), user);
      final Map<String, (bool, List<String>)> filters = await animeFactory.getUserAnimeAdvancedSearchFilters(user);
      final List<Anime> results = await animeFactory.performAnimeAdvancedSearch(
        'Frieren',
        <String>['Action'],
        null,
        null,
        null,
        null,
        'Score_Desc',
        1,
        user,
      );

      expect(ok, isTrue);
      expect(details, isNotNull);
      expect(filters['genres']!.$2, <String>['Action']);
      expect(results, hasLength(1));
      verify(() => malAnime.getAnimeDetails(any(), any())).called(1);
      verify(() => malAnime.getUserAnimeAdvancedSearchFilters(any())).called(1);
      verify(() => malAnime.performAnimeAdvancedSearch(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          )).called(1);
      verifyNever(() => anilistAnime.getAnimeDetails(any(), any()));
      verifyNever(() => shikimoriAnime.getAnimeDetails(any(), any()));
      verifyNever(() => anilistAnime.getUserAnimeAdvancedSearchFilters(any()));
      verifyNever(() => shikimoriAnime.getUserAnimeAdvancedSearchFilters(any()));
    });

    test('the details service parameter routes to MyAnimeList even when AniList is the metadata provider', () async {
      // The details cubit forwards MediaIdService.detailsSource's `service`, so the
      // branch has to honour Service.mal and not only settings.metadataService.
      when(() => malAnime.getAnimeDetails(any(), any()))
          .thenAnswer((_) async => (true, AnimeDetailsModel.empty()));

      final (bool ok, AnimeDetails details) = await animeFactory.getAnimeDetails(
        malRecord(),
        userWith(metadataService: Service.anilist),
        service: Service.mal,
      );

      expect(ok, isTrue);
      expect(details, isNotNull);
      verify(() => malAnime.getAnimeDetails(any(), any())).called(1);
      verifyNever(() => anilistAnime.getAnimeDetails(any(), any()));
      verifyNever(() => shikimoriAnime.getAnimeDetails(any(), any()));
    });

    test('every manga metadata read reaches the MyAnimeList repository', () async {
      when(() => malManga.getTrendingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Manga>[MangaModel.empty()]));
      when(() => malManga.getPopularMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Manga>[MangaModel.empty()]));
      when(() => malManga.getRecentlyCompletedMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Manga>[MangaModel.empty()]));
      when(() => malManga.getUpcomingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => (true, <Manga>[MangaModel.empty()]));
      when(() => malManga.getMangaDetails(any(), any()))
          .thenAnswer((_) async => (true, MangaDetailsModel.empty()));
      when(() => malManga.getUserMangaAdvancedSearchFilters(any()))
          .thenAnswer((_) async => <String, (bool, List<String>)>{
                'genres': (true, <String>['Shounen']),
              });
      when(() => malManga.performMangaAdvancedSearch(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          )).thenAnswer((_) async => <Manga>[MangaModel.empty()]);
      when(() => malManga.getMediaCoverImages(any(), ignoreCache: any(named: 'ignoreCache')))
          .thenAnswer((_) async => <String>['mal-manga-cover']);

      final MalUserModel user = malAccount(metadataService: Service.mal);
      final (bool trendingOk, List<Manga> trending) = await mangaFactory.getTrendingMangas(1, user);
      final (bool popularOk, List<Manga> popular) = await mangaFactory.getPopularMangas(1, user);
      final (bool completedOk, List<Manga> completed) = await mangaFactory.getRecentlyCompletedMangas(1, user);
      final (bool upcomingOk, List<Manga> upcoming) = await mangaFactory.getUpcomingMangas(1, user);
      final (bool detailsOk, MangaDetails details) = await mangaFactory.getMangaDetails(malMangaRecord(), user);
      final Map<String, (bool, List<String>)> filters = await mangaFactory.getUserMangaAdvancedSearchFilters(user);
      final List<Manga> results = await mangaFactory.performMangaAdvancedSearch(
        'Berserk',
        <String>['Shounen'],
        null,
        null,
        null,
        'Score_Desc',
        1,
        user,
      );
      final List<String> covers = await mangaFactory.getMediaCoverImages(user);

      expect(<bool>[trendingOk, popularOk, completedOk, upcomingOk, detailsOk], everyElement(isTrue));
      expect(<List<Manga>>[trending, popular, completed, upcoming], everyElement(hasLength(1)));
      expect(details, isNotNull);
      expect(filters['genres']!.$2, <String>['Shounen']);
      expect(results, hasLength(1));
      expect(covers, <String>['mal-manga-cover']);

      verify(() => malManga.getTrendingMangas(1, any(), ignoreCache: false)).called(1);
      verify(() => malManga.getPopularMangas(1, any(), ignoreCache: false)).called(1);
      verify(() => malManga.getRecentlyCompletedMangas(1, any(), ignoreCache: false)).called(1);
      verify(() => malManga.getUpcomingMangas(1, any(), ignoreCache: false)).called(1);
      verify(() => malManga.getMangaDetails(any(), any())).called(1);
      verify(() => malManga.getUserMangaAdvancedSearchFilters(any())).called(1);
      verify(() => malManga.performMangaAdvancedSearch(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          )).called(1);
      verify(() => malManga.getMediaCoverImages(any(), ignoreCache: false)).called(1);
      verifyNever(() => shikimoriManga.getTrendingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => anilistManga.getTrendingMangas(any(), any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => shikimoriManga.getMangaDetails(any(), any()));
      verifyNever(() => anilistManga.getMangaDetails(any(), any()));
      verifyNever(() => shikimoriManga.getMediaCoverImages(any(), ignoreCache: any(named: 'ignoreCache')));
      verifyNever(() => anilistManga.getMediaCoverImages(any(), ignoreCache: any(named: 'ignoreCache')));
    });

    test('the details service parameter routes manga details to MyAnimeList too', () async {
      when(() => malManga.getMangaDetails(any(), any()))
          .thenAnswer((_) async => (true, MangaDetailsModel.empty()));

      final (bool ok, MangaDetails details) = await mangaFactory.getMangaDetails(
        malMangaRecord(),
        userWith(metadataService: Service.anilist),
        service: Service.mal,
      );

      expect(ok, isTrue);
      expect(details, isNotNull);
      verify(() => malManga.getMangaDetails(any(), any())).called(1);
      verifyNever(() => anilistManga.getMangaDetails(any(), any()));
      verifyNever(() => shikimoriManga.getMangaDetails(any(), any()));
    });
  });

  group('non-positive list ids are refused', () {
    test('anime save and delete refuse 0 and -1 without sending anything', () async {
      for (final int id in <int>[0, -1]) {
        final Anime record = AnimeModel.empty().copyWith(id: id);
        await expectLater(
          animeFactory.updateMediaListEntry(
            MediaListEntryModel.empty().copyWith(status: 'Current'),
            record,
            userWith(),
          ),
          throwsA(isA<MediaLinkUnresolvedException>()),
        );
        await expectLater(
          animeFactory.deleteMediaListEntry(record, userWith()),
          throwsA(isA<MediaLinkUnresolvedException>()),
        );
      }
      verifyNever(() => anilistAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => anilistAnime.deleteMediaListEntry(any(), any()));
      verifyNever(() => shikimoriAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => shikimoriAnime.deleteMediaListEntry(any(), any()));
      verifyNever(() => malAnime.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => malAnime.deleteMediaListEntry(any(), any()));
    });

    test('manga save and delete refuse 0 and -1 without sending anything', () async {
      for (final int id in <int>[0, -1]) {
        final Manga record = MangaModel.empty().copyWith(id: id);
        await expectLater(
          mangaFactory.updateMediaListEntry(
            MediaListEntryModel.empty().copyWith(status: 'Current'),
            record,
            userWith(),
          ),
          throwsA(isA<MediaLinkUnresolvedException>()),
        );
        await expectLater(
          mangaFactory.deleteMediaListEntry(record, userWith()),
          throwsA(isA<MediaLinkUnresolvedException>()),
        );
      }
      verifyNever(() => anilistManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => anilistManga.deleteMediaListEntry(any(), any()));
      verifyNever(() => shikimoriManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => shikimoriManga.deleteMediaListEntry(any(), any()));
      verifyNever(() => malManga.updateMediaListEntry(any(), any(), any(), previousStatus: any(named: 'previousStatus')));
      verifyNever(() => malManga.deleteMediaListEntry(any(), any()));
    });
  });
}
