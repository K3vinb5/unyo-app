// External dependencies
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/di/locator.dart' show sl;
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/dto/shikimori/shikimori_token_entity.dart';
import 'package:unyo/core/services/api/graphql/graphql_service.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/api/shikimori/shikimori_auth_service.dart';
import 'package:unyo/data/adapters/type_adapters/color_adapter.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/repositories/user_repository_anilist.dart';
import 'package:unyo/data/repositories/user_repository_shikimori.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/hive_registrar.g.dart';

import 'support/fake_graphql_http_service.dart';

class MockShikimoriAuthService extends Mock implements ShikimoriAuthService {}

class MockUserNotifier extends Mock implements UserNotifier {}

class _FakeUser extends Fake implements User {}

/// Account creation is the only path allowed to insert a user row: a new login
/// saves it and a repeat login under the same name replaces its tokens.
void main() {
  late Directory tempDir;
  late MockUserNotifier newUserNotifier;
  late MockUserNotifier loggedUserNotifier;

  Map<String, dynamic> anilistViewerPayload() => <String, dynamic>{
        'data': <String, dynamic>{
          'Viewer': <String, dynamic>{
            'id': 859862,
            'name': 'Kiwib5',
            'bannerImage': 'https://example.test/banner.png',
            'avatar': <String, dynamic>{'medium': 'https://example.test/avatar.png'},
            'mediaListOptions': <String, dynamic>{
              'animeList': <String, dynamic>{'customLists': <dynamic>[]},
              'mangaList': <String, dynamic>{'customLists': <dynamic>[]},
              'scoreFormat': 'POINT_10',
            },
          },
        },
      };

  bool adaptersRegistered = false;

  setUpAll(() {
    registerFallbackValue(_FakeUser());
    if (!adaptersRegistered) {
      Hive
        ..registerAdapter(ColorAdapter())
        ..registerAdapters();
      adaptersRegistered = true;
    }
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('unyo_account_creation_');
    Hive.init(tempDir.path);
    await sl.reset();
    sl.registerSingleton<Logger>(Logger(level: Level.off));
    newUserNotifier = MockUserNotifier();
    loggedUserNotifier = MockUserNotifier();
  });

  tearDown(() async {
    await Hive.close();
    tempDir.deleteSync(recursive: true);
    await sl.reset();
  });

  group('AniList account creation', () {
    test('a new login saves a row and signing in again replaces the tokens', () async {
      final Map<String, dynamic> tokenPayload = <String, dynamic>{
        'access_token': 'access-1',
        'refresh_token': 'refresh-1',
      };
      final FakeGraphQlHttpService http = FakeGraphQlHttpService(
        tokenPayload,
        payloadsByQueryMarker: <String, Map<String, dynamic>>{
          'query Viewer': anilistViewerPayload(),
        },
      );
      sl.registerSingleton<HttpService>(http);
      sl.registerLazySingleton<GraphQLService>(
        () => GraphQLService(
          httpService: sl<HttpService>(),
          endpoint: config.anilistGraphQLEndpoint,
        ),
        instanceName: config.anilistGraphQlService,
      );
      final UserRepositoryAnilist repository = UserRepositoryAnilist(
        newUserNotifier,
        loggedUserNotifier,
      );

      await repository.createUserFromAccessCode('code-1');

      final Box<AnilistUserModel> box = Hive.box<AnilistUserModel>(
        UserRepositoryAnilist.usersBoxName,
      );
      final AnilistUserModel first = box.get('Kiwib5')!;
      expect(first.id, '859862');
      expect(first.accessCode, 'code-1');
      expect(first.accessToken, 'access-1');
      expect(first.refreshToken, 'refresh-1');

      tokenPayload['access_token'] = 'access-2';
      tokenPayload['refresh_token'] = 'refresh-2';
      await repository.createUserFromAccessCode('code-2');

      expect(box.length, 1);
      final AnilistUserModel second = box.get('Kiwib5')!;
      expect(second.accessCode, 'code-2');
      expect(second.accessToken, 'access-2');
      expect(second.refreshToken, 'refresh-2');
      verify(() => loggedUserNotifier.updateUser(any())).called(2);
      verify(() => newUserNotifier.updateUser(any())).called(2);
    });
  });

  group('Shikimori account creation', () {
    test('a new login saves a row and signing in again replaces the tokens', () async {
      final ShikimoriTokenEntity token1 = ShikimoriTokenEntity()
        ..accessToken = 'shikimori-access-1'
        ..refreshToken = 'shikimori-refresh-1';
      final ShikimoriTokenEntity token2 = ShikimoriTokenEntity()
        ..accessToken = 'shikimori-access-2'
        ..refreshToken = 'shikimori-refresh-2';
      final MockShikimoriAuthService auth = MockShikimoriAuthService();
      when(() => auth.exchangeAuthorizationCode('code-1')).thenAnswer((_) async => token1);
      when(() => auth.exchangeAuthorizationCode('code-2')).thenAnswer((_) async => token2);
      when(() => auth.expiresAtFor(token1)).thenReturn('2099-01-01T00:00:00.000');
      when(() => auth.expiresAtFor(token2)).thenReturn('2099-01-02T00:00:00.000');
      when(() => auth.authorizationHeaders('shikimori-access-1'))
          .thenReturn(<String, String>{'Authorization': 'Bearer shikimori-access-1'});
      when(() => auth.authorizationHeaders('shikimori-access-2'))
          .thenReturn(<String, String>{'Authorization': 'Bearer shikimori-access-2'});
      final FakeGraphQlHttpService http = FakeGraphQlHttpService(
        <String, dynamic>{
          'data': <String, dynamic>{
            'currentUser': <String, dynamic>{
              'id': '23456789',
              'nickname': 'tester',
              'avatarUrl': 'https://example.test/shikimori.png',
              'url': 'https://shikimori.io/tester',
              'lastOnlineAt': '',
            },
          },
        },
      );
      sl.registerSingleton<HttpService>(http);
      sl.registerLazySingleton<GraphQLService>(
        () => GraphQLService(
          httpService: sl<HttpService>(),
          endpoint: config.shikimoriGraphQLEndpoint,
        ),
        instanceName: config.shikimoriGraphQlService,
      );
      sl.registerSingleton<ShikimoriAuthService>(auth);
      final UserRepositoryShikimori repository = UserRepositoryShikimori(
        newUserNotifier,
        loggedUserNotifier,
      );

      await repository.createUserFromAccessCode('code-1');

      final Box<ShikimoriUserModel> box = Hive.box<ShikimoriUserModel>(
        UserRepositoryShikimori.usersBoxName,
      );
      final ShikimoriUserModel first = box.get('tester')!;
      expect(first.id, '23456789');
      expect(first.settings.userService, Service.shikimori);
      expect(first.accessToken, 'shikimori-access-1');
      expect(first.refreshToken, 'shikimori-refresh-1');

      await repository.createUserFromAccessCode('code-2');

      expect(box.length, 1);
      final ShikimoriUserModel second = box.get('tester')!;
      expect(second.accessToken, 'shikimori-access-2');
      expect(second.refreshToken, 'shikimori-refresh-2');
      expect(second.accessTokenExpiresAt, '2099-01-02T00:00:00.000');
      verify(() => loggedUserNotifier.updateUser(any())).called(2);
      verify(() => newUserNotifier.updateUser(any())).called(2);
    });
  });
}
