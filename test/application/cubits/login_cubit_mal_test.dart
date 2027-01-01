// External dependencies
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/login_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/core/di/locator.dart' show sl;
import 'package:unyo/core/enums/login_card_type.dart';
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/services/api/dto/anilist/auth_token_dto.dart';
import 'package:unyo/core/services/api/graphql/graphql_service.dart';
import 'package:unyo/core/services/api/http/api_response.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/api/mal/mal_auth_service.dart';
import 'package:unyo/core/services/api/shikimori/shikimori_auth_service.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/theme/color_image_service.dart';
import 'package:unyo/core/theme/theme_service.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/oauth/oauth_login_coordinator.dart';
import 'package:unyo/data/repositories/repositories.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:logger/logger.dart';

class MockLogger extends Mock implements Logger {}

class MockBuildContext extends Mock implements BuildContext {}

class MockUserRepositoryLocal extends Mock implements UserRepositoryLocal {}

class MockUserRepositoryAnilist extends Mock implements UserRepositoryAnilist {}

class MockUserRepositoryShikimori extends Mock implements UserRepositoryShikimori {}

class MockUserRepositoryMal extends Mock implements UserRepositoryMal {}

class MockThemeService extends Mock implements ThemeService {}

class MockColorImageService extends Mock implements ColorImageService {}


class MockHttpService extends Mock implements HttpService {}

class MockGraphQLService extends Mock implements GraphQLService {}

class MockShikimoriAuthService extends Mock implements ShikimoriAuthService {}

class MockMalAuthService extends Mock implements MalAuthService {}

/// Stores the whole user on every write, like the real Hive-backed repository,
/// so a login path that re-saves the stale picker object overwrites the fresh
/// tokens in the map exactly as it did in production.
class StoringMalRepository extends UserRepositoryMal {
  StoringMalRepository(super.newUser, super.loggedUser);

  final Map<String, MalUserModel> stored = <String, MalUserModel>{};

  @override
  Future<void> updateUserInfo(User user) async {
    stored[user.name] = user as MalUserModel;
  }

  @override
  Future<MalUserModel> ensureFreshAccessToken(MalUserModel user, {bool force = false}) async {
    final MalUserModel fresh = user.copyWith(
      accessToken: 'fresh-access',
      refreshToken: 'fresh-refresh',
      accessTokenExpiresAt: '2099-01-01T00:00:00.000',
    );
    stored[fresh.name] = fresh;
    return fresh;
  }
}

class StoringShikimoriRepository extends UserRepositoryShikimori {
  StoringShikimoriRepository(super.newUser, super.loggedUser);

  final Map<String, ShikimoriUserModel> stored = <String, ShikimoriUserModel>{};

  @override
  Future<void> updateUserInfo(User user) async {
    stored[user.name] = user as ShikimoriUserModel;
  }

  @override
  Future<ShikimoriUserModel> ensureFreshAccessToken(ShikimoriUserModel user) async {
    final ShikimoriUserModel fresh = user.copyWith(
      accessToken: 'fresh-access',
      refreshToken: 'fresh-refresh',
      accessTokenExpiresAt: '2099-01-01T00:00:00.000',
    );
    stored[fresh.name] = fresh;
    return fresh;
  }
}

class StoringAnilistRepository extends UserRepositoryAnilist {
  StoringAnilistRepository(super.newUser, super.loggedUser);

  final Map<String, AnilistUserModel> stored = <String, AnilistUserModel>{};

  @override
  Future<void> updateUserInfo(User user) async {
    stored[user.name] = user as AnilistUserModel;
  }

  @override
  Future<ApiResponse<AuthTokenEntity>> getAuthToken(String accessCode) async {
    return ApiResponse<AuthTokenEntity>(
      data: AuthTokenEntity(accessToken: 'fresh-access', refreshToken: 'fresh-refresh'),
      bodyBytes: Uint8List(0),
      statusCode: 200,
      headers: const <String, String>{},
    );
  }
}

/// An unsigned JWT whose `exp` is in the past, so `JwtDecoder` treats it as
/// expired without needing a real token.
String expiredJwt() {
  String part(Map<String, dynamic> value) =>
      base64UrlEncode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${part(<String, dynamic>{'alg': 'none', 'typ': 'JWT'})}.'
      '${part(<String, dynamic>{'exp': 1})}.signature';
}

/// WP #156: the `LoginCubit` wiring for the MyAnimeList account — the
/// `LoginCardType.mal` branch, the `MalUserModel` case of the login switch, and
/// the `malUsers` box joining `fetchAllUsers` (degrading when the MAL repository
/// is unavailable so the login screen cannot die on one repository).
void main() {
  late MockUserRepositoryLocal localRepo;
  late MockUserRepositoryAnilist anilistRepo;
  late MockUserRepositoryShikimori shikimoriRepo;
  late MockUserRepositoryMal malRepo;
  late UserNotifier loggedUser;
  late UserNotifier newUser;
  late MockColorImageService colorImageService;
  late MockThemeService themeService;
  late LoginCubit cubit;

  MalUserModel malUser({
    String accessToken = 'stored-access',
    bool useWallpaperAsThemeColor = false,
  }) {
    return MalUserModel(
      id: '56789',
      name: 'tester',
      settings: SettingsModel.empty().copyWith(
        userService: Service.mal,
        useWallpaperAsThemeColor: useWallpaperAsThemeColor,
      ),
      avatarImage: '',
      bannerImage: '',
      accessToken: accessToken,
      refreshToken: 'stored-refresh',
      accessTokenExpiresAt: '2099-01-01T00:00:00.000',
      profileUrl: '',
    );
  }

  setUpAll(() {
    registerFallbackValue(malUser());
    registerFallbackValue(const NetworkImage('https://example.test/fallback.png'));
  });

  setUp(() async {
    await sl.reset();
    sl.registerSingleton<Logger>(MockLogger());
    localRepo = MockUserRepositoryLocal();
    anilistRepo = MockUserRepositoryAnilist();
    shikimoriRepo = MockUserRepositoryShikimori();
    malRepo = MockUserRepositoryMal();
    loggedUser = UserNotifier();
    newUser = UserNotifier();
    colorImageService = MockColorImageService();
    themeService = MockThemeService();
    cubit = LoginCubit(
      localRepo,
      loggedUser,
      newUser,
      anilistRepo,
      shikimoriRepo,
      malRepo,
      colorImageService,
      themeService,
    );
  });

  tearDown(() async {
    await cubit.close();
  });

  test('LoginCardType.mal dispatches to the MyAnimeList repository', () async {
    when(() => malRepo.attemptCreateUser()).thenAnswer((_) async {});
    final BuildContext context = MockBuildContext();
    when(() => context.mounted).thenReturn(true);

    cubit.selectLoginType(LoginCardType.mal);
    await cubit.attemptToCreateUser(context);

    verify(() => malRepo.attemptCreateUser()).called(1);
  });

  test('loginUser takes the MalUserModel case, refreshes the token and routes on', () async {
    final MalUserModel user = malUser();
    final MalUserModel fresh = user.copyWith(accessToken: 'fresh-access');
    when(() => malRepo.ensureFreshAccessToken(any())).thenAnswer((_) async => fresh);

    await cubit.loginUser(user, MockBuildContext());

    verify(() => malRepo.ensureFreshAccessToken(any())).called(1);
    expect(loggedUser.currentUser.name, 'tester');
    expect((loggedUser.currentUser as MalUserModel).accessToken, 'fresh-access');
    expect(
      cubit.state.effects.whereType<ReplaceRouteEffect>().map((ReplaceRouteEffect e) => e.routeName),
      <String>['/tabs'],
      reason: 'a MyAnimeList account lands on the tabs route like every other account',
    );
  });

  test('fetchAllUsers joins the malUsers box into the picker', () async {
    final User localUser = UserModel.empty().copyWith(name: 'local');
    when(() => localRepo.fetchAllLoggedInUsers()).thenAnswer((_) async => <User>[localUser]);
    when(() => anilistRepo.fetchAllLoggedInUsers()).thenAnswer((_) async => <User>[]);
    when(() => shikimoriRepo.fetchAllLoggedInUsers()).thenAnswer((_) async => <User>[]);
    when(() => malRepo.fetchAllLoggedInUsers()).thenAnswer((_) async => <User>[malUser()]);

    await cubit.fetchAllUsers();

    expect(
      cubit.state.availableUsers.map((User user) => user.name).toList(),
      <String>['tester', 'local'],
      reason: 'MyAnimeList accounts sort with the other providers, before the local stubs',
    );
    expect(cubit.state.isLoading, isFalse);
  });

  test('setUsersTheme keeps the stored preference for a MAL account with no banner', () async {
    final MalUserModel user = malUser(useWallpaperAsThemeColor: true);

    cubit.setUsersTheme(user);
    await pumpEventQueue();

    verify(
      () => themeService.updateThemeFromColors(
        loggedUser: user,
        useWallpaperAsThemeColor: true,
        primary: user.settings.themeColor,
      ),
    ).called(1);
    verifyNever(() => colorImageService.getColorsFromPalleteGenerator(any()));
  });

  test('a dead MAL repository degrades to the other accounts instead of failing the screen', () async {
    final User localUser = UserModel.empty().copyWith(name: 'local');
    when(() => localRepo.fetchAllLoggedInUsers()).thenAnswer((_) async => <User>[localUser]);
    when(() => anilistRepo.fetchAllLoggedInUsers()).thenAnswer((_) async => <User>[]);
    when(() => shikimoriRepo.fetchAllLoggedInUsers()).thenAnswer((_) async => <User>[]);
    when(() => malRepo.fetchAllLoggedInUsers()).thenThrow(StateError('UserRepositoryMal is not registered'));

    await cubit.fetchAllUsers();

    expect(cubit.state.availableUsers.map((User user) => user.name).toList(), <String>['local']);
    expect(cubit.state.isLoading, isFalse);
  });

  group('loginUser theme save keeps the refreshed tokens (WP #156 review)', () {
    late UserNotifier logged;
    late UserNotifier created;
    late MockUserRepositoryLocal local;

    MalUserModel malUserOld() => MalUserModel(
          id: '56789',
          name: 'mal-user',
          settings: SettingsModel.empty().copyWith(userService: Service.mal),
          avatarImage: '',
          bannerImage: '',
          accessToken: 'old-access',
          refreshToken: 'old-refresh',
          accessTokenExpiresAt: '2000-01-01T00:00:00.000',
          profileUrl: '',
        );

    ShikimoriUserModel shikimoriUserOld() => ShikimoriUserModel(
          id: '123',
          name: 'shiki-user',
          settings: SettingsModel.empty().copyWith(userService: Service.shikimori),
          avatarImage: '',
          bannerImage: '',
          accessToken: 'old-access',
          refreshToken: 'old-refresh',
          accessTokenExpiresAt: '2000-01-01T00:00:00.000',
          profileUrl: '',
        );

    AnilistUserModel anilistUserOld() => AnilistUserModel(
          id: '456',
          name: 'ani-user',
          settings: SettingsModel.empty().copyWith(userService: Service.anilist),
          avatarImage: '',
          bannerImage: '',
          accessCode: 'the-code',
          accessToken: expiredJwt(),
          refreshToken: 'old-refresh',
        );

    setUp(() async {
      await sl.reset();
      sl.registerSingleton<Logger>(MockLogger());
      sl.registerSingleton<HttpService>(MockHttpService());
      sl.registerSingleton<GraphQLService>(
        MockGraphQLService(),
        instanceName: config.anilistGraphQlService,
      );
      sl.registerSingleton<GraphQLService>(
        MockGraphQLService(),
        instanceName: config.shikimoriGraphQlService,
      );
      sl.registerSingleton<ShikimoriAuthService>(MockShikimoriAuthService());
      sl.registerSingleton<MalAuthService>(MockMalAuthService());
      logged = UserNotifier();
      created = UserNotifier();
      local = MockUserRepositoryLocal();
      when(() => colorImageService.getColorsFromPalleteGenerator(any()))
          .thenAnswer((_) async => <Color>[]);
    });

    test('MyAnimeList theme save keeps the refreshed pair in the stored row', () async {
      final StoringMalRepository malRepo = StoringMalRepository(created, logged);
      sl.registerSingleton<UserRepositoryMal>(malRepo);
      final ThemeService themeService = ThemeService(
        StoringAnilistRepository(created, logged),
        local,
      );
      final LoginCubit loginCubit = LoginCubit(
        local,
        logged,
        created,
        StoringAnilistRepository(created, logged),
        StoringShikimoriRepository(created, logged),
        malRepo,
        colorImageService,
        themeService,
      );
      addTearDown(loginCubit.close);
      final MalUserModel oldUser = malUserOld();
      malRepo.stored[oldUser.name] = oldUser;

      await loginCubit.loginUser(oldUser, MockBuildContext());
      await pumpEventQueue();

      final MalUserModel saved = malRepo.stored[oldUser.name]!;
      expect(saved.accessToken, 'fresh-access');
      expect(saved.refreshToken, 'fresh-refresh');
    });

    test('Shikimori theme save keeps the refreshed pair in the stored row', () async {
      final StoringShikimoriRepository shikimoriRepo = StoringShikimoriRepository(created, logged);
      sl.registerSingleton<UserRepositoryShikimori>(shikimoriRepo);
      final ThemeService themeService = ThemeService(
        StoringAnilistRepository(created, logged),
        local,
      );
      final LoginCubit loginCubit = LoginCubit(
        local,
        logged,
        created,
        StoringAnilistRepository(created, logged),
        shikimoriRepo,
        StoringMalRepository(created, logged),
        colorImageService,
        themeService,
      );
      addTearDown(loginCubit.close);
      final ShikimoriUserModel oldUser = shikimoriUserOld();
      shikimoriRepo.stored[oldUser.name] = oldUser;

      await loginCubit.loginUser(oldUser, MockBuildContext());
      await pumpEventQueue();

      final ShikimoriUserModel saved = shikimoriRepo.stored[oldUser.name]!;
      expect(saved.accessToken, 'fresh-access');
      expect(saved.refreshToken, 'fresh-refresh');
    });

    test('AniList expired-token theme save keeps the refreshed pair in the stored row', () async {
      final StoringAnilistRepository anilistRepo = StoringAnilistRepository(created, logged);
      final ThemeService themeService = ThemeService(anilistRepo, local);
      final LoginCubit loginCubit = LoginCubit(
        local,
        logged,
        created,
        anilistRepo,
        StoringShikimoriRepository(created, logged),
        StoringMalRepository(created, logged),
        colorImageService,
        themeService,
      );
      addTearDown(loginCubit.close);
      final AnilistUserModel oldUser = anilistUserOld();
      anilistRepo.stored[oldUser.name] = oldUser;

      await loginCubit.loginUser(oldUser, MockBuildContext());
      await pumpEventQueue();

      final AnilistUserModel saved = anilistRepo.stored[oldUser.name]!;
      expect(saved.accessToken, 'fresh-access');
      expect(saved.refreshToken, 'fresh-refresh');
    });
  });

  group('MyAnimeList login cancellation and bind failure reporting', () {
    test('a cancellation from the callback is reported as a snackbar effect', () async {
      final StreamController<OAuthLoginNotice> notices =
          StreamController<OAuthLoginNotice>.broadcast();
      addTearDown(notices.close);
      when(() => malRepo.loginNotices).thenAnswer((_) => notices.stream);
      await cubit.close();
      cubit = LoginCubit(
        localRepo,
        loggedUser,
        newUser,
        anilistRepo,
        shikimoriRepo,
        malRepo,
        colorImageService,
        themeService,
      );

      notices.add(const OAuthLoginNotice(
        provider: 'MyAnimeList',
        type: OAuthLoginNoticeType.cancelled,
      ));
      await pumpEventQueue();

      final ShowSnackbarEffect effect = cubit.state.effects
          .whereType<ShowSnackbarEffect>()
          .firstWhere((ShowSnackbarEffect effect) => effect.titleKey == 'error_login_cancelled');
      expect(effect.titleArgs, <String, String>{'provider': 'MyAnimeList'});
    });

    test('AniList and Shikimori callbacks also report a cancellation to the app', () async {
      final StreamController<OAuthLoginNotice> anilistNotices =
          StreamController<OAuthLoginNotice>.broadcast();
      final StreamController<OAuthLoginNotice> shikimoriNotices =
          StreamController<OAuthLoginNotice>.broadcast();
      addTearDown(anilistNotices.close);
      addTearDown(shikimoriNotices.close);
      when(() => anilistRepo.loginNotices).thenAnswer((_) => anilistNotices.stream);
      when(() => shikimoriRepo.loginNotices).thenAnswer((_) => shikimoriNotices.stream);
      await cubit.close();
      cubit = LoginCubit(
        localRepo,
        loggedUser,
        newUser,
        anilistRepo,
        shikimoriRepo,
        malRepo,
        colorImageService,
        themeService,
      );

      anilistNotices.add(const OAuthLoginNotice(
        provider: 'AniList',
        type: OAuthLoginNoticeType.cancelled,
      ));
      shikimoriNotices.add(const OAuthLoginNotice(
        provider: 'Shikimori',
        type: OAuthLoginNoticeType.cancelled,
      ));
      await pumpEventQueue();

      final List<ShowSnackbarEffect> effects = cubit.state.effects
          .whereType<ShowSnackbarEffect>()
          .where((ShowSnackbarEffect effect) => effect.titleKey == 'error_login_cancelled')
          .toList();
      expect(effects, hasLength(2));
      expect(
        effects.map((ShowSnackbarEffect effect) => effect.titleArgs?['provider']).toSet(),
        <String>{'AniList', 'Shikimori'},
      );
    });

    test('a failed exchange and a timeout reach the app with their provider', () async {
      final StreamController<OAuthLoginNotice> notices =
          StreamController<OAuthLoginNotice>.broadcast();
      addTearDown(notices.close);
      when(() => anilistRepo.loginNotices).thenAnswer((_) => notices.stream);
      await cubit.close();
      cubit = LoginCubit(
        localRepo,
        loggedUser,
        newUser,
        anilistRepo,
        shikimoriRepo,
        malRepo,
        colorImageService,
        themeService,
      );

      notices.add(const OAuthLoginNotice(
        provider: 'AniList',
        type: OAuthLoginNoticeType.failed,
      ));
      notices.add(const OAuthLoginNotice(
        provider: 'AniList',
        type: OAuthLoginNoticeType.timedOut,
      ));
      await pumpEventQueue();

      final List<ShowSnackbarEffect> effects = cubit.state.effects
          .whereType<ShowSnackbarEffect>()
          .toList();
      final ShowSnackbarEffect failed = effects
          .firstWhere((ShowSnackbarEffect effect) => effect.titleKey == 'error_login_failed');
      final ShowSnackbarEffect timedOut = effects
          .firstWhere((ShowSnackbarEffect effect) => effect.titleKey == 'error_login_timed_out');
      expect(failed.titleArgs, <String, String>{'provider': 'AniList'});
      expect(timedOut.titleArgs, <String, String>{'provider': 'AniList'});
    });

    test('a callback port bind failure is reported in the app', () async {
      when(() => malRepo.attemptCreateUser()).thenThrow(const SocketException('address in use'));
      final BuildContext context = MockBuildContext();
      when(() => context.mounted).thenReturn(true);

      cubit.selectLoginType(LoginCardType.mal);
      await cubit.attemptToCreateUser(context);

      expect(
        cubit.state.effects.whereType<ShowSnackbarEffect>().any(
              (ShowSnackbarEffect effect) => effect.titleKey == 'error_connectivity_title',
            ),
        isTrue,
      );
    });
  });
}
