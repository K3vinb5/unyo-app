// External dependencies
import 'package:collection/collection.dart';

/// MyAnimeList static vocabularies for the advanced-search filters (WP #166).
///
/// MAL has no genre dictionary endpoint on v2 and its filter values are fixed
/// enums, so — unlike Shikimori, which fetches `genres(entryType:)` — these are
/// constants.
///
/// The filter values are **Jikan v4's**, not MAL v2's: since the amended SPEC
/// §2 the advanced search runs on the Jikan v4 API (`config.jikanBaseEndpoint`
/// — Tenrai by default, a self-hosted Jikan compatible) at `/anime|manga`,
/// because MAL's `/anime` and `/manga` accept only a required `q` plus paging
/// and silently ignore every other filter. Only the axes it actually filters
/// are exposed (`type`, `status`, `genres`, `order_by` + `sort`); a value it
/// does not define is never sent.
///
/// Sources:
/// * genre ids/names: `/v4/genres/anime` and `/v4/genres/manga` (Tenrai/Jikan).
///   The two tables are separate because MAL numbers some genres differently
///   in each space (manga Seinen 41, Josei 42, Suspense 45; anime 42, 43, 41).
/// * filter enums: `app/Enums/*Enum.php` of the Jikan reference implementation
///   (`AnimeStatusEnum`, `MangaStatusEnum`, `AnimeTypeEnum`, `MangaTypeEnum`,
///   `AnimeOrderByEnum`/`MangaOrderByEnum`, `SortDirection`), i.e. the exact
///   values its validator accepts.
/// * ranking types: the `ranking_type` table of `/anime/ranking` and
///   `/manga/ranking` (v2; probed live — `publishing`/`upcoming` are NOT
///   valid manga ranking types).
abstract final class MalMetadataVocabularies {
  // ---------------------------------------------------------------- genres

  /// Anime genre **name** → MAL genre id, taken from `/v4/genres/anime`
  /// (Jikan/Tenrai). Anime and manga do **not** share one table: MAL numbers
  /// some genres differently per space (Seinen is 42 in anime but 41 in manga,
  /// Josei 43 vs 42, Suspense 41 vs 45).
  static const Map<String, int> animeGenreIdsByName = <String, int>{
    'Action': 1,
    'Adventure': 2,
    'Racing': 3,
    'Comedy': 4,
    'Avant Garde': 5,
    'Mythology': 6,
    'Mystery': 7,
    'Drama': 8,
    'Ecchi': 9,
    'Fantasy': 10,
    'Strategy Game': 11,
    'Hentai': 12,
    'Historical': 13,
    'Horror': 14,
    'Kids': 15,
    'Martial Arts': 17,
    'Mecha': 18,
    'Music': 19,
    'Parody': 20,
    'Samurai': 21,
    'Romance': 22,
    'School': 23,
    'Sci-Fi': 24,
    'Shoujo': 25,
    'Girls Love': 26,
    'Shounen': 27,
    'Boys Love': 28,
    'Space': 29,
    'Sports': 30,
    'Super Power': 31,
    'Vampire': 32,
    'Harem': 35,
    'Slice of Life': 36,
    'Supernatural': 37,
    'Military': 38,
    'Detective': 39,
    'Psychological': 40,
    'Suspense': 41,
    'Seinen': 42,
    'Josei': 43,
    'Award Winning': 46,
    'Gourmet': 47,
    'Workplace': 48,
    'Erotica': 49,
    'Adult Cast': 50,
    'Anthropomorphic': 51,
    'CGDCT': 52,
    'Childcare': 53,
    'Combat Sports': 54,
    'Delinquents': 55,
    'Educational': 56,
    'Gag Humor': 57,
    'Gore': 58,
    'High Stakes Game': 59,
    'Idols (Female)': 60,
    'Idols (Male)': 61,
    'Isekai': 62,
    'Iyashikei': 63,
    'Love Polygon': 64,
    'Magical Sex Shift': 65,
    'Mahou Shoujo': 66,
    'Medical': 67,
    'Organized Crime': 68,
    'Otaku Culture': 69,
    'Performing Arts': 70,
    'Pets': 71,
    'Reincarnation': 72,
    'Reverse Harem': 73,
    'Love Status Quo': 74,
    'Showbiz': 75,
    'Survival': 76,
    'Team Sports': 77,
    'Time Travel': 78,
    'Video Game': 79,
    'Visual Arts': 80,
    'Crossdressing': 81,
    'Urban Fantasy': 82,
    'Villainess': 83,
  };

  /// Manga genre **name** → MAL genre id, taken from `/v4/genres/manga`.
  /// Kept separate from [animeGenreIdsByName] because MAL's manga numbering
  /// differs (see the table above).
  static const Map<String, int> mangaGenreIdsByName = <String, int>{
    'Action': 1,
    'Adventure': 2,
    'Racing': 3,
    'Comedy': 4,
    'Avant Garde': 5,
    'Mythology': 6,
    'Mystery': 7,
    'Drama': 8,
    'Ecchi': 9,
    'Fantasy': 10,
    'Strategy Game': 11,
    'Hentai': 12,
    'Historical': 13,
    'Horror': 14,
    'Kids': 15,
    'Martial Arts': 17,
    'Mecha': 18,
    'Music': 19,
    'Parody': 20,
    'Samurai': 21,
    'Romance': 22,
    'School': 23,
    'Sci-Fi': 24,
    'Shoujo': 25,
    'Girls Love': 26,
    'Shounen': 27,
    'Boys Love': 28,
    'Space': 29,
    'Sports': 30,
    'Super Power': 31,
    'Vampire': 32,
    'Harem': 35,
    'Slice of Life': 36,
    'Supernatural': 37,
    'Military': 38,
    'Detective': 39,
    'Psychological': 40,
    'Seinen': 41,
    'Josei': 42,
    'Crossdressing': 44,
    'Suspense': 45,
    'Award Winning': 46,
    'Gourmet': 47,
    'Workplace': 48,
    'Erotica': 49,
    'Adult Cast': 50,
    'Anthropomorphic': 51,
    'CGDCT': 52,
    'Childcare': 53,
    'Combat Sports': 54,
    'Delinquents': 55,
    'Educational': 56,
    'Gag Humor': 57,
    'Gore': 58,
    'High Stakes Game': 59,
    'Idols (Female)': 60,
    'Idols (Male)': 61,
    'Isekai': 62,
    'Iyashikei': 63,
    'Love Polygon': 64,
    'Magical Sex Shift': 65,
    'Mahou Shoujo': 66,
    'Medical': 67,
    'Memoir': 68,
    'Organized Crime': 69,
    'Otaku Culture': 70,
    'Performing Arts': 71,
    'Pets': 72,
    'Reincarnation': 73,
    'Reverse Harem': 74,
    'Love Status Quo': 75,
    'Showbiz': 76,
    'Survival': 77,
    'Team Sports': 78,
    'Time Travel': 79,
    'Video Game': 80,
    'Villainess': 81,
    'Visual Arts': 82,
    'Urban Fantasy': 83,
  };

  /// Genre labels for the dropdown, sorted by name.
  static List<String> get animeGenreNames =>
      animeGenreIdsByName.keys.toList()..sort();

  static List<String> get mangaGenreNames =>
      mangaGenreIdsByName.keys.toList()..sort();

  /// Labels → the comma-joined id list Jikan's `genres=` accepts, or `null` when
  /// nothing matches (an empty filter means "do not filter").
  static String? genreIdsFor(List<String> labels, {required bool manga}) {
    final Map<String, int> table = manga
        ? mangaGenreIdsByName
        : animeGenreIdsByName;
    final List<int> ids = <int>[];
    for (final String label in labels) {
      final int? id =
          table[label.trim()] ??
          table.entries
              .where(
                (MapEntry<String, int> entry) =>
                    entry.key.toLowerCase() == label.trim().toLowerCase(),
              )
              .map((MapEntry<String, int> entry) => entry.value)
              .firstOrNull;
      if (id != null && !ids.contains(id)) ids.add(id);
    }
    if (ids.isEmpty) return null;
    return ids.join(',');
  }

  // ------------------------------------------------------- filters (Jikan)

  /// UI label → `type=` value on Jikan `/v4/anime`.
  ///
  /// Human labels the search UI renders → wire values. Keeping the label and the
  /// value apart means the screens never send a display string to the API.
  static const Map<String, String> animeFormatLabels = <String, String>{
    'TV': 'tv',
    'Movie': 'movie',
    'OVA': 'ova',
    'Special': 'special',
    'ONA': 'ona',
    'Music': 'music',
  };

  /// UI label → `type=` value on Jikan `/v4/manga` (`lightnovel` has no
  /// underscore; `oneshot` is not MAL's `one_shot`).
  static const Map<String, String> mangaFormatLabels = <String, String>{
    'Manga': 'manga',
    'Novel': 'novel',
    'Light Novel': 'lightnovel',
    'One Shot': 'oneshot',
    'Doujinshi': 'doujin',
    'Manhwa': 'manhwa',
    'Manhua': 'manhua',
  };

  /// UI label → `status=` value on Jikan `/v4/anime` (`airing|complete|upcoming`,
  /// not MAL's `currently_airing|finished_airing|not_yet_aired`).
  static const Map<String, String> animeStatusLabels = <String, String>{
    'Airing': 'airing',
    'Finished': 'complete',
    'Upcoming': 'upcoming',
  };

  /// UI label → `status=` value on Jikan `/v4/manga`.
  static const Map<String, String> mangaStatusLabels = <String, String>{
    'Publishing': 'publishing',
    'Finished': 'complete',
    'Upcoming': 'upcoming',
    'On Hiatus': 'hiatus',
    'Discontinued': 'discontinued',
  };

  /// UI label → `order_by=` value. Jikan names the column (`score`, `members`,
  /// `start_date`, `end_date`), not MAL's `anime_score`/`manga_score`; direction
  /// is a separate `sort=asc|desc` parameter, so there is no second list.
  static const Map<String, String> animeSortLabels = <String, String>{
    // `popularity` on Jikan is a rank (1 = most popular), so ordering it
    // descending would surface the least popular titles first. The popularity
    // sort therefore uses `members` descending (see [orderFor]).
    'Popularity': 'members',
    'Score': 'score',
    'Members': 'members',
    'Start Date': 'start_date',
    'End Date': 'end_date',
  };

  static const Map<String, String> mangaSortLabels = animeSortLabels;

  /// `SCORE_DESC` (what the shared search screen sends) → Jikan's
  /// `order_by`/`sort` pair, or `null` for an option Jikan does not define
  /// (both parameters are then dropped and Jikan's own order stands).
  static ({String orderBy, String direction})? orderFor(String sort) {
    final String normalized = sort.trim().toLowerCase().replaceAll(
      RegExp(r'[\s-]+'),
      '_',
    );
    if (normalized.isEmpty) return null;
    final bool descending = normalized.endsWith('_desc');
    final String base = normalized.replaceAll(RegExp(r'_(asc|desc)$'), '');
    if (base.isEmpty) return null;
    // Jikan's `popularity` column is a rank (1 = most popular), so a descending
    // order would put the least popular titles first. Until the UI has a rank
    // sort, "Popularity" means most members, always descending.
    if (base == 'popularity') return (orderBy: 'members', direction: 'desc');
    for (final MapEntry<String, String> entry in animeSortLabels.entries) {
      final String label = entry.key.toLowerCase().replaceAll(
        RegExp(r'[\s-]+'),
        '_',
      );
      if (label == base || entry.value == base) {
        return (orderBy: entry.value, direction: descending ? 'desc' : 'asc');
      }
    }
    return null;
  }

  // -------------------------------------------------------------- rankings

  /// `ranking_type=` of `/anime/ranking` (v2 reference; `upcoming` probed live).
  static const List<String> animeRankingTypes = <String>[
    'all',
    'airing',
    'upcoming',
    'tv',
    'ova',
    'movie',
    'special',
    'bypopularity',
    'favorite',
  ];

  /// `ranking_type=` of `/manga/ranking`. `publishing`/`upcoming` are **not**
  /// in the reference and probe as `400 invalid ranking_type`.
  static const List<String> mangaRankingTypes = <String>[
    'all',
    'manga',
    'novels',
    'oneshots',
    'doujin',
    'manhwa',
    'manhua',
    'bypopularity',
    'favorite',
  ];

  //
  // Filter dictionaries shaped exactly like `getUserAnimeAdvancedSearchFilters`
  // (Shikimori): `(isVisible, values)`. `sortOrders` stays hidden: Jikan takes
  // the direction inside the sort string the screen already sends, so there is
  // no second list to pick from. No `ratings` entry: the search cubit never
  // reads one, and Jikan's rating codes (`pg13`/`r17`) are not MAL's.
  //

  static Map<String, (bool, List<String>)> animeFilterMap() {
    return <String, (bool, List<String>)>{
      'genres': (true, animeGenreNames),
      'formats': (true, animeFormatLabels.keys.toList()),
      'airingStatuses': (true, animeStatusLabels.keys.toList()),
      'sortOptions': (true, animeSortLabels.keys.toList()),
      'sortOrders': (false, <String>[]),
    };
  }

  static Map<String, (bool, List<String>)> mangaFilterMap() {
    return <String, (bool, List<String>)>{
      'genres': (true, mangaGenreNames),
      'formats': (true, mangaFormatLabels.keys.toList()),
      'airingStatuses': (true, mangaStatusLabels.keys.toList()),
      'sortOptions': (true, mangaSortLabels.keys.toList()),
      'sortOrders': (false, <String>[]),
    };
  }
}
