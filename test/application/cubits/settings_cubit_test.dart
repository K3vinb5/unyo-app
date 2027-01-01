// External dependencies
import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/settings_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/settings_state.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/data/models/local/user/local_user_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/presentation/dialogs/extensions_dialog.dart';

import '../../support/fakes.dart';
import '../../support/fixtures.dart';
import '../../support/test_deps.dart';

/// The colour-picker entry point takes a context but nothing in this path
/// reads it, so a plain object is enough here.
class _FakeBuildContext extends Mock implements BuildContext {}

/// `SettingsCubit` theme guards (WP #158) and setting persistence per account
/// type (WP #156, MyAnimeList).
void main() {
  setUpAll(() {
    registerFallbackValue(const NetworkImage('https://example.test/fallback.png'));
    registerFallbackValue(UserModel.empty());
  });

  group('SettingsCubit persistence per account type', () {
    late SettingsCubit cubit;
    late MockUserRepository userRepository;
    late MockUserRepositoryLocal userRepositoryLocal;
    late MockUserNotifier loggedUserNotifier;
    late MockReloadNotifier reloadNotifier;
    late MockThemeService themeService;
    late MockColorImageService colorImageService;
    late StreamController<User> users;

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

    LocalUserModel localUser() => LocalUserModel(
      id: '',
      name: 'alice',
      settings: SettingsModel.empty(),
      avatarImage: '',
      bannerImage: '',
    );

    setUp(() async {
      await sl.reset();
      sl.registerSingleton<Logger>(Logger(level: Level.off));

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
  });

  group('SettingsCubit effects', () {
    late TestDeps deps;
    late MockUserRepository userRepository;
    late MockUserRepositoryLocal userRepositoryLocal;
    late MockThemeService themeService;
    late MockColorImageService colorImageService;
    late MockReloadNotifier reloadNotifier;
    late StreamController<User> loggedUsers;

    setUp(() async {
      loggedUsers = StreamController<User>.broadcast();
      deps = await TestDeps.setUp();
      userRepository = MockUserRepository();
      userRepositoryLocal = MockUserRepositoryLocal();
      themeService = MockThemeService();
      colorImageService = MockColorImageService();
      reloadNotifier = MockReloadNotifier();
      deps
        ..userRepository = userRepository
        ..userRepositoryLocal = userRepositoryLocal
        ..themeService = themeService
        ..colorImageService = colorImageService
        ..reloadNotifier = reloadNotifier;
      when(() => deps.loggedUserNotifier.userStream).thenAnswer(
        (_) => loggedUsers.stream,
      );
      when(() => userRepository.updateUserInfo(any())).thenAnswer((_) async {});
      when(() => userRepositoryLocal.updateUserInfo(any())).thenAnswer((_) async {});
    });

    tearDown(() async {
      await loggedUsers.close();
      await TestDeps.tearDown();
    });

    Future<void> signIn(SettingsCubit cubit, User user) async {
      loggedUsers.add(user);
      await pumpEventQueue();
    }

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

    ShikimoriUserModel shikimoriUser() => ShikimoriUserModel(
      id: '123',
      name: 'shiki',
      settings: SettingsModel.empty().copyWith(userService: Service.shikimori),
      avatarImage: '',
      bannerImage: '',
      accessToken: 'access',
      refreshToken: 'refresh',
      accessTokenExpiresAt: '',
      profileUrl: '',
    );

    group('SettingsCubit metadata service switch (review item 11)', () {
      Future<void> switchAndBack(User user, String label) async {
        final SettingsCubit cubit = deps.cubit<SettingsCubit>();
        addTearDown(cubit.close);
        await signIn(cubit, user);

        await cubit.updateMediaMetadataService('Mal');
        final User afterMal =
            verify(() => userRepository.updateUserInfo(captureAny())).captured.single as User;
        expect(afterMal.settings.metadataService, Service.mal,
            reason: '$label account keeps the MAL setting');
        expect(deps.responseCacheScope.revision, 1,
            reason: 'switching to MAL scopes out the cached pages');
        verify(() => reloadNotifier.emitReload(ReloadType.newMetadataService)).called(1);

        await cubit.updateMediaMetadataService('Anilist');
        final List<User> saved =
            verify(() => userRepository.updateUserInfo(captureAny())).captured.cast<User>();
        expect(saved.last.settings.metadataService, Service.anilist,
            reason: '$label account switches back cleanly');
        expect(
          saved.last.settings.userService,
          user.settings.userService,
          reason: 'the user provider must not change with the metadata service',
        );
        expect(deps.responseCacheScope.revision, 2,
            reason: 'switching back refreshes the cached pages again');
        verify(() => reloadNotifier.emitReload(ReloadType.newMetadataService)).called(1);
      }

      test('AniList account switches metadata to MAL and back', () async {
        await switchAndBack(Fixtures.anilistUser(), 'AniList');
      });

      test('Shikimori account switches metadata to MAL and back', () async {
        await switchAndBack(shikimoriUser(), 'Shikimori');
      });

      test('MAL account switches metadata to MAL and back', () async {
        await switchAndBack(malUser(), 'MAL');
      });
    });

    blocTest<SettingsCubit, SettingsState>(
      'follows the user the notifier publishes',
      build: () => deps.cubit<SettingsCubit>(),
      act: (SettingsCubit cubit) async {
        await signIn(cubit, Fixtures.localUser(id: '7', name: 'carol'));
      },
      expect: () => <Matcher>[isA<SettingsState>()],
      verify: (SettingsCubit cubit) {
        expect(cubit.state.loggedUser.id, '7');
        expect(cubit.state.loggedUser.name, 'carol');
      },
    );

    blocTest<SettingsCubit, SettingsState>(
      'persists a metadata-service switch and scopes the response cache out',
      build: () => deps.cubit<SettingsCubit>(),
      act: (SettingsCubit cubit) async {
        await signIn(cubit, Fixtures.anilistUser());
        await cubit.updateMediaMetadataService('shikimori');
      },
      verify: (SettingsCubit cubit) {
        final User saved =
            verify(() => userRepository.updateUserInfo(captureAny())).captured.single as User;
        expect(saved.settings.metadataService, Service.shikimori);
        expect(deps.responseCacheScope.revision, 1);
        verify(
          () => reloadNotifier.emitReload(ReloadType.newMetadataService),
        ).called(1);
      },
    );

    blocTest<SettingsCubit, SettingsState>(
      'normalizes the persisted UI language',
      build: () => deps.cubit<SettingsCubit>(),
      act: (SettingsCubit cubit) async {
        await signIn(cubit, Fixtures.localUser());
        await cubit.updateLanguage('en');
      },
      verify: (SettingsCubit cubit) {
        final LocalUserModel saved =
            verify(() => userRepositoryLocal.updateUserInfo(captureAny())).captured.single
                as LocalUserModel;
        expect(saved.settings.language, 'en_GB');
      },
    );

    final User localUserWithNoWallpaper = Fixtures.localUser();
    blocTest<SettingsCubit, SettingsState>(
      'falls back to the account colour when a local user has no wallpaper to sample',
      build: () => deps.cubit<SettingsCubit>(),
      act: (SettingsCubit cubit) async {
        await signIn(cubit, localUserWithNoWallpaper);
        await cubit.enableUseWallpaperAsThemeColor(true);
      },
      verify: (SettingsCubit cubit) {
        expect(cubit.state.loggedUser.settings.useWallpaperAsThemeColor, isTrue);
        verify(
          () => themeService.updateThemeFromColors(
            loggedUser: localUserWithNoWallpaper,
            useWallpaperAsThemeColor: true,
            primary: localUserWithNoWallpaper.settings.themeColor,
          ),
        ).called(1);
        expect(cubit.state.effects, isEmpty);
      },
    );

    blocTest<SettingsCubit, SettingsState>(
      'opens the colour picker as an effect instead of a route',
      build: () => deps.cubit<SettingsCubit>(),
      act: (SettingsCubit cubit) async {
        await signIn(cubit, Fixtures.localUser());
        cubit.openColorPickerDialog(_FakeBuildContext());
      },
      verify: (SettingsCubit cubit) {
        expect(cubit.state.effects.whereType<ShowWidgetDialogEffect>(), hasLength(1));
      },
    );
  });
}
