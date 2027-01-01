import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/services/media/media_id_service.dart';
import 'package:unyo/core/services/media/media_provenance.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/manga.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';

/// Key rule for `Settings.mediaExtensionConfigs`, shared by both details
/// cubits.
///
/// AniList ids are unique across anime and manga, so AniList records keep the
/// bare record id. Records of other services write
/// `<service>:<anime|manga>:<id>`, because MAL (and Shikimori) number anime and
/// manga independently (MAL anime 21 and manga 21 are different titles).
///
/// Reading order: the record's own key; then the key for the id at the user's
/// provider when that mapping is already cached (no network request; manga
/// never touch the shared anime id cache); finally the legacy bare key, only
/// when the record comes from the account's own provider. Old keys are never
/// deleted.
class ExtensionChoiceKeys {
  const ExtensionChoiceKeys._();

  static String keyFor({
    required Service provenance,
    required bool manga,
    required int id,
  }) {
    if (provenance == Service.anilist) return '$id';
    return '${provenance.name}:${manga ? 'manga' : 'anime'}:$id';
  }

  /// Keys a real (user-chosen) anime selection writes: the record's key and,
  /// when the id at the user's provider is already cached, that key too.
  static Future<List<String>> writeKeysAnime({
    required Anime anime,
    required User loggedUser,
    required MediaIdService mediaIdService,
  }) async {
    final Service provenance = MediaProvenance.ofAnime(anime);
    final Service userService = loggedUser.settings.userService;
    final List<String> keys = <String>[
      keyFor(provenance: provenance, manga: false, id: anime.id),
    ];
    final int? userProviderId = await mediaIdService.cachedNativeIdForAnime(
      anime,
      userService,
    );
    if (userProviderId != null) {
      final String providerKey = keyFor(
        provenance: userService,
        manga: false,
        id: userProviderId,
      );
      if (!keys.contains(providerKey)) keys.add(providerKey);
    }
    return keys;
  }

  /// Manga counterpart of [writeKeysAnime]; manga never use the anime cache.
  static List<String> writeKeysManga({
    required Manga manga,
    required User loggedUser,
  }) {
    final Service provenance = MediaProvenance.ofManga(manga);
    final Service userService = loggedUser.settings.userService;
    final List<String> keys = <String>[
      keyFor(provenance: provenance, manga: true, id: manga.id),
    ];
    final int? userProviderId = MediaIdService.mangaNativeIdFromRecord(
      manga,
      userService,
    );
    if (userProviderId != null) {
      final String providerKey = keyFor(
        provenance: userService,
        manga: true,
        id: userProviderId,
      );
      if (!keys.contains(providerKey)) keys.add(providerKey);
    }
    return keys;
  }

  static Future<Extension?> readAnime({
    required SettingsModel settings,
    required Anime anime,
    required User loggedUser,
    required MediaIdService mediaIdService,
  }) async {
    final Service provenance = MediaProvenance.ofAnime(anime);
    final Service userService = loggedUser.settings.userService;
    final Map<String, Extension> saved = settings.mediaExtensionConfigs;

    // User-provider key first: a selection made under another metadata
    // provider is found there even when the record key differs.
    final int? userProviderId = await mediaIdService.cachedNativeIdForAnime(
      anime,
      userService,
    );
    if (userProviderId != null) {
      final Extension? mapped =
          saved[keyFor(
            provenance: userService,
            manga: false,
            id: userProviderId,
          )];
      if (mapped != null) return mapped;
    }
    final Extension? primary =
        saved[keyFor(provenance: provenance, manga: false, id: anime.id)];
    if (primary != null) return primary;
    if (provenance == userService) {
      final Extension? legacy = saved['${anime.id}'];
      if (legacy != null) return legacy;
    }
    return null;
  }

  static Extension? readManga({
    required SettingsModel settings,
    required Manga manga,
    required User loggedUser,
  }) {
    final Service provenance = MediaProvenance.ofManga(manga);
    final Service userService = loggedUser.settings.userService;
    final Map<String, Extension> saved = settings.mediaExtensionConfigs;

    // Manga never use the shared anime id cache: only the record's own id
    // (same provider) or its published idMal for MAL is trustworthy.
    final int? userProviderId = MediaIdService.mangaNativeIdFromRecord(
      manga,
      userService,
    );
    if (userProviderId != null) {
      final Extension? mapped =
          saved[keyFor(
            provenance: userService,
            manga: true,
            id: userProviderId,
          )];
      if (mapped != null) return mapped;
    }
    final Extension? primary =
        saved[keyFor(provenance: provenance, manga: true, id: manga.id)];
    if (primary != null) return primary;
    if (provenance == userService) {
      final Extension? legacy = saved['${manga.id}'];
      if (legacy != null) return legacy;
    }
    return null;
  }
}
