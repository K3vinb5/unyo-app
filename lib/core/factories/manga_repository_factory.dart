// External dependencies
import 'package:logger/logger.dart';

// Internal dependencies
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/services/media/media_id_service.dart';
import 'package:unyo/core/services/media/media_link_exception.dart';
import 'package:unyo/core/services/media/media_provenance.dart';
import 'package:unyo/data/repositories/manga_repository_anilist.dart';
import 'package:unyo/data/repositories/manga_repository_mal.dart';
import 'package:unyo/data/repositories/manga_repository_shikimori.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/media/manga.dart';
import 'package:unyo/domain/entities/media/manga_details.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/manga_repository.dart';

/// Factory that resolves the correct [MangaRepository] implementation
/// based on the metadata provider (`settings.metadataService`).
///
/// [supportsMetadataService] is the single routing table deciding support:
/// - [Service.anilist] → delegates to [MangaRepositoryAnilist]
/// - [Service.shikimori] → delegates to [MangaRepositoryShikimori]
/// - [Service.mal] → delegates to [MangaRepositoryMal]
/// - Kitsu/Simkl → returns safe empty defaults
class MangaRepositoryFactory implements MangaRepository {
  final MangaRepositoryAnilist _mangaRepositoryAnilist = sl<MangaRepositoryAnilist>();
  final MangaRepositoryShikimori _mangaRepositoryShikimori = sl<MangaRepositoryShikimori>();
  final MangaRepositoryMal _mangaRepositoryMal = sl<MangaRepositoryMal>();
  final MediaIdService _mediaIdService = sl<MediaIdService>();
  final Logger _logger = sl<Logger>();

  /// Whether [service] can serve manga browse lists at all.
  ///
  /// The cubit asks this before fetching so an unsupported provider renders an
  /// explicit "Manga isn't available with …" state instead of an empty list
  /// that is indistinguishable from a load result.
  static bool supportsMetadataService(Service service) {
    switch (service) {
      case Service.anilist:
      case Service.shikimori:
      case Service.mal:
        return true;
      case Service.kitsu:
      case Service.simkl:
        return false;
    }
  }

  @override
  Future<(bool, List<Manga>)> getTrendingMangas(
    int page,
    User loggedUser, {
    bool ignoreCache = false,
  }) async {
    if (!MangaRepositoryFactory.supportsMetadataService(loggedUser.settings.metadataService)) {
      return (false, <Manga>[]);
    }
    switch (loggedUser.settings.metadataService) {
      case Service.anilist:
        _logger.i("Fetching Anilist trending manga");
        return _mangaRepositoryAnilist.getTrendingMangas(
          page,
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.shikimori:
        _logger.i("Fetching Shikimori trending mangas");
        return _mangaRepositoryShikimori.getTrendingMangas(
          page,
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.mal:
        _logger.i("Fetching MyAnimeList trending mangas");
        return _mangaRepositoryMal.getTrendingMangas(
          page,
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.kitsu:
      case Service.simkl:
        return (false, <Manga>[]);
    }
  }

  @override
  Future<(bool, List<Manga>)> getPopularMangas(
    int page,
    User loggedUser, {
    bool ignoreCache = false,
  }) async {
    if (!MangaRepositoryFactory.supportsMetadataService(loggedUser.settings.metadataService)) {
      return (false, <Manga>[]);
    }
    switch (loggedUser.settings.metadataService) {
      case Service.anilist:
        _logger.i("Fetching Anilist popular manga");
        return _mangaRepositoryAnilist.getPopularMangas(
          page,
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.shikimori:
        _logger.i("Fetching Shikimori popular mangas");
        return _mangaRepositoryShikimori.getPopularMangas(
          page,
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.mal:
        _logger.i("Fetching MyAnimeList popular mangas");
        return _mangaRepositoryMal.getPopularMangas(
          page,
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.kitsu:
      case Service.simkl:
        return (false, <Manga>[]);
    }
  }

  @override
  Future<(bool, List<Manga>)> getRecentlyCompletedMangas(
    int page,
    User loggedUser, {
    bool ignoreCache = false,
  }) async {
    if (!MangaRepositoryFactory.supportsMetadataService(loggedUser.settings.metadataService)) {
      return (false, <Manga>[]);
    }
    switch (loggedUser.settings.metadataService) {
      case Service.anilist:
        _logger.i("Fetching Anilist recently completed manga");
        return _mangaRepositoryAnilist.getRecentlyCompletedMangas(
          page,
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.shikimori:
        _logger.i("Fetching Shikimori recently completed mangas");
        return _mangaRepositoryShikimori.getRecentlyCompletedMangas(
          page,
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.mal:
        _logger.i("Fetching MyAnimeList recently completed mangas");
        return _mangaRepositoryMal.getRecentlyCompletedMangas(
          page,
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.kitsu:
      case Service.simkl:
        return (false, <Manga>[]);
    }
  }

  @override
  Future<(bool, List<Manga>)> getUpcomingMangas(
    int page,
    User loggedUser, {
    bool ignoreCache = false,
  }) async {
    if (!MangaRepositoryFactory.supportsMetadataService(loggedUser.settings.metadataService)) {
      return (false, <Manga>[]);
    }
    switch (loggedUser.settings.metadataService) {
      case Service.anilist:
        _logger.i("Fetching Anilist upcoming manga");
        return _mangaRepositoryAnilist.getUpcomingMangas(
          page,
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.shikimori:
        _logger.i("Fetching Shikimori upcoming mangas");
        return _mangaRepositoryShikimori.getUpcomingMangas(
          page,
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.mal:
        _logger.i("Fetching MyAnimeList upcoming mangas");
        return _mangaRepositoryMal.getUpcomingMangas(
          page,
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.kitsu:
      case Service.simkl:
        return (false, <Manga>[]);
    }
  }

  @override
  Future<(bool, MangaDetails)> getMangaDetails(Manga selectedManga, User loggedUser, {Service? service}) async {
    Service metadataService = service ?? loggedUser.settings.metadataService;
    if (!MangaRepositoryFactory.supportsMetadataService(metadataService)) {
      _logger.i("Manga Details are not available with ${metadataService.name} for ${selectedManga.title.userPreferred}");
      return (false, MangaDetailsModel.empty());
    }
    // A record from another provider (e.g. a MAL list entry opened under
    // AniList metadata) carries that provider's native id, never the metadata
    // provider's. Manga has no safe cross-provider pivot: only show metadata
    // when the record itself carries the target id, else fall back to the
    // record's own (unlinked) details instead of sending a foreign id.
    final Service provenance = MediaProvenance.ofManga(selectedManga);
    if (provenance != metadataService) {
      final int? nativeId = await _mediaIdService.mangaNativeIdFor(selectedManga, metadataService);
      if (nativeId == null) {
        _logger.i(
          "Showing the unlinked details for ${selectedManga.title.userPreferred} "
          "(${provenance.name}:${selectedManga.id} has no ${metadataService.name} id)",
        );
        return (false, MangaDetailsModel.empty());
      }
      selectedManga = MediaFields.withNativeIdManga(selectedManga, nativeId);
    }
    switch (metadataService) {
      case Service.anilist:
        _logger.i("Fetching Manga Details from AniList for ${selectedManga.title.userPreferred}");
        return _mangaRepositoryAnilist.getMangaDetails(selectedManga, loggedUser);
      case Service.shikimori:
        _logger.i("Fetching Manga Details from Shikimori for ${selectedManga.title.userPreferred}");
        return _mangaRepositoryShikimori.getMangaDetails(selectedManga, loggedUser);
      case Service.mal:
        _logger.i("Fetching Manga Details from MyAnimeList for ${selectedManga.title.userPreferred}");
        return _mangaRepositoryMal.getMangaDetails(selectedManga, loggedUser);
      case Service.kitsu:
      case Service.simkl:
        return (false, MangaDetailsModel.empty());
    }
  }

  @override
  Future<Map<String, (bool, List<String>)>> getUserMangaAdvancedSearchFilters(User loggedUser) async {
    switch (loggedUser.settings.metadataService) {
      case Service.shikimori:
        _logger.i("Fetching Shikimori manga advanced search filters");
        return _mangaRepositoryShikimori.getUserMangaAdvancedSearchFilters(loggedUser);
      case Service.mal:
        _logger.i("Fetching MyAnimeList manga advanced search filters");
        return _mangaRepositoryMal.getUserMangaAdvancedSearchFilters(loggedUser);
      case Service.anilist:
      case Service.kitsu:
      case Service.simkl:
        _logger.i("Fetching Anilist manga advanced search filters");
        return _mangaRepositoryAnilist.getUserMangaAdvancedSearchFilters(loggedUser);
    }
  }

  @override
  Future<List<Manga>> performMangaAdvancedSearch(
    String query,
    List<String> selectedGenres,
    String? selectedFormat,
    String? selectedCountry,
    String? selectedAiringStatus,
    String sort,
    int page,
    User loggedUser,
  ) async {
    if (!MangaRepositoryFactory.supportsMetadataService(loggedUser.settings.metadataService)) {
      return [];
    }
    switch (loggedUser.settings.metadataService) {
      case Service.anilist:
        return _mangaRepositoryAnilist.performMangaAdvancedSearch(
          query,
          selectedGenres,
          selectedFormat,
          selectedCountry,
          selectedAiringStatus,
          sort,
          page,
          loggedUser,
        );
      case Service.shikimori:
        return _mangaRepositoryShikimori.performMangaAdvancedSearch(
          query,
          selectedGenres,
          selectedFormat,
          selectedCountry,
          selectedAiringStatus,
          sort,
          page,
          loggedUser,
        );
      case Service.mal:
        return _mangaRepositoryMal.performMangaAdvancedSearch(
          query,
          selectedGenres,
          selectedFormat,
          selectedCountry,
          selectedAiringStatus,
          sort,
          page,
          loggedUser,
        );
      case Service.simkl:
      case Service.kitsu:
        return [];
    }
  }

  @override
  Future<List<String>> getMediaCoverImages(User loggedUser, {bool ignoreCache = false}) async {
    if (!MangaRepositoryFactory.supportsMetadataService(loggedUser.settings.metadataService)) {
      _logger.i("Manga banners are not available with ${loggedUser.settings.metadataService.name}");
      return [];
    }
    switch (loggedUser.settings.metadataService) {
      case Service.anilist:
        _logger.i("Fetching Manga Banners from AniList for ...");
        return _mangaRepositoryAnilist.getMediaCoverImages(
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.shikimori:
        _logger.i("Fetching Manga Banners from Shikimori for ...");
        return _mangaRepositoryShikimori.getMediaCoverImages(
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.mal:
        _logger.i("Fetching Media Cover Images from MyAnimeList");
        return _mangaRepositoryMal.getMediaCoverImages(
          loggedUser,
          ignoreCache: ignoreCache,
        );
      case Service.kitsu:
      case Service.simkl:
        return [];
    }
  }

  /// Writes the viewer's manga entry (WP #167). A draft carrying no status is
  /// refused — a save never deletes; removal is [deleteMediaListEntry]'s job.
  ///
  /// Writes only ever go to the user provider, and only to a record that
  /// already carries that provider's native id: manga has no MAL-pivot chain
  /// yet, so a record from another provider is skipped instead of written to a
  /// guessed id (the "never guess an identity" rule the anime factory enforces
  /// through its MAL-pivot resolution).
  @override
  Future<MediaListEntry> updateMediaListEntry(
    MediaListEntry newMediaListEntry,
    Manga selectedManga,
    User loggedUser, {
    String? previousStatus,
  }) async {
    final Service userService = loggedUser.settings.userService;
    if (!_isAddressableForUserProvider(selectedManga, userService)) {
      throw MediaLinkUnresolvedException(
        "No verified $userService manga entry for "
        "${selectedManga.title.userPreferred} (${MediaProvenance.ofManga(selectedManga).name}:${selectedManga.id}); "
        "skipping the list write instead of using a guessed id",
      );
    }
    switch (userService) {
      case Service.anilist:
        _logger.i("Updating Media List Entry to $newMediaListEntry on Anilist");
        return _mangaRepositoryAnilist.updateMediaListEntry(
          newMediaListEntry,
          selectedManga,
          loggedUser,
          previousStatus: previousStatus,
        );
      case Service.shikimori:
        _logger.i("Updating Media List Entry to $newMediaListEntry on Shikimori");
        return _mangaRepositoryShikimori.updateMediaListEntry(
          newMediaListEntry,
          selectedManga,
          loggedUser,
          previousStatus: previousStatus,
        );
      case Service.mal:
        _logger.i("Updating Media List Entry to $newMediaListEntry on MyAnimeList");
        return _mangaRepositoryMal.updateMediaListEntry(
          newMediaListEntry,
          selectedManga,
          loggedUser,
          previousStatus: previousStatus,
        );
      case Service.kitsu:
      case Service.simkl:
        _logger.i("Manga list writes are not available with $userService");
        return MediaListEntryModel.empty();
    }
  }

  /// Whether [selectedManga] carries enough identity to address [userService]'s
  /// list: its own provider's native id, or (for MAL only) a positive `idMal`.
  bool _isAddressableForUserProvider(Manga selectedManga, Service userService) {
    if (MediaProvenance.ofManga(selectedManga) == userService) return selectedManga.id > 0;
    return MediaIdService.mangaNativeIdFromRecord(selectedManga, userService) != null;
  }

  /// The explicit delete route (WP #167), used only by the editor's trash
  /// action. Same identity rule as the write path: a record that is not the
  /// user provider's own is refused instead of deleted through a guessed id.
  @override
  Future<MediaListEntry> deleteMediaListEntry(Manga selectedManga, User loggedUser) async {
    final Service userService = loggedUser.settings.userService;
    if (!_isAddressableForUserProvider(selectedManga, userService)) {
      throw MediaLinkUnresolvedException(
        "No verified $userService manga entry for "
        "${selectedManga.title.userPreferred} (${MediaProvenance.ofManga(selectedManga).name}:${selectedManga.id}); "
        "skipping the list delete instead of using a guessed id",
      );
    }
    switch (userService) {
      case Service.anilist:
        _logger.i("Removing Media List Entry of ${selectedManga.title.userPreferred} on Anilist");
        return _mangaRepositoryAnilist.deleteMediaListEntry(selectedManga, loggedUser);
      case Service.shikimori:
        _logger.i("Removing Media List Entry of ${selectedManga.title.userPreferred} on Shikimori");
        return _mangaRepositoryShikimori.deleteMediaListEntry(selectedManga, loggedUser);
      case Service.mal:
        _logger.i("Removing Media List Entry of ${selectedManga.title.userPreferred} on MyAnimeList");
        return _mangaRepositoryMal.deleteMediaListEntry(selectedManga, loggedUser);
      case Service.kitsu:
      case Service.simkl:
        _logger.i("Manga list deletes are not available with $userService");
        return MediaListEntryModel.empty();
    }
  }

  @override
  Future<MediaListEntry> getMediaListEntry(
    Manga selectedManga,
    User loggedUser, {
    bool ignoreCache = false,
  }) async {
    final Service userService = loggedUser.settings.userService;
    if (!_isAddressableForUserProvider(selectedManga, userService)) {
      _logger.w("Cannot read a manga entry for a record that is not the user provider's own");
      return MediaListEntryModel.empty();
    }
    switch (userService) {
      case Service.anilist:
        return _mangaRepositoryAnilist.getMediaListEntry(selectedManga, loggedUser, ignoreCache: ignoreCache);
      case Service.shikimori:
        return _mangaRepositoryShikimori.getMediaListEntry(selectedManga, loggedUser, ignoreCache: ignoreCache);
      case Service.mal:
        return _mangaRepositoryMal.getMediaListEntry(selectedManga, loggedUser, ignoreCache: ignoreCache);
      case Service.kitsu:
      case Service.simkl:
        return MediaListEntryModel.empty();
    }
  }
}
