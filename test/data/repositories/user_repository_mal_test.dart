// External dependencies
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
import 'package:unyo/core/services/api/mal/mal_auth_service.dart';
import 'package:unyo/core/services/api/http/http_exception.dart';
import 'package:unyo/core/services/api/mal/mal_rate_limiter.dart';
import 'package:unyo/core/services/media/media_id_service.dart';
import 'package:unyo/core/services/media/media_provenance.dart';
import 'package:unyo/data/adapters/type_adapters/color_adapter.dart';
import 'package:unyo/data/models/mal/media/mal_anime_model.dart';
import 'package:unyo/data/models/mal/media/mal_manga_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/oauth/oauth_login_coordinator.dart';
import 'package:unyo/data/repositories/user_repository_anilist.dart';
import 'package:unyo/data/repositories/user_repository_mal.dart';
import 'package:unyo/domain/entities/media/anime.dart';
import 'package:unyo/domain/entities/media/manga.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/media_id_cache.dart';
import 'package:unyo/hive_registrar.g.dart';

import '../../core/services/api/shikimori/support/fake_rate_limiter_clock.dart';

class MockLogger extends Mock implements Logger {}

/// The PKCE pair of a login is random per flow; this double pins it so the test
/// can play the OAuth redirect. `exchangeAuthorizationCode` stays **real** —
/// the form-urlencoded, no-client_secret request shape is the contract.
class FixedPkceMalAuthService extends MalAuthService {
  FixedPkceMalAuthService({required super.client});

  static const String verifier = 'fixed-verifier-0123456789012345678901234567890123456789012';
  static const String state = 'the-state';

  @override
  String generateCodeVerifier() => verifier;

  @override
  String generateState() => state;
}


class SequenceMalAuthService extends MalAuthService {
  SequenceMalAuthService({
    required super.client,
    required List<String> states,
    required List<String> verifiers,
  })  : _states = List<String>.of(states),
        _verifiers = List<String>.of(verifiers);

  final List<String> _states;
  final List<String> _verifiers;

  @override
  String generateCodeVerifier() => _verifiers.removeAt(0);

  @override
  String generateState() => _states.removeAt(0);
}

class UnusedHttpService implements HttpService {
  @override
  http.Client get client => throw UnimplementedError('AniList login listener is under test');

  @override
  Duration get timeout => const Duration(seconds: 10);

  @override
  RetryOptions get retryOptions => const RetryOptions(maxAttempts: 1);

  @override
  Duration get cacheTtl => const Duration(minutes: 20);

  @override
  Future<ApiResponse<T>> get<T>(String endpoint,
      {Map<String, String>? headers,
      bool ignoreCache = false,
      required T Function(Map<String, dynamic>) fromJson}) {
    throw UnimplementedError('the AniList listener is not a transport');
  }

  @override
  Future<ApiResponse<T>> post<T>(String endpoint,
      {Map<String, String>? headers,
      Object? body,
      bool ignoreCache = false,
      required T Function(Map<String, dynamic>) fromJson}) {
    throw UnimplementedError('the AniList listener is not a transport');
  }

  @override
  Future<ApiResponse<T>> patch<T>(String endpoint,
      {Map<String, String>? headers,
      Object? body,
      required T Function(Map<String, dynamic>) fromJson}) {
    throw UnimplementedError('the AniList listener is not a transport');
  }

  @override
  Future<ApiResponse<T>> put<T>(String endpoint,
      {Map<String, String>? headers,
      Object? body,
      required T Function(Map<String, dynamic>) fromJson}) {
    throw UnimplementedError('the AniList listener is not a transport');
  }

  @override
  Future<ApiResponse<T>> delete<T>(String endpoint,
      {Map<String, String>? headers,
      required T Function(Map<String, dynamic>) fromJson}) {
    throw UnimplementedError('the AniList listener is not a transport');
  }
}

/// Serializes tests that bind the shared :9999 AniList/Shikimori callback.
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

class FixedAniZipMalLookup implements AniZipIdLookup {
  FixedAniZipMalLookup(this.anilistId);

  final int? anilistId;
  int calls = 0;

  @override
  Future<int?> malIdForAnilistId(int anilistId) async => null;

  @override
  Future<int?> anilistIdForMalId(int malId) async {
    calls++;
    return anilistId;
  }
}


class CapturingLogger extends Logger {
  CapturingLogger() : super(filter: ProductionFilter());

  final List<String> lines = <String>[];

  void _record(dynamic message) => lines.add(message.toString());

  @override
  void d(dynamic message, {DateTime? time, Object? error, StackTrace? stackTrace}) => _record(message);

  @override
  void i(dynamic message, {DateTime? time, Object? error, StackTrace? stackTrace}) => _record(message);

  @override
  void w(dynamic message, {DateTime? time, Object? error, StackTrace? stackTrace}) => _record(message);

  @override
  void e(dynamic message, {DateTime? time, Object? error, StackTrace? stackTrace}) => _record(message);
}

/// WP #156: `UserRepositoryMal` — OAuth login (own shelf port + PKCE), Hive
/// persistence keyed by user name, and the `@me` list fetches mapped onto the
/// same `Anime`/`Manga` shapes the Shikimori repository produces.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late Directory tempDir;
  bool adaptersRegistered = false;

  setUpAll(() async {
    registerFallbackValue(MalUserModel(
      id: '0',
      name: 'fallback',
      settings: SettingsModel.empty(),
      avatarImage: '',
      bannerImage: '',
      accessToken: '',
      refreshToken: '',
      accessTokenExpiresAt: '',
      profileUrl: '',
    ));
  });

  /// Swaps the registered auth service for one with a scripted token endpoint.
  void replaceAuth(MalAuthService auth) {
    if (sl.isRegistered<MalAuthService>()) sl.unregister<MalAuthService>();
    sl.registerSingleton<MalAuthService>(auth);
  }

  setUp(() async {
    await sl.reset();
    sl.registerSingleton<Logger>(MockLogger());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (MethodCall call) async => call.method != 'canLaunch',
    );
    final FakeRateLimiterClock clock = FakeRateLimiterClock();
    sl.registerLazySingleton<MalRateLimiter>(
      () => MalRateLimiter(clock: clock.now, wait: clock.wait),
    );
    tempDir = await Directory.systemTemp.createTemp('unyo_mal_user_repo_');
    Hive.init(tempDir.path);
    if (!adaptersRegistered) {
      Hive
        ..registerAdapter(ColorAdapter())
        ..registerAdapters();
      adaptersRegistered = true;
    }
    // Every UserRepositoryMal construction resolves the auth service from the
    // locator; a placeholder covers the tests that never touch the token
    // endpoint.
    replaceAuth(FixedPkceMalAuthService(
      client: MockClient((http.Request request) async => http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'})),
    ));
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), null);
    await Hive.close();
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  MalUserModel account({String expiresAt = '2099-01-01T00:00:00.000'}) {
    return MalUserModel(
      id: '56789',
      name: 'tester',
      settings: SettingsModel.empty().copyWith(userService: Service.mal),
      avatarImage: '',
      bannerImage: '',
      accessToken: 'stored-access',
      refreshToken: 'stored-refresh',
      accessTokenExpiresAt: expiresAt,
      profileUrl: '',
    );
  }

  Future<void> seedAccount(MalUserModel user) async {
    final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
    await box.put(user.name, user);
  }

  Map<String, dynamic> animeNode(int id) {
    return <String, dynamic>{
      'id': id,
      'title': 'Anime $id',
      'main_picture': <String, dynamic>{
        'medium': 'https://cdn.myanimelist.net/images/anime/${id}m.jpg',
        'large': 'https://cdn.myanimelist.net/images/anime/${id}l.jpg',
      },
      'alternative_titles': <String, dynamic>{
        'synonyms': <String>[],
        'en': 'English $id',
        'ja': 'アニメ$id',
      },
      'start_date': '2012-07-01',
      'end_date': '2012-09-30',
      'mean': 7.5,
      'num_episodes': 13,
      'media_type': 'tv',
      'status': 'finished_airing',
      'genres': <Map<String, dynamic>>[
        <String, dynamic>{'id': 1, 'name': 'Drama'},
      ],
      'nsfw': 'white',
      'popularity': 40,
    };
  }

  Map<String, dynamic> mangaNode(int id) {
    return <String, dynamic>{
      'id': id,
      'title': 'Manga $id',
      'main_picture': <String, dynamic>{
        'medium': 'https://cdn.myanimelist.net/images/manga/${id}m.jpg',
        'large': 'https://cdn.myanimelist.net/images/manga/${id}l.jpg',
      },
      'alternative_titles': <String, dynamic>{
        'synonyms': <String>[],
        'en': 'English $id',
        'ja': '漫画$id',
      },
      'start_date': '2011-10-20',
      'end_date': '2012-12-08',
      'mean': 8,
      'num_volumes': 12,
      'num_chapters': 178,
      'media_type': 'manga',
      'status': 'finished_publishing',
      'genres': <Map<String, dynamic>>[
        <String, dynamic>{'id': 2, 'name': 'Action'},
      ],
      'nsfw': 'white',
      'popularity': 20,
    };
  }

  Map<String, dynamic> listEntry(Map<String, dynamic> node, {String status = 'watching'}) {
    return <String, dynamic>{
      'node': node,
      'list_status': <String, dynamic>{'status': status, 'score': 0},
    };
  }

  group('login flow (shelf :9998 + PKCE + Hive persist)', () {
    test('the redirect code is exchanged form-urlencoded without a client_secret and the account persists', () async {
      late http.Request tokenRequest;
      late http.Request profileRequest;
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async {
          tokenRequest = request;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'token_type': 'Bearer',
              'expires_in': 3600,
              'access_token': 'access-1',
              'refresh_token': 'refresh-1',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      replaceAuth(auth);
      final UserNotifier newUser = UserNotifier();
      final UserNotifier loggedUser = UserNotifier();
      final UserRepositoryMal repository = UserRepositoryMal(
        newUser,
        loggedUser,
        client: MockClient((http.Request request) async {
          profileRequest = request;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'id': 56789,
              'name': 'tester',
              'picture': 'https://cdn.myanimelist.net/images/user/56789.jpg',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(repository.closeLoginServer);

      await repository.attemptCreateUser();
      final http.Response redirect = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?code=the-code&state=${FixedPkceMalAuthService.state}'),
      );
      expect(redirect.statusCode, 200, reason: redirect.body);

      expect(tokenRequest.method, 'POST');
      expect(tokenRequest.url.toString(), config.malTokenEndpoint);
      expect(
        tokenRequest.headers['content-type'],
        startsWith('application/x-www-form-urlencoded'),
        reason: 'JSON answers unsupported_grant_type on the token endpoint',
      );
      final Map<String, String> fields = tokenRequest.bodyFields;
      expect(fields['grant_type'], 'authorization_code');
      expect(fields['code'], 'the-code');
      expect(fields['client_id'], config.malClientId);
      expect(fields['redirect_uri'], config.malRedirectUri);
      expect(fields['code_verifier'], FixedPkceMalAuthService.verifier,
          reason: 'PKCE plain: the verifier goes to the token endpoint as-is');
      expect(fields.containsKey('client_secret'), isFalse,
          reason: 'MAL "Other" apps are public clients');
      expect(fields.containsKey('code_challenge'), isFalse);

      expect(profileRequest.method, 'GET');
      expect(profileRequest.url.toString(), '${config.malApiBase}/users/@me');
      expect(profileRequest.headers['authorization'], 'Bearer access-1');

      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      final MalUserModel? stored = box.get('tester');
      expect(stored, isNotNull, reason: 'the box is keyed by user.name');
      expect(stored!.id, '56789');
      expect(stored.accessToken, 'access-1');
      expect(stored.refreshToken, 'refresh-1');
      expect(stored.accessTokenExpiresAt, isNotEmpty);
      expect(stored.avatarImage, 'https://cdn.myanimelist.net/images/user/56789.jpg');
      expect((stored.settings as SettingsModel).userService, Service.mal);
      expect((stored.settings as SettingsModel).metadataService, Service.anilist,
          reason: 'WP #164: MAL is tracker-only, so a new MAL account keeps the '
              'working AniList metadata default instead of routing details to the '
              'UnimplementedError metadata stubs');
      expect(stored.profileUrl, 'https://myanimelist.net/profile/tester');

      expect(newUser.currentUser.name, 'tester', reason: 'the new-user notifier carries the account');
      expect(loggedUser.currentUser.name, 'tester', reason: 'updateUserInfo notifies the logged-user notifier');

      final List<MalUserModel> all = (await repository.fetchAllLoggedInUsers()).cast<MalUserModel>();
      expect(all.map((MalUserModel user) => user.name), <String>['tester']);
    });

    test('a state mismatch is rejected before any token exchange and keeps the server up', () async {
      int tokenCalls = 0;
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async {
          tokenCalls++;
          return http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'});
        }),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'})),
      );
      addTearDown(repository.closeLoginServer);

      await repository.attemptCreateUser();
      final http.Response redirect = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?code=the-code&state=not-the-state'),
      );

      expect(redirect.statusCode, 400);
      expect(tokenCalls, 0);

      // WP #163: the mismatch is not a fatal request — the real redirect can
      // still arrive on the same server.
      final http.Response again = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?code=the-code&state=not-the-state'),
      );
      expect(again.statusCode, 400);
      expect(tokenCalls, 0);
    });

    test('a redirect without a code is a bad request and keeps the server up', () async {
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async => http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'})),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'})),
      );
      addTearDown(repository.closeLoginServer);

      await repository.attemptCreateUser();
      final http.Response redirect = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?state=${FixedPkceMalAuthService.state}'),
      );

      expect(redirect.statusCode, 400);

      // WP #163: a favicon/probe/mistyped URL must not close the callback
      // server, or the OAuth redirect that follows can never be answered.
      final http.Response again = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?state=${FixedPkceMalAuthService.state}'),
      );
      expect(again.statusCode, 400, reason: 'the server must still be listening');
    });

    test('a code-less probe followed by the real redirect logs in and then closes the server', () async {
      late http.Request tokenRequest;
      late http.Request profileRequest;
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async {
          tokenRequest = request;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'token_type': 'Bearer',
              'expires_in': 3600,
              'access_token': 'access-1',
              'refresh_token': 'refresh-1',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      replaceAuth(auth);
      final UserNotifier newUser = UserNotifier();
      final UserNotifier loggedUser = UserNotifier();
      final UserRepositoryMal repository = UserRepositoryMal(
        newUser,
        loggedUser,
        client: MockClient((http.Request request) async {
          profileRequest = request;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'id': 56789,
              'name': 'tester',
              'picture': 'https://cdn.myanimelist.net/images/user/56789.jpg',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(repository.closeLoginServer);

      await repository.attemptCreateUser();
      final http.Response probe = await http.get(Uri.parse('http://localhost:9998/mal-auth'));
      expect(probe.statusCode, 400);

      final http.Response redirect = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?code=the-code&state=${FixedPkceMalAuthService.state}'),
      );
      expect(redirect.statusCode, 200, reason: redirect.body);

      expect(tokenRequest.url.toString(), config.malTokenEndpoint);
      expect(tokenRequest.bodyFields['code'], 'the-code');
      expect(tokenRequest.bodyFields['code_verifier'], FixedPkceMalAuthService.verifier);
      expect(profileRequest.url.toString(), '${config.malApiBase}/users/@me');
      expect(profileRequest.headers['authorization'], 'Bearer access-1');

      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      expect(box.get('tester')?.name, 'tester');
      expect(loggedUser.currentUser.name, 'tester');

      // A successful login is the one request that does close the callback.
      await expectLater(
        http.get(Uri.parse('http://localhost:9998/mal-auth')),
        throwsA(anyOf(isA<http.ClientException>(), isA<SocketException>())),
      );
    });

    test('a second attemptCreateUser replaces the previous listener instead of failing', () async {
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async => http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'})),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'})),
      );
      addTearDown(repository.closeLoginServer);

      await repository.attemptCreateUser();
      expect((await http.get(Uri.parse('http://localhost:9998/mal-auth'))).statusCode, 400);

      // LoginCubit re-invokes the login on every dialog confirm: :9998 is not
      // `shared`, so the previous listener must be closed first or this bind
      // throws "address in use" and the old handler keeps answering.
      await repository.attemptCreateUser();
      expect((await http.get(Uri.parse('http://localhost:9998/mal-auth'))).statusCode, 400);
    });

    test('starting MAL after AniList closes the AniList listener and binds :9998', () async {
      final RandomAccessFile lock = await lockCallbackPort();
      addTearDown(() async {
        await lock.unlock();
        await lock.close();
      });
      sl.registerSingleton<HttpService>(UnusedHttpService());
      sl.registerLazySingleton<GraphQLService>(
        () => GraphQLService(
          httpService: sl<HttpService>(),
          endpoint: config.anilistGraphQLEndpoint,
        ),
        instanceName: config.anilistGraphQlService,
      );
      final UserRepositoryAnilist anilistRepo =
          UserRepositoryAnilist(UserNotifier(), UserNotifier());
      addTearDown(anilistRepo.closeLoginServer);

      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async => http.Response(
          jsonEncode(<String, dynamic>{
            'token_type': 'Bearer',
            'expires_in': 3600,
            'access_token': 'access-1',
            'refresh_token': 'refresh-1',
          }),
          200,
          headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
        )),
      );
      replaceAuth(auth);
      final UserRepositoryMal malRepo = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response(
          jsonEncode(<String, dynamic>{'id': 56789, 'name': 'tester', 'picture': ''}),
          200,
          headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
        )),
      );
      addTearDown(malRepo.closeLoginServer);

      await anilistRepo.attemptCreateUser();
      await malRepo.attemptCreateUser();

      await expectLater(
        http.get(Uri.parse(config.anilistRedirectUri)),
        throwsA(anyOf(isA<http.ClientException>(), isA<SocketException>())),
        reason: 'the abandoned AniList :9999 listener must be closed before MAL binds',
      );
      final http.Response redirect = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?code=the-code&state=${FixedPkceMalAuthService.state}'),
      );
      expect(redirect.statusCode, 200, reason: redirect.body);
      expect(redirect.body, contains('<h1>Signed in to MyAnimeList</h1>'));
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      expect(box.get('tester')?.name, 'tester');
    });

    test('a superseded MyAnimeList exchange does not save or clear the new attempt', () async {
      final Completer<void> gate = Completer<void>();
      final Completer<void> started = Completer<void>();
      final List<String> tokenVerifiers = <String>[];
      final MalAuthService auth = SequenceMalAuthService(
        states: <String>['state-old', 'state-new'],
        verifiers: <String>['verifier-old', 'verifier-new'],
        client: MockClient((http.Request request) async {
          final Map<String, String> fields = request.bodyFields;
          final String code = fields['code'] ?? '';
          tokenVerifiers.add(fields['code_verifier'] ?? '');
          if (code == 'old-code') {
            started.complete();
            await gate.future;
          }
          final bool isNew = code == 'new-code';
          return http.Response(
            jsonEncode(<String, dynamic>{
              'token_type': 'Bearer',
              'expires_in': 3600,
              'access_token': isNew ? 'access-new' : 'access-old',
              'refresh_token': isNew ? 'refresh-new' : 'refresh-old',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response(
          jsonEncode(<String, dynamic>{'id': 56789, 'name': 'tester', 'picture': ''}),
          200,
          headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
        )),
      );
      addTearDown(repository.closeLoginServer);
      await repository.attemptCreateUser();

      final Future<http.Response?> oldRequest = http
          .get(Uri.parse('http://localhost:9998/mal-auth?code=old-code&state=state-old'))
          .then<http.Response?>((http.Response response) => response)
          .catchError((Object _) => null);
      await started.future;

      await repository.attemptCreateUser();
      gate.complete();
      final http.Response? oldResponse = await oldRequest;
      if (oldResponse != null) {
        expect(oldResponse.statusCode, isNot(200));
        expect(oldResponse.body, isNot(contains('Signed in')));
      }

      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      expect(box.get('tester'), isNull, reason: 'the superseded exchange must not save');

      final http.Response fresh = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?code=new-code&state=state-new'),
      );
      expect(fresh.statusCode, 200, reason: fresh.body);
      expect(box.get('tester')?.accessToken, 'access-new',
          reason: 'the old exchange must not clear the new attempt state or save over it');
      expect(tokenVerifiers, containsAll(<String>['verifier-old', 'verifier-new']),
          reason: 'each attempt exchanges with its own PKCE verifier');
    });

    test('an abandoned login server is reaped by the timeout', () async {
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async => http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'})),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        loginServerTimeout: const Duration(milliseconds: 100),
        client: MockClient((http.Request request) async => http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'})),
      );
      addTearDown(repository.closeLoginServer);
      final List<OAuthLoginNotice> notices = <OAuthLoginNotice>[];
      repository.loginNotices!.listen(notices.add);

      await repository.attemptCreateUser();
      final Uri callback = Uri.parse('http://localhost:9998/mal-auth');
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
      expect(closedBy, isA<Object>(), reason: 'the timer must close a login nobody finishes');
      expect(closedBy, anyOf(isA<http.ClientException>(), isA<SocketException>()));
      expect(notices.any((OAuthLoginNotice n) =>
          n.type == OAuthLoginNoticeType.timedOut && n.provider == 'MyAnimeList'), isTrue);
    });

    test('a wrong state is rejected and a later valid state still logs in', () async {
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'token_type': 'Bearer',
              'expires_in': 3600,
              'access_token': 'access-1',
              'refresh_token': 'refresh-1',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          return http.Response(
            jsonEncode(<String, dynamic>{'id': 56789, 'name': 'tester', 'picture': ''}),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(repository.closeLoginServer);

      await repository.attemptCreateUser();
      final http.Response wrong = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?code=the-code&state=wrong-state'),
      );
      expect(wrong.statusCode, 400);
      expect(wrong.body, contains("This sign-in link didn't match"));

      final http.Response good = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?code=the-code&state=${FixedPkceMalAuthService.state}'),
      );
      expect(good.statusCode, 200, reason: good.body);
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      expect(box.get('tester')?.name, 'tester');
    });

    test('a failed token exchange shows the failure page and allows a retry', () async {
      int tokenCalls = 0;
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async {
          tokenCalls++;
          if (tokenCalls == 1) {
            return http.Response(
              jsonEncode(<String, dynamic>{'error': 'invalid_grant'}),
              400,
              headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response(
            jsonEncode(<String, dynamic>{
              'token_type': 'Bearer',
              'expires_in': 3600,
              'access_token': 'access-1',
              'refresh_token': 'refresh-1',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          return http.Response(
            jsonEncode(<String, dynamic>{'id': 56789, 'name': 'tester', 'picture': ''}),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(repository.closeLoginServer);
      final List<OAuthLoginNotice> notices = <OAuthLoginNotice>[];
      repository.loginNotices!.listen(notices.add);

      await repository.attemptCreateUser();
      final http.Response first = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?code=bad-code&state=${FixedPkceMalAuthService.state}'),
      );
      expect(first.statusCode, 500);
      expect(first.body, contains("<h1>Sign-in to MyAnimeList didn't finish</h1>"));
      expect(first.body, contains('start the sign-in again from Unyo'));
      expect(notices.any((OAuthLoginNotice n) =>
          n.type == OAuthLoginNoticeType.failed && n.provider == 'MyAnimeList'), isTrue);

      final http.Response retry = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?code=good-code&state=${FixedPkceMalAuthService.state}'),
      );
      expect(retry.statusCode, 200, reason: retry.body);
      expect(tokenCalls, 2);
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      expect(box.get('tester')?.name, 'tester');
    });

    test('a second callback after success does not add a second account', () async {
      int tokenCalls = 0;
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async {
          tokenCalls++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'token_type': 'Bearer',
              'expires_in': 3600,
              'access_token': 'access-1',
              'refresh_token': 'refresh-1',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          return http.Response(
            jsonEncode(<String, dynamic>{'id': 56789, 'name': 'tester', 'picture': ''}),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(repository.closeLoginServer);

      await repository.attemptCreateUser();
      final Uri callback = Uri.parse(
        'http://localhost:9998/mal-auth?code=the-code&state=${FixedPkceMalAuthService.state}',
      );
      final http.Response first = await http.get(callback);
      expect(first.statusCode, 200, reason: first.body);

      try {
        final http.Response second = await http.get(callback);
        expect(second.statusCode, isNot(200));
      } catch (_) {
        // The callback closed as soon as the login completed.
      }
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      expect(box.length, 1);
      expect(tokenCalls, 1);
    });
  });


  group('OAuth callback cancellation, bind failure and log hygiene', () {
    test('a matching error callback closes the server and reports the cancellation', () async {
      int tokenCalls = 0;
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async {
          tokenCalls++;
          return http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'});
        }),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200)),
      );
      addTearDown(repository.closeLoginServer);
      final Completer<String> cancelled = Completer<String>();
      repository.loginCancellations!.listen(cancelled.complete);

      await repository.attemptCreateUser();
      final http.Response response = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?error=access_denied&state=${FixedPkceMalAuthService.state}'),
      );

      expect(response.statusCode, 200);
      expect(response.body, contains('<h1>Sign-in was cancelled</h1>'));
      expect(await cancelled.future.timeout(const Duration(seconds: 2)), 'access_denied');
      expect(tokenCalls, 0, reason: 'a cancelled consent must not exchange a code');
      await expectLater(
        http.get(Uri.parse('http://localhost:9998/mal-auth')),
        throwsA(anyOf(isA<http.ClientException>(), isA<SocketException>())),
        reason: 'the login server must be closed after the cancellation',
      );
    });

    test('an injected script in error_description is escaped', () async {
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async => http.Response('{}', 200)),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200)),
      );
      addTearDown(repository.closeLoginServer);

      await repository.attemptCreateUser();
      final http.Response response = await http.get(
        Uri.parse(
          'http://localhost:9998/mal-auth?state=${FixedPkceMalAuthService.state}'
          '&error=access_denied&error_description=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
        ),
      );
      final String body = response.body;
      expect(response.statusCode, 200);
      expect(body, contains('<h1>Sign-in was cancelled</h1>'));
      expect(body, isNot(contains('<script>')));
      expect(body, isNot(contains('alert(1)')));
    });

    test('a port bind failure throws without opening the browser', () async {
      final HttpServer blocker = await HttpServer.bind('localhost', 9998);
      addTearDown(blocker.close);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200)),
      );
      addTearDown(repository.closeLoginServer);

      await expectLater(repository.attemptCreateUser(), throwsA(isA<SocketException>()));
    });

    test('the verifier, state, code and authorize URL query are never logged', () async {
      final CapturingLogger logger = CapturingLogger();
      await sl.reset();
      sl.registerSingleton<Logger>(logger);
      final FakeRateLimiterClock clock = FakeRateLimiterClock();
      sl.registerLazySingleton<MalRateLimiter>(
        () => MalRateLimiter(clock: clock.now, wait: clock.wait),
      );
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async => http.Response(
          jsonEncode(<String, dynamic>{
            'token_type': 'Bearer',
            'expires_in': 3600,
            'access_token': 'access-1',
            'refresh_token': 'refresh-1',
          }),
          200,
          headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
        )),
      );
      sl.registerSingleton<MalAuthService>(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response(
          jsonEncode(<String, dynamic>{'id': 56789, 'name': 'tester', 'picture': ''}),
          200,
          headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
        )),
      );
      addTearDown(repository.closeLoginServer);

      await repository.attemptCreateUser();
      final http.Response redirect = await http.get(
        Uri.parse('http://localhost:9998/mal-auth?code=the-code&state=${FixedPkceMalAuthService.state}'),
      );
      expect(redirect.statusCode, 200, reason: redirect.body);

      final String logged = logger.lines.join('\n');
      expect(logged, isNot(contains(FixedPkceMalAuthService.verifier)));
      expect(logged, isNot(contains(FixedPkceMalAuthService.state)));
      expect(logged, isNot(contains('the-code')));
      expect(logged, isNot(contains('code_challenge')));
      expect(logged, isNot(contains('response_type=')));
    });
  });

  group('list fetches', () {
    test('the anime list is fetched with the mandatory fields and mapped onto Anime', () async {
      late Uri requested;
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          requested = request.url;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[listEntry(animeNode(16001))],
              'paging': <String, dynamic>{'previous': '', 'next': ''},
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final List<Anime> watching = await repository.getUserWatchingList(account());

      expect(requested.path, '/v2/users/@me/animelist');
      expect(requested.queryParameters['status'], 'watching');
      expect(requested.queryParameters['limit'], '1000');
      expect(requested.queryParameters['offset'], '0');
      expect(requested.queryParameters['fields'], contains('list_status{num_times_rewatched,is_rewatching,start_date,finish_date}'),
          reason: 'the rewatch counter and flags must be requested explicitly or MAL omits them');
      expect(requested.queryParameters['fields'], contains('num_episodes'));
      expect(requested.queryParameters['nsfw'], 'true');

      final Anime anime = watching.single;
      expect(anime, isA<MalAnimeModel>());
      expect(MediaProvenance.ofAnime(anime), Service.mal);
      expect(anime.id, 16001);
      expect(anime.idMal, 16001, reason: 'a MAL list entry carries MAL ids (D3 maps them in wave 6)');
      expect(anime.title.romaji, 'Anime 16001');
      expect(anime.title.english, 'English 16001');
      expect(anime.title.nativeTitle, 'アニメ16001');
      expect(anime.title.userPreferred, 'Anime 16001');
      expect(anime.averageScore, 75, reason: 'MAL mean is 0-10, the domain score is 0-100');
      expect(anime.meanScore, 75);
      expect(anime.episodes, 13);
      expect(anime.format, 'TV');
      expect(anime.status, 'FINISHED');
      expect(anime.genres, <String>['Drama']);
      expect(anime.coverImage, 'https://cdn.myanimelist.net/images/anime/16001l.jpg');
      expect(anime.startDate, '1/7/2012');
      expect(anime.endDate, '30/9/2012');
      expect(anime.isAdult, isFalse);
      expect(anime.popularity, 40);
    });

    test('the manga reading list uses /mangalist and maps chapters', () async {
      late Uri requested;
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          requested = request.url;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[listEntry(mangaNode(105), status: 'reading')],
              'paging': <String, dynamic>{'previous': '', 'next': ''},
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final List<Manga> reading = await repository.getUserReadingList(account());

      expect(requested.path, '/v2/users/@me/mangalist');
      expect(requested.queryParameters['status'], 'reading');
      expect(requested.queryParameters['fields'], contains('list_status{num_times_reread,is_rereading,start_date,finish_date}'));
      expect(requested.queryParameters['nsfw'], 'true');
      expect(reading.single, isA<MalMangaModel>());
      expect(MediaProvenance.ofManga(reading.single), Service.mal);
      expect(requested.queryParameters['fields'], contains('num_chapters'));
      expect(reading.single.id, 105);
      expect(reading.single.chapters, 178);
      expect(reading.single.format, 'MANGA');
      expect(reading.single.status, 'FINISHED');
    });

    test('nsfw tiers gray/black map onto isAdult', () async {
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          final Map<String, dynamic> node = animeNode(2)..['nsfw'] = 'black';
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[listEntry(node)],
              'paging': <String, dynamic>{'previous': '', 'next': ''},
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final List<Anime> watching = await repository.getUserWatchingList(account());

      expect(watching.single.isAdult, isTrue);
    });

    test('pages are read 1000 at a time until a short page arrives', () async {
      final List<Map<String, dynamic>> fullPage = List<Map<String, dynamic>>.generate(
        UserRepositoryMal.pageSize,
        (int index) => listEntry(animeNode(10000 + index)),
      );
      final List<Uri> calls = <Uri>[];
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          calls.add(request.url);
          final int offset = int.parse(request.url.queryParameters['offset']!);
          final List<Map<String, dynamic>> page =
              offset == 0 ? fullPage : <Map<String, dynamic>>[listEntry(animeNode(20001))];
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': page,
              'paging': <String, dynamic>{
                'previous': '',
                'next': offset == 0 ? 'https://api.myanimelist.net/v2/users/@me/animelist?offset=1000' : '',
              },
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final List<Anime> watching = await repository.getUserWatchingList(account());

      expect(watching, hasLength(UserRepositoryMal.pageSize + 1));
      expect(calls, hasLength(2));
      expect(calls[0].queryParameters['offset'], '0');
      expect(calls[1].queryParameters['offset'], '1000');
    });

    test('runaway pagination stops at the safety cap instead of looping', () async {
      final List<Map<String, dynamic>> fullPage = List<Map<String, dynamic>>.generate(
        UserRepositoryMal.pageSize,
        (int index) => listEntry(animeNode(30000 + index)),
      );
      int calls = 0;
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          calls++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': fullPage,
              'paging': <String, dynamic>{'previous': '', 'next': 'next'},
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final List<Anime> watching = await repository.getUserWatchingList(account());

      expect(watching, hasLength(UserRepositoryMal.pageSize * UserRepositoryMal.maxPagesPerStatus));
      expect(calls, UserRepositoryMal.maxPagesPerStatus);
    });

    test('five MAL statuses collapse into five AniList buckets, in tab order', () async {
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          final String status = request.url.queryParameters['status']!;
          final Map<String, dynamic> node = switch (status) {
            'watching' => animeNode(1),
            'plan_to_watch' => animeNode(2),
            'completed' => animeNode(3),
            'on_hold' => animeNode(4),
            'dropped' => animeNode(5),
            _ => animeNode(6),
          };
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[listEntry(node, status: status)],
              'paging': <String, dynamic>{'previous': '', 'next': ''},
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final Map<String, List<Anime>> lists = await repository.getUserAnimeLists(account());

      expect(
        lists.keys,
        <String>['Watching', 'Planning', 'Completed', 'Paused', 'Dropped'],
        reason: 'REPEATING never appears: is_rewatching folds into Watching',
      );
      expect(lists['Watching']!.single.id, 1);
      expect(lists['Planning']!.single.id, 2);
      expect(lists['Completed']!.single.id, 3);
      expect(lists['Paused']!.single.id, 4);
      expect(lists['Dropped']!.single.id, 5);
    });

    test('an empty bucket is omitted instead of rendering an empty tab', () async {
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          if (request.url.queryParameters['status'] != 'reading') {
            return http.Response(
              jsonEncode(<String, dynamic>{
                'data': <Map<String, dynamic>>[],
                'paging': <String, dynamic>{'previous': '', 'next': ''},
              }),
              200,
              headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[listEntry(mangaNode(105), status: 'reading')],
              'paging': <String, dynamic>{'previous': '', 'next': ''},
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final Map<String, List<Manga>> lists = await repository.getUserMangaLists(account());

      expect(lists.keys, <String>['Watching']);
    });

    test('an account with nothing on any list yields no buckets at all', () async {
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[],
              'paging': <String, dynamic>{'previous': '', 'next': ''},
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final Map<String, List<Manga>> lists = await repository.getUserMangaLists(account());

      expect(lists, isEmpty);
    });

    test('a forced reload is not served from a cache (every read is fresh)', () async {
      int calls = 0;
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          calls++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[listEntry(animeNode(calls))],
              'paging': <String, dynamic>{'previous': '', 'next': ''},
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      await repository.getUserWatchingList(account(), ignoreCache: true);
      await repository.getUserWatchingList(account());

      expect(calls, 2, reason: 'there is no response cache under MAL reads, so ignoreCache is trivially honoured');
    });
  });


  group('list record provenance', () {
    test('a MAL list record opened under AniList metadata resolves through its idMal pivot', () async {
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[listEntry(animeNode(16001))],
              'paging': <String, dynamic>{'previous': '', 'next': ''},
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final Anime record = (await repository.getUserWatchingList(account())).single;
      final FixedAniZipMalLookup aniZip = FixedAniZipMalLookup(170942);
      final MediaIdService mediaIdService = MediaIdService(
        cache: InMemoryMediaIdCache(),
        aniZipLookup: aniZip,
      );
      final MalUserModel user = account().copyWith(
        settings: (account().settings as SettingsModel).copyWith(metadataService: Service.anilist),
      );

      final MediaDetailsSource source = await mediaIdService.detailsSource(record, user);

      expect(source.service, Service.anilist);
      expect(source.isUnresolved, isFalse);
      expect(aniZip.calls, 1, reason: 'the AniList record is found from the MAL id, not sent as an AniList id');
      expect(source.anime.id, 170942);
      expect(source.anime.id, isNot(16001));
    });
  });

  group('token refresh', () {
    test('ensureFreshAccessToken rotates an expired pair and re-persists it', () async {
      int refreshes = 0;
      final MalAuthService auth = FixedPkceMalAuthService(
        client: MockClient((http.Request request) async {
          refreshes++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'token_type': 'Bearer',
              'expires_in': 3600,
              'access_token': 'fresh-access',
              'refresh_token': 'fresh-refresh',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'})),
      );
      await seedAccount(account(expiresAt: '2000-01-01T00:00:00.000'));

      final MalUserModel fresh = await repository.ensureFreshAccessToken(
        account(expiresAt: '2000-01-01T00:00:00.000'),
      );

      expect(refreshes, 1);
      expect(fresh.accessToken, 'fresh-access');
      expect(fresh.refreshToken, 'fresh-refresh');
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      expect(box.get('tester')!.accessToken, 'fresh-access',
          reason: 'the rotated pair must be what the next launch reads');
    });

    test('updateUserInfo rejects a foreign user type instead of persisting it', () async {
      replaceAuth(FixedPkceMalAuthService(
        client: MockClient((http.Request request) async => http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'})),
      ));
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200, headers: <String, String>{'content-type': 'application/json; charset=utf-8'})),
      );

      await expectLater(
        repository.updateUserInfo(UserModel.empty()),
        throwsA(isA<StateError>()),
      );
    });
  });


  group('list read transport errors', () {
    test('a socket error surfaces as HttpNetworkException like the rate service', () async {
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          throw const SocketException('connection refused');
        }),
      );

      await expectLater(
        repository.getUserWatchingList(account()),
        throwsA(isA<HttpNetworkException>()),
      );
    });

    test('a client error surfaces as HttpNetworkException', () async {
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          throw http.ClientException('connection closed');
        }),
      );

      await expectLater(
        repository.getUserWatchingList(account()),
        throwsA(isA<HttpNetworkException>()),
      );
    });
  });

  group('token refresh shared state', () {
    test('concurrent refreshes of one account make a single token request', () async {
      int tokenCalls = 0;
      final Completer<http.Response> gate = Completer<http.Response>();
      final MalAuthService auth = MalAuthService(
        client: MockClient((http.Request request) async {
          tokenCalls++;
          return gate.future;
        }),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200)),
      );
      final MalUserModel expired = account(expiresAt: '2000-01-01T00:00:00.000');
      await seedAccount(expired);

      final Future<MalUserModel> first = repository.ensureFreshAccessToken(expired);
      final Future<MalUserModel> second = repository.ensureFreshAccessToken(expired);
      gate.complete(http.Response(
        jsonEncode(<String, dynamic>{
          'token_type': 'Bearer',
          'expires_in': 3600,
          'access_token': 'fresh-access',
          'refresh_token': 'fresh-refresh',
        }),
        200,
        headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
      ));
      final List<MalUserModel> results = await Future.wait(<Future<MalUserModel>>[first, second]);

      expect(tokenCalls, 1);
      expect(results[0].accessToken, 'fresh-access');
      expect(results[1].accessToken, 'fresh-access');
    });

    test('a refresh updates only the token fields and preserves settings changed in flight', () async {
      final Completer<http.Response> gate = Completer<http.Response>();
      final Completer<void> tokenRequested = Completer<void>();
      final MalAuthService auth = MalAuthService(
        client: MockClient((http.Request request) async {
          tokenRequested.complete();
          return gate.future;
        }),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200)),
      );
      final MalUserModel expired = account(expiresAt: '2000-01-01T00:00:00.000');
      await seedAccount(expired);

      final Future<MalUserModel> refresh = repository.ensureFreshAccessToken(expired);
      await tokenRequested.future;
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      final MalUserModel current = box.get('tester')!;
      await box.put(
        current.name,
        current.copyWith(
          settings: (current.settings as SettingsModel).copyWith(enableNsfwContent: true),
        ),
      );
      gate.complete(http.Response(
        jsonEncode(<String, dynamic>{
          'token_type': 'Bearer',
          'expires_in': 3600,
          'access_token': 'fresh-access',
          'refresh_token': 'fresh-refresh',
        }),
        200,
        headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
      ));
      final MalUserModel refreshed = await refresh;

      final MalUserModel stored = box.get('tester')!;
      expect(stored.accessToken, 'fresh-access');
      expect(stored.refreshToken, 'fresh-refresh');
      expect((stored.settings as SettingsModel).enableNsfwContent, isTrue,
          reason: 'the refresh must not overwrite settings changed while it was in flight');
      expect((refreshed.settings as SettingsModel).enableNsfwContent, isTrue);
    });


    test('a forced refresh returns a token that another path already replaced, without calling the token endpoint', () async {
      int tokenCalls = 0;
      final MalAuthService auth = MalAuthService(
        client: MockClient((http.Request request) async {
          tokenCalls++;
          return http.Response('{}', 200);
        }),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200)),
      );
      final MalUserModel replaced = account(expiresAt: '2099-01-01T00:00:00.000').copyWith(
        accessToken: 'replaced-access',
        refreshToken: 'replaced-refresh',
      );
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      await box.put(replaced.name, replaced);
      final MalUserModel rejected = account(expiresAt: '2000-01-01T00:00:00.000').copyWith(
        accessToken: 'rejected-access',
      );

      final MalUserModel result = await repository.ensureFreshAccessToken(rejected, force: true);

      expect(tokenCalls, 0);
      expect(result.accessToken, 'replaced-access');
      expect(result.refreshToken, 'replaced-refresh');
    });

    test('a forced caller does not join a non-forced call and get the rejected token back', () async {
      int tokenCalls = 0;
      final MalAuthService auth = MalAuthService(
        client: MockClient((http.Request request) async {
          tokenCalls++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'token_type': 'Bearer',
              'expires_in': 3600,
              'access_token': 'fresh-access',
              'refresh_token': 'fresh-refresh',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200)),
      );
      final MalUserModel rejected = account(expiresAt: '2099-01-01T00:00:00.000').copyWith(
        accessToken: 'rejected-access',
      );
      await repository.updateUserInfo(rejected);

      final Future<MalUserModel> nonForced = repository.ensureFreshAccessToken(rejected);
      final Future<MalUserModel> forced = repository.ensureFreshAccessToken(rejected, force: true);
      final List<MalUserModel> results = await Future.wait(<Future<MalUserModel>>[nonForced, forced]);

      expect(tokenCalls, 1);
      expect(results[0].accessToken, 'rejected-access', reason: 'the non-forced caller had a valid stored row');
      expect(results[1].accessToken, 'fresh-access',
          reason: 'the forced caller must never receive the rejected token from the shared non-forced call');
    });

    test('a refresh does not resurrect an account removed while it was in flight', () async {
      final Completer<http.Response> gate = Completer<http.Response>();
      final Completer<void> tokenRequested = Completer<void>();
      final MalAuthService auth = MalAuthService(
        client: MockClient((http.Request request) async {
          tokenRequested.complete();
          return gate.future;
        }),
      );
      replaceAuth(auth);
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200)),
      );
      final MalUserModel expired = account(expiresAt: '2000-01-01T00:00:00.000');
      await seedAccount(expired);

      final Future<MalUserModel> refresh = repository.ensureFreshAccessToken(expired);
      await tokenRequested.future;
      await repository.removeUser(expired);
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      gate.complete(http.Response(
        jsonEncode(<String, dynamic>{
          'token_type': 'Bearer',
          'expires_in': 3600,
          'access_token': 'fresh-access',
          'refresh_token': 'fresh-refresh',
        }),
        200,
        headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
      ));
      await refresh;

      expect(box.get('tester'), isNull, reason: 'a removed account must stay removed');
    });

    test('a list read retries once after a 401 with the refreshed token', () async {
      int tokenCalls = 0;
      final List<String> listAuthHeaders = <String>[];
      final MalAuthService auth = MalAuthService(
        client: MockClient((http.Request request) async {
          tokenCalls++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'token_type': 'Bearer',
              'expires_in': 3600,
              'access_token': 'fresh-access',
              'refresh_token': 'fresh-refresh',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      replaceAuth(auth);
      int listCalls = 0;
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async {
          listCalls++;
          listAuthHeaders.add(request.headers['authorization'] ?? '');
          if (listCalls == 1) {
            return http.Response('{"error":"invalid_token"}', 401);
          }
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[listEntry(animeNode(16001))],
              'paging': <String, dynamic>{'previous': '', 'next': ''},
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final List<Anime> watching = await repository.getUserWatchingList(account());

      expect(tokenCalls, 1);
      expect(listCalls, 2);
      expect(listAuthHeaders, <String>['Bearer stored-access', 'Bearer fresh-access']);
      expect(watching.single.id, 16001);
    });
  });

  group('account persistence', () {
    test('fetchAllLoggedInUsers reconciles a legacy AniList default to MyAnimeList', () async {
      await seedAccount(account().copyWith(
        settings: (account().settings as SettingsModel).copyWith(userService: Service.anilist),
      ));
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200)),
      );

      final List<User> users = await repository.fetchAllLoggedInUsers();

      expect(users, hasLength(1));
      expect(users.single.settings.userService, Service.mal);
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      expect(box.get('tester')!.settings.userService, Service.mal);
    });

    test('updateUserInfo does not add an absent account', () async {
      final UserRepositoryMal repository = UserRepositoryMal(
        UserNotifier(),
        UserNotifier(),
        client: MockClient((http.Request request) async => http.Response('{}', 200)),
      );

      await repository.updateUserInfo(account());

      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(UserRepositoryMal.usersBoxName);
      expect(box.containsKey('tester'), isFalse);
    });
  });
}
