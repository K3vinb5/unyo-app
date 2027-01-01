import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';

import 'package:unyo/core/di/locator.dart' show sl;
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/services/extensions/extension_choice_keys.dart';
import 'package:unyo/core/services/media/media_id_service.dart';
import 'package:unyo/core/services/media/media_link_candidate.dart';
import 'package:unyo/data/models/mal/media/mal_anime_model.dart';
import 'package:unyo/data/models/mal/media/mal_manga_model.dart';
import 'package:unyo/data/models/shikimori/media/shikimori_anime_model.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/media/airing_episode.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/media_id_cache.dart';

class _NoNetworkLookup implements MediaMappingLookup {
  int calls = 0;

  @override
  Future<MediaLinkCandidate?> lookupByMalId(Service target, int malId) async {
    calls++;
    return null;
  }

  @override
  Future<List<MediaLinkCandidate>> searchCandidates(
    Service target,
    String title,
  ) async {
    calls++;
    return const <MediaLinkCandidate>[];
  }
}

void main() {
  setUp(() async {
    await sl.reset();
    sl.registerSingleton<Logger>(Logger(level: Level.off));
  });

  const TitleModel title = TitleModel(
    romaji: 'x',
    english: '',
    nativeTitle: '',
    userPreferred: 'x',
  );
  const ExtensionModel extA = ExtensionModel(
    name: 'A',
    pkg: 'a.pkg',
    apk: 'a.apk',
    icon: '',
    lang: 'en',
    version: '1',
    nsfw: 0,
    type: 'aniyomi',
    repositoryUrl: '',
  );
  const ExtensionModel extB = ExtensionModel(
    name: 'B',
    pkg: 'b.pkg',
    apk: 'b.apk',
    icon: '',
    lang: 'en',
    version: '1',
    nsfw: 0,
    type: 'aniyomi',
    repositoryUrl: '',
  );

  MalAnimeModel malAnime(int id) => MalAnimeModel(
    id: id,
    idMal: id,
    title: title,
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
    status: 'FINISHED',
    isFavourite: false,
    nextAiringEpisode: AiringEpisodeModel.empty(),
  );

  MalMangaModel malManga(int id) => MalMangaModel(
    id: id,
    idMal: id,
    title: title,
    averageScore: 0,
    bannerImage: '',
    chapters: 0,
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

  User user({
    required Service userService,
    Service metadataService = Service.mal,
  }) => UserModel.empty().copyWith(
    settings: SettingsModel.empty().copyWith(
      userService: userService,
      metadataService: metadataService,
    ),
  );

  test('MAL manga 21 does not replace the choice of anime 21', () {
    final Map<String, Extension> saved = <String, Extension>{
      ExtensionChoiceKeys.keyFor(provenance: Service.mal, manga: false, id: 21):
          extA,
    };
    final SettingsModel settings = SettingsModel.empty().copyWith(
      mediaExtensionConfigs: saved,
    );
    final MalMangaModel manga = malManga(21);

    expect(
      ExtensionChoiceKeys.keyFor(provenance: Service.mal, manga: true, id: 21),
      'mal:manga:21',
    );
    // The manga record reads its own key (absent), never the anime one.
    expect(
      ExtensionChoiceKeys.readManga(
        settings: settings,
        manga: manga,
        loggedUser: user(userService: Service.mal),
      ),
      isNull,
    );
    saved[ExtensionChoiceKeys.keyFor(
          provenance: Service.mal,
          manga: true,
          id: 21,
        )] =
        extB;
    expect(
      saved['mal:anime:21'],
      same(extA),
      reason: 'the anime choice must not be overwritten',
    );
    expect(
      ExtensionChoiceKeys.readManga(
        settings: settings,
        manga: manga,
        loggedUser: user(userService: Service.mal),
      ),
      same(extB),
    );
  });

  test(
    'an old Shikimori bare key still resolves for the account\'s own provider',
    () async {
      final SettingsModel settings = SettingsModel.empty().copyWith(
        mediaExtensionConfigs: <String, Extension>{'30002': extA},
      );
      final ShikimoriAnimeModel shikimori = ShikimoriAnimeModel(
        id: 30002,
        idMal: 58514,
        title: title,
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
        status: 'FINISHED',
        isFavourite: false,
        nextAiringEpisode: AiringEpisodeModel.empty(),
      );

      expect(
        await ExtensionChoiceKeys.readAnime(
          settings: settings,
          anime: shikimori,
          loggedUser: user(
            userService: Service.shikimori,
            metadataService: Service.shikimori,
          ),
          mediaIdService: MediaIdService(cache: InMemoryMediaIdCache()),
        ),
        same(extA),
        reason:
            'legacy bare keys are kept and resolve when the record comes from the account provider',
      );
      // For an account of another provider the same bare key is not trusted.
      expect(
        await ExtensionChoiceKeys.readAnime(
          settings: settings,
          anime: shikimori,
          loggedUser: user(
            userService: Service.mal,
            metadataService: Service.shikimori,
          ),
          mediaIdService: MediaIdService(cache: InMemoryMediaIdCache()),
        ),
        isNull,
      );
    },
  );

  test(
    'a choice made on AniList metadata is found after switching to MAL when the mapping is cached',
    () async {
      final InMemoryMediaIdCache cache = InMemoryMediaIdCache();
      await cache.put(
        const IdMapping(
          service: Service.mal,
          nativeId: '58514',
          malId: 58514,
          state: IdMappingState.authoritative,
          source: IdMappingSource.providerField,
        ),
      );
      await cache.put(
        const IdMapping(
          service: Service.anilist,
          nativeId: '170942',
          malId: 58514,
          state: IdMappingState.authoritative,
          source: IdMappingSource.providerField,
        ),
      );
      final _NoNetworkLookup lookup = _NoNetworkLookup();
      final MediaIdService mediaIdService = MediaIdService(
        cache: cache,
        mappingLookup: lookup,
      );
      final SettingsModel settings = SettingsModel.empty().copyWith(
        mediaExtensionConfigs: <String, Extension>{'170942': extA},
      );

      final Extension? found = await ExtensionChoiceKeys.readAnime(
        settings: settings,
        anime: malAnime(58514),
        loggedUser: user(
          userService: Service.anilist,
          metadataService: Service.mal,
        ),
        mediaIdService: mediaIdService,
      );

      expect(
        found,
        same(extA),
        reason:
            'the AniList bare key is found through the cached MAL<->AniList mapping',
      );
      expect(
        lookup.calls,
        0,
        reason: 'reading extension choices must never make a network request',
      );
    },
  );

  test('choose on AniList metadata, change on MAL metadata, switch back -> the changed choice', () async {
    final InMemoryMediaIdCache cache = InMemoryMediaIdCache();
    await cache.put(const IdMapping(
      service: Service.mal,
      nativeId: '58514',
      malId: 58514,
      state: IdMappingState.authoritative,
      source: IdMappingSource.providerField,
    ));
    await cache.put(const IdMapping(
      service: Service.anilist,
      nativeId: '170942',
      malId: 58514,
      state: IdMappingState.authoritative,
      source: IdMappingSource.providerField,
    ));
    final MediaIdService mediaIdService = MediaIdService(cache: cache);
    final User anilistUser = user(userService: Service.anilist, metadataService: Service.anilist);
    final User malMetadataUser = user(userService: Service.anilist, metadataService: Service.mal);
    final Map<String, Extension> saved = <String, Extension>{};

    // Choose extA while on AniList metadata (AniList record id 170942).
    final Anime anilistRecord = AnimeModel.empty().copyWith(id: 170942, idMal: 58514);
    for (final String key in await ExtensionChoiceKeys.writeKeysAnime(
      anime: anilistRecord,
      loggedUser: anilistUser,
      mediaIdService: mediaIdService,
    )) {
      saved[key] = extA;
    }
    expect(saved['170942'], same(extA));

    // Switch to MAL metadata (MAL record id 58514): the old choice is found via
    // the cached user-provider mapping, then changed to extB.
    final MalAnimeModel malRecord = malAnime(58514);
    expect(
      await ExtensionChoiceKeys.readAnime(
        settings: SettingsModel.empty().copyWith(mediaExtensionConfigs: saved),
        anime: malRecord,
        loggedUser: malMetadataUser,
        mediaIdService: mediaIdService,
      ),
      same(extA),
    );
    final List<String> malKeys = await ExtensionChoiceKeys.writeKeysAnime(
      anime: malRecord,
      loggedUser: malMetadataUser,
      mediaIdService: mediaIdService,
    );
    expect(malKeys, containsAll(<String>['mal:anime:58514', '170942']));
    for (final String key in malKeys) {
      saved[key] = extB;
    }

    // Back on AniList metadata: reading prefers the user-provider key, so the
    // changed choice wins over the record key.
    expect(
      await ExtensionChoiceKeys.readAnime(
        settings: SettingsModel.empty().copyWith(mediaExtensionConfigs: saved),
        anime: anilistRecord,
        loggedUser: anilistUser,
        mediaIdService: mediaIdService,
      ),
      same(extB),
      reason: 'the change made on MAL metadata must win after switching back',
    );
  });

}
