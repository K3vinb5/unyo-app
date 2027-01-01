// External dependencies
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:retry/retry.dart';

// Internal dependencies
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/di/locator.dart' show sl;
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/graphql/graphql_service.dart';
import 'package:unyo/core/services/api/http/api_response.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/data/adapters/type_adapters/color_adapter.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/core/services/api/dto/shikimori/shikimori_token_entity.dart';
import 'package:unyo/core/services/api/shikimori/shikimori_auth_service.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/oauth/oauth_login_coordinator.dart';
import 'package:unyo/data/repositories/user_repository_anilist.dart';
import 'package:unyo/data/repositories/user_repository_shikimori.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/hive_registrar.g.dart';

class MockLogger extends Mock implements Logger {}

/// `UserRepositoryAnilist` resolves its transports at construction; the login
/// flow never reaches them (that is the token half of the flow, out of scope
/// here), so a double that refuses every call is enough.
class UnusedHttpService implements HttpService {
  @override
  http.Client get client => throw UnimplementedError('the login server is not a transport');

  @override
  Duration get timeout => const Duration(seconds: 10);

  @override
  RetryOptions get retryOptions => const RetryOptions(maxAttempts: 1);

  @override
  Duration get cacheTtl => const Duration(minutes: 20);

  @override
  Future<ApiResponse<T>> get<T>(
    String endpoint, {
    Map<String, String>? headers,
    bool ignoreCache = false,
    required T Function(Map<String, dynamic>) fromJson,
  }) {
    throw UnimplementedError('the login callback server is under test, not a transport');
  }

  @override
  Future<ApiResponse<T>> post<T>(
    String endpoint, {
    Map<String, String>? headers,
    Object? body,
    bool ignoreCache = false,
    required T Function(Map<String, dynamic>) fromJson,
  }) {
    throw UnimplementedError('the login callback server is under test, not a transport');
  }

  @override
  Future<ApiResponse<T>> patch<T>(
    String endpoint, {
    Map<String, String>? headers,
    Object? body,
    required T Function(Map<String, dynamic>) fromJson,
  }) {
    throw UnimplementedError('the login callback server is under test, not a transport');
  }

  @override
  Future<ApiResponse<T>> put<T>(
    String endpoint, {
    Map<String, String>? headers,
    Object? body,
    required T Function(Map<String, dynamic>) fromJson,
  }) {
    throw UnimplementedError('the login callback server is under test, not a transport');
  }

  @override
  Future<ApiResponse<T>> delete<T>(
    String endpoint, {
    Map<String, String>? headers,
    required T Function(Map<String, dynamic>) fromJson,
  }) {
    throw UnimplementedError('the login callback server is under test, not a transport');
  }
}

class LoginShikimoriAuthService extends ShikimoriAuthService {
  int exchanges = 0;

  @override
  Future<ShikimoriTokenEntity> exchangeAuthorizationCode(String code) async {
    exchanges++;
    return ShikimoriTokenEntity()
      ..accessToken = 'shikimori-access'
      ..refreshToken = 'shikimori-refresh'
      ..tokenType = 'Bearer'
      ..expiresIn = 3600;
  }
}

/// Answers the two posts an AniList login makes: the OAuth token exchange and
/// the `Viewer` query. The viewer payload keeps AniList's top-level `Viewer`
/// key, which is what `ViewerGraphqlEntity.fromJson` reads.
class LoginHttpService implements HttpService {
  /// Number of token exchanges that fail before answering success; lets a test
  /// prove a failed exchange leaves the login open for a retry.
  int tokenFailuresRemaining = 0;

  /// How many times the token endpoint was posted to.
  int tokenExchanges = 0;

  /// Optional delay for one authorization code, so a test can supersede the
  /// attempt while its token exchange is still in flight.
  String? delayedCode;
  Completer<void>? exchangeGate;
  Completer<void>? exchangeStarted;

  @override
  http.Client get client => throw UnimplementedError('the fake answers post() only');

  @override
  Duration get timeout => const Duration(seconds: 10);

  @override
  RetryOptions get retryOptions => const RetryOptions(maxAttempts: 1);

  @override
  Duration get cacheTtl => const Duration(minutes: 20);

  @override
  Future<ApiResponse<T>> get<T>(
    String endpoint, {
    Map<String, String>? headers,
    bool ignoreCache = false,
    required T Function(Map<String, dynamic>) fromJson,
  }) {
    throw UnimplementedError('a login only posts');
  }

  @override
  Future<ApiResponse<T>> post<T>(
    String endpoint, {
    Map<String, String>? headers,
    Object? body,
    bool ignoreCache = false,
    required T Function(Map<String, dynamic>) fromJson,
  }) async {
    if (endpoint == config.anilistOAuthEndpoint) {
      tokenExchanges++;
      if (tokenFailuresRemaining > 0) {
        tokenFailuresRemaining--;
        throw StateError('AniList said no');
      }
      final Object? requestCode =
          body is Map<dynamic, dynamic> ? body['code'] : null;
      if (delayedCode != null && requestCode == delayedCode) {
        if (exchangeStarted != null && !exchangeStarted!.isCompleted) {
          exchangeStarted!.complete();
        }
        await exchangeGate!.future;
      }
      final bool isNew = requestCode == 'new-code';
      return ApiResponse<T>(
        data: fromJson(<String, dynamic>{
          'access_token': isNew ? 'access-new' : 'access-1',
          'refresh_token': isNew ? 'refresh-new' : 'refresh-1',
        }),
        bodyBytes: Uint8List(0),
        statusCode: 200,
        headers: const <String, String>{},
      );
    }
    if (endpoint == config.shikimoriGraphQLEndpoint) {
      return ApiResponse<T>(
        data: fromJson(<String, dynamic>{
          'data': <String, dynamic>{
            'currentUser': <String, dynamic>{
              'id': '23456789',
              'nickname': 'tester',
              'avatarUrl': 'https://shikimori.io/avatars/23456789.jpg',
              'url': 'https://shikimori.io/tester',
              'lastOnlineAt': '2026-01-01T00:00:00.000+00:00',
            },
          },
        }),
        bodyBytes: Uint8List(0),
        statusCode: 200,
        headers: const <String, String>{},
      );
    }
    return ApiResponse<T>(
      data: fromJson(<String, dynamic>{
        'data': <String, dynamic>{
          'Viewer': <String, dynamic>{
            'id': 1234567,
            'bannerImage': 'https://anilist.co/banner.jpg',
            'avatar': <String, dynamic>{'medium': 'https://anilist.co/avatar.jpg'},
            'mediaListOptions': <String, dynamic>{
              'animeList': <String, dynamic>{'customLists': <String>[]},
              'mangaList': <String, dynamic>{'customLists': <dynamic>[]},
              'scoreFormat': 'POINT_10',
            },
            'name': 'tester',
          },
        },
      }),
      bodyBytes: Uint8List(0),
      statusCode: 200,
      headers: const <String, String>{},
    );
  }

  @override
  Future<ApiResponse<T>> patch<T>(
    String endpoint, {
    Map<String, String>? headers,
    Object? body,
    required T Function(Map<String, dynamic>) fromJson,
  }) {
    throw UnimplementedError('a login never patches');
  }

  @override
  Future<ApiResponse<T>> put<T>(
    String endpoint, {
    Map<String, String>? headers,
    Object? body,
    required T Function(Map<String, dynamic>) fromJson,
  }) {
    throw UnimplementedError('a login never puts');
  }

  @override
  Future<ApiResponse<T>> delete<T>(
    String endpoint, {
    Map<String, String>? headers,
    required T Function(Map<String, dynamic>) fromJson,
  }) {
    throw UnimplementedError('a login never deletes');
  }
}

/// `UserRepositoryAnilist` resolves both transports from the locator at
/// construction, so the login test swaps the `HttpService` before it builds one.
void replaceHttp(HttpService service) {
  if (sl.isRegistered<HttpService>()) sl.unregister<HttpService>();
  sl.registerSingleton<HttpService>(service);
}

/// Both the AniList and the Shikimori suite drive the shared `:9999` callback,
/// and `flutter test` runs suites concurrently. Two listeners on a `shared` port
/// load-balance incoming requests between them, so a probe could land on the
/// other provider's handler. This file lock keeps only one suite bound at a
/// time, which is what makes the per-handler assertions meaningful.
Future<RandomAccessFile> lockCallbackPort() async {
  final File file = File('${Directory.systemTemp.path}/unyo_oauth_callback_9999.lock');
  final RandomAccessFile handle = await file.open(mode: FileMode.write);
  while (true) {
    try {
      await handle.lock(FileLock.exclusive);
      return handle;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }
}

/// A sibling suite (`user_repository_shikimori_test`) drives the very same
/// shared `:9999` callback and `flutter test` runs test files concurrently, so a
/// bind can race the other suite's live listener. Retry briefly instead of
/// failing: the winner's teardown releases the port in milliseconds.
Future<void> bindLoginServer(Future<void> Function() attemptCreateUser) async {
  final DateTime deadline = DateTime.now().add(const Duration(seconds: 20));
  while (true) {
    try {
      await attemptCreateUser();
      return;
    } on SocketException {
      if (DateTime.now().isAfter(deadline)) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }
}

/// WP #163: the AniList callback on the shared `:9999` used to throw on a
/// code-less request (`queryParameters['code']!`) and close the server in its
/// `finally`, so a favicon/probe killed the in-flight OAuth redirect. These
/// tests drive the real shelf server.
/// The fixed `state` the test repositories generate, so the test can play the
/// OAuth redirect against the real handler.
const String loginState = 'anilist-test-state';

void main() {
  // `attemptCreateUser` launches the OAuth page through `url_launcher`, a
  // platform channel, so the binding must exist...
  TestWidgetsFlutterBinding.ensureInitialized();
  // ...but the test binding installs an HttpOverrides answering every request
  // with an empty 400. These tests talk to the real shelf server on :9999.
  HttpOverrides.global = null;

  late Directory tempDir;
  late RandomAccessFile callbackLock;
  bool adaptersRegistered = false;

  setUp(() async {
    callbackLock = await lockCallbackPort();
    await sl.reset();
    sl.registerSingleton<Logger>(MockLogger());
    sl.registerSingleton<HttpService>(UnusedHttpService());
    sl.registerLazySingleton<GraphQLService>(
      () => GraphQLService(
        httpService: sl<HttpService>(),
        endpoint: config.anilistGraphQLEndpoint,
      ),
      instanceName: config.anilistGraphQlService,
    );
    sl.registerLazySingleton<GraphQLService>(
      () => GraphQLService(
        httpService: sl<HttpService>(),
        endpoint: config.shikimoriGraphQLEndpoint,
      ),
      instanceName: config.shikimoriGraphQlService,
    );
    sl.registerSingleton<ShikimoriAuthService>(LoginShikimoriAuthService());
    // `attemptCreateUser` binds the callback before opening the browser; under
    // `flutter test` there is none, so the channel answers "cannot launch".
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (MethodCall call) async => call.method != 'canLaunch',
    );
    tempDir = await Directory.systemTemp.createTemp('unyo_anilist_user_repo_');
    Hive.init(tempDir.path);
    if (!adaptersRegistered) {
      Hive
        ..registerAdapter(ColorAdapter())
        ..registerAdapters();
      adaptersRegistered = true;
    }
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), null);
    await Hive.close();
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    await callbackLock.unlock();
    await callbackLock.close();
  });

  group('login flow (shared shelf :9999)', () {
    UserRepositoryAnilist newRepository({
      UserNotifier? newUser,
      UserNotifier? loggedUser,
      Duration loginServerTimeout = const Duration(minutes: 10),
    }) {
      return UserRepositoryAnilist(
        newUser ?? UserNotifier(),
        loggedUser ?? UserNotifier(),
        loginServerTimeout: loginServerTimeout,
        generateState: () => loginState,
      );
    }

    Uri callbackUri(String query) => Uri.parse('${config.anilistRedirectUri}$query');

    test('a code-less request is a bad request and keeps the shared server up', () async {
      final UserRepositoryAnilist repo = newRepository();
      addTearDown(repo.closeLoginServer);

      await bindLoginServer(repo.attemptCreateUser);

      final Uri uri = Uri.parse(config.anilistRedirectUri);
      final http.Response first = await http.get(uri);
      expect(first.statusCode, 400, reason: first.body);
      expect(first.body, contains("This sign-in link didn't match"),
          reason: 'the repository handler answered, not an HTTP mock');

      final http.Response second = await http.get(uri);
      expect(second.statusCode, 400, reason: 'the server must still be listening: ${second.body}');
    });

    test('a stray request followed by a valid callback succeeds', () async {
      final LoginHttpService transport = LoginHttpService();
      replaceHttp(transport);
      final Box<AnilistUserModel> probe = await Hive.openBox<AnilistUserModel>('anilistUsers');
      final UserRepositoryAnilist repo = newRepository();
      addTearDown(repo.closeLoginServer);
      await bindLoginServer(repo.attemptCreateUser);

      final http.Response favicon =
          await http.get(Uri.parse('http://localhost:9999/favicon.ico'));
      expect(favicon.statusCode, 400);
      final http.Response noState = await http.get(callbackUri('?code=the-code'));
      expect(noState.statusCode, 400);
      expect(transport.tokenExchanges, 0);

      final http.Response redirect =
          await http.get(callbackUri('?code=the-code&state=$loginState'));
      expect(redirect.statusCode, 200, reason: redirect.body);
      expect(redirect.body, contains('<h1>Signed in to AniList</h1>'));
      expect(transport.tokenExchanges, 1);
      expect(probe.get('tester')?.name, 'tester');
    });

    test('a wrong state is rejected and a later valid state still logs in', () async {
      final LoginHttpService transport = LoginHttpService();
      replaceHttp(transport);
      final UserRepositoryAnilist repo = newRepository();
      addTearDown(repo.closeLoginServer);
      await bindLoginServer(repo.attemptCreateUser);

      final http.Response wrong = await http.get(
        callbackUri('?code=the-code&state=wrong-state'),
      );
      expect(wrong.statusCode, 400);
      expect(wrong.body, contains("This sign-in link didn't match"));
      expect(transport.tokenExchanges, 0);

      final http.Response good = await http.get(
        callbackUri('?code=the-code&state=$loginState'),
      );
      expect(good.statusCode, 200, reason: good.body);
      expect(transport.tokenExchanges, 1);
    });

    test('a denial ends the login with the cancelled page and tells the app', () async {
      final LoginHttpService transport = LoginHttpService();
      replaceHttp(transport);
      final UserRepositoryAnilist repo = newRepository();
      addTearDown(repo.closeLoginServer);
      await bindLoginServer(repo.attemptCreateUser);

      final Future<String> cancelled = repo.loginCancellations!.first;
      final http.Response response = await http.get(
        callbackUri('?state=$loginState&error=access_denied'),
      );
      expect(response.statusCode, 200);
      final String body = response.body;
      expect(body, contains('<h1>Sign-in was cancelled</h1>'));
      expect(await cancelled.timeout(const Duration(seconds: 2)), 'access_denied');
      expect(transport.tokenExchanges, 0);
      await expectLater(
        http.get(callbackUri('?code=the-code&state=$loginState')),
        throwsA(anyOf(isA<http.ClientException>(), isA<SocketException>())),
      );
    });

    test('an injected script in error_description is escaped', () async {
      final LoginHttpService transport = LoginHttpService();
      replaceHttp(transport);
      final UserRepositoryAnilist repo = newRepository();
      addTearDown(repo.closeLoginServer);
      await bindLoginServer(repo.attemptCreateUser);

      final http.Response response = await http.get(
        callbackUri(
          '?state=$loginState&error=access_denied'
          '&error_description=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
        ),
      );
      final String body = response.body;
      expect(response.statusCode, 200);
      expect(body, isNot(contains('<script>')));
      expect(body, isNot(contains('alert(1)')));
    });

    test('a failed token exchange shows the failure page and allows a retry', () async {
      final LoginHttpService transport = LoginHttpService()..tokenFailuresRemaining = 1;
      replaceHttp(transport);
      final Box<AnilistUserModel> box = await Hive.openBox<AnilistUserModel>('anilistUsers');
      final UserRepositoryAnilist repo = newRepository();
      addTearDown(repo.closeLoginServer);
      final List<OAuthLoginNotice> notices = <OAuthLoginNotice>[];
      repo.loginNotices!.listen(notices.add);
      await bindLoginServer(repo.attemptCreateUser);

      final http.Response first = await http.get(
        callbackUri('?code=bad-code&state=$loginState'),
      );
      expect(first.statusCode, 500);
      expect(first.body, contains("<h1>Sign-in to AniList didn't finish</h1>"));
      expect(first.body, contains('start the sign-in again from Unyo'));
      expect(box.get('tester'), isNull);
      expect(notices.any((OAuthLoginNotice n) =>
          n.type == OAuthLoginNoticeType.failed && n.provider == 'AniList'), isTrue);

      final http.Response retry = await http.get(
        callbackUri('?code=good-code&state=$loginState'),
      );
      expect(retry.statusCode, 200, reason: retry.body);
      expect(retry.body, contains('<h1>Signed in to AniList</h1>'));
      expect(transport.tokenExchanges, 2);
      expect(box.get('tester')?.name, 'tester');
    });

    test('a second callback after success does not add a second account', () async {
      final LoginHttpService transport = LoginHttpService();
      replaceHttp(transport);
      final Box<AnilistUserModel> box = await Hive.openBox<AnilistUserModel>('anilistUsers');
      final UserRepositoryAnilist repo = newRepository();
      addTearDown(repo.closeLoginServer);
      await bindLoginServer(repo.attemptCreateUser);

      final http.Response first = await http.get(
        callbackUri('?code=the-code&state=$loginState'),
      );
      expect(first.statusCode, 200, reason: first.body);

      try {
        final http.Response second = await http.get(
          callbackUri('?code=the-code&state=$loginState'),
        );
        expect(second.statusCode, isNot(200));
      } catch (_) {
        // The callback closed as soon as the login completed.
      }
      expect(box.length, 1);
      expect(transport.tokenExchanges, 1);
    });

    test('abandoned AniList listener does not answer the Shikimori callback', () async {
      replaceHttp(LoginHttpService());
      final UserRepositoryAnilist anilistRepo = newRepository();
      final UserRepositoryShikimori shikimoriRepo = UserRepositoryShikimori(
        UserNotifier(),
        UserNotifier(),
        generateState: () => 'shikimori-state',
      );
      addTearDown(anilistRepo.closeLoginServer);
      addTearDown(shikimoriRepo.closeLoginServer);

      await bindLoginServer(anilistRepo.attemptCreateUser);
      await bindLoginServer(shikimoriRepo.attemptCreateUser);

      final http.Response redirect = await http.get(
        Uri.parse('${config.shikimoriRedirectUri}?code=shikimori-code&state=shikimori-state'),
      );
      expect(redirect.statusCode, 200, reason: redirect.body);
      expect(redirect.body, contains('<h1>Signed in to Shikimori</h1>'));
      final Box<ShikimoriUserModel> box =
          await Hive.openBox<ShikimoriUserModel>(UserRepositoryShikimori.usersBoxName);
      expect(box.get('tester'), isNotNull);
      await expectLater(
        http.get(Uri.parse(config.anilistRedirectUri)),
        throwsA(anyOf(isA<http.ClientException>(), isA<SocketException>())),
        reason: 'the abandoned AniList listener is closed before Shikimori binds',
      );
    });

    test('abandoned Shikimori listener does not answer the AniList callback', () async {
      final LoginHttpService transport = LoginHttpService();
      replaceHttp(transport);
      final UserRepositoryShikimori shikimoriRepo = UserRepositoryShikimori(
        UserNotifier(),
        UserNotifier(),
        generateState: () => 'shikimori-state',
      );
      final UserRepositoryAnilist anilistRepo = newRepository();
      addTearDown(shikimoriRepo.closeLoginServer);
      addTearDown(anilistRepo.closeLoginServer);

      await bindLoginServer(shikimoriRepo.attemptCreateUser);
      await bindLoginServer(anilistRepo.attemptCreateUser);

      final http.Response redirect = await http.get(
        Uri.parse('${config.anilistRedirectUri}?code=anilist-code&state=$loginState'),
      );
      expect(redirect.statusCode, 200, reason: redirect.body);
      expect(redirect.body, contains('<h1>Signed in to AniList</h1>'));
      expect(transport.tokenExchanges, 1);
    });

    test('a superseded AniList exchange does not save or clear the new attempt', () async {
      final LoginHttpService transport = LoginHttpService()
        ..delayedCode = 'old-code'
        ..exchangeGate = Completer<void>()
        ..exchangeStarted = Completer<void>();
      replaceHttp(transport);
      final List<String> states = <String>['state-old', 'state-new'];
      final UserRepositoryAnilist repo = UserRepositoryAnilist(
        UserNotifier(),
        UserNotifier(),
        generateState: () => states.removeAt(0),
      );
      addTearDown(repo.closeLoginServer);
      await bindLoginServer(repo.attemptCreateUser);

      final Future<http.Response> oldRequest = http.get(
        callbackUri('?code=old-code&state=state-old'),
      );
      await transport.exchangeStarted!.future;

      await bindLoginServer(repo.attemptCreateUser);
      transport.exchangeGate!.complete();
      final http.Response oldResponse;
      try {
        oldResponse = await oldRequest;
        expect(oldResponse.statusCode, isNot(200));
        expect(oldResponse.body, isNot(contains('Signed in')));
      } catch (_) {
        // The superseded listener may already have closed its connection.
      }

      final Box<AnilistUserModel> box = await Hive.openBox<AnilistUserModel>('anilistUsers');
      expect(box.get('tester'), isNull, reason: 'the superseded exchange must not save');

      final http.Response fresh = await http.get(
        callbackUri('?code=new-code&state=state-new'),
      );
      expect(fresh.statusCode, 200, reason: fresh.body);
      expect(box.get('tester')?.accessToken, 'access-new',
          reason: 'the old exchange must not clear the new attempt state or save over it');
    });

    test('an abandoned login server is reaped by the timeout', () async {
      final UserRepositoryAnilist repo = newRepository(
        loginServerTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(repo.closeLoginServer);
      final List<OAuthLoginNotice> notices = <OAuthLoginNotice>[];
      repo.loginNotices!.listen(notices.add);

      await bindLoginServer(repo.attemptCreateUser);

      final Uri callback = Uri.parse(config.anilistRedirectUri);
      expect((await http.get(callback)).statusCode, 400, reason: 'the server is up before the timeout');

      Object? closedBy;
      final DateTime deadline = DateTime.now().add(const Duration(seconds: 3));
      while (DateTime.now().isBefore(deadline)) {
        try {
          await http.get(callback);
          await Future<void>.delayed(const Duration(milliseconds: 50));
        } catch (e) {
          closedBy = e;
          break;
        }
      }
      expect(closedBy, isNotNull, reason: 'the timer must close a login nobody finishes');
      expect(closedBy, anyOf(isA<http.ClientException>(), isA<SocketException>()));
      expect(notices.any((OAuthLoginNotice n) =>
          n.type == OAuthLoginNoticeType.timedOut && n.provider == 'AniList'), isTrue);
    });

    test('two simultaneous valid AniList callbacks share one exchange', () async {
      final LoginHttpService transport = LoginHttpService()
        ..delayedCode = 'the-code'
        ..exchangeGate = Completer<void>()
        ..exchangeStarted = Completer<void>();
      replaceHttp(transport);
      final UserRepositoryAnilist repo = newRepository();
      addTearDown(repo.closeLoginServer);
      await bindLoginServer(repo.attemptCreateUser);

      final Future<http.Response> first = http.get(
        callbackUri('?code=the-code&state=$loginState'),
      );
      await transport.exchangeStarted!.future;
      final Future<http.Response> second = http.get(
        callbackUri('?code=the-code&state=$loginState'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(transport.tokenExchanges, 1);
      transport.exchangeGate!.complete();
      final List<http.Response> responses =
          await Future.wait(<Future<http.Response>>[first, second]);
      for (final http.Response response in responses) {
        expect(response.statusCode, 200, reason: response.body);
        expect(response.body, contains('<h1>Signed in to AniList</h1>'));
      }
      expect(transport.tokenExchanges, 1);
    });

    test('a failed bind throws without opening the browser', () async {
      final List<String> channelCalls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (MethodCall call) async {
          channelCalls.add(call.method);
          return true;
        },
      );
      final HttpServer blocker = await HttpServer.bind('localhost', 9999);
      addTearDown(blocker.close);
      final UserRepositoryAnilist repo = newRepository();
      addTearDown(repo.closeLoginServer);

      await expectLater(repo.attemptCreateUser(), throwsA(isA<SocketException>()));
      expect(channelCalls, isEmpty, reason: 'no browser when the callback port is unavailable');
    });

    test('overlapping starts are serialized instead of racing for the port', () async {
      final UserRepositoryAnilist repo = newRepository();
      addTearDown(repo.closeLoginServer);

      await Future.wait(
        List<Future<void>>.generate(50, (int _) => repo.attemptCreateUser()),
      );

      final http.Response probe = await http.get(callbackUri(''));
      expect(probe.statusCode, 400, reason: 'exactly one listener owns the port afterwards');
    });

    test('a bind retries briefly when the old listener is still releasing the port', () async {
      final HttpServer blocker = await HttpServer.bind('localhost', 9999);
      final UserRepositoryAnilist repo = newRepository();
      addTearDown(repo.closeLoginServer);
      final Future<void> release = Future<void>.delayed(
        const Duration(milliseconds: 120),
        () => blocker.close(force: true),
      );

      await repo.attemptCreateUser();
      await release;
      final http.Response probe = await http.get(callbackUri(''));
      expect(probe.statusCode, 400, reason: 'the retried bind is serving the callback');
    });

    test('a timeout lets a running exchange finish without a timed-out notice', () async {
      final LoginHttpService transport = LoginHttpService()
        ..delayedCode = 'the-code'
        ..exchangeGate = Completer<void>()
        ..exchangeStarted = Completer<void>();
      replaceHttp(transport);
      final UserRepositoryAnilist repo = UserRepositoryAnilist(
        UserNotifier(),
        UserNotifier(),
        loginServerTimeout: const Duration(milliseconds: 100),
        generateState: () => loginState,
      );
      addTearDown(repo.closeLoginServer);
      final List<OAuthLoginNotice> notices = <OAuthLoginNotice>[];
      repo.loginNotices!.listen(notices.add);
      await bindLoginServer(repo.attemptCreateUser);

      final Future<http.Response> request = http.get(
        callbackUri('?code=the-code&state=$loginState'),
      );
      await transport.exchangeStarted!.future;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      transport.exchangeGate!.complete();

      final http.Response response = await request;
      expect(response.statusCode, 200, reason: response.body);
      final Box<AnilistUserModel> box = await Hive.openBox<AnilistUserModel>('anilistUsers');
      expect(box.get('tester')?.name, 'tester');
      expect(notices.where((OAuthLoginNotice n) => n.type == OAuthLoginNoticeType.timedOut), isEmpty);
    });

    test('no timed-out notice follows a failed exchange', () async {
      final LoginHttpService transport = LoginHttpService()..tokenFailuresRemaining = 1;
      replaceHttp(transport);
      final UserRepositoryAnilist repo = UserRepositoryAnilist(
        UserNotifier(),
        UserNotifier(),
        loginServerTimeout: const Duration(milliseconds: 150),
        generateState: () => loginState,
      );
      addTearDown(repo.closeLoginServer);
      final List<OAuthLoginNotice> notices = <OAuthLoginNotice>[];
      repo.loginNotices!.listen(notices.add);
      await bindLoginServer(repo.attemptCreateUser);

      final http.Response failure = await http.get(
        callbackUri('?code=bad-code&state=$loginState'),
      );
      expect(failure.statusCode, 500, reason: failure.body);
      expect(notices.where((OAuthLoginNotice n) => n.type == OAuthLoginNoticeType.failed), hasLength(1));

      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(notices.where((OAuthLoginNotice n) => n.type == OAuthLoginNoticeType.timedOut), isEmpty,
          reason: 'the timeout closes silently after a failure was already reported');
    });

    /// WP #164: a brand-new account must browse through its own provider. The
    /// AniList site is the `metadataService == userService` half of the rule.
    test('a login persists an account that browses AniList metadata', () async {
      replaceHttp(LoginHttpService());
      final UserNotifier newUser = UserNotifier();
      final UserNotifier loggedUser = UserNotifier();
      final UserRepositoryAnilist repo = newRepository(newUser: newUser, loggedUser: loggedUser);
      addTearDown(repo.closeLoginServer);
      await bindLoginServer(repo.attemptCreateUser);

      final http.Response redirect = await http.get(
        Uri.parse('${config.anilistRedirectUri}?code=the-code&state=$loginState'),
      );
      expect(redirect.statusCode, 200, reason: redirect.body);

      final Box<AnilistUserModel> box = await Hive.openBox<AnilistUserModel>('anilistUsers');
      final AnilistUserModel? stored = box.get('tester');
      expect(stored, isNotNull, reason: 'the box is keyed by user.name');
      final SettingsModel settings = stored!.settings as SettingsModel;
      expect(settings.userService, Service.anilist);
      expect(settings.metadataService, Service.anilist,
          reason: 'AniList is a metadata provider, so the new account browses AniList details');
      expect(loggedUser.currentUser.name, 'tester');
    });
  });
}
