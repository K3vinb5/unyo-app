// External dependencies
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/login_cubit.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/login_card_type.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/theme/color_image_service.dart';
import 'package:unyo/core/theme/theme_service.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/repositories/repositories.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/presentation/dialogs/account_creation_dialog.dart';
import 'package:unyo/presentation/dialogs/coming_soon_dialog.dart';

import '../../support/localized_app.dart';

class MockUserRepositoryLocal extends Mock implements UserRepositoryLocal {}

class MockUserRepositoryAnilist extends Mock implements UserRepositoryAnilist {}

class MockUserRepositoryShikimori extends Mock implements UserRepositoryShikimori {}

class MockUserRepositoryMal extends Mock implements UserRepositoryMal {}

class MockUserNotifier extends Mock implements UserNotifier {}

class MockColorImageService extends Mock implements ColorImageService {}

class MockThemeService extends Mock implements ThemeService {}

/// The three wallpaper colours used by the happy path (distinct on purpose so
/// a swapped primary/secondary/tertiary shows up as a mismatch).
const Color _wallpaperPrimary = Color(0xFF112233);
const Color _wallpaperSecondary = Color(0xFF445566);
const Color _wallpaperTertiary = Color(0xFF778899);

ShikimoriUserModel shikimoriUser({required bool useWallpaperAsThemeColor}) {
  return ShikimoriUserModel(
    id: '123',
    name: 'shiki',
    settings: SettingsModel.empty().copyWith(
      useWallpaperAsThemeColor: useWallpaperAsThemeColor,
    ),
    avatarImage: 'https://example.test/avatar.png',
    // Shikimori's `currentUser` carries no banner at all (WP #64).
    bannerImage: '',
    accessToken: 'access',
    refreshToken: 'refresh',
    accessTokenExpiresAt: '',
    profileUrl: 'https://shikimori.test/shiki',
  );
}

AnilistUserModel anilistUser({
  required String bannerImage,
  required bool useWallpaperAsThemeColor,
}) {
  return AnilistUserModel(
    id: '456',
    name: 'ani',
    settings: SettingsModel.empty().copyWith(
      useWallpaperAsThemeColor: useWallpaperAsThemeColor,
    ),
    avatarImage: 'https://example.test/avatar.png',
    bannerImage: bannerImage,
    accessCode: '',
    accessToken: 'access',
    refreshToken: 'refresh',
  );
}

void main() {
  late MockUserRepositoryLocal userRepositoryLocal;
  late MockUserRepositoryAnilist userRepositoryAnilist;
  late MockUserRepositoryShikimori userRepositoryShikimori;
  late MockUserRepositoryMal userRepositoryMal;
  late MockUserNotifier loggedUserNotifier;
  late MockUserNotifier newUserNotifier;
  late MockColorImageService colorImageService;
  late MockThemeService themeService;

  setUpAll(() {
    if (!sl.isRegistered<Logger>()) {
      sl.registerSingleton<Logger>(Logger(level: Level.off));
    }
    registerFallbackValue(const NetworkImage('https://example.test/fallback.png'));
  });

  setUp(() async {
    await sl.reset();
    sl.registerSingleton<Logger>(Logger(level: Level.off));

    userRepositoryLocal = MockUserRepositoryLocal();
    userRepositoryAnilist = MockUserRepositoryAnilist();
    userRepositoryShikimori = MockUserRepositoryShikimori();
    userRepositoryMal = MockUserRepositoryMal();
    loggedUserNotifier = MockUserNotifier();
    newUserNotifier = MockUserNotifier();
    colorImageService = MockColorImageService();
    themeService = MockThemeService();

    // LoginCubit's constructor body calls `_init()`, which subscribes to the
    // new-user notifier; an empty stream keeps it inert.
    when(() => loggedUserNotifier.userStream).thenAnswer(
      (_) => const Stream<User>.empty(),
    );
    when(() => newUserNotifier.userStream).thenAnswer(
      (_) => const Stream<User>.empty(),
    );
  });

  LoginCubit createCubit() => LoginCubit(
    userRepositoryLocal,
    loggedUserNotifier,
    newUserNotifier,
    userRepositoryAnilist,
    userRepositoryShikimori,
    userRepositoryMal,
    colorImageService,
    themeService,
  );

  group('LoginCubit.setUsersTheme', () {
    test(
      'falls back to the stored colour for a Shikimori account with no banner',
      () async {
        final ShikimoriUserModel user = shikimoriUser(
          useWallpaperAsThemeColor: true,
        );
        final LoginCubit cubit = createCubit();
        addTearDown(cubit.close);

        expect(() => cubit.setUsersTheme(user), returnsNormally);
        await pumpEventQueue();

        verify(
          () => themeService.updateThemeFromColors(
            loggedUser: user,
            useWallpaperAsThemeColor: true,
            primary: user.settings.themeColor,
          ),
        ).called(1);
        verifyNever(
          () => colorImageService.getColorsFromPalleteGenerator(any()),
        );
      },
    );

    test('applies all three wallpaper colours when the banner samples fine', () async {
      final AnilistUserModel user = anilistUser(
        bannerImage: 'https://example.test/banner.png',
        useWallpaperAsThemeColor: true,
      );
      when(() => colorImageService.getColorsFromPalleteGenerator(any()))
          .thenAnswer(
        (_) async => const <Color>[
          _wallpaperPrimary,
          _wallpaperSecondary,
          _wallpaperTertiary,
        ],
      );
      final LoginCubit cubit = createCubit();
      addTearDown(cubit.close);

      cubit.setUsersTheme(user);
      await pumpEventQueue();

      verify(
        () => themeService.updateThemeFromColors(
          loggedUser: user,
          useWallpaperAsThemeColor: true,
          primary: _wallpaperPrimary,
          secondary: _wallpaperSecondary,
          tertiary: _wallpaperTertiary,
        ),
      ).called(1);
    });

    test(
      'falls back to the stored colour when the Anilist banner fails to load',
      () async {
        final AnilistUserModel user = anilistUser(
          bannerImage: 'https://example.test/broken.png',
          useWallpaperAsThemeColor: true,
        );
        // A failed/unusable banner: the colour service returns nothing.
        when(() => colorImageService.getColorsFromPalleteGenerator(any()))
            .thenAnswer((_) async => const <Color>[]);
        final LoginCubit cubit = createCubit();
        addTearDown(cubit.close);

        expect(() => cubit.setUsersTheme(user), returnsNormally);
        await pumpEventQueue();

        verify(
          () => themeService.updateThemeFromColors(
            loggedUser: user,
            useWallpaperAsThemeColor: true,
            primary: user.settings.themeColor,
          ),
        ).called(1);
      },
    );

    test('keeps a stored non-wallpaper preference and applies it', () async {
      final ShikimoriUserModel user = shikimoriUser(
        useWallpaperAsThemeColor: false,
      );
      final LoginCubit cubit = createCubit();
      addTearDown(cubit.close);

      cubit.setUsersTheme(user);
      await pumpEventQueue();

      verify(
        () => themeService.updateThemeFromColors(
          loggedUser: user,
          useWallpaperAsThemeColor: false,
          primary: user.settings.themeColor,
        ),
      ).called(1);
      verifyNever(() => colorImageService.getColorsFromPalleteGenerator(any()));
    });
  });

  group('LoginCubit account creation', () {
    late LoginCubit cubit;

    setUp(() {
      cubit = createCubit();
    });

    tearDown(() async {
      await cubit.close();
    });

    Future<void> openAccountDialog(WidgetTester tester) async {
      await tester.pumpWidget(
        ScreenUtilInit(
          designSize: const Size(1280, 720),
          minTextAdapt: true,
          splitScreenMode: true,
          child: localizedApp(
            home: BlocProvider<LoginCubit>.value(
              value: cubit,
              child: Scaffold(
                body: Builder(
                  builder: (BuildContext context) => ElevatedButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (BuildContext dialogContext) => BlocProvider<LoginCubit>.value(
                        value: cubit,
                        child: AccountCreationDialog(
                          selectedType: cubit.state.selectedLoginCard,
                          onSelect: cubit.selectLoginType,
                          onCancel: () => Navigator.of(dialogContext).pop(),
                          onConfirm: () => cubit.attemptToCreateUser(dialogContext),
                        ),
                      ),
                    ),
                    child: const Text('add account'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('add account'));
      await tester.pumpAndSettle();
      expect(find.byType(AccountCreationDialog), findsOneWidget);
    }

    testWidgets('tapping MyAnimeList and confirming starts the MyAnimeList login', (
      WidgetTester tester,
    ) async {
      when(() => userRepositoryMal.attemptCreateUser()).thenAnswer((_) async {});

      await openAccountDialog(tester);

      final Finder malCard = find.byKey(AccountCreationDialog.cardKey(LoginCardType.mal));
      await tester.ensureVisible(malCard);
      await tester.pumpAndSettle();
      await tester.tap(malCard);
      await tester.pumpAndSettle();
      expect(cubit.state.selectedLoginCard, LoginCardType.mal);

      await tester.tap(find.byKey(AccountCreationDialog.confirmKey));
      await tester.pumpAndSettle();

      verify(() => userRepositoryMal.attemptCreateUser()).called(1);
      expect(find.byType(ComingSoonDialog), findsNothing);
    });

    testWidgets('confirming the local card shows the coming-soon notice and keeps the account dialog open', (
      WidgetTester tester,
    ) async {
      await openAccountDialog(tester);

      // The last card is only reachable after scrolling.
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AccountCreationDialog.cardKey(LoginCardType.local)));
      await tester.pumpAndSettle();
      expect(cubit.state.selectedLoginCard, LoginCardType.local);
      await tester.tap(find.byKey(AccountCreationDialog.confirmKey));
      await tester.pumpAndSettle();

      expect(find.byKey(ComingSoonDialog.dialogKey(ComingSoonFeature.localAccounts)), findsOneWidget);
      expect(
        find.byType(AccountCreationDialog),
        findsOneWidget,
        reason: 'the account dialog must stay open behind the notice',
      );
      expect(cubit.state.effects, isEmpty, reason: 'the notice is shown directly, not queued as a dialog effect');

      await tester.tap(find.byKey(ComingSoonDialog.dismissKey));
      await tester.pumpAndSettle();

      expect(find.byType(ComingSoonDialog), findsNothing);
      expect(
        find.byType(AccountCreationDialog),
        findsOneWidget,
        reason: 'dismissing the notice returns the user to the account dialog',
      );
    });
  });
}
