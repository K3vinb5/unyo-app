// External dependencies
import 'dart:async';
import 'dart:io';

import 'package:hive_ce/hive.dart';
import 'package:logger/logger.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelfio;
import 'package:url_launcher/url_launcher.dart';

// Internal dependencies
import 'package:meta/meta.dart';
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/dto/shikimori/shikimori_token_entity.dart';
import 'package:unyo/core/services/api/dto/shikimori/shikimori_user_rates_anime_query_entity.dart';
import 'package:unyo/core/services/api/dto/shikimori/shikimori_user_rates_manga_query_entity.dart';
import 'package:unyo/core/services/api/dto/shikimori/shikimori_viewer_query_entity.dart';
import 'package:unyo/core/services/api/graphql/graphql_response.dart';
import 'package:unyo/core/services/api/graphql/graphql_service.dart';
import 'package:unyo/core/services/api/graphql/queries/shikimori_queries.dart' as shikimori_queries;
import 'package:unyo/core/services/api/shikimori/shikimori_auth_service.dart';
import 'package:unyo/data/models/shikimori/media/shikimori_anime_model.dart';
import 'package:unyo/data/models/shikimori/media/shikimori_list_status_policy.dart';
import 'package:unyo/data/models/shikimori/media/shikimori_manga_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/oauth/oauth_callback_handler.dart';
import 'package:unyo/data/oauth/oauth_callback_page.dart';
import 'package:unyo/data/oauth/oauth_login_coordinator.dart';
import 'package:unyo/data/oauth/oauth_state.dart';
import 'package:unyo/data/repositories/repository_mixin.dart';
import 'package:unyo/data/repositories/user_box_removal.dart';
import 'package:unyo/data/repositories/user_provider_reconciliation.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/manga.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/user_repository.dart';

/// Shikimori **account** provider (WP #64 subpart (c)).
///
/// Mirrors [UserRepositoryAnilist]: a localhost shelf server catches the OAuth
/// redirect on the same `:9999/auth` callback AniList uses, the code is swapped
/// for a token pair, `currentUser` names the account, and the model goes to its
/// own Hive box. Lists come from GraphQL `userRates` (one document per target
/// type), writes from REST v2 through [ShikimoriUserRateService].
///
/// Status folding (decision 5) lives in [ShikimoriListStatusPolicy]:
/// `watching` + `rewatching` → `Watching`, `planned` → `Planning`,
/// `completed` → `Completed`, `on_hold` → `Paused`, `dropped` → `Dropped`.
class UserRepositoryShikimori with RepositoryMixin implements UserRepository {
  /// Shikimori's GraphQL `limit` cap, and the page size of every list read.
  static const int pageSize = 50;

  /// Safety stop so a runaway pagination can never turn into a hot loop
  /// (the API allows 90 requests/minute): 40 pages = 2 000 entries per status.
  static const int maxPagesPerStatus = 40;

  static const String usersBoxName = "shikimoriUsers";

  final Logger _logger = sl<Logger>();
  final GraphQLService _shikimoriGraphQLService = sl<GraphQLService>(
    instanceName: config.shikimoriGraphQlService,
  );
  final ShikimoriAuthService _authService = sl<ShikimoriAuthService>();
  final UserNotifier _newUserNotifier;
  final UserNotifier _loggedUserNotifier;
  late Box<ShikimoriUserModel> _shikimoriUsersBox;
  /// The callback listener while a login is in flight, `null` once it is closed
  /// (or before the first login).
  HttpServer? _server;

  /// The last listener's close, kept so a later [closeLoginServer] or
  /// [attemptCreateUser] can await it: the success path closes fire-and-forget.
  Future<void>? _serverClose;

  /// How long the shared `:9999` callback may sit without a successful login
  /// before it closes itself (WP #163). An abandoned login must not keep the
  /// port bound for the AniList twin.
  final Duration _loginServerTimeout;

  /// Reaps the login that owns the current [_server]. Cancelled by
  /// [_closeLoginServer], and replaced by the next [attemptCreateUser].
  Timer? _loginServerTimer;

  /// The login attempt currently in flight, or `null` once it ends.
  OAuthLoginAttempt? _attempt;

  /// Global owner: only one provider may own a login attempt at a time.
  late final OAuthLoginCoordinator _coordinator;

  /// Creates a fresh random `state` for each attempt (injectable for tests).
  final String Function() _generateState;

  /// Reports a cancelled OAuth consent (`?error=...`) to the app.
  final StreamController<String> _loginCancellations = StreamController<String>.broadcast();

  Stream<String>? get loginCancellations => _loginCancellations.stream;

  /// Reports cancellations, exchange failures and timeouts with their provider.
  final StreamController<OAuthLoginNotice> _loginNotices =
      StreamController<OAuthLoginNotice>.broadcast();

  Stream<OAuthLoginNotice>? get loginNotices => _loginNotices.stream;

  late final OAuthCallbackHandler _loginCallbackHandler = OAuthCallbackHandler(
    providerName: OAuthCallbackPage.shikimoriProviderName,
    logger: _logger,
    currentAttempt: () => _currentAttempt,
    redirectPath: Uri.parse(config.shikimoriRedirectUri).path,
    onLoginSucceeded: _handleLoginSucceeded,
    onLoginCancelled: _handleLoginCancelled,
    onLoginFailed: _handleLoginFailed,
  );

  UserRepositoryShikimori(
    this._newUserNotifier,
    this._loggedUserNotifier, {
    Duration loginServerTimeout = const Duration(minutes: 10),
    String Function()? generateState,
    OAuthLoginCoordinator? coordinator,
  })  : _loginServerTimeout = loginServerTimeout,
        _generateState = generateState ?? OAuthState.generate,
        _coordinator = coordinator ?? OAuthLoginCoordinator.resolve();

  OAuthLoginAttempt? get _currentAttempt {
    final OAuthLoginAttempt? attempt = _attempt;
    return _coordinator.isCurrent(attempt) ? attempt : null;
  }

  bool _isCurrent(OAuthLoginAttempt? attempt) => _coordinator.isCurrent(attempt);

  void _ensureCurrent(OAuthLoginAttempt? attempt) {
    if (attempt != null && !_isCurrent(attempt)) {
      throw const OAuthAttemptSuperseded();
    }
  }

  void _notify(OAuthLoginNoticeType type) {
    _loginNotices.add(OAuthLoginNotice(
      provider: OAuthCallbackPage.shikimoriProviderName,
      type: type,
    ));
  }

  @override
  Future<List<User>> fetchAllLoggedInUsers() async {
    _shikimoriUsersBox = await Hive.openBox<ShikimoriUserModel>(usersBoxName);
    return UserProviderReconciliation.reconcile<ShikimoriUserModel>(
      box: _shikimoriUsersBox,
      provider: Service.shikimori,
      logger: _logger,
      withSettings: (ShikimoriUserModel user, SettingsModel settings) => user.copyWith(settings: settings),
    );
  }

  /// Opens the same localhost callback AniList uses and sends the user to the
  /// Shikimori authorization page (`scope=user_rates`, mandatory for writes).
  @override
  Future<void> attemptCreateUser() async {
    _logger.i("Creating Shikimori user");
    final String state = _generateState();
    final OAuthLoginAttempt attempt = await _coordinator.start(
      provider: OAuthCallbackPage.shikimoriProviderName,
      state: state,
      cancel: _cancelActiveLogin,
      bind: (OAuthLoginAttempt attempt) async {
        _attempt = attempt;
        _logger.d("Opening Shikimori login server at ${config.shikimoriRedirectUri}");
        try {
          // Only one provider owns a login at a time (dropped `shared: true`),
          // so the callback can never be load-balanced to a stale listener.
          _server = await bindCallbackServerWithRetry(
            () => shelfio.serve(_handleLoginRequest, 'localhost', 9999),
          );
        } catch (e, stackTrace) {
          _logger.e("Error attempting to open server: $e", stackTrace: stackTrace);
          // Binding failed: the browser has nowhere to redirect to, so it is
          // not opened. The rethrow lets LoginCubit report the failure.
          _attempt = null;
          await _closeLoginServer();
          rethrow;
        }
        _loginServerTimer = Timer(_loginServerTimeout, () => _onLoginTimeout(attempt));
      },
    );
    await _launchAuthorizationPage(attempt);
  }

  @override
  Future<void> updateUserInfo(User user) async {
    if (user is! ShikimoriUserModel) {
      throw StateError("UserRepositoryShikimori only stores ShikimoriUserModel, got ${user.runtimeType}");
    }
    _shikimoriUsersBox = await Hive.openBox<ShikimoriUserModel>(usersBoxName);
    if (!_shikimoriUsersBox.containsKey(user.name)) {
      _logger.w("User ${user.name} is no longer stored in the registered shikimori users, skipping update");
      return;
    }
    _logger.w("User ${user.name} already exists in the registered shikimori users, updating info");
    await _shikimoriUsersBox.put(user.name, user);
    _loggedUserNotifier.updateUser(user);
  }

  /// Drops the row [updateUserInfo] wrote: the box is keyed by `user.name`.
  @override
  Future<void> removeUser(User user) async {
    _shikimoriUsersBox = await Hive.openBox<ShikimoriUserModel>(usersBoxName);
    await UserBoxRemoval.remove<ShikimoriUserModel>(
      box: _shikimoriUsersBox,
      name: user.name,
      boxLabel: 'registered shikimori users',
      logger: _logger,
    );
  }

  @override
  /// [ignoreCache] is forwarded to the GraphQL read: the home screen asks for a
  /// cache-busting reload after a list entry is written (WP #110), and dropping
  /// the flag here served the pre-write list out of `HttpService`'s 20-minute
  /// cache — the list only appeared after a restart.
  Future<List<Anime>> getUserWatchingList(User user, {bool ignoreCache = false}) async {
    final ShikimoriUserModel account = await _authorized(user);
    final List<Anime> watching = <Anime>[];
    for (final String status in ShikimoriListStatusPolicy.shikimoriStatusesFor(ShikimoriListStatusPolicy.current)) {
      watching.addAll(await _fetchAnimeStatus(account, status, ignoreCache: ignoreCache));
    }
    return watching;
  }

  @override
  Future<List<Manga>> getUserReadingList(User user, {bool ignoreCache = false}) async {
    final ShikimoriUserModel account = await _authorized(user);
    final List<Manga> reading = <Manga>[];
    for (final String status in ShikimoriListStatusPolicy.shikimoriStatusesFor(ShikimoriListStatusPolicy.current)) {
      reading.addAll(await _fetchMangaStatus(account, status, ignoreCache: ignoreCache));
    }
    return reading;
  }

  /// Every anime bucket, in the AniList tab order. Empty buckets are omitted: a
  /// tab that cannot hold an entry is noise, and AniList only returns lists the
  /// user actually created.
  @override
  Future<Map<String, List<Anime>>> getUserAnimeLists(User user) async {
    final ShikimoriUserModel account = await _authorized(user);
    final Map<String, List<Anime>> lists = <String, List<Anime>>{};
    for (final String unified in ShikimoriListStatusPolicy.displayOrder) {
      final List<Anime> entries = <Anime>[];
      for (final String status in ShikimoriListStatusPolicy.shikimoriStatusesFor(unified)) {
        entries.addAll(await _fetchAnimeStatus(account, status));
      }
      if (entries.isNotEmpty) {
        lists[ShikimoriListStatusPolicy.displayName(unified)] = entries;
      }
    }
    return lists;
  }

  @override
  Future<Map<String, List<Manga>>> getUserMangaLists(User user) async {
    final ShikimoriUserModel account = await _authorized(user);
    final Map<String, List<Manga>> lists = <String, List<Manga>>{};
    for (final String unified in ShikimoriListStatusPolicy.displayOrder) {
      final List<Manga> entries = <Manga>[];
      for (final String status in ShikimoriListStatusPolicy.shikimoriStatusesFor(unified)) {
        entries.addAll(await _fetchMangaStatus(account, status));
      }
      if (entries.isNotEmpty) {
        lists[ShikimoriListStatusPolicy.displayName(unified)] = entries;
      }
    }
    return lists;
  }

  /// A usable token pair, refreshed (and re-persisted) when the stored access
  /// token passed its 1-day lifetime. Called by the login flow too.
  Future<ShikimoriUserModel> ensureFreshAccessToken(ShikimoriUserModel user) async {
    if (!_authService.isAccessTokenExpired(user)) return user;
    if (user.refreshToken.isEmpty) {
      _logger.w("Shikimori user ${user.name} has no refresh token, keeping the stored token");
      return user;
    }
    final ShikimoriUserModel refreshed = await _authService.withFreshAccessToken(user);
    await updateUserInfo(refreshed);
    return refreshed;
  }

  Future<ShikimoriUserModel> _authorized(User user) async {
    final ShikimoriUserModel account = _requireShikimori(user);
    return ensureFreshAccessToken(account);
  }

  ShikimoriUserModel _requireShikimori(User user) {
    if (user is ShikimoriUserModel) return user;
    throw StateError("UserRepositoryShikimori got a ${user.runtimeType}; route the call by settings.userService");
  }

  Map<String, String> _headers(ShikimoriUserModel user) {
    if (user.accessToken.isEmpty) return config.shikimoriRequestHeaders;
    return _authService.authorizationHeaders(user.accessToken);
  }

  Future<List<Anime>> _fetchAnimeStatus(ShikimoriUserModel user, String status, {bool ignoreCache = false}) async {
    final List<Anime> entries = <Anime>[];
    for (int page = 1; page <= maxPagesPerStatus; page++) {
      final ApiGraphQLResponse<ShikimoriUserRatesAnimeQueryEntity> response = await _queryAnimePage(
        user,
        status: status,
        page: page,
        ignoreCache: ignoreCache,
      );
      final List<ShikimoriUserRatesAnimeQueryUserRates> rates = response.data.userRates;
      entries.addAll(rates.map((ShikimoriUserRatesAnimeQueryUserRates rate) {
        return ShikimoriAnimeModel.fromListEntry(rate.anime);
      }));
      if (rates.length < pageSize) break;
    }
    return entries;
  }

  Future<List<Manga>> _fetchMangaStatus(ShikimoriUserModel user, String status, {bool ignoreCache = false}) async {
    final List<Manga> entries = <Manga>[];
    for (int page = 1; page <= maxPagesPerStatus; page++) {
      final ApiGraphQLResponse<ShikimoriUserRatesMangaQueryEntity> response = await _queryMangaPage(
        user,
        status: status,
        page: page,
        ignoreCache: ignoreCache,
      );
      final List<ShikimoriUserRatesMangaQueryUserRates> rates = response.data.userRates;
      entries.addAll(rates.map((ShikimoriUserRatesMangaQueryUserRates rate) {
        return ShikimoriMangaModel.fromListEntry(rate.manga);
      }));
      if (rates.length < pageSize) break;
    }
    return entries;
  }

  Future<ApiGraphQLResponse<ShikimoriUserRatesAnimeQueryEntity>> _queryAnimePage(
    ShikimoriUserModel user, {
    required String status,
    required int page,
    bool ignoreCache = false,
  }) async {
    final ApiGraphQLResponse<ShikimoriUserRatesAnimeQueryEntity> response =
        await _shikimoriGraphQLService.query<ShikimoriUserRatesAnimeQueryEntity>(
      query: shikimori_queries.shikimoriAnimeUserRatesQuery,
      fromJson: ShikimoriUserRatesAnimeQueryEntity.fromJson,
      ignoreCache: ignoreCache,
      headers: _headers(user),
      variables: <String, dynamic>{
        "userId": user.id,
        "targetType": "Anime",
        "status": status,
        "page": page,
        "limit": pageSize,
      },
    );
    throwIfGraphQlError(response);
    return response;
  }

  Future<ApiGraphQLResponse<ShikimoriUserRatesMangaQueryEntity>> _queryMangaPage(
    ShikimoriUserModel user, {
    required String status,
    required int page,
    bool ignoreCache = false,
  }) async {
    final ApiGraphQLResponse<ShikimoriUserRatesMangaQueryEntity> response =
        await _shikimoriGraphQLService.query<ShikimoriUserRatesMangaQueryEntity>(
      query: shikimori_queries.shikimoriMangaUserRatesQuery,
      fromJson: ShikimoriUserRatesMangaQueryEntity.fromJson,
      ignoreCache: ignoreCache,
      headers: _headers(user),
      variables: <String, dynamic>{
        "userId": user.id,
        "targetType": "Manga",
        "status": status,
        "page": page,
        "limit": pageSize,
      },
    );
    throwIfGraphQlError(response);
    return response;
  }

  Future<void> _launchAuthorizationPage(OAuthLoginAttempt attempt) async {
    if (!_isCurrent(attempt)) return;
    final Uri authUri = config.shikimoriAuthorizationUri(attempt.state);
    // Never log the authorization URL query: it carries the CSRF `state`.
    _logger.i("Launching the Shikimori authorization page");
    if (await canLaunchUrl(authUri)) {
      await launchUrl(authUri);
    } else {
      _logger.e("Could not launch the Shikimori authorization page");
    }
  }

  /// Closes the OAuth callback server and cancels the abandonment timer.
  ///
  /// Safe before a server was ever started and safe to call any number of
  /// times. In this Dart version `HttpServer.close()` stops accepting new
  /// connections without waiting for active responses, so awaiting it does not
  /// deadlock on an in-flight callback.
  Future<void> _closeLoginServer() {
    _loginServerTimer?.cancel();
    _loginServerTimer = null;
    final HttpServer? server = _server;
    if (server != null) {
      _server = null;
      _serverClose = server.close();
    }
    return _serverClose ?? Future<void>.value();
  }

  /// Closes the OAuth callback server early. Safe before the login server was
  /// started and idempotent; used by tests/teardown.
  Future<void> closeLoginServer() async {
    final OAuthLoginAttempt? attempt = _attempt;
    _attempt = null;
    if (attempt != null) {
      _coordinator.finish(attempt);
    }
    await _closeLoginServer();
  }

  Future<void> _cancelActiveLogin() async {
    _attempt = null;
    await _closeLoginServer();
  }

  void _onLoginTimeout(OAuthLoginAttempt attempt) {
    unawaited(_handleLoginTimeout(attempt));
  }

  Future<void> _handleLoginTimeout(OAuthLoginAttempt attempt) async {
    if (!_isCurrent(attempt)) return;
    final Future<void>? exchangeDone = attempt.exchangeDone;
    if (exchangeDone != null) {
      // Let the exchange that was already running settle before timing out.
      await exchangeDone;
      if (!_isCurrent(attempt)) return;
    }
    _logger.i("Shikimori login server timed out, closing it");
    _coordinator.finish(attempt);
    _attempt = null;
    if (!attempt.failedNotified) {
      _notify(OAuthLoginNoticeType.timedOut);
    }
    await _closeLoginServer();
  }

  void _handleLoginSucceeded(OAuthLoginAttempt attempt) {
    if (!_isCurrent(attempt)) return;
    // A completed login consumes the attempt: a replayed callback with the old
    // state must not add a second account.
    _coordinator.finish(attempt);
    _attempt = null;
    unawaited(_closeLoginServer());
  }

  void _handleLoginCancelled(OAuthLoginAttempt attempt, String error) {
    if (!_isCurrent(attempt)) return;
    _coordinator.finish(attempt);
    _attempt = null;
    _notify(OAuthLoginNoticeType.cancelled);
    _loginCancellations.add(error);
    unawaited(_closeLoginServer());
  }

  void _handleLoginFailed(OAuthLoginAttempt attempt) {
    if (!_isCurrent(attempt)) return;
    _notify(OAuthLoginNoticeType.failed);
  }

  Future<shelf.Response> _handleLoginRequest(shelf.Request request) {
    return _loginCallbackHandler.handle(
      request,
      (String code, OAuthLoginAttempt attempt) =>
          createUserFromAccessCode(code, attempt: attempt),
    );
  }

  /// Completes OAuth account creation from the redirect [accessCode]: exchanges
  /// it for tokens, reads the viewer and saves the new row.
  @visibleForTesting
  Future<void> createUserFromAccessCode(String accessCode, {OAuthLoginAttempt? attempt}) async {
    _ensureCurrent(attempt);
    _logger.i("Exchanging the Shikimori authorization code");
    final ShikimoriTokenEntity token = await _authService.exchangeAuthorizationCode(accessCode);
    _ensureCurrent(attempt);
    final ShikimoriUserModel viewer = await _viewer(
      token: token,
      expiresAt: _authService.expiresAtFor(token),
    );
    _ensureCurrent(attempt);
    // Account creation is the only path allowed to insert a row: a stale
    // in-flight update must never resurrect an unlinked account.
    _shikimoriUsersBox = await Hive.openBox<ShikimoriUserModel>(usersBoxName);
    _ensureCurrent(attempt);
    await _shikimoriUsersBox.put(viewer.name, viewer);
    _logger.i("Adding new user ${viewer.name} to the registered shikimori users");
    _loggedUserNotifier.updateUser(viewer);
    _newUserNotifier.updateUser(viewer);
  }

  Future<ShikimoriUserModel> _viewer({required ShikimoriTokenEntity token, required String expiresAt}) async {
    final ApiGraphQLResponse<ShikimoriViewerQueryEntity> response =
        await _shikimoriGraphQLService.query<ShikimoriViewerQueryEntity>(
      query: shikimori_queries.shikimoriViewerQuery,
      fromJson: ShikimoriViewerQueryEntity.fromJson,
      headers: _authService.authorizationHeaders(token.accessToken),
    );
    throwIfGraphQlError(response);
    final ShikimoriViewerQueryEntityCurrentUser currentUser = response.data.currentUser;
    if (currentUser.id.isEmpty) {
      throw const ShikimoriAuthException(401, "currentUser was null: the token is not a viewer token");
    }
    return ShikimoriUserModel(
      id: currentUser.id,
      name: currentUser.nickname,
      // The account provider setting is what every factory routes on; a
      // Shikimori account must carry it from the moment it is created.
      // WP #164: Shikimori is in ProviderCapabilities.metadataProviders, so a
      // new account browses Shikimori details too.
      settings: SettingsModel.empty().copyWith(
        userService: Service.shikimori,
        metadataService: Service.shikimori,
      ),
      avatarImage: currentUser.avatarUrl,
      bannerImage: '',
      accessToken: token.accessToken,
      refreshToken: token.refreshToken,
      accessTokenExpiresAt: expiresAt,
      profileUrl: currentUser.url,
    );
  }
}
