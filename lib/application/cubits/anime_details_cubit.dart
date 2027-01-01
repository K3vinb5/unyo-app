import 'dart:async';
import 'dart:math';
import 'package:auto_route/auto_route.dart';
import 'package:awesome_snackbar_content/awesome_snackbar_content.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart' hide Title;
import 'package:fuzzywuzzy/fuzzywuzzy.dart';
import 'package:unyo_lib/jmodels/jsanime.dart';
import 'package:unyo_lib/jmodels/jsepisode.dart';
import 'package:unyo_lib/jmodels/jvideo.dart';
import 'package:logger/logger.dart';
import 'package:unyo/application/cubits/effect_mixin.dart';
import 'package:unyo/application/cubits/list_entry_freshness.dart';
import 'package:unyo/application/cubits/media_list_entry_editing.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/anime_details_state.dart';
import 'package:unyo/application/states/episode_count.dart';
import 'package:bloc/bloc.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/anime_genres_notifier.dart';
import 'package:unyo/core/notification/anime_notifier.dart';
import 'package:unyo/core/notification/episode_info_notifier.dart';
import 'package:unyo/core/notification/episodes_notifier.dart';
import 'package:unyo/core/notification/extension_notifier.dart';
import 'package:unyo/core/notification/media_list_entry_notifier.dart';
import 'package:unyo/core/notification/media_list_notifier.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/notification/video_info_notifier.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/extensions/extension_choice_keys.dart';
import 'package:unyo/core/services/extensions/extension_check_error.dart';
import 'package:unyo/core/services/extensions/extension_identity.dart';
import 'package:unyo/core/services/media/media_provenance.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/local/user/local_user_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';
import 'package:unyo/domain/repositories/user_repository.dart';
import 'package:unyo/domain/repositories/episode_repository.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/anime_details.dart';
import 'package:unyo/domain/entities/media/entry_authenticated_details.dart';
import 'package:unyo/domain/entities/media/episode_info.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/extension/video.dart' as ext;
import 'package:unyo/domain/entities/list/media_list.dart';
import 'package:unyo/domain/entities/list/media_list_entry.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/entities/media/video_info.dart';
import 'package:unyo/core/services/media/media_id_service.dart';
import 'package:unyo/core/services/media/media_link_candidate.dart';
import 'package:unyo/core/services/media/media_link_exception.dart';
import 'package:unyo/core/services/media/media_link_proposal.dart';
import 'package:unyo/domain/utils/episode_list.dart';
import 'package:unyo/domain/entities/media/media_character.dart';
import 'package:unyo/presentation/dialogs/anime_details_media_entry_dialog.dart';
import 'package:unyo/presentation/dialogs/character_dialog.dart';
import 'package:unyo/presentation/drawers/anime_server_selection_drawer.dart';
import 'package:unyo/presentation/widgets/media_link_dialog.dart';
import 'package:unyo/presentation/widgets/styled/unyo_date_picker.dart';
import 'package:unyo/presentation/widgets/text/text_utils.dart';

/// Picks the first non-empty title field for log lines, so a fetch never logs
/// an empty title just because the preferred one is missing (Shikimori entries
/// without an English title map to an empty [Title.userPreferred]).
String logTitleFor(Title title) {
  if (title.userPreferred.isNotEmpty) return title.userPreferred;
  if (title.english.isNotEmpty) return title.english;
  if (title.romaji.isNotEmpty) return title.romaji;
  return title.nativeTitle;
}

class AnimeDetailsCubit extends Cubit<AnimeDetailsState> with EffectMixin<AnimeDetailsState> {
  // Repositories
  final AnimeRepository _animeRepository;
  final EpisodeRepository _episodeRepository;
  final ExtensionRepositoryAniyomi _extensionRepositoryAniyomi;
  final UserRepository _userRepository;

  // Services
  final MediaIdService _mediaIdService;

  /// Question the link dialog is currently asking, if any.
  MediaLinkProposal? _mediaLinkProposal;

  /// Extension the page was showing when a switch arrived before
  /// [AnimeDetailsState.installedExtensions] had loaded. The load callback
  /// consumes it, so a deferred switch resolves exactly like an immediate one
  /// (saved mapping first, then this extension, never a prompt).
  Extension? _deferredSwitchPreviousExtension;

  /// Whether a title switch is waiting for the installed extensions to load.
  bool _hasDeferredSwitch = false;

  // Notifiers / Subscriptions
  final UserNotifier _loggedUserNotifier;
  final AnimeNotifier _selectedAnimeNotifier;
  final AnimeGenresNotifier _selectedAnimeAdvancedSearchGenresFilters;
  final MediaListNotifier _selectedMediaListNotifier;
  final VideoInfoNotifier _videoInfoNotifier;
  final EpisodesInfoNotifier _episodesInfoNotifier;
  final MediaListEntryNotifier _mediaListEntryNotifier;
  final ExtensionNotifier _selectedExtensionNotifier;
  final EpisodesNotifier _selectedEpisodesNotifier;
  final ReloadNotifier _reloadNotifier;
  late StreamSubscription<Anime> _selectedAnimeSubscription;
  late StreamSubscription<User> _loggedUserSubscription;
  late StreamSubscription<MediaList> _selectedMediaListSubscription;
  late StreamSubscription<ReloadType> _reloadSubscription;

  /// Episode-fetch generation. A switch of episode provider starts a newer
  /// fetch while the previous one may still be in flight; the older completion
  /// must not overwrite the newer provider's rows in the state or in
  /// [EpisodesInfoNotifier].
  int _episodesFetchGeneration = 0;

  /// True only after the current title's list entry was read successfully.
  /// A save without a successful read would write an empty/guessed entry, so
  /// [updateMediaListEntry] refuses until this is set.
  bool _entryReadSucceeded = false;

  /// One save/delete at a time: a double tap sends one request and the editor
  /// buttons are disabled while this is true.
  bool _isSaving = false;

  /// Bumped on every real title switch so late replies (including one from an
  /// in-flight save or delete) cannot land on the new title.
  int _titleGeneration = 0;

  /// Read sequence counter: a newer read supersedes an older one.
  int _listReadSequence = 0;

  /// Freshness tokens: a read begun during or before a save/delete must not
  /// overwrite the values that write produced.
  final ListEntryFreshness _listFreshness = ListEntryFreshness();

  // Logger
  final Logger _logger = sl<Logger>();

  AnimeDetailsCubit(
    this._animeRepository,
    this._episodeRepository,
    this._loggedUserNotifier,
    this._selectedAnimeNotifier,
    this._selectedAnimeAdvancedSearchGenresFilters,
    this._selectedMediaListNotifier,
    this._videoInfoNotifier,
    this._extensionRepositoryAniyomi,
    this._userRepository,
    this._episodesInfoNotifier,
    this._mediaListEntryNotifier,
    this._selectedExtensionNotifier,
    this._selectedEpisodesNotifier,
    this._reloadNotifier,
    this._mediaIdService,
  ) : super(
        AnimeDetailsState(
          loggedUser: UserModel.empty(),
          selectedMediaList: MediaListModel.empty(),
          selectedAnime: AnimeModel.empty(),
          mediaListEntry: MediaListEntryModel.empty(),
          newMediaListEntry: MediaListEntryModel.empty(),
          characters: (false, []),
          recommendations: (false, []),
          episodesInfo: [],
          episodesLoaded: false,
          banners: [],
          alternateImage: '',
          installedExtensions: {},
          selectedExtension: null,
          userLoaded: false,
          animeServerDialogReady: false,
          animeServerDialogLoading: false,
          extensionAnimeResults: [],
          selectedAnimeResultIndex: 0,
          extensionEpisodeResults: EpisodeList.empty,
          extensionVideoResults: [],
        ),
      ) {
    _init();
  }

  @override
  AnimeDetailsState copyStateWithEffects(AnimeDetailsState state, List<AppEffect> effects) {
    return state.copyWith(effects: effects);
  }

  @override
  Future<void> close() {
    _loggedUserSubscription.cancel();
    _selectedAnimeSubscription.cancel();
    _selectedMediaListSubscription.cancel();
    _reloadSubscription.cancel();
    return super.close();
  }

  @override
  Logger get logger => _logger;

  void _init() {
    _loggedUserSubscription = _loggedUserNotifier.userStream.listen((loggedUser) {
      emit(state.copyWith(loggedUser: loggedUser));
      if (!state.userLoaded) {
        _getAnimeBanners(loggedUser);
        emit(state.copyWith(userLoaded: true));
      }
    });
    _selectedAnimeSubscription = _selectedAnimeNotifier.animeStream.listen((anime) {
      _handleSelectedAnimeChanged(anime);
    });
    _selectedMediaListSubscription = _selectedMediaListNotifier.mediaListStream.listen((mediaList) {
      emit(state.copyWith(selectedMediaList: mediaList));
    });
    _reloadSubscription = _reloadNotifier.reloadStream.listen((reloadType) {
      if (reloadType == ReloadType.videoMediaListEntryUpdated) {
        // Show what the player saved first: the reload below may fail, and an
        // edit based on the old entry would undo that progress.
        if (_mediaListEntryNotifier.currentEntryRead) {
          // The player wrote this, so reads that began earlier are stale.
          final int titleId = state.selectedAnime.id;
          _listFreshness.beginWrite(titleId);
          _listFreshness.endWrite(titleId);
          _emitMediaListEntry(
            _mediaListEntryNotifier.currentMediaListEntry,
            token: _listFreshness.beginRead(titleId),
          );
        }
        _logger.i("Reloading Anime Details due to video media list entry update");
        _getUserMediaListEntry(state.loggedUser, state.selectedAnime, ignoreCache: true);
      }
      if (reloadType == ReloadType.animeMediaListEntryUpdated) {
        _logger.i("Reloading Anime Details due to anime media list entry update");
        _getUserMediaListEntry(state.loggedUser, state.selectedAnime, ignoreCache: true);
      }
      if (reloadType == ReloadType.newEpisodeService) {
        _logger.i("Reloading Anime Details due to new episode service");
        if (state.selectedAnime.id != 0) {
          _getEpisodesDetails(state.loggedUser, state.selectedAnime, ignoreCache: true);
          _getAlternativeImage(state.loggedUser, state.selectedAnime, ignoreCache: true);
        }
      }
      if (reloadType == ReloadType.installedExtensionsChanged) {
        _logger.i("Reloading installed extensions after repository relink");
        _refreshInstalledExtensions();
      }
    });
    _loadInstalledExtensions();
  }

  /// Applies a selection coming from the notifier.
  ///
  /// A different anime id means the open details page was re-pointed at another
  /// title: every per-title extension field (`extensionAnimeResults`,
  /// `extensionEpisodeResults`, ...) still describes the previous title, so it is
  /// reset and the new title is resolved against an extension again. A repeated
  /// emission of the same id is just an echo and must not re-resolve anything.
  void _handleSelectedAnimeChanged(Anime anime) {
    bool isSameTitle = anime.id == state.selectedAnime.id;
    if (isSameTitle) {
      // A repeated emission of the same id is just an echo: refetch what the
      // page already shows, but clear nothing — the resolved state stays.
      final EpisodeList previous = state.extensionEpisodeResults;
      final EpisodeList rebuilt = previous.withTotal(anime.episodes);
      emit(state.copyWith(selectedAnime: anime, extensionEpisodeResults: rebuilt));
      if (!identical(rebuilt, previous)) {
        _selectedEpisodesNotifier.updateSelectedEpisodes(rebuilt);
      }
      _getAnimeDetails(state.loggedUser, anime);
      _getEpisodesDetails(state.loggedUser, anime);
      return;
    }
    Extension? previousExtension = state.selectedExtension;
    _logger.i(
      "Switched anime details to ${logTitleFor(anime.title)} (${anime.id}), resetting the per-title extension state",
    );
    // One cubit serves every anime the user opens, so the previous record's
    // episodes have to go before this one starts loading: they would
    // otherwise be resolved into the new record's episode count and rendered
    // as its rows (the no-AniZip-id path settles the gate without ever
    // replacing them).
    _titleGeneration++;
    _entryReadSucceeded = false;
    _isSaving = false;
    emit(state.copyWith(
      selectedAnime: anime,
      selectedExtension: null,
      extensionAnimeResults: [],
      selectedAnimeResultIndex: 0,
      extensionEpisodeResults: EpisodeList.empty,
      extensionVideoResults: [],
      animeServerDialogReady: false,
      episodesInfo: const <EpisodeInfo>[],
      episodesLoaded: false,
      mediaListEntry: MediaListEntryModel.empty(),
      newMediaListEntry: MediaListEntryModel.empty(),
      mediaLinkUnresolved: false,
      isSaving: false,
    ));
    _mediaListEntryNotifier.updateSelectedMediaListEntry(MediaListEntryModel.empty(), entryRead: false);
    _getAnimeDetails(state.loggedUser, anime);
    _getEpisodesDetails(state.loggedUser, anime);
    _resolveExtensionForSwitchedAnime(anime, previousExtension);
  }

  /// Resolves the extension of [anime] after a title switch: the saved mapping
  /// wins, otherwise the extension the page was already using is carried over.
  /// With neither, the page stays silent — only an episode tap warns.
  Future<void> _resolveExtensionForSwitchedAnime(Anime anime, Extension? previousExtension) async {
    if (state.installedExtensions.isEmpty) {
      // `_loadInstalledExtensions` resolves the then-selected anime once it lands,
      // so resolving here would only fetch twice. Remember that the pending
      // resolution comes from a switch, so the load callback stays silent.
      _deferredSwitchPreviousExtension = previousExtension;
      _hasDeferredSwitch = true;
      _logger.d("Extensions are not loaded yet, leaving the resolution of anime ${anime.id} to the initial load.");
      return;
    }
    final Extension? carriedExtension = ExtensionIdentity.resolveChoice(
      state.installedExtensions,
      previousExtension,
    );
    await _setSelectedExtension(
      state.loggedUser,
      anime,
      carriedExtension: carriedExtension,
    );
  }

  void navigateBackToAnimePage(BuildContext context) {
    _logger.d("Returning to Anime Page");
    popRouteEffect(context);
    // close();
  }

  void navigateToAnimeDetails(Anime anime, MediaList mediaList) {
    _logger.i("Navigating to Anime Details of ${anime.title.userPreferred}");
    _selectedAnimeNotifier.updateSelectedAnime(anime);
    _selectedMediaListNotifier.updateSelectedMediaList(mediaList);
  }

  void navigateToAnimeAdvancedSearchScreenWithFilters(BuildContext context, String newAnimeGenre) {
    _logger.i("Navigating to Anime Advanced Search Filters");
    bool hasAnimeSearchInStack = AutoRouter.of(
      context,
    ).stackData.any((route) => route.name == "AnimeAdvancedSearchRoute");
    if (hasAnimeSearchInStack) {
      _selectedAnimeAdvancedSearchGenresFilters.updateSelectedAnimeGenre(newAnimeGenre);
      popRouteEffect(context);
    } else {
      _selectedAnimeAdvancedSearchGenresFilters.updateSelectedAnimeGenre(newAnimeGenre);
      pushRouteEffect(path: "/animesearch");
    }
  }

  Future<void> navigateToVideoPlayer(ext.Video selectedVideo, int episodeIndex, int videoIndex) async {
    _logger.i("Navigating to Video Player with selected video from ${state.selectedExtension?.name}");
    _mediaListEntryNotifier.updateSelectedMediaListEntry(state.mediaListEntry, entryRead: _entryReadSucceeded);
    _videoInfoNotifier.updateVideoInfo(
        VideoInfoModel(
          currentVideo: selectedVideo,
          alternativeVideos: state.extensionVideoResults,
          videoIndex: videoIndex,
          playlistIndex: episodeIndex,
       )
    );
    pushRouteEffect(path: "/video");
  }

  Future<void> selectAnimeExtension(String? selectedAnimeExtensionName) async {
    final Extension? selectedExtension = ExtensionIdentity.resolveSelection(
      state.installedExtensions,
      selectedAnimeExtensionName,
    );
    if (selectedExtension != null) {
      await _selectAnimeExtension(selectedExtension);
    } else {
      _logger.w("Selected extension $selectedAnimeExtensionName not found among installed extensions.");
      showSnackBarEffect(
        'error_extension_not_found',
        messageKey: 'error_extension_not_installed',
        contentType: ContentType.warning,
      );
    }
  }

  Future<void> _selectAnimeExtension(Extension selectedExtension, {bool persist = true}) async {
    emit(state.copyWith(selectedExtension: selectedExtension));
    _selectedExtensionNotifier.updateSelectedExtension(selectedExtension);
    final User loggedUser = state.loggedUser;
    final Anime selectedAnime = state.selectedAnime;
    if (persist) {
      // Persisting the choice must never block fetching from the extension.
      try {
        final List<String> keys = await ExtensionChoiceKeys.writeKeysAnime(
          anime: selectedAnime,
          loggedUser: loggedUser,
          mediaIdService: _mediaIdService,
        );
        if (isClosed || state.selectedAnime.id != selectedAnime.id) return;
        switch (loggedUser) {
          case AnilistUserModel anilistUserModel:
            await _persistAnimeExtension(
              anilistUserModel,
              anilistUserModel.settings as SettingsModel,
              keys,
              selectedExtension,
            );
          case ShikimoriUserModel shikimoriUserModel:
            await _persistAnimeExtension(
              shikimoriUserModel,
              shikimoriUserModel.settings as SettingsModel,
              keys,
              selectedExtension,
            );
          case MalUserModel malUserModel:
            await _persistAnimeExtension(malUserModel, malUserModel.settings as SettingsModel, keys, selectedExtension);
          case LocalUserModel _:
        }
      } catch (e, stackTrace) {
        _logger.w("Failed to persist the selected extension: $e", stackTrace: stackTrace);
      }
    }
    if (isClosed || state.selectedAnime.id != selectedAnime.id) return;
    await _getAnimeInfoFromSelectedExtension(selectedExtension);
  }

  Future<void> _persistAnimeExtension(
    User user,
    SettingsModel userSettings,
    List<String> keys,
    Extension selectedExtension,
  ) async {
    try {
      final Map<String, Extension> mediaExtensionsConfigUpdated = Map.from(userSettings.mediaExtensionConfigs);
      for (final String key in keys) {
        mediaExtensionsConfigUpdated[key] = selectedExtension;
      }
      switch (user) {
        case AnilistUserModel anilistUserModel:
          await _userRepository.updateUserInfo(
            anilistUserModel.copyWith(
              settings: userSettings.copyWith(mediaExtensionConfigs: mediaExtensionsConfigUpdated),
            ),
          );
        case ShikimoriUserModel shikimoriUserModel:
          await _userRepository.updateUserInfo(
            shikimoriUserModel.copyWith(
              settings: userSettings.copyWith(mediaExtensionConfigs: mediaExtensionsConfigUpdated),
            ),
          );
        case MalUserModel malUserModel:
          await _userRepository.updateUserInfo(
            malUserModel.copyWith(
              settings: userSettings.copyWith(mediaExtensionConfigs: mediaExtensionsConfigUpdated),
            ),
          );
        case LocalUserModel _:
      }
    } catch (e, stackTrace) {
      _logger.w("Failed to persist the selected extension: $e", stackTrace: stackTrace);
    }
  }

  void openAnimeDetailsMediaEntryDialog(BuildContext context) {
    // Opening the editor starts from the stored entry again: a previous failed
    // save must not leak stale edits into the next open.
    emit(state.copyWith(newMediaListEntry: state.mediaListEntry));
    showWidgetDialogEffect(dialog: AnimeDetailsMediaEntryDialog(cubit: this));
  }

  void openCharacterDialog(MediaCharacter character) {
    showWidgetDialogEffect(dialog: CharacterDialog(character: character));
  }

  Future<void> openAnimeServerSelectionDrawer(BuildContext context, int episodeNumber) async {
    if (state.animeServerDialogLoading) return;
    // Nothing to pick from: point at the Extensions tab instead of asking for a
    // selection the dropdown cannot offer.
    if (state.installedExtensions.isEmpty) {
      _logger.w("No installed extensions to fetch episodes.");
      showSnackBarEffect(
        'error_no_installed_extensions',
        messageKey: 'error_no_extensions_open_tab',
        contentType: ContentType.warning,
      );
      return;
    }
    Extension? selectedExtension = state.selectedExtension;
    if (selectedExtension == null) {
      _logger.w("No extension selected to open the server selection drawer.");
      showSnackBarEffect(
        'error_no_extension_selected',
        messageKey: 'error_select_extension_episodes',
        contentType: ContentType.warning,
      );
      return;
    }
    if (state.extensionAnimeResults.isEmpty || state.selectedAnimeResultIndex >= state.extensionAnimeResults.length) {
      _logger.w("Cannot open server selection: no extension anime results available.");
      showSnackBarEffect(
        'error_extension_error_title',
        titleArgs: <String, String>{'extension': selectedExtension.name},
        messageKey: 'error_extension_no_results_try_again',
        contentType: ContentType.warning,
      );
      return;
    }
    // The loading flag is only held while this method is processing, every exit
    // path (including the drawer callback failing) has to release it.
    emit(state.copyWith(animeServerDialogReady: false, animeServerDialogLoading: true, extensionVideoResults: []));
    try {
      // TODO - You may not want to select the found index (selectedAnimeResultIndex) on extensionAnimeResults
      bool canOpenDrawer = await _getEpisodesFromSelectedExtension(
        selectedExtension,
        state.extensionAnimeResults[state.selectedAnimeResultIndex],
      );
      if (!canOpenDrawer) return;
      // Episode buttons pass the episode number they are labelled with; the
      // extension list does not have to start at 1 or be contiguous, so that
      // number has to be resolved against it instead of used as a position.
      final int resolvedEpisodeIndex = state.extensionEpisodeResults.numbering.indexOf(episodeNumber);
      if (resolvedEpisodeIndex < 0) {
        _logger.w("Episode $episodeNumber is not part of the extension episode results.");
        showSnackBarEffect(
          'error_extension_error_title',
          titleArgs: <String, String>{'extension': selectedExtension.name},
          messageKey: 'error_only_n_episodes_found',
          messageArgs: <String, String>{'count': '${state.extensionEpisodeResults.length}'},
          contentType: ContentType.warning,
        );
        return;
      }
      showDrawerDialogEffect(
          drawerDialog: AnimeServerSelectionDrawer(
            cubit: this,
            episodeIndex: resolvedEpisodeIndex,
            onOpen: () async {
              try {
                if (resolvedEpisodeIndex >= state.extensionEpisodeResults.length) {
                  _logger.w("Episode index $resolvedEpisodeIndex is out of bounds for extension episode results.");
                  showSnackBarEffect(
                    'error_extension_error_title',
                    titleArgs: <String, String>{'extension': '${state.selectedExtension?.name}'},
                    messageKey: 'error_only_n_episodes_found',
                    messageArgs: <String, String>{'count': '${state.extensionEpisodeResults.length}'},
                    contentType: ContentType.warning,
                  );
                  return false;
                }
                bool shouldKeepDialog = await _getVideosFromSelectedExtension(
                  state.selectedExtension,
                  state.extensionEpisodeResults[resolvedEpisodeIndex],
                );
                if (!shouldKeepDialog) {
                  if (!isClosed) emit(state.copyWith(animeServerDialogReady: false));
                  return false;
                }
                if (!isClosed) emit(state.copyWith(animeServerDialogReady: true));
                return true;
              } finally {
                if (!isClosed) emit(state.copyWith(animeServerDialogLoading: false));
              }
            },
          ),
          backgroundColor: Colors.black.withValues(alpha: 0.55),
          startPosition: AxisDirection.down
      );
    } finally {
      if (!isClosed) emit(state.copyWith(animeServerDialogLoading: false));
    }
  }

  MediaListEntryModel get _draft {
    final MediaListEntry entry = state.newMediaListEntry;
    return entry is MediaListEntryModel ? entry : MediaListEntryEditing.asModel(entry);
  }

  Future<void> updateMediaListEntry(BuildContext context) async {
    if (_isSaving) return;
    const String operation = "Updating";
    final Anime savedAnime = state.selectedAnime;
    final User savedUser = state.loggedUser;
    final int generation = _titleGeneration;
    _isSaving = true;
    emit(state.copyWith(isSaving: true));
    try {
      if (!await _ensureEntryReadForSave(savedAnime, generation, savedUser)) {
        if (isClosed || generation != _titleGeneration || state.selectedAnime.id != savedAnime.id) return;
        _logger.w("Refusing to save the list entry before it was read successfully");
        showSnackBarEffect(
          'error_list_not_updated',
          messageKey: 'error_generic_message',
          contentType: ContentType.warning,
        );
        return;
      }
      if (isClosed || generation != _titleGeneration || state.selectedAnime.id != savedAnime.id) return;
      final String previousStatus = state.mediaListEntry.status;
      MediaListEntry desiredMediaListEntry = state.newMediaListEntry;
      // The list editor clamps progress into the resolved episode range for
      // display and its slider never reports that clamped initial value back,
      // so persist what the user actually saw instead of an out-of-range value.
      final int savedProgress = EpisodeCount.progressForSave(
        progress: desiredMediaListEntry.progress,
        episodeCount: EpisodeCount.resolve(
          extensionResults: state.extensionEpisodeResults.length,
          episodesInfo: state.episodesInfo.length,
          metadataTotal: state.selectedAnime.episodes,
        ),
      );
      if (savedProgress != desiredMediaListEntry.progress) {
        desiredMediaListEntry = MediaListEntryEditing.asModel(desiredMediaListEntry)
            .copyWith(progress: savedProgress);
        emit(state.copyWith(newMediaListEntry: desiredMediaListEntry));
      }
      if (MediaListEntryModel.isNoStatus(desiredMediaListEntry.status)) {
        _refuseStatuslessSave();
        return;
      }
      _logger.i("$operation Media List Entry to $desiredMediaListEntry");
      final MediaListEntry savedEntry;
      _listFreshness.beginWrite(savedAnime.id);
      try {
        savedEntry = await _animeRepository.updateMediaListEntry(
          desiredMediaListEntry,
          savedAnime,
          savedUser,
          previousStatus: previousStatus,
        );
      } finally {
        _listFreshness.endWrite(savedAnime.id);
      }
      // Home renders the user's current list (and its progress), so *every*
      // successful write has to reload it (WP #110) even if this page closed or
      // moved to another title while the write was in flight.
      _reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated);
      // Taken once: a newer write (from the player, or a second save after coming
      // back to the title) makes both values below stale.
      final ListEntryReadToken writeToken = _listFreshness.beginRead(savedAnime.id);
      final MediaListEntry? freshEntry = await _readEntryAfterWrite(savedAnime, savedUser);
      if (isClosed || state.selectedAnime.id != savedAnime.id) {
        _logger.d("Discarding save reply for anime ${savedAnime.id}, the page moved on.");
        return;
      }
      // The provider now holds this entry. Keep it (entry and draft) before the
      // reloads, so even a failed refresh leaves the next save compared against
      // what is really stored.
      _emitMediaListEntry(savedEntry, token: writeToken);
      if (freshEntry != null) {
        _emitMediaListEntry(freshEntry, token: writeToken);
      }
      _reloadNotifier.emitReload(ReloadType.animeMediaListEntryUpdated);
      if (isClosed || generation != _titleGeneration || state.selectedAnime.id != savedAnime.id) return;
      if (!context.mounted) return;
      popRouteEffect(context);
    } on MediaLinkUnresolvedException catch (e, stackTrace) {
      if (!isClosed && generation == _titleGeneration && state.selectedAnime.id == savedAnime.id) {
        _handleUnresolvedChange(e, stackTrace, user: savedUser, operation: operation);
      }
      await _recoverUnreadEntry(savedUser, savedAnime);
    } on HttpServerException catch (e, stackTrace) {
      if (!isClosed && generation == _titleGeneration && state.selectedAnime.id == savedAnime.id) {
        handleError("Error updating Anime Entry:", responseBody: e.message, stackTrace: stackTrace);
      }
      await _recoverUnreadEntry(savedUser, savedAnime);
    } catch (e, stackTrace) {
      if (!isClosed && generation == _titleGeneration && state.selectedAnime.id == savedAnime.id) {
        handleError("Error updating Anime Entry: $e", stackTrace: stackTrace);
      }
      await _recoverUnreadEntry(savedUser, savedAnime);
    } finally {
      if (!isClosed && generation == _titleGeneration) {
        _isSaving = false;
        emit(state.copyWith(isSaving: false));
      }
    }
  }

  /// Removes the entry from the user's list — the trash action's only path, and
  /// the only delete route the editor has.
  Future<void> removeMediaListEntry(BuildContext context) async {
    if (_isSaving) return;
    const String operation = "Removing";
    final Anime savedAnime = state.selectedAnime;
    final User savedUser = state.loggedUser;
    final int generation = _titleGeneration;
    _isSaving = true;
    emit(state.copyWith(isSaving: true));
    try {
      _logger.i("$operation Media List Entry");
      final MediaListEntry removed;
      _listFreshness.beginWrite(savedAnime.id);
      try {
        removed = await _animeRepository.deleteMediaListEntry(
          savedAnime,
          savedUser,
        );
      } finally {
        _listFreshness.endWrite(savedAnime.id);
      }
      _reloadNotifier.emitReload(ReloadType.homeMediaListEntryUpdated);
      // Taken once: a newer write (from the player, or a second save after coming
      // back to the title) makes both values below stale.
      final ListEntryReadToken writeToken = _listFreshness.beginRead(savedAnime.id);
      final MediaListEntry? freshEntry = await _readEntryAfterWrite(savedAnime, savedUser);
      if (isClosed || state.selectedAnime.id != savedAnime.id) {
        _logger.d("Discarding delete reply for anime ${savedAnime.id}, the page moved on.");
        return;
      }
      // A delete leaves the title on no list: entry and draft become the empty
      // entry and the read state is "read, no entry".
      final MediaListEntry empty = MediaListEntryModel.isNoStatus(removed.status)
          ? removed
          : MediaListEntryModel.empty();
      _emitMediaListEntry(empty, token: writeToken);
      if (freshEntry != null && MediaListEntryModel.isNoStatus(freshEntry.status)) {
        _emitMediaListEntry(freshEntry, token: writeToken);
      }
      _reloadNotifier.emitReload(ReloadType.animeMediaListEntryUpdated);
      if (isClosed || generation != _titleGeneration || state.selectedAnime.id != savedAnime.id) return;
      if (!context.mounted) return;
      popRouteEffect(context);
    } on MediaLinkUnresolvedException catch (e, stackTrace) {
      if (!isClosed && generation == _titleGeneration && state.selectedAnime.id == savedAnime.id) {
        _handleUnresolvedChange(e, stackTrace, user: savedUser, operation: operation);
      }
      await _recoverUnreadEntry(savedUser, savedAnime);
    } on HttpServerException catch (e, stackTrace) {
      if (!isClosed && generation == _titleGeneration && state.selectedAnime.id == savedAnime.id) {
        handleError("Error updating Anime Entry:", responseBody: e.message, stackTrace: stackTrace);
      }
      await _recoverUnreadEntry(savedUser, savedAnime);
    } catch (e, stackTrace) {
      if (!isClosed && generation == _titleGeneration && state.selectedAnime.id == savedAnime.id) {
        handleError("Error updating Anime Entry: $e", stackTrace: stackTrace);
      }
      await _recoverUnreadEntry(savedUser, savedAnime);
    } finally {
      if (!isClosed && generation == _titleGeneration) {
        _isSaving = false;
        emit(state.copyWith(isSaving: false));
      }
    }
  }

  Future<void> _recoverUnreadEntry(User loggedUser, Anime requestedAnime) async {
    // Also after leaving the title and coming back: the read made meanwhile was
    // dropped as stale.
    if (_entryReadSucceeded || isClosed || state.selectedAnime.id != requestedAnime.id) return;
    await _getUserMediaListEntry(loggedUser, requestedAnime, ignoreCache: true);
  }

  void _handleUnresolvedChange(
    Object error,
    StackTrace stackTrace, {
    required User user,
    required String operation,
  }) {
    _logger.w(
      "Skipped the anime list $operation, no verified user-provider entry: $error",
      stackTrace: stackTrace,
    );
    showSnackBarEffect(
      'error_list_not_updated',
      messageKey: 'error_entry_not_matched_account',
      messageArgs: <String, String>{
        'service': TextUtils.capitalize(user.settings.userService.name),
      },
      contentType: ContentType.warning,
    );
  }

  /// The loud refusal of a statusless save — the same warning shape as the
  /// unmatched-entry refusal, so the editor stays open and nothing is written.
  void _refuseStatuslessSave() {
    _logger.w("Refused a list save without a status; pick one or use the trash action");
    showSnackBarEffect(
      'error_list_not_updated',
      messageKey: 'error_entry_needs_status',
      contentType: ContentType.warning,
    );
  }

  /// Ensures the editor has a successfully read entry before saving. If the
  /// metadata load left it unread, retry the read once. The draft is rebased on
  /// the entry just read: fields the user edited stay, all others take the live
  /// value. Entry and draft change together, so a second save after a failed
  /// write does not mistake the empty defaults for edits.
  Future<bool> _ensureEntryReadForSave(Anime requestedAnime, int generation, User loggedUser) async {
    if (_entryReadSucceeded) return true;
    if (requestedAnime.id <= 0) return false;
    final ListEntryReadToken readToken = _listFreshness.beginRead(requestedAnime.id);
    try {
      _logger.i("List entry was not read; retrying the read before saving");
      final MediaListEntry read = await _animeRepository.getMediaListEntry(
        requestedAnime,
        loggedUser,
        ignoreCache: true,
      );
      if (isClosed ||
          generation != _titleGeneration ||
          state.selectedAnime.id != requestedAnime.id ||
          !_listFreshness.isFresh(readToken)) {
        return false;
      }
      _entryReadSucceeded = true;
      emit(state.copyWith(
        mediaListEntry: read,
        newMediaListEntry: MediaListEntryEditing.mergeDraftOntoEntry(
          current: read,
          draft: state.newMediaListEntry,
          baseline: state.mediaListEntry,
        ),
      ));
      _mediaListEntryNotifier.updateSelectedMediaListEntry(read, entryRead: true);
      return true;
    } catch (e, stackTrace) {
      _logger.w("Retried list entry read before save failed: $e", stackTrace: stackTrace);
      return false;
    }
  }

  /// When a save ends, a read started during it is stale, so the entry is read
  /// again with [ignoreCache] to drop a provider cache that kept the old entry.
  /// Returns null if the read fails or a newer write superseded it.
  Future<MediaListEntry?> _readEntryAfterWrite(Anime requestedAnime, User loggedUser) async {
    final ListEntryReadToken token = _listFreshness.beginRead(requestedAnime.id);
    try {
      final MediaListEntry fresh = await _animeRepository.getMediaListEntry(
        requestedAnime,
        loggedUser,
        ignoreCache: true,
      );
      if (!_listFreshness.isFresh(token)) return null;
      return fresh;
    } catch (e, stackTrace) {
      _logger.w("Refreshing the list entry after a written change failed: $e", stackTrace: stackTrace);
      return null;
    }
  }

  Future<void> updateMediaListEntryStatus(String? newStatus) async {
    if (newStatus == null) return;
    try {
      emit(state.copyWith(newMediaListEntry: _draft.copyWith(status: newStatus)));
    } catch (e, stackTrace) {
      handleError("Error updating Anime Entry status: $e", stackTrace: stackTrace);
    }
  }

  Future<void> updateMediaListEntryProgress(int? newProgress) async {
    if (newProgress == null) return;
    try {
      emit(state.copyWith(newMediaListEntry: _draft.copyWith(progress: newProgress)));
    } catch (e, stackTrace) {
      handleError("Error updating Anime Entry progress: $e", stackTrace: stackTrace);
    }
  }

  Future<void> updateMediaListEntryScore(double? newScore) async {
    if (newScore == null) return;
    try {
      emit(state.copyWith(newMediaListEntry: _draft.copyWith(score: newScore)));
    } catch (e, stackTrace) {
      handleError("Error updating Anime Entry score: $e", stackTrace: stackTrace);
    }
  }

  Future<void> updateMediaListEntryRepeat(int? newRepeat) async {
    if (newRepeat == null) return;
    try {
      emit(state.copyWith(newMediaListEntry: _draft.copyWith(repeat: newRepeat)));
    } catch (e, stackTrace) {
      handleError("Error updating Anime Entry repeat: $e", stackTrace: stackTrace);
    }
  }

  Future<void> updateMediaListEntryStartedAt(BuildContext context) async {
    final int generation = _titleGeneration;
    final int requestedAnimeId = state.selectedAnime.id;
    DateTime? selectedDateTime = await showUnyoDatePicker(
      context: context,
      firstDate: MediaListEntryEditing.firstAllowedDate(),
      lastDate: MediaListEntryEditing.lastAllowedDate(),
    );
    if (isClosed || generation != _titleGeneration || state.selectedAnime.id != requestedAnimeId) return;
    if (selectedDateTime == null) return;
    try {
      emit(state.copyWith(
        newMediaListEntry: _draft.copyWith(
          startedAt: [
            selectedDateTime.day.toString(),
            selectedDateTime.month.toString(),
            selectedDateTime.year.toString(),
          ],
        ),
      ));
    } catch (e, stackTrace) {
      handleError("Error updating Anime Entry started at: $e", stackTrace: stackTrace);
    }
  }

  Future<void> updateMediaListEntryCompletedAt(BuildContext context) async {
    final int generation = _titleGeneration;
    final int requestedAnimeId = state.selectedAnime.id;
    DateTime? selectedDateTime = await showUnyoDatePicker(
      context: context,
      firstDate: MediaListEntryEditing.firstAllowedDate(),
      lastDate: MediaListEntryEditing.lastAllowedDate(),
    );
    if (isClosed || generation != _titleGeneration || state.selectedAnime.id != requestedAnimeId) return;
    if (selectedDateTime == null) return;
    try {
      emit(state.copyWith(
        newMediaListEntry: _draft.copyWith(
          completedAt: [
            selectedDateTime.day.toString(),
            selectedDateTime.month.toString(),
            selectedDateTime.year.toString(),
          ],
        ),
      ));
    } catch (e, stackTrace) {
      handleError("Error updating Anime Entry completed at: $e", stackTrace: stackTrace);
    }
  }

  Future<void> _getUserMediaListEntry(User loggedUser, Anime selectedAnime, {bool ignoreCache = false}) async {
    final int requestedAnimeId = selectedAnime.id;
    final int readSequence = ++_listReadSequence;
    final ListEntryReadToken readToken = _listFreshness.beginRead(selectedAnime.id);
    try {
      _logger.i("Fetching User Media List Entry for ${logTitleFor(selectedAnime.title)}");
      MediaListEntry mediaListEntry = await _animeRepository.getMediaListEntry(
        selectedAnime,
        loggedUser,
        ignoreCache: ignoreCache,
      );
      // The page may have switched to another title while the read was in
      // flight, or a save/delete (or a newer read) may have superseded it: that
      // reply must not bring the old values back.
      if (isClosed ||
          state.selectedAnime.id != requestedAnimeId ||
          readSequence != _listReadSequence ||
          !_listFreshness.isFresh(readToken)) {
        _logger.d("Discarding media list entry for anime $requestedAnimeId, the page moved on.");
        return;
      }
      _emitMediaListEntry(mediaListEntry, token: readToken, keepDraft: true);
    } on HttpServerException catch (e, stackTrace) {
      if (isClosed || state.selectedAnime.id != requestedAnimeId) return;
      handleError("Error fetching User Media List entry:", responseBody: e.message, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      if (isClosed || state.selectedAnime.id != requestedAnimeId) return;
      handleError("Error fetching User Media List Entry: $e", stackTrace: stackTrace);
    }
  }

  Future<void> _getAnimeDetails(User loggedUser, Anime selectedAnime) async {
    final int requestedAnimeId = selectedAnime.id;
    final ListEntryReadToken readToken = _listFreshness.beginRead(selectedAnime.id);
    final MediaDetailsSource source;
    try {
      source = await _mediaIdService.detailsSource(selectedAnime, loggedUser);
    } on HttpServerException catch (e, stackTrace) {
      if (isClosed || state.selectedAnime.id != requestedAnimeId) return;
      handleError("Error fetching Anime details:", responseBody: e.message, stackTrace: stackTrace);
      await _getUserMediaListEntry(loggedUser, selectedAnime);
      return;
    } catch (e, stackTrace) {
      if (isClosed || state.selectedAnime.id != requestedAnimeId) return;
      handleError("Error fetching Anime Details: $e", stackTrace: stackTrace);
      await _getUserMediaListEntry(loggedUser, selectedAnime);
      return;
    }
    if (isClosed || state.selectedAnime.id != requestedAnimeId) {
      _logger.d("Discarding details for anime $requestedAnimeId, the page moved on.");
      return;
    }
    // The mapping may have been resolved just now (detailsSource caches it):
    // look once more for a saved extension, unless the user picked one meanwhile.
    if (state.selectedExtension == null && state.installedExtensions.isNotEmpty) {
      await _setSelectedExtension(loggedUser, selectedAnime);
      if (isClosed || state.selectedAnime.id != requestedAnimeId) return;
    }
    if (source.proposal != null) _openMediaLinkDialog(source.proposal!);
    try {
      _logger.i(
        "Fetching Anime Details for ${logTitleFor(selectedAnime.title)} from ${source.service.name}",
      );
      (bool, AnimeDetails) animeDetails = await _animeRepository.getAnimeDetails(
        source.anime,
        loggedUser,
        service: source.service,
      );
      if (isClosed || state.selectedAnime.id != requestedAnimeId) {
        _logger.d("Discarding late details for anime $requestedAnimeId, the page moved on.");
        return;
      }
      emit(
        state.copyWith(
          characters: (animeDetails.$2.characters.isNotEmpty, animeDetails.$2.characters),
          recommendations: (
            animeDetails.$2.recommendedAnimes.isNotEmpty,
            animeDetails.$2.recommendedAnimes,
          ),
          mediaLinkUnresolved: source.isUnresolved,
        ),
      );
      // List state always belongs to the user provider (WP #61 decision 3): a
      // metadata-provider payload must never seed the list editor, or a save
      // would write that provider's (possibly empty) values.
      final bool entryAuthenticated =
          animeDetails.$2 is! EntryAuthenticatedDetails ||
          (animeDetails.$2 as EntryAuthenticatedDetails).entryAuthenticated;
      if (source.service == loggedUser.settings.userService && animeDetails.$1 && entryAuthenticated) {
        _emitMediaListEntry(animeDetails.$2.mediaListEntry, token: readToken, keepDraft: true);
      } else {
        await _getUserMediaListEntry(loggedUser, selectedAnime);
      }
      if (animeDetails.$2.recommendedAnimes.isEmpty) {
        (bool, List<Anime>) trendingAnimes = await _animeRepository.getTrendingAnimes(
          1,
          loggedUser,
        );
        if (isClosed || state.selectedAnime.id != requestedAnimeId) return;
        emit(state.copyWith(recommendations: (trendingAnimes.$1, trendingAnimes.$2.shuffled(Random()))));
      }
      _getAlternativeImage(loggedUser, selectedAnime);
    } on HttpServerException catch (e, stackTrace) {
      if (isClosed || state.selectedAnime.id != requestedAnimeId) return;
      handleError("Error fetching Anime details:", responseBody: e.message, stackTrace: stackTrace);
      await _getUserMediaListEntry(loggedUser, selectedAnime);
    } catch (e, stackTrace) {
      if (isClosed || state.selectedAnime.id != requestedAnimeId) return;
      handleError("Error fetching Anime Details: $e", stackTrace: stackTrace);
      await _getUserMediaListEntry(loggedUser, selectedAnime);
    }
  }

  void _emitMediaListEntry(MediaListEntry mediaListEntry, {
    required ListEntryReadToken token,
    bool keepDraft = false,
  }) {
    if (!_listFreshness.isFresh(token)) {
      _logger.d("Discarding stale media list entry reply.");
      return;
    }
    // A first read that lands while the editor is open keeps what was typed.
    final bool rebase = keepDraft && !_entryReadSucceeded && state.newMediaListEntry != state.mediaListEntry;
    final MediaListEntry draft = rebase
        ? MediaListEntryEditing.mergeDraftOntoEntry(
            current: mediaListEntry,
            draft: state.newMediaListEntry,
            baseline: state.mediaListEntry,
          )
        : mediaListEntry;
    _entryReadSucceeded = true;
    emit(state.copyWith(mediaListEntry: mediaListEntry, newMediaListEntry: draft));
    _mediaListEntryNotifier.updateSelectedMediaListEntry(mediaListEntry, entryRead: true);
  }

  void _openMediaLinkDialog(MediaLinkProposal proposal) {
    _mediaLinkProposal = proposal;
    showWidgetDialogEffect(
      dialog: MediaLinkDialog(
        proposal: proposal,
        onLink: confirmMediaLink,
        onNoneOfThese: declineMediaLink,
        onDismiss: dismissMediaLink,
      ),
    );
  }

  /// "Link" in the confirmation dialog: cache the user's choice and re-render
  /// the details page from the freshly linked metadata entry.
  Future<void> confirmMediaLink(MediaLinkCandidate candidate) async {
    final MediaLinkProposal? proposal = _mediaLinkProposal;
    if (proposal == null) return;
    _mediaLinkProposal = null;
    await _mediaIdService.confirmLink(
      source: proposal.sourceService,
      nativeId: proposal.sourceNativeId,
      candidate: candidate,
    );
    if (isClosed) return;
    await _getAnimeDetails(state.loggedUser, state.selectedAnime);
  }

  /// "None of these": the entry stays unresolved, nothing is linked.
  Future<void> declineMediaLink() async {
    final MediaLinkProposal? proposal = _mediaLinkProposal;
    if (proposal == null) return;
    _mediaLinkProposal = null;
    await _mediaIdService.declineLink(
      source: proposal.sourceService,
      nativeId: proposal.sourceNativeId,
    );
  }

  /// Dialog dismissed without choosing: quietly keep the user-provider
  /// fallback, no mapping is cached.
  void dismissMediaLink() {
    _mediaLinkProposal = null;
  }

  /// Manual "Link metadata entry…" action on an unresolved details page: drop
  /// the remembered miss and run the resolution chain (and its dialog) again.
  Future<void> requestMediaLink() async {
    final Anime selectedAnime = state.selectedAnime;
    final Service provenance = MediaProvenance.ofAnime(selectedAnime);
    final Service metadataService = state.loggedUser.settings.metadataService;
    if (metadataService == provenance) return;
    await _mediaIdService.resetLink(
      source: provenance,
      nativeId: '${selectedAnime.id}',
      target: metadataService,
    );
    if (isClosed) return;
    await _getAnimeDetails(state.loggedUser, selectedAnime);
  }

  Future<void> _refreshInstalledExtensions() async {
    try {
      final Set<Extension> installedExtensions = await _extensionRepositoryAniyomi
          .getInstalledAnimeExtensions(state.loggedUser);
      if (isClosed) return;
      emit(state.copyWith(installedExtensions: installedExtensions));
      final Extension? current = state.selectedExtension;
      if (current != null) {
        final Extension? updated = ExtensionIdentity.resolveChoice(installedExtensions, current);
        if (updated != null && updated != current) {
          emit(state.copyWith(selectedExtension: updated));
          _selectedExtensionNotifier.updateSelectedExtension(updated);
        }
      }
    } catch (e, stackTrace) {
      handleError("Failed to reload installed extensions $e", stackTrace: stackTrace);
    }
  }

  Future<void> _loadInstalledExtensions() async {
    try {
      _logger.i("Loading installed extensions for Aniyomi");
      Set<Extension> installedExtensions = await _extensionRepositoryAniyomi.getInstalledAnimeExtensions(
        state.loggedUser,
      );
      if (isClosed) return;
      emit(state.copyWith(installedExtensions: installedExtensions));
      if (_hasDeferredSwitch) {
        // A switch landed before the extensions did: resolve it the way an
        // immediate switch would have (carry-over included), instead of the
        // initial-page path.
        _hasDeferredSwitch = false;
        final Extension? previousExtension = _deferredSwitchPreviousExtension;
        _deferredSwitchPreviousExtension = null;
        await _resolveExtensionForSwitchedAnime(state.selectedAnime, previousExtension);
        return;
      }
      // Opening the page never nags (WP #87): no prompt when nothing is saved.
      _setSelectedExtension(state.loggedUser, state.selectedAnime);
    } catch (e, stackTrace) {
      handleError("Failed to load installed extensions $e", stackTrace: stackTrace);
    }
  }

  Future<void> _getAnimeInfoFromSelectedExtension(Extension selectedExtension) async {
    final Anime requestedAnime = state.selectedAnime;
    final int requestedAnimeId = requestedAnime.id;
    try {
      if (state.installedExtensions.isEmpty) {
        _logger.w("No installed extensions available to fetch anime info.");
        showSnackBarEffect(
          'error_no_installed_extensions',
          messageKey: 'error_no_extensions_install_hint',
          contentType: ContentType.warning,
        );
        return;
      }
      _logger.i(
        "Fetching Anime Info from extension ${selectedExtension.name} for ${requestedAnime.title.userPreferred}",
      );
      List<JSAnime> animeResults = await _extensionRepositoryAniyomi.getAnimeSearchResults(
        requestedAnime.title.userPreferred,
        selectedExtension,
      );
      if (animeResults.isEmpty) {
        _logger.w("No results found in ${selectedExtension.name} for ${requestedAnime.title.userPreferred}, trying alternative english title.");
        animeResults = await _extensionRepositoryAniyomi.getAnimeSearchResults(
          requestedAnime.title.english,
          selectedExtension,
        );
      }
      if (animeResults.isEmpty) {
        _logger.w("No results found in ${selectedExtension.name} for ${requestedAnime.title.english}, trying alternative native title.");
        animeResults = await _extensionRepositoryAniyomi.getAnimeSearchResults(
          requestedAnime.title.nativeTitle,
          selectedExtension,
        );
      }
      if (animeResults.isEmpty) {
        _logger.w("No results found in ${selectedExtension.name} for ${requestedAnime.title.nativeTitle}, trying alternative romaji title.");
        animeResults = await _extensionRepositoryAniyomi.getAnimeSearchResults(
          requestedAnime.title.romaji,
          selectedExtension,
        );
      }
      int selectedAnimeResultIndex = await _fuzzySelectAnimeResultIndex(requestedAnime, animeResults);
      // The page may have been re-pointed at another title while the searches
      // ran: those results describe the old title, so they are dropped instead
      // of overwriting the state of the title that is open now.
      if (isClosed || state.selectedAnime.id != requestedAnimeId) {
        _logger.d("Discarding extension results for anime $requestedAnimeId, the page moved on.");
        return;
      }
      emit(state.copyWith(extensionAnimeResults: animeResults, selectedAnimeResultIndex: selectedAnimeResultIndex));
      if (animeResults.isNotEmpty) {
        showSnackBarEffect(
          'common_provider_name',
          titleArgs: <String, String>{'name': selectedExtension.name},
          messageKey: 'common_results_found',
          messageArgs: <String, String>{
            'title': '${animeResults[selectedAnimeResultIndex].getTitle()}',
          },
          contentType: ContentType.success,
        );
      } else {
        showSnackBarEffect(
          'common_provider_name',
          titleArgs: <String, String>{'name': selectedExtension.name},
          messageKey: 'error_no_results_in_extension',
          messageArgs: <String, String>{
            'extension': selectedExtension.name,
            'title': requestedAnime.title.userPreferred,
          },
          contentType: ContentType.warning,
        );
      }
    } catch (e, stackTrace) {
      if (isExtensionCheckError(e)) {
        showSnackBarEffect(
          'error_extension_check_title',
          messageKey: 'error_extension_check_message',
          contentType: ContentType.failure,
        );
      } else {
        handleError("Error fetching Anime Info from selected extension: $e", stackTrace: stackTrace);
      }
    }
  }

  Future<int> _fuzzySelectAnimeResultIndex(Anime anime, List<JSAnime> animeResults) async {
    // No candidates to score; 0 is the canonical index for an empty result set
    // (consumers guard on state.extensionAnimeResults.isEmpty before using it).
    if (animeResults.isEmpty) return 0;
    Set<String> animeTitles = {
      anime.title.userPreferred.toLowerCase(),
      if (anime.title.english.isNotEmpty) anime.title.english.toLowerCase(),
      if (anime.title.romaji.isNotEmpty) anime.title.romaji.toLowerCase(),
      if (anime.title.nativeTitle.isNotEmpty) anime.title.nativeTitle.toLowerCase(),
    };
    List<(int, JSAnime)> resultScores = [];
    for (var validTitle in animeTitles) {
      for (var animeResult in animeResults) {
        String testingTitle = animeResult.getTitle().toDartString().toLowerCase();
        int score = tokenSortRatio(validTitle, testingTitle);
        resultScores.add((score, animeResult));
      }
    }
    resultScores.sort((a, b) => b.$1.compareTo(a.$1));
    return animeResults.indexOf(resultScores.first.$2);
  }

  Future<bool> _getEpisodesFromSelectedExtension(
    Extension? selectedExtension,
    JSAnime? selectedJSAnime,
  ) async {
    if (selectedExtension == null) {
      _logger.w("No extension selected to fetch episodes.");
      showSnackBarEffect(
        'error_no_extension_selected',
        messageKey: 'error_select_extension_episodes',
        contentType: ContentType.warning,
      );
      return false;
    } else if (selectedJSAnime == null) {
      _logger.w("No JSAnime selected to fetch episodes.");
      showSnackBarEffect(
        'error_no_anime_selected',
        messageKey: 'error_select_anime_episodes',
        contentType: ContentType.warning,
      );
      return false;
    }
    try {
      final Anime requestedAnime = state.selectedAnime;
      final int requestedAnimeId = requestedAnime.id;
      _logger.i(
        "Fetching Episodes Info from extension ${selectedExtension.name} for ${requestedAnime.title.userPreferred}",
      );
      List<JSEpisode> episodeResults = await _extensionRepositoryAniyomi.getAnimeEpisodeList(
        selectedJSAnime,
        selectedExtension,
      );
      // A switch while the episode list was in flight makes this list describe
      // the previous title; it must not land on the title that is open now.
      if (isClosed || state.selectedAnime.id != requestedAnimeId) return false;
      if (episodeResults.isNotEmpty) {
        List<JSEpisode> sortedEpisodes = episodeResults.sorted((animeEpisode1, animeEpisode2) => animeEpisode1.getEpisode_number().compareTo(animeEpisode2.getEpisode_number()));
        final EpisodeList list = EpisodeList.fromEpisodes(sortedEpisodes, total: state.selectedAnime.episodes);
        emit(state.copyWith(extensionEpisodeResults: list));
        _selectedEpisodesNotifier.updateSelectedEpisodes(list);
        return true;
      } else {
        showSnackBarEffect(
          'common_provider_name',
          titleArgs: <String, String>{'name': selectedExtension.name},
          messageKey: 'error_no_episodes_in_extension',
          messageArgs: <String, String>{
            'extension': selectedExtension.name,
            'title': requestedAnime.title.userPreferred,
          },
          contentType: ContentType.warning,
        );
        return false;
      }
    } catch (e, stackTrace) {
      if (isExtensionCheckError(e)) {
        showSnackBarEffect(
          'error_extension_check_title',
          messageKey: 'error_extension_check_message',
          contentType: ContentType.failure,
        );
      } else {
        handleError("Error fetching Episodes Info from selected extension: $e", stackTrace: stackTrace);
      }
      return false;
    }
  }

  Future<bool> _getVideosFromSelectedExtension(
    Extension? selectedExtension,
    JSEpisode? selectedJSEpisode,
  ) async {
    if (selectedExtension == null) {
      _logger.w("No extension selected to fetch videos.");
      showSnackBarEffect(
        'error_no_extension_selected',
        messageKey: 'error_select_extension_videos',
        contentType: ContentType.warning,
      );
      return false;
    } else if (selectedJSEpisode == null) {
      _logger.w("No JSEpisode selected to fetch videos.");
      showSnackBarEffect(
        'error_no_episode_selected',
        messageKey: 'error_select_episode_videos',
        contentType: ContentType.warning,
      );
      return false;
    }
    try {
      final Anime requestedAnime = state.selectedAnime;
      final int requestedAnimeId = requestedAnime.id;
      _logger.i(
        "Fetching Videos Info from extension ${selectedExtension.name} for ${requestedAnime.title.userPreferred}",
      );
      List<JVideo> videoResults = await _extensionRepositoryAniyomi.getAnimeVideoList(
        selectedJSEpisode,
        selectedExtension,
      );
      // Same race as the episode list: a link list fetched for the previous
      // title must not be offered on the current one.
      if (isClosed || state.selectedAnime.id != requestedAnimeId) return false;
      if (videoResults.isNotEmpty) {
        emit(state.copyWith(extensionVideoResults: videoResults.map((jVideo) => ext.Video.fromJVideo(jVideo)).toList()));
        return true;
      } else {
        showSnackBarEffect(
          'common_provider_name',
          titleArgs: <String, String>{'name': selectedExtension.name},
          messageKey: 'error_no_video_links_in_extension',
          messageArgs: <String, String>{
            'extension': selectedExtension.name,
            'title': requestedAnime.title.userPreferred,
          },
          contentType: ContentType.warning,
        );
        return false;
      }
    } catch (e, stackTrace) {
      if (isExtensionCheckError(e)) {
        showSnackBarEffect(
          'error_extension_check_title',
          messageKey: 'error_extension_check_message',
          contentType: ContentType.failure,
        );
      } else {
        handleError("Error fetching Videos Info from selected extension: $e", stackTrace: stackTrace);
      }
      return false;
    }
  }

  Future<void> _getAlternativeImage(User loggedUser, Anime selectedAnime, {bool ignoreCache = false}) async {
    final int requestedAnimeId = selectedAnime.id;
    try {
      _logger.i("Fetching Alternative Image for ${logTitleFor(selectedAnime.title)}");
      final AniZipLookupIds? ids = AniZipLookupIds.forAnime(selectedAnime);
      if (ids == null) {
        _logger.w("No AniZip-addressable id for ${logTitleFor(selectedAnime.title)} (${MediaProvenance.ofAnime(selectedAnime).name} record, no MAL id)");
        return;
      }
      final String alternateImage = await _episodeRepository.getAlternativeImage(
        malId: ids.malId,
        anilistId: ids.anilistId,
        ignoreCache: ignoreCache,
      );
      if (isClosed || state.selectedAnime.id != requestedAnimeId) return;
      emit(state.copyWith(alternateImage: alternateImage));
    } on HttpServerException catch (e, stackTrace) {
      // Optional data (WP #92 item 3): the details page renders fine without an
      // alternate image, so this failure is logged, not surfaced.
      _logger.w("Error fetching Alternative Image: ${e.message}", error: e, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      // Optional data (WP #92 item 3): logged, never a banner.
      _logger.w("Error fetching Alternative Image", error: e, stackTrace: stackTrace);
    }
  }

  Future<void> _getEpisodesDetails(User loggedUser, Anime selectedAnime, {bool ignoreCache = false}) async {
    final int fetchGeneration = ++_episodesFetchGeneration;
    try {
      _logger.i("Fetching Episodes Details for ${logTitleFor(selectedAnime.title)}");
      final AniZipLookupIds? ids = AniZipLookupIds.forAnime(selectedAnime);
      if (ids == null) {
        _logger.w("No AniZip-addressable id for ${logTitleFor(selectedAnime.title)} (${MediaProvenance.ofAnime(selectedAnime).name} record, no MAL id)");
        // Nothing to look up: settle the gate so the episode rows render the
        // data we already have instead of shimmering forever.
        emit(state.copyWith(episodesLoaded: true));
        return;
      }
      final List<EpisodeInfo> episodesInfo = await _episodeRepository.getEpisodeInfo(
        malId: ids.malId,
        anilistId: ids.anilistId,
        ignoreCache: ignoreCache,
      );
      if (fetchGeneration != _episodesFetchGeneration) {
        _logger.i("Discarding episode details: a newer episode provider fetch has started");
        return;
      }
      emit(state.copyWith(episodesInfo: episodesInfo, episodesLoaded: true));
      _episodesInfoNotifier.updateSelectedEpisodeInfo(episodesInfo);
    } on HttpServerException catch (e, stackTrace) {
      // Mark the list as settled so the episode rows fall back to their
      // data-less rendering instead of shimmering forever.
      emit(state.copyWith(episodesLoaded: true));
      // Optional data (WP #92 item 3): episode metadata is a nice-to-have, so a
      // failed lookup is logged instead of bannered.
      _logger.w("Error fetching Episodes details: ${e.message}", error: e, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      emit(state.copyWith(episodesLoaded: true));
      _logger.w("Error fetching Episodes Details", error: e, stackTrace: stackTrace);
    }
  }

  Future<void> _getAnimeBanners(User loggedUser) async {
    try {
      _logger.i("Fetching Anime Banners");
      List<String> banners = await _animeRepository.getMediaCoverImages(loggedUser);
      if (isClosed) return;
      emit(state.copyWith(banners: banners));
    } on HttpServerException catch (e, stackTrace) {
      handleError("Error fetching Anime banners:", responseBody: e.message, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      handleError("Error fetching Anime Banners: $e", stackTrace: stackTrace);
    }
  }

  Future<void> _setSelectedExtension(User loggedUser, Anime selectedAnime, {Extension? carriedExtension}) async {
    final int requestedAnimeId = selectedAnime.id;
    try {
      Extension? savedExtension;
      switch (loggedUser) {
        case AnilistUserModel _:
        case ShikimoriUserModel _:
        case MalUserModel _:
          SettingsModel userSettings = loggedUser.settings as SettingsModel;
          savedExtension = await ExtensionChoiceKeys.readAnime(
            settings: userSettings,
            anime: selectedAnime,
            loggedUser: loggedUser,
            mediaIdService: _mediaIdService,
          );
        case LocalUserModel _:
      }
      if (isClosed || state.selectedAnime.id != requestedAnimeId) return;
      final Extension? resolvedSaved = ExtensionIdentity.resolveChoice(state.installedExtensions, savedExtension);
      if (savedExtension != null && resolvedSaved == null) {
        _logger.w(
          "Saved extension ${savedExtension.name} (${savedExtension.pkg}, ${savedExtension.lang}) no longer matches an installed extension; leaving the saved choice untouched",
        );
      }
      if (resolvedSaved != null) {
        if (state.selectedExtension != null) return;
        await _selectAnimeExtension(resolvedSaved, persist: false);
        return;
      }
      // An unresolved saved choice is ignored without persisting a fallback:
      // valid installed entries below are selected/auto-selected as if nothing
      // had been saved.
      if (carriedExtension != null) {
        // Switching titles from a loaded screen implies the user is already in
        // that extension, so the choice is carried over instead of prompting.
        _logger.i("Carrying extension ${carriedExtension.name} over to anime ${selectedAnime.id}.");
        emit(state.copyWith(selectedExtension: carriedExtension));
        _selectedExtensionNotifier.updateSelectedExtension(carriedExtension);
        await _getAnimeInfoFromSelectedExtension(carriedExtension);
        return;
      }
      if (isClosed) return;
      // Nothing to restore (WP #87/#88): the page stays silent, and the warning
      // fires when the user taps an episode without a selected extension.
      _logger.d("No saved extension found for anime ${selectedAnime.id}; leaving the pick to the user.");
    } catch (e, stackTrace) {
      handleError("Error setting selected extension: $e", stackTrace: stackTrace);
    }
  }
}
