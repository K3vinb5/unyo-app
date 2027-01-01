// External dependencies
import 'dart:async';
import 'dart:io';
import 'package:hive_ce/hive.dart';
import 'package:logger/logger.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelfio;
import 'package:unyo/core/services/api/dto/anilist/auth_token_dto.dart';
import 'package:unyo/core/services/api/dto/anilist/media_collection_graphql_entity.dart';
import 'package:unyo/data/models/anilist/media/anilist_anime_model.dart';
import 'package:unyo/data/models/anilist/media/anilist_manga_model.dart';
import 'package:meta/meta.dart';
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
import 'package:url_launcher/url_launcher.dart';

//Internal dependencies
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/graphql/queries/anilist_queries.dart' as anilist_queries;
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/services/api/dto/anilist/viewer_graphql_entity.dart';
import 'package:unyo/core/services/api/graphql/graphql_response.dart';
import 'package:unyo/core/services/api/graphql/graphql_service.dart';
import 'package:unyo/core/services/api/http/api_response.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/domain/repositories/repositories.dart';
import 'package:unyo/domain/entities/user/user.dart';

class UserRepositoryAnilist with RepositoryMixin implements UserRepository {
  static const String usersBoxName = "anilistUsers";

  final Logger _logger = sl<Logger>();
  final HttpService _httpService = sl<HttpService>();
  final GraphQLService _anilistGraphQLService = sl<GraphQLService>(
    instanceName: config.anilistGraphQlService,
  );
  final UserNotifier _newUserNotifier;
  final UserNotifier _loggedUserNotifier;
  late Box<AnilistUserModel> _anilistUsersBox;
  /// The callback listener while a login is in flight, `null` once it is closed
  /// (or before the first login).
  HttpServer? _server;

  /// The last listener's close, kept so a later [closeLoginServer] or
  /// [attemptCreateUser] can await it: the success path closes fire-and-forget.
  Future<void>? _serverClose;

  /// How long the shared `:9999` callback may sit without a successful login
  /// before it closes itself (WP #163). An abandoned login must not keep the
  /// port bound for the Shikimori twin.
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
    providerName: OAuthCallbackPage.anilistProviderName,
    logger: _logger,
    currentAttempt: () => _currentAttempt,
    redirectPath: Uri.parse(config.anilistRedirectUri).path,
    onLoginSucceeded: _handleLoginSucceeded,
    onLoginCancelled: _handleLoginCancelled,
    onLoginFailed: _handleLoginFailed,
  );

  UserRepositoryAnilist(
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
      provider: OAuthCallbackPage.anilistProviderName,
      type: type,
    ));
  }

  @override
  Future<List<User>> fetchAllLoggedInUsers() async {
    _anilistUsersBox = await Hive.openBox<AnilistUserModel>(usersBoxName);
    return UserProviderReconciliation.reconcile<AnilistUserModel>(
      box: _anilistUsersBox,
      provider: Service.anilist,
      logger: _logger,
      withSettings: (AnilistUserModel user, SettingsModel settings) => user.copyWith(settings: settings),
    );
  }

  @override
  Future<void> attemptCreateUser() async {
    _logger.i("Creating Anilist user");
    final String state = _generateState();
    final Uri authUri = config.anilistAuthorizationUri(state);
    await _coordinator.start(
      provider: OAuthCallbackPage.anilistProviderName,
      state: state,
      cancel: _cancelActiveLogin,
      bind: (OAuthLoginAttempt attempt) async {
        _attempt = attempt;
        _logger.d("Opening Anilist login server at http://localhost:9999");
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

    _logger.i("Launching the AniList authorization page");
    if (await canLaunchUrl(authUri)) {
      await launchUrl(authUri);
    } else {
      _logger.e("Could not launch the AniList authorization page");
    }
  }

  @override
  Future<void> updateUserInfo(User user) async {
    final AnilistUserModel anilistUser = user as AnilistUserModel;
    _anilistUsersBox = await Hive.openBox<AnilistUserModel>(usersBoxName);
    if (!_anilistUsersBox.containsKey(user.name)) {
      _logger.w("User ${user.name} is no longer stored in the registered anilist users, skipping update");
      return;
    }
    _logger.w("User ${user.name} already exists in the registered anilist users, updating info");
    await _anilistUsersBox.put(user.name, anilistUser);
    _loggedUserNotifier.updateUser(user);
  }

  /// Drops the row [updateUserInfo] wrote: the box is keyed by `user.name`.
  @override
  Future<void> removeUser(User user) async {
    _anilistUsersBox = await Hive.openBox<AnilistUserModel>(usersBoxName);
    await UserBoxRemoval.remove<AnilistUserModel>(
      box: _anilistUsersBox,
      name: user.name,
      boxLabel: 'registered anilist users',
      logger: _logger,
    );
  }

  @override
  Future<List<Anime>> getUserWatchingList(User user, {bool ignoreCache = false}) async {
    Map<String, String> graphQlHeaders = {
      "Authorization": "Bearer ${(user as AnilistUserModel).accessToken}",
    };
    ApiGraphQLResponse<MediaCollectionGraphqlDtoData> mediaCollection = await _anilistGraphQLService
        .query<MediaCollectionGraphqlDtoData>(
          query: anilist_queries.mediaListCollectionQuery,
          fromJson: MediaCollectionGraphqlDtoData.fromJson,
          variables: {"userName": user.name, "userId": user.id, "type": "ANIME"},
          headers: graphQlHeaders,
          ignoreCache: ignoreCache
        );
    throwIfGraphQlError(mediaCollection);
    MediaCollectionGraphqlDtoDataMediaListCollectionLists? watchingList =
        mediaCollection.data.mediaListCollection.lists
            .where((collection) => collection.name == "Watching")
            .firstOrNull;
    List<MediaCollectionGraphqlDtoDataMediaListCollectionListsEntriesMedia> mediaEntries =
        watchingList?.entries
            .map((entry) => entry.media)
            .toList() ?? [];
    return mediaEntries.map((mediaEntry) => AnilistAnimeModel.fromUserMediaEntry(mediaEntry)).toList();
  }

  @override
  Future<List<Manga>> getUserReadingList(User user, {bool ignoreCache = false}) async {
    Map<String, String> graphQlHeaders = {
      "Authorization": "Bearer ${(user as AnilistUserModel).accessToken}",
    };
    ApiGraphQLResponse<MediaCollectionGraphqlDtoData> mediaCollection = await _anilistGraphQLService
        .query<MediaCollectionGraphqlDtoData>(
          query: anilist_queries.mediaListCollectionQuery,
          fromJson: MediaCollectionGraphqlDtoData.fromJson,
          variables: {"userName": user.name, "userId": user.id, "type": "MANGA"},
          headers: graphQlHeaders,
          ignoreCache: ignoreCache
        );
    throwIfGraphQlError(mediaCollection);
    MediaCollectionGraphqlDtoDataMediaListCollectionLists? readingList =
        mediaCollection.data.mediaListCollection.lists
            .where((collection) => collection.name == "Reading")
            .firstOrNull;
    List<MediaCollectionGraphqlDtoDataMediaListCollectionListsEntriesMedia> mediaEntries =
        readingList?.entries
            .map((entry) => entry.media)
            .toList() ?? [];
    return mediaEntries.map((mediaEntry) => AnilistMangaModel.fromUserMediaEntry(mediaEntry)).toList();
  }

  @override
  Future<Map<String, List<Anime>>> getUserAnimeLists(User user) async {
    Map<String, String> graphQlHeaders = {
      "Authorization": "Bearer ${(user as AnilistUserModel).accessToken}",
    };
    ApiGraphQLResponse<MediaCollectionGraphqlDtoData> mediaCollection = await _anilistGraphQLService
        .query<MediaCollectionGraphqlDtoData>(
          query: anilist_queries.mediaListCollectionQuery,
          fromJson: MediaCollectionGraphqlDtoData.fromJson,
          variables: {"userName": user.name, "userId": user.id, "type": "ANIME"},
          headers: graphQlHeaders,
        );
    throwIfGraphQlError(mediaCollection);
    Map<String, List<Anime>> userAnimeLists = Map.fromEntries(
      mediaCollection.data.mediaListCollection.lists.map(
        (collection) => MapEntry(
          collection.name,
          collection.entries.map((entry) => AnilistAnimeModel.fromUserMediaEntry(entry.media)).toList()
              as List<Anime>,
        ),
      ),
    );
    return userAnimeLists;
  }

  @override
  Future<Map<String, List<Manga>>> getUserMangaLists(User user) async {
    Map<String, String> graphQlHeaders = {
      "Authorization": "Bearer ${(user as AnilistUserModel).accessToken}",
    };
    ApiGraphQLResponse<MediaCollectionGraphqlDtoData> mediaCollection = await _anilistGraphQLService
        .query<MediaCollectionGraphqlDtoData>(
          query: anilist_queries.mediaListCollectionQuery,
          fromJson: MediaCollectionGraphqlDtoData.fromJson,
          variables: {"userName": user.name, "userId": user.id, "type": "MANGA"},
          headers: graphQlHeaders,
        );
    throwIfGraphQlError(mediaCollection);
    Map<String, List<Manga>> userMangaLists = Map.fromEntries(
      mediaCollection.data.mediaListCollection.lists.map(
        (collection) => MapEntry(
          collection.name,
          collection.entries.map((entry) => AnilistMangaModel.fromUserMediaEntry(entry.media)).toList()
              as List<Manga>,
        ),
      ),
    );
    return userMangaLists;
  }

  Future<ApiResponse<AuthTokenEntity>> getAuthToken(String accessCode) async {
    Map<String, dynamic> body = {
      "grant_type": "authorization_code",
      "client_id": config.anilistClientId,
      "client_secret": config.anilistClientSecret,
      "redirect_uri": config.anilistRedirectUri,
      "code": accessCode,
    };
    return _httpService.post<AuthTokenEntity>(
      config.anilistOAuthEndpoint,
      fromJson: AuthTokenEntity.fromJson,
      body: body,
    );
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
    _logger.i("Anilist login server timed out, closing it");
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
    ApiResponse<AuthTokenEntity> authToken = await getAuthToken(accessCode);
    _ensureCurrent(attempt);
    Map<String, String> graphQlHeaders = {"Authorization": "Bearer ${authToken.data.accessToken}"};
    ApiGraphQLResponse<ViewerGraphqlEntity> viewerDto = await _anilistGraphQLService
        .query<ViewerGraphqlEntity>(
          query: anilist_queries.viewerQuery,
          fromJson: ViewerGraphqlEntity.fromJson,
          headers: graphQlHeaders,
        );
    throwIfGraphQlError(viewerDto);
    _ensureCurrent(attempt);
    AnilistUserModel newAnilistUser = AnilistUserModel(
      id: viewerDto.data.viewer.id.toString(),
      name: viewerDto.data.viewer.name,
      // WP #164: a new account browses through its own provider. AniList is in
      // ProviderCapabilities.metadataProviders, so both roles are the same.
      settings: SettingsModel.empty().copyWith(
        userService: Service.anilist,
        metadataService: Service.anilist,
      ),
      avatarImage: viewerDto.data.viewer.avatar.medium,
      bannerImage: viewerDto.data.viewer.bannerImage,
      accessCode: accessCode,
      accessToken: authToken.data.accessToken,
      refreshToken: authToken.data.refreshToken,
    );
    // Account creation is the only path allowed to insert a row: a stale
    // in-flight update must never resurrect an unlinked account.
    _anilistUsersBox = await Hive.openBox<AnilistUserModel>(usersBoxName);
    _ensureCurrent(attempt);
    await _anilistUsersBox.put(newAnilistUser.name, newAnilistUser);
    _logger.i("Adding new user ${newAnilistUser.name} to the registered anilist users");
    _loggedUserNotifier.updateUser(newAnilistUser);
    _newUserNotifier.updateUser(newAnilistUser);
  }
}
