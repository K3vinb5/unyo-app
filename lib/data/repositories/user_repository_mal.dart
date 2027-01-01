// External dependencies
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelfio;
import 'package:url_launcher/url_launcher.dart';

// Internal dependencies
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/dto/mal/mal_token_entity.dart';
import 'package:unyo/core/services/api/dto/mal/mal_user_entity.dart';
import 'package:unyo/core/services/api/dto/mal/mal_user_list_entity.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/api/mal/mal_auth_service.dart';
import 'package:unyo/data/models/mal/media/mal_anime_model.dart';
import 'package:unyo/data/models/mal/media/mal_list_status_policy.dart';
import 'package:unyo/data/models/mal/media/mal_manga_model.dart';
import 'package:unyo/data/models/mal/media/mal_media_mapper.dart';
import 'package:unyo/core/services/api/mal/mal_rate_limiter.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/oauth/oauth_callback_handler.dart';
import 'package:unyo/data/oauth/oauth_callback_page.dart';
import 'package:unyo/data/oauth/oauth_login_coordinator.dart';
import 'package:unyo/data/repositories/user_box_removal.dart';
import 'package:unyo/data/repositories/user_provider_reconciliation.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/manga.dart';
import 'package:unyo/domain/entities/media/title.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/user_repository.dart';

/// MyAnimeList **account** provider (WP #156).
///
/// Mirrors `UserRepositoryShikimori`: a localhost shelf server catches the
/// OAuth redirect, the code is swapped for a token pair, `GET /users/@me` names
/// the account, and the model goes to its own Hive box. Lists come from
/// `GET /users/@me/{animelist,mangalist}`; entry writes go through
/// `MalUserRateService`.
///
/// Differences from the Shikimori twin, deliberate:
///
/// * **own port** (D1): the redirect is `http://localhost:9998/mal-auth` —
///   AniList + Shikimori share `:9999`, a third shelf on that port risks the
///   kernel delivering the redirect to the wrong handler;
/// * **PKCE** (D2): the authorize URL carries a generated `code_verifier`
///   (`plain`) and a CSRF `state`, both verified on the way back;
/// * the read transport is `package:http` (JSON GETs), not `HttpService`:
///   `ignoreCache` is trivially satisfied (there is no 20-minute cache), which
///   is exactly the WP #110 cache-busting contract the home reload needs, and
///   it keeps one transport across the MAL stack (`MalAuthService` bypasses
///   `HttpService` too, its token endpoint is form-urlencoded).
///
/// Status folding lives in [MalListStatusPolicy]; the shared request budget in
/// [MalRateLimiter] (≤ 2 req/s — MAL answers 403 when throttled).
class UserRepositoryMal implements UserRepository {
  /// MAL's `limit` cap (the docs default to 100), so one page is one request.
  static const int pageSize = 1000;

  /// Safety stop so a runaway pagination can never turn into a hot loop:
  /// 40 pages = 40 000 entries per status.
  static const int maxPagesPerStatus = 40;

  static const String usersBoxName = "malUsers";

  /// Node fields the list fetches request (the default payload is only
  /// id/title/main_picture). `list_status` is mandatory — without it the
  /// status object is omitted from every node. The nested fields are the ones
  /// MAL omits from a bare `list_status`/`my_list_status`: without them a read
  /// cannot see the rewatch counter and the next write would reset it to 0.
  static const String animeListFields =
      'list_status{num_times_rewatched,is_rewatching,start_date,finish_date},alternative_titles,start_date,end_date,mean,num_episodes,media_type,status,genres,nsfw,popularity';
  static const String mangaListFields =
      'list_status{num_times_reread,is_rereading,start_date,finish_date},alternative_titles,start_date,end_date,mean,num_volumes,num_chapters,media_type,status,genres,nsfw,popularity';

  final Logger _logger = sl<Logger>();
  final MalAuthService _authService = sl<MalAuthService>();
  MalRateLimiter get _rateLimiter => sl<MalRateLimiter>();
  final UserNotifier _newUserNotifier;
  final UserNotifier _loggedUserNotifier;
  final http.Client _client;
  late Box<MalUserModel> _malUsersBox;

  /// The callback listener while a login is in flight, `null` once it is closed
  /// (or before the first login).
  HttpServer? _server;

  /// The last listener's close, kept so a later [closeLoginServer] or
  /// [attemptCreateUser] can await it: the success path closes fire-and-forget.
  Future<void>? _serverClose;

  /// How long the OAuth callback server may sit without a successful login
  /// before it closes itself (WP #163). A login abandoned in the browser must
  /// not leave :9998 bound forever.
  final Duration _loginServerTimeout;

  /// Reaps an abandoned login. Cancelled by [_closeLoginServer].
  Timer? _loginServerTimer;

  /// The login attempt currently in flight, or `null` once it ends. Carries
  /// this attempt's PKCE verifier and CSRF state (D2).
  OAuthLoginAttempt? _attempt;

  /// Global owner: only one provider may own a login attempt at a time.
  late final OAuthLoginCoordinator _coordinator;

  /// One in-flight token refresh per account: every path (list reads, writes,
  /// login) shares it, so a rotated refresh token is never exchanged twice.
  final Map<String, ({Future<MalUserModel> future, bool forced})> _refreshesInFlight =
      <String, ({Future<MalUserModel> future, bool forced})>{};

  /// Reports a cancelled OAuth consent (`?error=...`) to the app. Nullable so
  /// mocks in tests that do not care about cancellation need no stubbing.
  final StreamController<String> _loginCancellations = StreamController<String>.broadcast();

  Stream<String>? get loginCancellations => _loginCancellations.stream;

  /// Reports cancellations, exchange failures and timeouts with their provider.
  final StreamController<OAuthLoginNotice> _loginNotices =
      StreamController<OAuthLoginNotice>.broadcast();

  Stream<OAuthLoginNotice>? get loginNotices => _loginNotices.stream;

  late final OAuthCallbackHandler _loginCallbackHandler = OAuthCallbackHandler(
    providerName: OAuthCallbackPage.myAnimeListProviderName,
    logger: _logger,
    currentAttempt: () => _currentAttempt,
    redirectPath: Uri.parse(config.malRedirectUri).path,
    onLoginSucceeded: _handleLoginSucceeded,
    onLoginCancelled: _handleLoginCancelled,
    onLoginFailed: _handleLoginFailed,
  );

  UserRepositoryMal(
    this._newUserNotifier,
    this._loggedUserNotifier, {
    http.Client? client,
    Duration loginServerTimeout = const Duration(minutes: 10),
    OAuthLoginCoordinator? coordinator,
  })  : _client = client ?? http.Client(),
        _loginServerTimeout = loginServerTimeout,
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
      provider: OAuthCallbackPage.myAnimeListProviderName,
      type: type,
    ));
  }

  @override
  Future<List<User>> fetchAllLoggedInUsers() async {
    _malUsersBox = await Hive.openBox<MalUserModel>(usersBoxName);
    return UserProviderReconciliation.reconcile<MalUserModel>(
      box: _malUsersBox,
      provider: Service.mal,
      logger: _logger,
      withSettings: (MalUserModel user, SettingsModel settings) => user.copyWith(settings: settings),
    );
  }

  /// Opens the MAL callback on its own port and sends the user to the
  /// authorization page (`scope=write:users`, mandatory for list writes).
  @override
  Future<void> attemptCreateUser() async {
    _logger.i("Creating MyAnimeList user");
    final String codeVerifier = _authService.generateCodeVerifier();
    final String state = _authService.generateState();
    final Uri redirect = Uri.parse(config.malRedirectUri);
    final OAuthLoginAttempt attempt = await _coordinator.start(
      provider: OAuthCallbackPage.myAnimeListProviderName,
      state: state,
      codeVerifier: codeVerifier,
      cancel: _cancelActiveLogin,
      bind: (OAuthLoginAttempt attempt) async {
        _attempt = attempt;
        _logger.d("Opening MyAnimeList login server at ${config.malRedirectUri}");
        try {
          // D1: own port, no `shared` — the AniList/Shikimori shelf owns :9999.
          _server = await bindCallbackServerWithRetry(
            () => shelfio.serve(_handleLoginRequest, redirect.host, redirect.port),
          );
        } catch (e, stackTrace) {
          _logger.e("Error attempting to open the MyAnimeList login server: $e", stackTrace: stackTrace);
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
    if (user is! MalUserModel) {
      throw StateError("UserRepositoryMal only stores MalUserModel, got ${user.runtimeType}");
    }
    _malUsersBox = await Hive.openBox<MalUserModel>(usersBoxName);
    if (!_malUsersBox.containsKey(user.name)) {
      _logger.w("User ${user.name} is no longer stored in the registered MyAnimeList users, skipping update");
      return;
    }
    _logger.w("User ${user.name} already exists in the registered MyAnimeList users, updating info");
    await _malUsersBox.put(user.name, user);
    _loggedUserNotifier.updateUser(user);
  }

  /// Drops the row [updateUserInfo] wrote: the box is keyed by `user.name`.
  @override
  Future<void> removeUser(User user) async {
    _malUsersBox = await Hive.openBox<MalUserModel>(usersBoxName);
    await UserBoxRemoval.remove<MalUserModel>(
      box: _malUsersBox,
      name: user.name,
      boxLabel: 'registered MyAnimeList users',
      logger: _logger,
    );
  }

  @override
  /// [ignoreCache] is accepted for interface parity: these reads never cache
  /// (see the class comment), so a forced reload is the default behaviour.
  Future<List<Anime>> getUserWatchingList(User user, {bool ignoreCache = false}) async {
    final MalUserModel account = await _authorized(user);
    final List<Anime> watching = <Anime>[];
    for (final String status in MalListStatusPolicy.malStatusesFor(
      MalListStatusPolicy.current,
      target: MalListTarget.anime,
    )) {
      watching.addAll(await _fetchAnimeStatus(account, status));
    }
    return watching;
  }

  @override
  Future<List<Manga>> getUserReadingList(User user, {bool ignoreCache = false}) async {
    final MalUserModel account = await _authorized(user);
    final List<Manga> reading = <Manga>[];
    for (final String status in MalListStatusPolicy.malStatusesFor(
      MalListStatusPolicy.current,
      target: MalListTarget.manga,
    )) {
      reading.addAll(await _fetchMangaStatus(account, status));
    }
    return reading;
  }

  /// Every anime bucket, in the AniList tab order. Empty buckets are omitted: a
  /// tab that cannot hold an entry is noise, and AniList only returns lists the
  /// user actually created.
  @override
  Future<Map<String, List<Anime>>> getUserAnimeLists(User user) async {
    final MalUserModel account = await _authorized(user);
    final Map<String, List<Anime>> lists = <String, List<Anime>>{};
    for (final String unified in MalListStatusPolicy.displayOrder) {
      final List<Anime> entries = <Anime>[];
      for (final String status in MalListStatusPolicy.malStatusesFor(
        unified,
        target: MalListTarget.anime,
      )) {
        entries.addAll(await _fetchAnimeStatus(account, status));
      }
      if (entries.isNotEmpty) {
        lists[MalListStatusPolicy.displayName(unified)] = entries;
      }
    }
    return lists;
  }

  @override
  Future<Map<String, List<Manga>>> getUserMangaLists(User user) async {
    final MalUserModel account = await _authorized(user);
    final Map<String, List<Manga>> lists = <String, List<Manga>>{};
    for (final String unified in MalListStatusPolicy.displayOrder) {
      final List<Manga> entries = <Manga>[];
      for (final String status in MalListStatusPolicy.malStatusesFor(
        unified,
        target: MalListTarget.manga,
      )) {
        entries.addAll(await _fetchMangaStatus(account, status));
      }
      if (entries.isNotEmpty) {
        lists[MalListStatusPolicy.displayName(unified)] = entries;
      }
    }
    return lists;
  }

  /// A usable token pair, refreshed once per account when the stored access
  /// token passed its lifetime. Every path (login, list reads, list writes)
  /// calls this, and concurrent callers share one in-flight refresh.
  Future<MalUserModel> ensureFreshAccessToken(MalUserModel user, {bool force = false}) async {
    final String key = user.name;
    final ({Future<MalUserModel> future, bool forced})? inFlight = _refreshesInFlight[key];
    if (inFlight != null) {
      if (!force || inFlight.forced) return inFlight.future;
      // A forced caller (401 on a rejected token) must not receive the
      // rejected token from a non-forced call that found the row "valid".
      final MalUserModel waited = await inFlight.future;
      if (waited.accessToken.isNotEmpty && waited.accessToken != user.accessToken) {
        return waited;
      }
      return ensureFreshAccessToken(user, force: true);
    }
    late final Future<MalUserModel> refresh;
    refresh = _refreshAccessToken(user, force: force).whenComplete(() {
      if (identical(_refreshesInFlight[key]?.future, refresh)) _refreshesInFlight.remove(key);
    });
    _refreshesInFlight[key] = (future: refresh, forced: force);
    return refresh;
  }

  Future<MalUserModel> _refreshAccessToken(MalUserModel user, {required bool force}) async {
    // Re-read the stored row first: another path may already have rotated the
    // pair while this caller held a stale copy in memory.
    _malUsersBox = await Hive.openBox<MalUserModel>(usersBoxName);
    final MalUserModel stored = _malUsersBox.get(user.name) ?? user;
    if (force) {
      // Another path may already have replaced the rejected access token.
      if (stored.accessToken.isNotEmpty && stored.accessToken != user.accessToken) {
        return stored;
      }
    } else if (!_authService.isAccessTokenExpired(stored)) {
      return stored;
    }
    if (stored.refreshToken.isEmpty) {
      _logger.w("MyAnimeList user ${stored.name} has no refresh token, keeping the stored token");
      return stored;
    }
    final MalUserModel refreshed = await _authService.withFreshAccessToken(
      force ? stored.copyWith(accessTokenExpiresAt: '') : stored,
    );
    // Persist only the token fields, and only over a row that still exists:
    // the settings may have changed while the refresh was in flight, and a
    // removed account must not be resurrected by writing a whole user back.
    final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(usersBoxName);
    final MalUserModel? latest = box.get(stored.name);
    if (latest == null) {
      _logger.w("MyAnimeList account ${stored.name} was removed while refreshing, keeping the fresh pair in memory only");
      return refreshed;
    }
    final MalUserModel merged = latest.copyWith(
      accessToken: refreshed.accessToken,
      refreshToken: refreshed.refreshToken,
      accessTokenExpiresAt: refreshed.accessTokenExpiresAt,
    );
    await box.put(merged.name, merged);
    _loggedUserNotifier.updateUser(merged);
    return merged;
  }

  Future<MalUserModel> _authorized(User user) async {
    final MalUserModel account = _requireMal(user);
    return ensureFreshAccessToken(account);
  }

  MalUserModel _requireMal(User user) {
    if (user is MalUserModel) return user;
    throw StateError("UserRepositoryMal got a ${user.runtimeType}; route the call by settings.userService");
  }

  Future<List<Anime>> _fetchAnimeStatus(MalUserModel user, String status) async {
    final List<Anime> entries = <Anime>[];
    for (int page = 0; page < maxPagesPerStatus; page++) {
      final MalUserListEntity response = await _queryListPage(
        user,
        target: MalListTarget.anime,
        status: status,
        offset: page * pageSize,
      );
      entries.addAll(response.data.map((MalUserListEntityData entry) => _toAnime(entry.node)));
      if (response.data.length < pageSize) break;
      if (response.paging.next.isEmpty) break;
    }
    return entries;
  }

  Future<List<Manga>> _fetchMangaStatus(MalUserModel user, String status) async {
    final List<Manga> entries = <Manga>[];
    for (int page = 0; page < maxPagesPerStatus; page++) {
      final MalUserListEntity response = await _queryListPage(
        user,
        target: MalListTarget.manga,
        status: status,
        offset: page * pageSize,
      );
      entries.addAll(response.data.map((MalUserListEntityData entry) => _toManga(entry.node)));
      if (response.data.length < pageSize) break;
      if (response.paging.next.isEmpty) break;
    }
    return entries;
  }

  Future<MalUserListEntity> _queryListPage(
    MalUserModel user, {
    required MalListTarget target,
    required String status,
    required int offset,
  }) async {
    final String fields =
        target == MalListTarget.anime ? animeListFields : mangaListFields;
    final Uri uri = Uri.parse('${config.malApiBase}/users/@me/${target.wireValue}list')
        .replace(queryParameters: <String, String>{
      'status': status,
      'fields': fields,
      'limit': pageSize.toString(),
      'offset': offset.toString(),
      'nsfw': 'true',
    });
    Future<MalUserListEntity> attempt(MalUserModel account) async {
      await _rateLimiter.acquire(reason: "GET users/@me/${target.wireValue}list $status");
      return MalUserListEntity.fromJson(
        await _getJson(uri, _authService.authorizationHeaders(account.accessToken)),
      );
    }
    final MalUserModel current = await ensureFreshAccessToken(user);
    try {
      return await attempt(current);
    } on HttpServerException catch (e) {
      if (e.statusCode != 401) rethrow;
      _logger.w("MyAnimeList list read answered 401, refreshing the token and retrying once");
      final MalUserModel retried = await ensureFreshAccessToken(current, force: true);
      return attempt(retried);
    }
  }

  Future<Map<String, dynamic>> _getJson(Uri uri, Map<String, String> headers) async {
    final http.Request request = http.Request('GET', uri)..headers.addAll(headers);
    final Future<http.Response> exchange = () async {
      final http.StreamedResponse streamed = await _client.send(request);
      return await http.Response.fromStream(streamed);
    }();
    final http.Response response;
    try {
      response = await exchange.timeout(config.malRequestTimeout);
    } on TimeoutException {
      _logger.e("GET $uri timed out after ${config.malRequestTimeout.inSeconds} s");
      throw HttpTimeoutException("GET $uri timed out after ${config.malRequestTimeout.inSeconds} s");
    } on SocketException catch (e) {
      _logger.e("GET $uri hit a socket error: $e");
      throw HttpNetworkException("GET $uri failed: ${e.message}");
    } on http.ClientException catch (e) {
      _logger.e("GET $uri hit a client error: $e");
      throw HttpNetworkException("GET $uri failed: ${e.message}");
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpServerException(response.statusCode, response.body);
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<void> _launchAuthorizationPage(OAuthLoginAttempt attempt) async {
    if (!_isCurrent(attempt)) return;
    final Uri url = _authService.buildAuthorizationUrl(
      codeVerifier: attempt.codeVerifier,
      state: attempt.state,
    );
    // Never log the authorize URL query: it carries the PKCE `code_challenge`
    // (which is the plain verifier) and the CSRF `state`.
    _logger.i("Launching MyAnimeList authorization page");
    // A missing browser (or a headless CI) must not fail the login flow: the
    // loopback server stays open either way (style rule: degrade silently).
    try {
      if (await canLaunchUrl(url)) {
        await launchUrl(url);
        return;
      }
      _logger.e("Could not launch the MyAnimeList authorization page");
    } catch (e, stackTrace) {
      _logger.e("Could not launch the MyAnimeList authorization page: $e", stackTrace: stackTrace);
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
    _logger.i("MyAnimeList login server timed out, closing it");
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
      (String code, OAuthLoginAttempt attempt) => _createUser(code, attempt),
    );
  }

  Future<void> _createUser(String accessCode, OAuthLoginAttempt attempt) async {
    _ensureCurrent(attempt);
    _logger.i("Exchanging the MyAnimeList authorization code");
    final MalTokenEntity token = await _authService.exchangeAuthorizationCode(
      accessCode,
      codeVerifier: attempt.codeVerifier,
    );
    _ensureCurrent(attempt);
    final MalUserModel account = await _profile(
      token: token,
      expiresAt: _authService.expiresAtFor(token),
    );
    _ensureCurrent(attempt);
    // Account creation is the only path allowed to insert a row: a stale
    // in-flight update must never resurrect an unlinked account.
    _malUsersBox = await Hive.openBox<MalUserModel>(usersBoxName);
    _ensureCurrent(attempt);
    await _malUsersBox.put(account.name, account);
    _logger.i("Adding new user ${account.name} to the registered MyAnimeList users");
    _loggedUserNotifier.updateUser(account);
    _newUserNotifier.updateUser(account);
  }

  /// `GET /users/@me` with the fresh Bearer token: the account identity the
  /// model stores (id/name/avatar; MAL has no banner).
  Future<MalUserModel> _profile({required MalTokenEntity token, required String expiresAt}) async {
    await _rateLimiter.acquire(reason: "GET users/@me");
    final Map<String, dynamic> json = await _getJson(
      Uri.parse('${config.malApiBase}/users/@me'),
      _authService.authorizationHeaders(token.accessToken),
    );
    final MalUserEntity me = MalUserEntity.fromJson(json);
    if (me.name.isEmpty) {
      throw const MalAuthException(401, "users/@me was empty: the token is not a viewer token");
    }
    return MalUserModel(
      id: me.id.toString(),
      name: me.name,
      // The account provider setting is what every factory routes on; a
      // MyAnimeList account must carry it from the moment it is created.
      // WP #164: MAL is tracker-only (not in
      // ProviderCapabilities.metadataProviders) — its Anime/MangaRepositoryMal
      // metadata methods are UnimplementedError stubs, so a MAL account keeps
      // the working AniList default for details/presentation.
      settings: SettingsModel.empty().copyWith(
        userService: Service.mal,
        metadataService: Service.anilist,
      ),
      avatarImage: me.picture,
      bannerImage: '',
      accessToken: token.accessToken,
      refreshToken: token.refreshToken,
      accessTokenExpiresAt: expiresAt,
      profileUrl: 'https://myanimelist.net/profile/${me.name}',
    );
  }

  Anime _toAnime(MalUserListEntityDataNode node) {
    // The record keeps its MAL provenance: MediaProvenance.ofAnime must route
    // it through the MAL pivot instead of treating it as an AniList record.
    return MalAnimeModel(
      id: node.id,
      idMal: node.id,
      title: _title(node),
      averageScore: _scoreOutOfHundred(node.mean),
      bannerImage: '',
      countryOfOrigin: 'JP',
      coverImage: _coverImage(node),
      description: '',
      duration: 0,
      endDate: _date(node.endDate),
      startDate: _date(node.startDate),
      episodes: node.numEpisodes,
      genres: node.genres.map((MalUserListEntityDataNodeGenres genre) => genre.name).toList(),
      format: _format(node.mediaType),
      isAdult: _isAdult(node.nsfw),
      popularity: node.popularity,
      meanScore: _scoreOutOfHundred(node.mean),
      season: '',
      isFavourite: false,
      status: _status(node.status),
      nextAiringEpisode: MalAnimeModel.noNextAiringEpisode,
    );
  }

  Manga _toManga(MalUserListEntityDataNode node) {
    return MalMangaModel(
      id: node.id,
      idMal: node.id,
      title: _title(node),
      averageScore: _scoreOutOfHundred(node.mean),
      bannerImage: '',
      chapters: node.numChapters,
      countryOfOrigin: 'JP',
      coverImage: _coverImage(node),
      description: '',
      endDate: _date(node.endDate),
      startDate: _date(node.startDate),
      genres: node.genres.map((MalUserListEntityDataNodeGenres genre) => genre.name).toList(),
      format: _format(node.mediaType),
      isAdult: _isAdult(node.nsfw),
      popularity: node.popularity,
      meanScore: _scoreOutOfHundred(node.mean),
      status: _status(node.status),
      isFavourite: false,
    );
  }

  TitleModel _title(MalUserListEntityDataNode node) {
    final String english = node.alternativeTitles.en.trim();
    final String native = node.alternativeTitles.ja.trim();
    String preferred = node.title.trim();
    if (preferred.isEmpty) preferred = english;
    if (preferred.isEmpty) preferred = native;
    return TitleModel(
      romaji: node.title,
      english: english,
      nativeTitle: native,
      userPreferred: preferred,
    );
  }

  String _coverImage(MalUserListEntityDataNode node) {
    if (node.mainPicture.large.trim().isNotEmpty) return node.mainPicture.large;
    return node.mainPicture.medium;
  }

  /// MAL scores are 0–10 floats; the domain's `averageScore`/`meanScore` are
  /// 0–100 ints (AniList scale), same as the Shikimori mapper.
  int _scoreOutOfHundred(double score) {
    if (score <= 0) return 0;
    return (score * 10).round();
  }

  /// `2012-07-01` / `2012-07` / `2012` → `d/m/yyyy` with `0` for an unstated
  /// component, the shape the Shikimori/AniList mappers produce.
  String _date(String isoDate) => MalMediaMapper.date(isoDate);

  /// MAL `media_type` (`tv`/`movie`/`ova`/`manga`/`novel`/…) → the AniList
  /// format vocabulary the domain uses (same normalisation as
  /// `ShikimoriMediaMapper.animeFormat`).
  String _format(String mediaType) {
    switch (mediaType.trim().toLowerCase()) {
      case 'tv':
        return 'TV';
      case 'movie':
        return 'MOVIE';
      case 'ova':
        return 'OVA';
      case 'ona':
        return 'ONA';
      case 'special':
        return 'SPECIAL';
      case 'music':
        return 'MUSIC';
      case 'manga':
        return 'MANGA';
      case 'novel':
        return 'NOVEL';
      case 'one_shot':
        return 'ONE_SHOT';
      default:
        return mediaType.toUpperCase();
    }
  }

  /// MAL airing/publishing status → the AniList vocabulary
  /// (`finished_airing` → `FINISHED`, `not_yet_published` → `NOT_YET_RELEASED`).
  String _status(String status) {
    switch (status.trim().toLowerCase()) {
      case 'finished_airing':
      case 'finished_publishing':
        return 'FINISHED';
      case 'currently_airing':
      case 'currently_publishing':
        return 'RELEASING';
      case 'not_yet_aired':
      case 'not_yet_published':
        return 'NOT_YET_RELEASED';
      default:
        return status.toUpperCase();
    }
  }

  /// MAL `nsfw` is a tier: `white` is safe, `gray`/`black` are not.
  bool _isAdult(String nsfw) {
    final String tier = nsfw.trim().toLowerCase();
    return tier == 'gray' || tier == 'black';
  }
}
