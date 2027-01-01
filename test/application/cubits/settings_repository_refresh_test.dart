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
import 'package:unyo/core/enums/extension_type.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/http/response_cache_scope.dart';
import 'package:unyo/core/theme/color_image_service.dart';
import 'package:unyo/core/theme/theme_service.dart';
import 'package:unyo/data/models/local/user/local_user_model.dart';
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

/// A repository URL saved in the settings reaches the extensions list.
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
}
