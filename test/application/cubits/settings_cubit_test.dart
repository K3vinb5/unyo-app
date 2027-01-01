// External dependencies
import 'dart:async';

import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/settings_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/theme/color_image_service.dart';
import 'package:unyo/core/theme/theme_service.dart';
import 'package:unyo/data/models/local/user/local_user_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/repositories/user_repository_local.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/user_repository.dart';
import 'package:unyo/presentation/dialogs/extensions_dialog.dart';

class MockThemeService extends Mock implements ThemeService {}

class MockColorImageService extends Mock implements ColorImageService {}

class MockUserNotifier extends Mock implements UserNotifier {}

class MockReloadNotifier extends Mock implements ReloadNotifier {}

class MockUserRepository extends Mock implements UserRepository {}

class MockUserRepositoryLocal extends Mock implements UserRepositoryLocal {}

void main() {
  late MockUserRepository userRepository;
  late MockUserRepositoryLocal userRepositoryLocal;
  late MockUserNotifier loggedUserNotifier;
  late MockReloadNotifier reloadNotifier;
  late MockThemeService themeService;
  late MockColorImageService colorImageService;

  setUpAll(() {
    if (!sl.isRegistered<Logger>()) {
      sl.registerSingleton<Logger>(Logger(level: Level.off));
    }
    registerFallbackValue(const NetworkImage('https://example.test/fallback.png'));
    registerFallbackValue(UserModel.empty());
  });

  setUp(() {
    userRepository = MockUserRepository();
    userRepositoryLocal = MockUserRepositoryLocal();
    loggedUserNotifier = MockUserNotifier();
    reloadNotifier = MockReloadNotifier();
    themeService = MockThemeService();
    colorImageService = MockColorImageService();
  });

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

  test(
    'enableUseWallpaperAsThemeColor keeps the toggle and falls back to the '
    'account colour when there is no wallpaper to sample',
    () async {
      final StreamController<User> users = StreamController<User>.broadcast();
      addTearDown(users.close);
      when(() => loggedUserNotifier.userStream).thenAnswer((_) => users.stream);

      final SettingsCubit cubit = SettingsCubit(
        userRepository,
        userRepositoryLocal,
        loggedUserNotifier,
        reloadNotifier,
        themeService,
        colorImageService,
      );
      addTearDown(cubit.close);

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
}
