// Internal dependencies
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/data/models/anilist/media/anilist_anime_model.dart';
import 'package:unyo/data/models/anilist/media/anilist_manga_model.dart';
import 'package:unyo/data/models/mal/media/mal_anime_model.dart';
import 'package:unyo/data/models/mal/media/mal_manga_model.dart';
import 'package:unyo/data/models/shikimori/media/shikimori_anime_model.dart';
import 'package:unyo/data/models/shikimori/media/shikimori_manga_model.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/manga.dart';

/// Which provider produced a media record.
///
/// Details routing must key on this (the record's provenance), never on the
/// `metadataService` setting: a Shikimori-sourced record rendered while AniList
/// is configured still has a Shikimori native id, and sending it as an
/// AniList id silently fetches the wrong entry.
///
/// Same style as the existing `case AnilistUserModel` switches in the cubits —
/// the provider-specific models carry the provenance, so no domain entity
/// fields are added.
class MediaProvenance {
  const MediaProvenance._();

  static Service ofAnime(Anime anime) {
    switch (anime) {
      case ShikimoriAnimeModel _:
        return Service.shikimori;
      case MalAnimeModel _:
        return Service.mal;
      default:
        // AnilistAnimeModel and the plain domain AnimeModel (built by the AniList
        // repositories) are both AniList-sourced.
        return Service.anilist;
    }
  }

  static Service ofManga(Manga manga) {
    switch (manga) {
      case ShikimoriMangaModel _:
        return Service.shikimori;
      case MalMangaModel _:
        return Service.mal;
      default:
        return Service.anilist;
    }
  }
}

/// AniZip lookup key for a record.
///
/// The MAL pivot is preferred whenever the record publishes one; the AniList id
/// is only ever sent for AniList-sourced records.
class AniZipLookupIds {
  final int malId;
  final int anilistId;

  const AniZipLookupIds.mal(this.malId) : anilistId = -1;

  const AniZipLookupIds.anilist(this.anilistId) : malId = -1;

  /// Null means "nothing we can address": the caller renders the data it
  /// already has instead of querying AniZip with a foreign id.
  static AniZipLookupIds? forAnime(Anime anime) {
    if (anime.idMal != 0) return AniZipLookupIds.mal(anime.idMal);
    if (MediaProvenance.ofAnime(anime) == Service.anilist) return AniZipLookupIds.anilist(anime.id);
    return null;
  }
}

/// Field-level helpers that cross provider boundaries without changing the
/// record's type (and therefore without losing its provenance).
class MediaFields {
  const MediaFields._();

  /// The same record re-addressed to another provider's native id. Only the id
  /// changes: the entity type stays, because the record is still the one the
  /// user opened.
  static Anime withNativeId(Anime anime, int nativeId) {
    if (anime is AnimeModel) return anime.copyWith(id: nativeId);
    if (anime is ShikimoriAnimeModel) return anime.copyWith(id: nativeId);
    if (anime is AnilistAnimeModel) return anime.copyWith(id: nativeId);
    if (anime is MalAnimeModel) return anime.copyWith(id: nativeId);
    return anime;
  }

  /// Manga counterpart of [withNativeId].
  static Manga withNativeIdManga(Manga manga, int nativeId) {
    if (manga is MangaModel) return manga.copyWith(id: nativeId);
    if (manga is ShikimoriMangaModel) return manga.copyWith(id: nativeId);
    if (manga is AnilistMangaModel) return manga.copyWith(id: nativeId);
    if (manga is MalMangaModel) return manga.copyWith(id: nativeId);
    return manga;
  }

  /// Title used by the heuristic title-search stage of the MAL-pivot chain.
  static String searchTitle(Anime anime) =>
      anime.title.userPreferred.isNotEmpty ? anime.title.userPreferred : anime.title.romaji;

  /// Title used by the heuristic title-search stage for manga.
  static String searchTitleManga(Manga manga) =>
      manga.title.userPreferred.isNotEmpty ? manga.title.userPreferred : manga.title.romaji;
}
