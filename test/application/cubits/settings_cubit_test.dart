// External dependencies
import 'dart:async';

import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/extensions_cubit.dart';
import 'package:unyo/application/cubits/settings_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/extensions_state.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/enums/extension_type.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/http/response_cache_scope.dart';
import 'package:unyo/core/theme/color_image_service.dart';
import 'package:unyo/core/theme/theme_service.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/local/user/local_user_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/repositories/user_repository_local.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/extension/preference_item.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/extension_repository.dart';
import 'package:unyo/domain/repositories/user_repository.dart';
import 'package:unyo/presentation/dialogs/extensions_dialog.dart';

class MockUserRepository extends Mock implements UserRepository {}

class MockUserRepositoryLocal extends Mock implements UserRepositoryLocal {}

class MockUserNotifier extends Mock implements UserNotifier {}

class MockReloadNotifier extends Mock implements ReloadNotifier {}

class MockThemeService extends Mock implements ThemeService {}

class MockColorImageService extends Mock implements ColorImageService {}

class _UrlAwareExtensionRepository implements ExtensionRepository {
  final List<String> requestedUrls = <String>[];
  Future<Set<Extension>> Function(User loggedUser)? availableAnimeHandler;

  @override
  Future<Set<Extension>> getAvailableAnimeExtensions(User loggedUser) async {
    requestedUrls.addAll(loggedUser.settings.aniyomiExtensionsRepositories);
    final handler = availableAnimeHandler;
    if (handler != null) return handler(loggedUser);
    return <Extension>{};
  }

  @override
  Future<Set<Extension>> getAvailableMangaExtensions(User loggedUser) async => <Extension>{};

  @override
  Future<Set<Extension>> getInstalledAnimeExtensions(User loggedUser) async => <Extension>{};

  @override
  Future<Set<Extension>> getInstalledMangaExtensions(User loggedUser) async => <Extension>{};

  @override
  Future<Map<String, Extension>> getAnimeExtensionUpdates(User loggedUser) async =>
      <String, Extension>{};

  @override
  Future<Map<String, Extension>> getMangaExtensionUpdates(User loggedUser) async =>
      <String, Extension>{};

  @override
  Future<void> addExtension(Extension extension) async {}

  @override
  Future<void> removeExtension(Extension extension) async {}

  @override
  Future<void> updateExtension(Extension oldExtension, Extension newExtension) async {}

  @override
  Future<List<PreferenceItem>> getExtensionPreferences(String pkg) async => <PreferenceItem>[];

  @override
  Future<void> setExtensionPreferences(String pkg, Map<String, dynamic> values) async {}
}

/// `SettingsCubit` theme guards (WP #158) and setting persistence per account
/// type (WP #156, MyAnimeList).
void main() {
  late SettingsCubit cubit;
  late MockUserRepository userRepository;
  late MockUserRepositoryLocal userRepositoryLocal;
  late MockUserNotifier loggedUserNotifier;
  late MockReloadNotifier reloadNotifier;
  late MockThemeService themeService;
  late MockColorImageService colorImageService;
  late StreamController<User> users;
  late ResponseCacheScope cacheScope;

  ShikimoriUserModel shikimoriUser() => ShikimoriUserModel(
    id: '123',
    name: 'shiki',
    settings: SettingsModel.empty().copyWith(useWallpaperAsThemeColor: false),
    avatarImage: '',
    bannerImage: '',
    accessToken: 'access',
    refreshToken: 'refresh',
    accessTokenExpiresAt: '',
    profileUrl: '',
  );

  MalUserModel malUser() => MalUserModel(
    id: '56789',
    name: 'tester',
    settings: SettingsModel.empty().copyWith(userService: Service.mal),
    avatarImage: '',
    bannerImage: '',
    accessToken: 'access-token',
    refreshToken: 'stored-refresh',
    accessTokenExpiresAt: '2099-01-01T00:00:00.000',
    profileUrl: '',
  );

  AnilistUserModel anilistUser() => const AnilistUserModel(
    id: '98765',
    name: 'ani',
    settings: SettingsModel(userService: Service.anilist),
    avatarImage: '',
    bannerImage: '',
    accessCode: '',
    accessToken: 'access-token',
    refreshToken: 'refresh-token',
  );

  LocalUserModel localUser() =>
      LocalUserModel(id: '', name: 'alice', settings: SettingsModel.empty(), avatarImage: '', bannerImage: '');

  setUpAll(() {
    registerFallbackValue(const NetworkImage('https://example.test/fallback.png'));
    registerFallbackValue(UserModel.empty());
  });

  setUp(() async {
    await sl.reset();
    sl.registerSingleton<Logger>(Logger(level: Level.off));
    cacheScope = ResponseCacheScope();
    sl.registerSingleton<ResponseCacheScope>(cacheScope);

    userRepository = MockUserRepository();
    userRepositoryLocal = MockUserRepositoryLocal();
    loggedUserNotifier = MockUserNotifier();
    reloadNotifier = MockReloadNotifier();
    themeService = MockThemeService();
    colorImageService = MockColorImageService();
    when(() => userRepository.updateUserInfo(any())).thenAnswer((_) async {});
    when(() => userRepositoryLocal.updateUserInfo(any())).thenAnswer((_) async {});

    users = StreamController<User>.broadcast();
    addTearDown(users.close);
    when(() => loggedUserNotifier.userStream).thenAnswer((_) => users.stream);

    cubit = SettingsCubit(
      userRepository,
      userRepositoryLocal,
      loggedUserNotifier,
      reloadNotifier,
      themeService,
      colorImageService,
    );
  });

  tearDown(() async {
    await cubit.close();
  });

  group('SettingsCubit.enableUseWallpaperAsThemeColor', () {
    test(
      'keeps the toggle and falls back to the account colour when there is no '
      'wallpaper to sample',
      () async {
        final ShikimoriUserModel user = shikimoriUser();
        users.add(user);
        await pumpEventQueue();

        await cubit.enableUseWallpaperAsThemeColor(true);

        verify(
          () => themeService.updateThemeFromColors(
            loggedUser: user,
            useWallpaperAsThemeColor: true,
            primary: user.settings.themeColor,
          ),
        ).called(1);
        verifyNever(() => colorImageService.getColorsFromPalleteGenerator(any()));
        // The old code threw a RangeError here and swallowed it as an error effect.
        expect(cubit.state.effects, isEmpty);
      },
    );

    test(
      'keeps the toggle for a MyAnimeList account, which carries no banner',
      () async {
        final MalUserModel user = malUser();
        users.add(user);
        await pumpEventQueue();

        await cubit.enableUseWallpaperAsThemeColor(true);

        verify(
          () => themeService.updateThemeFromColors(
            loggedUser: user,
            useWallpaperAsThemeColor: true,
            primary: user.settings.themeColor,
          ),
        ).called(1);
        verifyNever(() => colorImageService.getColorsFromPalleteGenerator(any()));
        expect(cubit.state.effects, isEmpty);
      },
    );
  });

  group('SettingsCubit settings persistence', () {
    test('a MalUserModel setting change is saved through the user repository', () async {
      users.add(malUser());
      await pumpEventQueue();

      await cubit.enableOpenSubtitlesIntegration(true);
      await pumpEventQueue();

      final User saved = verify(() => userRepository.updateUserInfo(captureAny())).captured.single as User;
      expect(saved, isA<MalUserModel>());
      expect(saved.settings.enableOpenSubtitlesIntegration, isTrue);
      verifyNever(() => userRepositoryLocal.updateUserInfo(any()));
    });

    test('a LocalUserModel setting change still goes to the local repository', () async {
      users.add(localUser());
      await pumpEventQueue();

      await cubit.enableOpenSubtitlesIntegration(true);
      await pumpEventQueue();

      final User saved = verify(() => userRepositoryLocal.updateUserInfo(captureAny())).captured.single as User;
      expect(saved, isA<LocalUserModel>());
      expect(saved.settings.enableOpenSubtitlesIntegration, isTrue);
      verifyNever(() => userRepository.updateUserInfo(any()));
    });
  });

  test('an index.pb repository URL is stored as index.json', () async {
    final StreamController<User> users = StreamController<User>.broadcast();
    addTearDown(users.close);
    when(() => loggedUserNotifier.userStream).thenAnswer((_) => users.stream);
    when(() => userRepositoryLocal.updateUserInfo(any())).thenAnswer((_) async {});

    final SettingsCubit cubit = SettingsCubit(
      userRepository,
      userRepositoryLocal,
      loggedUserNotifier,
      reloadNotifier,
      themeService,
      colorImageService,
    );
    addTearDown(cubit.close);

    final LocalUserModel localUser = LocalUserModel(
      id: '1',
      name: 'local',
      settings: SettingsModel.empty(),
      avatarImage: '',
      bannerImage: '',
    );
    users.add(localUser);
    await pumpEventQueue();
    ScreenUtil.configure(
      data: const MediaQueryData(size: Size(1920, 1080)),
      designSize: const Size(1920, 1080),
      splitScreenMode: false,
      minTextAdapt: false,
    );

    cubit.openAniyomiExtensionsDialog();
    final ExtensionsSettingsDialog dialog = cubit.state.effects
        .whereType<ShowWidgetDialogEffect>()
        .single
        .dialog as ExtensionsSettingsDialog;
    dialog.onSubmitted(<String>[
      'https://github.com/keiyoushi/extensions/raw/repo/index.pb',
      'not-a-url',
    ]);
    await pumpEventQueue();

    final User saved = verify(() => userRepositoryLocal.updateUserInfo(captureAny())).captured.single as User;
    expect(
      (saved.settings as SettingsModel).aniyomiExtensionsRepositories,
      <String>['https://github.com/keiyoushi/extensions/raw/repo/index.json'],
    );
    expect(
      cubit.state.effects.any(
        (AppEffect effect) =>
            effect is ShowSnackbarEffect && effect.titleKey == 'ext_repositories_partial_title',
      ),
      isTrue,
      reason: 'skipping an invalid entry must be reported',
    );
  });

  test('repository dialog removes duplicates after normalising', () async {
    final StreamController<User> users = StreamController<User>.broadcast();
    addTearDown(users.close);
    when(() => loggedUserNotifier.userStream).thenAnswer((_) => users.stream);
    when(() => userRepositoryLocal.updateUserInfo(any())).thenAnswer((_) async {});
    final SettingsCubit cubit = SettingsCubit(
      userRepository,
      userRepositoryLocal,
      loggedUserNotifier,
      reloadNotifier,
      themeService,
      colorImageService,
    );
    addTearDown(cubit.close);
    users.add(
      LocalUserModel(
        id: '1',
        name: 'local',
        settings: SettingsModel.empty(),
        avatarImage: '',
        bannerImage: '',
      ),
    );
    await pumpEventQueue();
    ScreenUtil.configure(
      data: const MediaQueryData(size: Size(1920, 1080)),
      designSize: const Size(1920, 1080),
      splitScreenMode: false,
      minTextAdapt: false,
    );

    cubit.openTachiyomiExtensionsDialog();
    final ExtensionsSettingsDialog dialog = cubit.state.effects
        .whereType<ShowWidgetDialogEffect>()
        .single
        .dialog as ExtensionsSettingsDialog;
    dialog.onSubmitted(<String>[
      'https://github.com/keiyoushi/extensions/raw/repo/index.pb',
      'https://github.com/keiyoushi/extensions/raw/repo/index.json',
    ]);
    await pumpEventQueue();

    final User saved = verify(() => userRepositoryLocal.updateUserInfo(captureAny())).captured.single as User;
    expect(
      (saved.settings as SettingsModel).tachiyomiExtensionsRepositories,
      <String>['https://github.com/keiyoushi/extensions/raw/repo/index.json'],
    );
    expect(
      cubit.state.effects.any((AppEffect effect) => effect is ShowSnackbarEffect),
      isFalse,
      reason: 'duplicates are not invalid entries',
    );
  });

  test('saving repository URLs in SettingsCubit refetches the ExtensionsCubit list', () async {
    final StreamController<User> users = StreamController<User>.broadcast();
    addTearDown(users.close);
    when(() => loggedUserNotifier.userStream).thenAnswer((_) => users.stream);
    when(() => userRepositoryLocal.updateUserInfo(any())).thenAnswer((Invocation invocation) async {
      users.add(invocation.positionalArguments.first as User);
    });
    final ExtensionModel oldExtension = const ExtensionModel(
      name: 'Old',
      pkg: 'old.pkg',
      apk: 'old.apk',
      icon: 'old.png',
      lang: 'en',
      version: '1.0.0',
      nsfw: 0,
      type: ExtensionType.ANIYOMI,
      repositoryUrl: 'https://old.test/index.json',
    );
    final ExtensionModel newExtension = const ExtensionModel(
      name: 'New',
      pkg: 'new.pkg',
      apk: 'new.apk',
      icon: 'new.png',
      lang: 'en',
      version: '2.0.0',
      nsfw: 0,
      type: ExtensionType.ANIYOMI,
      repositoryUrl: 'https://new.test/index.json',
    );
    final _UrlAwareExtensionRepository extensionRepository = _UrlAwareExtensionRepository();
    extensionRepository.availableAnimeHandler = (User user) async {
      return user.settings.aniyomiExtensionsRepositories.contains('https://new.test/index.json')
          ? <Extension>{newExtension}
          : <Extension>{oldExtension};
    };
    final ExtensionsCubit extensionsCubit = ExtensionsCubit(extensionRepository, loggedUserNotifier);
    addTearDown(extensionsCubit.close);
    final SettingsCubit cubit = SettingsCubit(
      userRepository,
      userRepositoryLocal,
      loggedUserNotifier,
      reloadNotifier,
      themeService,
      colorImageService,
    );
    addTearDown(cubit.close);

    final LocalUserModel localUser = LocalUserModel(
      id: '1',
      name: 'local',
      settings: SettingsModel.empty().copyWith(
        aniyomiExtensionsRepositories: <String>['https://old.test/index.json'],
      ),
      avatarImage: '',
      bannerImage: '',
    );
    final Future<ExtensionsState> loaded = extensionsCubit.stream.firstWhere(
      (ExtensionsState s) => s.extensionsLoaded,
    );
    users.add(localUser);
    await loaded;
    expect(extensionsCubit.state.availableAnimeExtensions, <Extension>[oldExtension]);

    ScreenUtil.configure(
      data: const MediaQueryData(size: Size(1920, 1080)),
      designSize: const Size(1920, 1080),
      splitScreenMode: false,
      minTextAdapt: false,
    );
    cubit.openAniyomiExtensionsDialog();
    final ExtensionsSettingsDialog dialog = cubit.state.effects
        .whereType<ShowWidgetDialogEffect>()
        .single
        .dialog as ExtensionsSettingsDialog;
    final Future<ExtensionsState> refreshed = extensionsCubit.stream.firstWhere(
      (ExtensionsState s) =>
          s.extensionsLoaded &&
          s.availableAnimeExtensions.length == 1 &&
          s.availableAnimeExtensions.first.pkg == newExtension.pkg,
    );
    dialog.onSubmitted(<String>['https://new.test/index.json']);
    await refreshed;

    expect(extensionsCubit.state.availableAnimeExtensions, <Extension>[newExtension]);
    expect(extensionRepository.requestedUrls, contains('https://new.test/index.json'));
  });

  test('repository dialog keeps the old list and errors when nothing is valid', () async {
    final StreamController<User> users = StreamController<User>.broadcast();
    addTearDown(users.close);
    when(() => loggedUserNotifier.userStream).thenAnswer((_) => users.stream);
    when(() => userRepositoryLocal.updateUserInfo(any())).thenAnswer((_) async {});
    final SettingsModel original = SettingsModel.empty().copyWith(
      aniyomiExtensionsRepositories: <String>['https://example.test/keep/index.json'],
    );
    final SettingsCubit cubit = SettingsCubit(
      userRepository,
      userRepositoryLocal,
      loggedUserNotifier,
      reloadNotifier,
      themeService,
      colorImageService,
    );
    addTearDown(cubit.close);
    users.add(
      LocalUserModel(
        id: '1',
        name: 'local',
        settings: original,
        avatarImage: '',
        bannerImage: '',
      ),
    );
    await pumpEventQueue();
    ScreenUtil.configure(
      data: const MediaQueryData(size: Size(1920, 1080)),
      designSize: const Size(1920, 1080),
      splitScreenMode: false,
      minTextAdapt: false,
    );

    cubit.openAniyomiExtensionsDialog();
    final ExtensionsSettingsDialog dialog = cubit.state.effects
        .whereType<ShowWidgetDialogEffect>()
        .single
        .dialog as ExtensionsSettingsDialog;
    dialog.onSubmitted(<String>['not-a-url', 'http://insecure.test/index.json']);
    await pumpEventQueue();

    verifyNever(() => userRepositoryLocal.updateUserInfo(any()));
    expect((cubit.state.loggedUser.settings as SettingsModel).aniyomiExtensionsRepositories,
        original.aniyomiExtensionsRepositories);
    final List<ShowSnackbarEffect> banners = cubit.state.effects.whereType<ShowSnackbarEffect>().toList();
    expect(
      banners.any(
        (ShowSnackbarEffect effect) =>
            effect.titleKey == 'ext_repositories_invalid_title' &&
            effect.messageKey == 'ext_repositories_invalid_message',
      ),
      isTrue,
    );
  });

  group('SettingsCubit metadata service switch (review item 11)', () {
    Future<void> switchAndBack(User user, String label) async {
      users.add(user);
      await pumpEventQueue();

      await cubit.updateMediaMetadataService('Mal');
      final User afterMal = verify(() => userRepository.updateUserInfo(captureAny())).captured.single as User;
      expect(afterMal.settings.metadataService, Service.mal, reason: '$label account keeps the MAL setting');
      expect(cacheScope.revision, 1, reason: 'switching to MAL scopes out the cached pages');
      verify(() => reloadNotifier.emitReload(ReloadType.newMetadataService)).called(1);

      await cubit.updateMediaMetadataService('Anilist');
      final List<User> saved = verify(() => userRepository.updateUserInfo(captureAny())).captured.cast<User>();
      expect(saved.last.settings.metadataService, Service.anilist, reason: '$label account switches back cleanly');
      expect(
        saved.last.settings.userService,
        user.settings.userService,
        reason: 'the user provider must not change with the metadata service',
      );
      expect(cacheScope.revision, 2, reason: 'switching back refreshes the cached pages again');
      verify(() => reloadNotifier.emitReload(ReloadType.newMetadataService)).called(1);
    }

    test('AniList account switches metadata to MAL and back', () async {
      await switchAndBack(anilistUser(), 'AniList');
    });

    test('Shikimori account switches metadata to MAL and back', () async {
      await switchAndBack(shikimoriUser(), 'Shikimori');
    });

    test('MAL account switches metadata to MAL and back', () async {
      await switchAndBack(malUser(), 'MAL');
    });
  });
}
