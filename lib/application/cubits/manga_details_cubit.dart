import 'dart:async';
import 'dart:math';
import 'package:auto_route/auto_route.dart';
import 'package:awesome_snackbar_content/awesome_snackbar_content.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unyo_lib/jmodels/jsmanga.dart';
import 'package:logger/logger.dart';
import 'package:unyo/application/cubits/effect_mixin.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:bloc/bloc.dart';
import 'package:unyo/application/states/manga_details_state.dart';
import 'package:unyo/core/di/locator.dart';

import 'package:unyo/core/notification/manga_genres_notifier.dart';
import 'package:unyo/core/notification/manga_notifier.dart';
import 'package:unyo/core/notification/media_list_notifier.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/extensions/extension_choice_keys.dart';
import 'package:unyo/core/services/extensions/extension_identity.dart';
import 'package:unyo/core/services/media/media_link_exception.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/local/user/local_user_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/domain/repositories/manga_repository.dart';
import 'package:unyo/domain/repositories/user_repository.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/media/entry_authenticated_details.dart';
import 'package:unyo/domain/entities/media/manga.dart';
import 'package:unyo/domain/entities/media/manga_details.dart';
import 'package:unyo/domain/entities/media/media_character.dart';
import 'package:unyo/domain/entities/list/media_list.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/presentation/dialogs/character_dialog.dart';

class MangaDetailsCubit extends Cubit<MangaDetailsState>
    with EffectMixin<MangaDetailsState> {
  // Repositories
  final MangaRepository _mangaRepository;
  final ExtensionRepositoryAniyomi _extensionRepositoryAniyomi;
  final UserRepository _userRepository;

  // Notifiers / Subscriptions
  final MangaNotifier _selectedMangaNotifier;
  final MangaGenresNotifier _selectedMangaAdvancedSearchGenresFilters;
  final UserNotifier _loggedUserNotifier;
  final MediaListNotifier _selectedMediaListNotifier;
  final ReloadNotifier? _reloadNotifier;
  late StreamSubscription<Manga> _selectedMangaSubscription;
  late StreamSubscription<User> _loggedUserSubscription;
  late StreamSubscription<MediaList> _selectedMediaListSubscription;
  StreamSubscription<ReloadType>? _reloadSubscription;

  /// Extension the page was showing when a switch arrived before
  /// [MangaDetailsState.installedExtensions] had loaded. The load callback
  /// consumes it, so a deferred switch resolves exactly like an immediate one
  /// (saved mapping first, then this extension, never a prompt).
  Extension? _deferredSwitchPreviousExtension;

  /// Whether a title switch is waiting for the installed extensions to load.
  bool _hasDeferredSwitch = false;

  // Logger
  final Logger _logger = sl<Logger>();

  MangaDetailsCubit(
    this._mangaRepository,
    this._loggedUserNotifier,
    this._selectedMangaNotifier,
    this._selectedMangaAdvancedSearchGenresFilters,
    this._selectedMediaListNotifier,
    this._extensionRepositoryAniyomi,
    this._userRepository, {
    ReloadNotifier? reloadNotifier,
  }) : _reloadNotifier =
           reloadNotifier ??
           (sl.isRegistered<ReloadNotifier>() ? sl<ReloadNotifier>() : null),
       super(
         MangaDetailsState(
           loggedUser: UserModel.empty(),
           selectedMediaList: MediaListModel.empty(),
           selectedManga: MangaModel.empty(),
           mediaListEntry: MediaListEntryModel.empty(),
           characters: (false, []),
           recommendations: (false, []),
           banners: [],
           alternateImage: '',
           installedExtensions: {},
           selectedExtension: null,
           userLoaded: false,
           extensionMangaResults: [],
           extensionEpisodeResults: [],
           extensionVideoResults: [],
         ),
       ) {
    _init();
  }

  @override
  MangaDetailsState copyStateWithEffects(
    MangaDetailsState state,
    List<AppEffect> effects,
  ) {
    return state.copyWith(effects: effects);
  }

  @override
  Future<void> close() {
    _loggedUserSubscription.cancel();
    _selectedMangaSubscription.cancel();
    _selectedMediaListSubscription.cancel();
    _reloadSubscription?.cancel();
    return super.close();
  }

  @override
  Logger get logger => _logger;

  void navigateBackToMangaPage(BuildContext context) {
    _logger.d("Returning to Manga Page");
    popRouteEffect(context);
    // close();
  }

  void _init() {
    _loggedUserSubscription = _loggedUserNotifier.userStream.listen((
      loggedUser,
    ) {
      emit(state.copyWith(loggedUser: loggedUser));
      if (!state.userLoaded) {
        _getMangaBanners(loggedUser);
        emit(state.copyWith(userLoaded: true));
      }
    });
    _selectedMangaSubscription = _selectedMangaNotifier.mangaStream.listen((
      manga,
    ) {
      _handleSelectedMangaChanged(manga);
    });
    _selectedMediaListSubscription = _selectedMediaListNotifier.mediaListStream
        .listen((mediaList) {
          emit(state.copyWith(selectedMediaList: mediaList));
        });
    final ReloadNotifier? reloadNotifier = _reloadNotifier;
    if (reloadNotifier != null) {
      _reloadSubscription = reloadNotifier.reloadStream.listen((
        ReloadType reloadType,
      ) {
        if (reloadType == ReloadType.installedExtensionsChanged) {
          _logger.i(
            "Reloading installed manga extensions after repository relink",
          );
          _refreshInstalledExtensions();
        }
      });
    }
    _loadInstalledExtensions();
  }

  /// Applies a selection coming from the notifier.
  ///
  /// A different manga id means the open details page was re-pointed at another
  /// title: every per-title extension field (`extensionMangaResults`,
  /// `extensionEpisodeResults`, ...) still describes the previous title, so it is
  /// reset and the new title is resolved against an extension again. A repeated
  /// emission of the same id is just an echo and must not re-resolve anything.
  void _handleSelectedMangaChanged(Manga manga) {
    bool isSameTitle = manga.id == state.selectedManga.id;
    if (isSameTitle) {
      emit(state.copyWith(selectedManga: manga));
      _getMangaDetails(state.loggedUser, manga);
      return;
    }
    Extension? previousExtension = state.selectedExtension;
    _logger.i(
      "Switched manga details to ${manga.title.userPreferred} (${manga.id}), resetting the per-title extension state",
    );
    emit(
      state.copyWith(
        selectedManga: manga,
        selectedExtension: null,
        extensionMangaResults: [],
        extensionEpisodeResults: [],
        extensionVideoResults: [],
        mediaLinkUnresolved: false,
      ),
    );
    _getMangaDetails(state.loggedUser, manga);
    _resolveExtensionForSwitchedManga(manga, previousExtension);
  }

  /// Resolves the extension of [manga] after a title switch: the saved mapping
  /// wins, otherwise the extension the page was already using is carried over.
  /// With neither, the page stays silent — only a chapter tap warns.
  Future<void> _resolveExtensionForSwitchedManga(
    Manga manga,
    Extension? previousExtension,
  ) async {
    if (state.installedExtensions.isEmpty) {
      // `_loadInstalledExtensions` resolves the then-selected manga once it lands,
      // so resolving here would only fetch twice. Remember that the pending
      // resolution comes from a switch, so the load callback stays silent.
      _deferredSwitchPreviousExtension = previousExtension;
      _hasDeferredSwitch = true;
      _logger.d(
        "Extensions are not loaded yet, leaving the resolution of manga ${manga.id} to the initial load.",
      );
      return;
    }
    final Extension? carriedExtension = ExtensionIdentity.resolveChoice(
      state.installedExtensions,
      previousExtension,
    );
    await _setSelectedExtension(
      state.loggedUser,
      manga,
      carriedExtension: carriedExtension,
    );
  }

  void navigateToMangaDetails(Manga manga, MediaList mediaList) {
    _logger.i("Navigating to Manga Details of ${manga.title.userPreferred}");
    _selectedMangaNotifier.updateSelectedManga(manga);
    _selectedMediaListNotifier.updateSelectedMediaList(mediaList);
  }

  void navigateToMangaAdvancedSearchScreenWithFilters(
    BuildContext context,
    String newAnimeGenre,
  ) {
    _logger.i("Navigating to Manga Advanced Search Filters");
    bool hasMangaSearchInStack = AutoRouter.of(
      context,
    ).stackData.any((route) => route.name == "MangaAdvancedSearchRoute");
    if (hasMangaSearchInStack) {
      popRouteEffect(context);
      _selectedMangaAdvancedSearchGenresFilters.updateSelectedMangaGenre(
        newAnimeGenre,
      );
    } else {
      _selectedMangaAdvancedSearchGenresFilters.updateSelectedMangaGenre(
        newAnimeGenre,
      );
      pushRouteEffect(path: "/mangasearch");
    }
  }

  Future<void> selectMangaExtension(String? selectedMangaExtensionName) async {
    final Extension? selectedExtension = ExtensionIdentity.resolveSelection(
      state.installedExtensions,
      selectedMangaExtensionName,
    );
    if (selectedExtension != null) {
      await _selectMangaExtension(selectedExtension);
    } else {
      _logger.w(
        "Selected extension $selectedMangaExtensionName not found among installed extensions.",
      );
      showSnackBarEffect(
        'error_extension_not_found',
        messageKey: 'error_extension_not_installed',
        contentType: ContentType.warning,
      );
    }
  }

  Future<void> _selectMangaExtension(
    Extension selectedExtension, {
    bool persist = true,
  }) async {
    emit(state.copyWith(selectedExtension: selectedExtension));
    final User loggedUser = state.loggedUser;
    final Manga selectedManga = state.selectedManga;
    if (persist) {
      // Persisting the choice must never block fetching from the extension.
      try {
        final List<String> keys = ExtensionChoiceKeys.writeKeysManga(
          manga: selectedManga,
          loggedUser: loggedUser,
        );
        if (isClosed || state.selectedManga.id != selectedManga.id) return;
        switch (loggedUser) {
          case AnilistUserModel anilistUserModel:
            await _persistMangaExtension(
              anilistUserModel,
              anilistUserModel.settings as SettingsModel,
              keys,
              selectedExtension,
            );
          case ShikimoriUserModel shikimoriUserModel:
            await _persistMangaExtension(
              shikimoriUserModel,
              shikimoriUserModel.settings as SettingsModel,
              keys,
              selectedExtension,
            );
          case MalUserModel malUserModel:
            await _persistMangaExtension(
              malUserModel,
              malUserModel.settings as SettingsModel,
              keys,
              selectedExtension,
            );
          case LocalUserModel _:
        }
      } catch (e, stackTrace) {
        _logger.w(
          "Failed to persist the selected extension: $e",
          stackTrace: stackTrace,
        );
      }
    }
    if (isClosed || state.selectedManga.id != selectedManga.id) return;
    await _getMangaInfoFromSelectedExtension(selectedExtension);
  }

  Future<void> _persistMangaExtension(
    User user,
    SettingsModel userSettings,
    List<String> keys,
    Extension selectedExtension,
  ) async {
    try {
      final Map<String, Extension> mediaExtensionsConfigUpdated =
          Map.from(userSettings.mediaExtensionConfigs);
      for (final String key in keys) {
        mediaExtensionsConfigUpdated[key] = selectedExtension;
      }
      switch (user) {
        case AnilistUserModel anilistUserModel:
          await _userRepository.updateUserInfo(
            anilistUserModel.copyWith(
              settings: userSettings.copyWith(
                mediaExtensionConfigs: mediaExtensionsConfigUpdated,
              ),
            ),
          );
        case ShikimoriUserModel shikimoriUserModel:
          await _userRepository.updateUserInfo(
            shikimoriUserModel.copyWith(
              settings: userSettings.copyWith(
                mediaExtensionConfigs: mediaExtensionsConfigUpdated,
              ),
            ),
          );
        case MalUserModel malUserModel:
          await _userRepository.updateUserInfo(
            malUserModel.copyWith(
              settings: userSettings.copyWith(
                mediaExtensionConfigs: mediaExtensionsConfigUpdated,
              ),
            ),
          );
        case LocalUserModel _:
      }
    } catch (e, stackTrace) {
      _logger.w(
        "Failed to persist the selected extension: $e",
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _getMangaDetails(User loggedUser, Manga selectedManga) async {
    final int requestedMangaId = selectedManga.id;
    try {
      _logger.i(
        "Fetching Manga Details for ${state.selectedManga.title.userPreferred}",
      );
      (bool, MangaDetails) mangaDetails = await _mangaRepository
          .getMangaDetails(selectedManga, loggedUser);
      if (isClosed || state.selectedManga.id != requestedMangaId) {
        _logger.d(
          "Discarding late manga details for $requestedMangaId, the page moved on.",
        );
        return;
      }
      final bool entryAuthenticated =
          mangaDetails.$2 is! EntryAuthenticatedDetails ||
          (mangaDetails.$2 as EntryAuthenticatedDetails).entryAuthenticated;
      final bool entryBelongsToUser =
          mangaDetails.$1 &&
          entryAuthenticated &&
          loggedUser.settings.metadataService ==
              loggedUser.settings.userService;
      emit(
        state.copyWith(
          mediaListEntry: entryBelongsToUser
              ? mangaDetails.$2.mediaListEntry
              : MediaListEntryModel.empty(),
          characters: (
            mangaDetails.$2.characters.isNotEmpty,
            mangaDetails.$2.characters,
          ),
          recommendations: (
            mangaDetails.$2.recommendedMangas.isNotEmpty,
            mangaDetails.$2.recommendedMangas,
          ),
          mediaLinkUnresolved: !mangaDetails.$1,
        ),
      );
      if (mangaDetails.$2.recommendedMangas.isEmpty) {
        (bool, List<Manga>) trendingMangas = await _mangaRepository
            .getTrendingMangas(1, loggedUser);
        if (isClosed || state.selectedManga.id != requestedMangaId) return;
        emit(
          state.copyWith(
            recommendations: (
              trendingMangas.$1,
              trendingMangas.$2.shuffled(Random()),
            ),
          ),
        );
      }
    } on MediaLinkUnresolvedException catch (e, stackTrace) {
      if (isClosed || state.selectedManga.id != requestedMangaId) return;
      _logger.w(
        "Manga has no verified metadata mapping ($e), showing the unlinked state",
        stackTrace: stackTrace,
      );
      emit(state.copyWith(mediaLinkUnresolved: true));
    } on HttpServerException catch (e, stackTrace) {
      if (isClosed || state.selectedManga.id != requestedMangaId) return;
      handleError(
        "Error fetching Manga details:",
        responseBody: e.message,
        stackTrace: stackTrace,
      );
    } catch (e, stackTrace) {
      if (isClosed || state.selectedManga.id != requestedMangaId) return;
      handleError("Error fetching Manga Details: $e", stackTrace: stackTrace);
    }
  }

  Future<void> _refreshInstalledExtensions() async {
    try {
      final Set<Extension> installedExtensions =
          await _extensionRepositoryAniyomi.getInstalledMangaExtensions(
            state.loggedUser,
          );
      if (isClosed) return;
      emit(state.copyWith(installedExtensions: installedExtensions));
      final Extension? current = state.selectedExtension;
      if (current != null) {
        final Extension? updated = ExtensionIdentity.resolveChoice(
          installedExtensions,
          current,
        );
        if (updated != null && updated != current) {
          emit(state.copyWith(selectedExtension: updated));
        }
      }
    } catch (e, stackTrace) {
      handleError(
        "Failed to reload installed extensions $e",
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _loadInstalledExtensions() async {
    try {
      _logger.i("Loading installed extensions for Aniyomi");
      Set<Extension> installedExtensions = await _extensionRepositoryAniyomi
          .getInstalledMangaExtensions(state.loggedUser);
      if (isClosed) return;
      emit(state.copyWith(installedExtensions: installedExtensions));
      if (_hasDeferredSwitch) {
        // A switch landed before the extensions did: resolve it the way an
        // immediate switch would have (carry-over included), instead of the
        // initial-page path.
        _hasDeferredSwitch = false;
        final Extension? previousExtension = _deferredSwitchPreviousExtension;
        _deferredSwitchPreviousExtension = null;
        await _resolveExtensionForSwitchedManga(
          state.selectedManga,
          previousExtension,
        );
        return;
      }
      // Opening the page never nags (WP #87): no prompt when nothing is saved.
      _setSelectedExtension(state.loggedUser, state.selectedManga);
    } catch (e, stackTrace) {
      handleError(
        "Failed to load installed extensions $e",
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _getMangaInfoFromSelectedExtension(
    Extension selectedExtension,
  ) async {
    final Manga requestedManga = state.selectedManga;
    final int requestedMangaId = requestedManga.id;
    try {
      if (state.installedExtensions.isEmpty) {
        _logger.w("No installed extensions available to fetch manga info.");
        showSnackBarEffect(
          'error_no_installed_extensions',
          messageKey: 'error_no_extensions_install_hint',
          contentType: ContentType.warning,
        );
        return;
      }
      _logger.i(
        "Fetching Manga Info from extension ${selectedExtension.name} for ${requestedManga.title.userPreferred}",
      );
      List<JSManga> mangaResults = await _extensionRepositoryAniyomi
          .getMangaSearchResults(
            requestedManga.title.userPreferred,
            selectedExtension,
          );
      // The page may have been re-pointed at another title while the search
      // ran: those results describe the old title and must not overwrite the
      // cleared state of the title that is open now.
      if (isClosed || state.selectedManga.id != requestedMangaId) {
        _logger.d(
          "Discarding extension results for manga $requestedMangaId, the page moved on.",
        );
        return;
      }
      emit(state.copyWith(extensionMangaResults: mangaResults));
    } catch (e, stackTrace) {
      handleError(
        "Error fetching Manga Info from selected extension: $e",
        stackTrace: stackTrace,
      );
    }
  }

  // Future<void> _getChaptersDetails(User loggedUser, Manga selectedManga) async {
  //   try {
  //     switch (loggedUser.settings.episodeService) {
  //       case EpisodeService.anizip:
  //         _logger.i("Fetching Episodes Details from Anizip for ${state.selectedManga.title}");
  //         late List<EpisodeInfo> episodesInfo;
  //         if (loggedUser.settings.service == Service.anilist) {
  //           episodesInfo = await _episodeRepositoryAnizip.getEpisodeInfo(malId: -1, anilistId: selectedManga.id);
  //         } else {
  //           episodesInfo = await _episodeRepositoryAnizip.getEpisodeInfo(malId: selectedManga.idMal, anilistId: -1);
  //         }
  //         emit(state.copyWith(episodesInfo: episodesInfo));
  //       case EpisodeService.kitsu:
  //         _logger.i("Fetching Episodes Details from Kitsu for ${state.selectedManga.title}");
  //     }
  //   } on HttpServerException catch (e, stackTrace) {
  //     handleError("Error fetching Episodes details:", responseBody: e.message, stackTrace: stackTrace);
  //   } catch (e, stackTrace) {
  //     handleError("Error fetching Episodes Details: $e", stackTrace: stackTrace);
  //   }
  // }

  Future<void> _getMangaBanners(User loggedUser) async {
    try {
      _logger.i(
        "Fetching Manga Banners for ${state.selectedManga.title.userPreferred}",
      );
      List<String> banners = await _mangaRepository.getMediaCoverImages(
        loggedUser,
      );
      emit(state.copyWith(banners: banners));
    } on HttpServerException catch (e, stackTrace) {
      handleError(
        "Error fetching Manga banners:",
        responseBody: e.message,
        stackTrace: stackTrace,
      );
    } catch (e, stackTrace) {
      handleError("Error fetching Manga Banners: $e", stackTrace: stackTrace);
    }
  }

  /// Opens the read-only character dialog from the already-loaded list.
  void openCharacterDialog(MediaCharacter character) {
    showWidgetDialogEffect(dialog: CharacterDialog(character: character));
  }

  /// Handles a tap on a chapter button in the manga details page.
  ///
  /// Named after the anime-side equivalent (`openAnimeServerSelectionDrawer`).
  /// There is no manga reader in the app yet, so this only gives feedback
  /// instead of silently swallowing the tap.
  void openMangaServerSelectionDrawer(BuildContext context, int chapterIndex) {
    if (isClosed) return;
    _logger.i(
      "Chapter ${chapterIndex + 1} pressed for ${state.selectedManga.title.userPreferred}",
    );
    // Nothing to pick from: point at the Extensions tab instead of asking for a
    // selection the dropdown cannot offer.
    if (state.installedExtensions.isEmpty) {
      _logger.w("No installed extensions to fetch chapters.");
      showSnackBarEffect(
        'error_no_installed_extensions',
        messageKey: 'error_no_extensions_open_tab',
        contentType: ContentType.warning,
      );
      return;
    }
    if (state.selectedExtension == null) {
      _logger.w("No extension selected to fetch chapters.");
      showSnackBarEffect(
        'error_no_extension_selected',
        messageKey: 'error_select_extension_chapters',
        contentType: ContentType.warning,
      );
      return;
    }
    showSnackBarEffect(
      'common_manga_reader',
      messageKey: 'error_manga_reader_unavailable',
      contentType: ContentType.warning,
    );
  }

  Future<void> _setSelectedExtension(
    User loggedUser,
    Manga selectedManga, {
    Extension? carriedExtension,
  }) async {
    final int requestedMangaId = selectedManga.id;
    try {
      Extension? savedExtension;
      switch (loggedUser) {
        case AnilistUserModel _:
        case ShikimoriUserModel _:
        case MalUserModel _:
          SettingsModel userSettings = loggedUser.settings as SettingsModel;
          savedExtension = ExtensionChoiceKeys.readManga(
            settings: userSettings,
            manga: selectedManga,
            loggedUser: loggedUser,
          );
        case LocalUserModel _:
      }
      if (isClosed || state.selectedManga.id != requestedMangaId) return;
      final Extension? resolvedSaved = ExtensionIdentity.resolveChoice(
        state.installedExtensions,
        savedExtension,
      );
      if (savedExtension != null && resolvedSaved == null) {
        _logger.w(
          "Saved extension ${savedExtension.name} (${savedExtension.pkg}, ${savedExtension.lang}) no longer matches an installed extension; leaving the saved choice untouched",
        );
      }
      if (resolvedSaved != null) {
        if (state.selectedExtension != null) return;
        await _selectMangaExtension(resolvedSaved, persist: false);
        return;
      }
      // An unresolved saved choice is ignored without persisting a fallback:
      // valid installed entries below are selected/auto-selected as if nothing
      // had been saved.
      if (carriedExtension != null) {
        // Switching titles from a loaded screen implies the user is already in
        // that extension, so the choice is carried over instead of prompting.
        _logger.i(
          "Carrying extension ${carriedExtension.name} over to manga ${selectedManga.id}.",
        );
        emit(state.copyWith(selectedExtension: carriedExtension));
        await _getMangaInfoFromSelectedExtension(carriedExtension);
        return;
      }
      if (isClosed) return;
      // Nothing to restore (WP #87/#88): the page stays silent, and the warning
      // fires when the user taps a chapter without a selected extension.
      _logger.d(
        "No saved extension found for manga ${selectedManga.id}; leaving the pick to the user.",
      );
    } catch (e, stackTrace) {
      handleError(
        "Error setting selected extension: $e",
        stackTrace: stackTrace,
      );
    }
  }
}
