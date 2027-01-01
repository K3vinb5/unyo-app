// External dependencies
import 'dart:async';
import 'package:bloc/bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:logger/logger.dart';

// Internal dependencies
import 'package:unyo/application/cubits/effect_mixin.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/anime_state.dart';
import 'package:unyo/core/di/locator.dart';

import 'package:unyo/core/notification/anime_genres_notifier.dart';
import 'package:unyo/core/notification/anime_notifier.dart';
import 'package:unyo/core/notification/media_list_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/domain/repositories/anime_repository.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/list/media_list.dart';
import 'package:unyo/domain/entities/user/user.dart';

import '../../core/notification/reload/reload_notifier.dart';

class AnimeCubit extends Cubit<AnimeState> with EffectMixin<AnimeState> {
  final AnimeRepository _animeRepository;
  final UserNotifier _loggedUserNotifier;
  final AnimeNotifier _selectedAnimeNotifier;
  final AnimeGenresNotifier _selectedAnimeAdvancedSearchGenresFilters;
  final MediaListNotifier _selectedMediaListNotifier;
  final ReloadNotifier _reloadNotifier;
  late StreamSubscription<User> _loggedUserSubscription;
  late StreamSubscription<ReloadType> _reloadSubscription;
  bool _refreshInFlight = false;
  bool _refreshQueued = false;
  bool _queuedProviderSwitch = false;
  final Logger _logger = sl<Logger>();

  AnimeCubit(
    this._animeRepository,
    this._loggedUserNotifier,
    this._selectedAnimeNotifier,
    this._selectedAnimeAdvancedSearchGenresFilters,
    this._selectedMediaListNotifier,
    this._reloadNotifier,
  ) : super(
        AnimeState(
          recentlyReleased: (false, []),
          popular: (false, []),
          trending: (false, []),
          recentlyCompleted: (false, []),
          upcoming: (false, []),
          banners: [],
          loggedUser: UserModel.empty(),
          isLoading: true,
          selectionDialogLoading: true,
          userLoaded: false,
        ),
      ) {
    _init();
  }

  @override
  AnimeState copyStateWithEffects(AnimeState state, List<AppEffect> effects) {
    return state.copyWith(effects: effects);
  }

  @override
  Logger get logger => _logger;

  @override
  Future<void> close() {
    _loggedUserSubscription.cancel();
    _reloadSubscription.cancel();
    return super.close();
  }

  // TODO develop some loading states for the widgets and remove the awaits to make the load look faster
  void _init() async {
    _loggedUserSubscription = _loggedUserNotifier.userStream.listen((
      loggedUser,
    ) async {
      emit(state.copyWith(loggedUser: loggedUser));
      if (!state.userLoaded) {
        await _refreshAll(isProviderSwitch: false);
        emit(state.copyWith(userLoaded: true, isLoading: false));
      }
    });
    _reloadSubscription = _reloadNotifier.reloadStream.listen((
      reloadType,
    ) async {
      if (reloadType != ReloadType.newMetadataService) {
        return;
      }
      _logger.i("Reloading Anime Screen due to new metadata service");
      await _refreshAll(isProviderSwitch: true);
    });
  }

  /// The five browse lists, fetched in one place so the initial load and the
  /// metadata-service reload cannot drift apart.
  ///
  /// Refreshes never drop a request: a switch that arrives while a fetch is
  /// running is coalesced and replayed once that fetch settles, because the
  /// running pass started for an older provider (and may even still be the
  /// initial load). Every pass reads [AnimeState.loggedUser] as it fetches, so
  /// the replay always runs against the newest provider.
  Future<void> _refreshAll({required bool isProviderSwitch}) async {
    if (_refreshInFlight) {
      _logger.d("Queueing anime refresh: a refresh is already in flight");
      _refreshQueued = true;
      _queuedProviderSwitch = _queuedProviderSwitch || isProviderSwitch;
      return;
    }
    _refreshInFlight = true;
    try {
      bool providerSwitch = isProviderSwitch;
      do {
        _refreshQueued = false;
        _queuedProviderSwitch = false;
        if (providerSwitch) {
          // Drop the previous provider's rows before refetching: they carry
          // that provider's entity types and must not stay openable.
          _clearLists();
        }
        await _fetchAll(ignoreCache: providerSwitch);
        providerSwitch = _queuedProviderSwitch;
      } while (_refreshQueued);
      if (!isClosed) emit(state.copyWith(isLoading: false));
    } finally {
      _refreshInFlight = false;
    }
  }

  Future<void> _fetchAll({required bool ignoreCache}) async {
    User loggedUser = state.loggedUser;
    await _fetchRecentlyReleased(1, loggedUser, ignoreCache: ignoreCache);
    await _fetchTrending(1, loggedUser, ignoreCache: ignoreCache);
    await _fetchRecentlyCompleted(1, loggedUser, ignoreCache: ignoreCache);
    await _fetchPopular(1, loggedUser, ignoreCache: ignoreCache);
    await _fetchUpcoming(1, loggedUser, ignoreCache: ignoreCache);
  }

  void _clearLists() {
    emit(
      state.copyWith(
        recentlyReleased: (false, []),
        trending: (false, []),
        recentlyCompleted: (false, []),
        popular: (false, []),
        upcoming: (false, []),
        banners: [],
        recentlyReleasedFailed: false,
        trendingFailed: false,
        recentlyCompletedFailed: false,
        popularFailed: false,
        upcomingFailed: false,
        isLoading: true,
      ),
    );
  }

  Future<void> retryRecentlyReleased() async {
    final User loggedUser = state.loggedUser;
    emit(state.copyWith(recentlyReleasedFailed: false));
    await _fetchRecentlyReleased(1, loggedUser, ignoreCache: true);
  }

  Future<void> retryTrending() async {
    final User loggedUser = state.loggedUser;
    emit(state.copyWith(trendingFailed: false));
    await _fetchTrending(1, loggedUser, ignoreCache: true);
  }

  Future<void> retryRecentlyCompleted() async {
    final User loggedUser = state.loggedUser;
    emit(state.copyWith(recentlyCompletedFailed: false));
    await _fetchRecentlyCompleted(1, loggedUser, ignoreCache: true);
  }

  Future<void> retryPopular() async {
    final User loggedUser = state.loggedUser;
    emit(state.copyWith(popularFailed: false));
    await _fetchPopular(1, loggedUser, ignoreCache: true);
  }

  Future<void> retryUpcoming() async {
    final User loggedUser = state.loggedUser;
    emit(state.copyWith(upcomingFailed: false));
    await _fetchUpcoming(1, loggedUser, ignoreCache: true);
  }

  void navigateToCalendar(BuildContext context) {
    _logger.i("Navigating to Anime Calendar");
    pushRouteEffect(path: "/calendar");
  }

  void navigateToAdvancedSearch(BuildContext context) {
    _logger.i("Navigating to Anime Advanced Search");
    _selectedAnimeAdvancedSearchGenresFilters.updateSelectedAnimeGenre("");
    pushRouteEffect(path: "/animesearch");
  }

  void navigateToAnimeDetails(Anime anime, MediaList mediaList) {
    _logger.i("Navigating to Anime Details of ${anime.title.userPreferred}");
    _selectedAnimeNotifier.updateSelectedAnime(anime);
    _selectedMediaListNotifier.updateSelectedMediaList(mediaList);
    pushRouteEffect(path: "/animedetails");
  }

  Future<void> _fetchRecentlyReleased(
    int page,
    User loggedUser, {
    bool ignoreCache = false,
  }) async {
    final Service requestedService = loggedUser.settings.metadataService;
    try {
      _logger.i("Fetching recently released anime");
      (bool, List<Anime>) recentlyReleased = await _animeRepository
          .getRecentlyReleasedAnimes(
            page,
            loggedUser,
            ignoreCache: ignoreCache,
          );
      if (isClosed ||
          state.loggedUser.settings.metadataService != requestedService)
        return;
      emit(
        state.copyWith(
          recentlyReleased: recentlyReleased,
          recentlyReleasedFailed: !recentlyReleased.$1,
        ),
      );
    } on HttpServerException catch (e, stackTrace) {
      if (!isClosed &&
          state.loggedUser.settings.metadataService == requestedService)
        emit(state.copyWith(recentlyReleasedFailed: true));
      handleError(
        "Failed to fetch recently released anime:",
        responseBody: e.message,
        stackTrace: stackTrace,
      );
    } catch (e, stackTrace) {
      if (!isClosed &&
          state.loggedUser.settings.metadataService == requestedService)
        emit(state.copyWith(recentlyReleasedFailed: true));
      handleError(
        "Failed to fetch recently released anime $e",
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _fetchTrending(
    int page,
    User loggedUser, {
    bool ignoreCache = false,
  }) async {
    final Service requestedService = loggedUser.settings.metadataService;
    try {
      _logger.i("Fetching trending anime");
      (bool, List<Anime>) trending = await _animeRepository.getTrendingAnimes(
        page,
        loggedUser,
        ignoreCache: ignoreCache,
      );
      if (isClosed ||
          state.loggedUser.settings.metadataService != requestedService)
        return;
      // The home carousel prefers titles that ship a real banner: a cover is
      // only the fallback when the provider has no banners at all (MAL/Jikan
      // v4 always answers `bannerImage: ''`), and the carousel paints that
      // fallback as a contained poster, never a stretched banner.
      final List<Anime> withBanners = trending.$2
          .where((Anime anime) => anime.bannerImage.isNotEmpty)
          .toList();
      final List<Anime> heroCandidates = withBanners.isNotEmpty
          ? withBanners
          : trending.$2
                .where((Anime anime) => anime.coverImage.isNotEmpty)
                .toList();
      final List<Anime> banners = heroCandidates.sublist(
        0,
        heroCandidates.length > 20 ? 20 : heroCandidates.length,
      );
      emit(
        state.copyWith(
          trending: trending,
          trendingFailed: !trending.$1,
          banners: page == 1 && trending.$1 ? banners : state.banners,
        ),
      );
    } on HttpServerException catch (e, stackTrace) {
      if (!isClosed &&
          state.loggedUser.settings.metadataService == requestedService)
        emit(state.copyWith(trendingFailed: true));
      handleError(
        "Failed to fetch trending anime:",
        responseBody: e.message,
        stackTrace: stackTrace,
      );
    } catch (e, stackTrace) {
      if (!isClosed &&
          state.loggedUser.settings.metadataService == requestedService)
        emit(state.copyWith(trendingFailed: true));
      handleError("Failed to fetch trending anime $e", stackTrace: stackTrace);
    }
  }

  Future<void> _fetchPopular(
    int page,
    User loggedUser, {
    bool ignoreCache = false,
  }) async {
    final Service requestedService = loggedUser.settings.metadataService;
    try {
      _logger.i("Fetching popular anime");
      (bool, List<Anime>) popular = await _animeRepository.getPopularAnimes(
        page,
        loggedUser,
        ignoreCache: ignoreCache,
      );
      if (isClosed ||
          state.loggedUser.settings.metadataService != requestedService)
        return;
      emit(state.copyWith(popular: popular, popularFailed: !popular.$1));
    } on HttpServerException catch (e, stackTrace) {
      if (!isClosed &&
          state.loggedUser.settings.metadataService == requestedService)
        emit(state.copyWith(popularFailed: true));
      handleError(
        "Failed to fetch popular anime:",
        responseBody: e.message,
        stackTrace: stackTrace,
      );
    } catch (e, stackTrace) {
      if (!isClosed &&
          state.loggedUser.settings.metadataService == requestedService)
        emit(state.copyWith(popularFailed: true));
      handleError("Failed to fetch popular anime $e", stackTrace: stackTrace);
    }
  }

  Future<void> _fetchRecentlyCompleted(
    int page,
    User loggedUser, {
    bool ignoreCache = false,
  }) async {
    final Service requestedService = loggedUser.settings.metadataService;
    try {
      _logger.i("Fetching recently completed anime");
      (bool, List<Anime>) recentlyCompleted = await _animeRepository
          .getRecentlyCompletedAnimes(
            page,
            loggedUser,
            ignoreCache: ignoreCache,
          );
      if (isClosed ||
          state.loggedUser.settings.metadataService != requestedService)
        return;
      emit(
        state.copyWith(
          recentlyCompleted: recentlyCompleted,
          recentlyCompletedFailed: !recentlyCompleted.$1,
        ),
      );
    } on HttpServerException catch (e, stackTrace) {
      if (!isClosed &&
          state.loggedUser.settings.metadataService == requestedService)
        emit(state.copyWith(recentlyCompletedFailed: true));
      handleError(
        "Failed to fetch recently completed anime:",
        responseBody: e.message,
        stackTrace: stackTrace,
      );
    } catch (e, stackTrace) {
      if (!isClosed &&
          state.loggedUser.settings.metadataService == requestedService)
        emit(state.copyWith(recentlyCompletedFailed: true));
      handleError(
        "Failed to fetch recently completed anime $e",
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _fetchUpcoming(
    int page,
    User loggedUser, {
    bool ignoreCache = false,
  }) async {
    final Service requestedService = loggedUser.settings.metadataService;
    try {
      _logger.i("Fetching upcoming anime");
      (bool, List<Anime>) upcoming = await _animeRepository.getUpcomingAnimes(
        page,
        loggedUser,
        ignoreCache: ignoreCache,
      );
      if (isClosed ||
          state.loggedUser.settings.metadataService != requestedService)
        return;
      emit(state.copyWith(upcoming: upcoming, upcomingFailed: !upcoming.$1));
    } on HttpServerException catch (e, stackTrace) {
      if (!isClosed &&
          state.loggedUser.settings.metadataService == requestedService)
        emit(state.copyWith(upcomingFailed: true));
      handleError(
        "Failed to fetch upcoming anime:",
        responseBody: e.message,
        stackTrace: stackTrace,
      );
    } catch (e, stackTrace) {
      if (!isClosed &&
          state.loggedUser.settings.metadataService == requestedService)
        emit(state.copyWith(upcomingFailed: true));
      handleError("Failed to fetch upcoming anime $e", stackTrace: stackTrace);
    }
  }
}
