// External dependencies
import 'dart:async';

import 'package:awesome_snackbar_content/awesome_snackbar_content.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/application/cubits/extensions_cubit.dart';
import 'package:unyo/application/effects/app_effects.dart';
import 'package:unyo/application/states/extensions_state.dart';
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/extension_type.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/data/models/local/user/local_user_model.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/extension/preference_item.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/extension_repository.dart';

import '../../support/fakes.dart';
import '../../support/fixtures.dart';
import '../../support/test_deps.dart';

class FakeExtensionRepository implements ExtensionRepository {
  Set<Extension> availableAnime = <Extension>{};
  Set<Extension> availableManga = <Extension>{};
  Set<Extension> installedAnime = <Extension>{};
  Set<Extension> installedManga = <Extension>{};
  Map<String, Extension> animeUpdates = <String, Extension>{};
  Map<String, Extension> mangaUpdates = <String, Extension>{};
  Object? addError;
  Object? updateError;
  Object? availableAnimeError;
  Completer<void>? addGate;
  bool addCalled = false;
  int addCalls = 0;
  bool updateCalled = false;

  @override
  Future<Set<Extension>> getAvailableAnimeExtensions(User loggedUser) async {
    final Object? error = availableAnimeError;
    if (error != null) throw error;
    return availableAnime;
  }

  @override
  Future<Set<Extension>> getAvailableMangaExtensions(User loggedUser) async => availableManga;

  @override
  Future<Set<Extension>> getInstalledAnimeExtensions(User loggedUser) async => installedAnime;

  @override
  Future<Set<Extension>> getInstalledMangaExtensions(User loggedUser) async => installedManga;

  @override
  Future<Map<String, Extension>> getAnimeExtensionUpdates(User loggedUser) async => animeUpdates;

  @override
  Future<Map<String, Extension>> getMangaExtensionUpdates(User loggedUser) async => mangaUpdates;

  @override
  Future<void> addExtension(Extension extension) async {
    addCalled = true;
    addCalls++;
    final Completer<void>? gate = addGate;
    if (gate != null) await gate.future;
    final Object? error = addError;
    if (error != null) throw error;
    installedAnime.add(extension);
    availableAnime.remove(extension);
  }

  @override
  Future<void> removeExtension(Extension extension) async {
    installedAnime.remove(extension);
  }

  @override
  Future<void> updateExtension(Extension oldExtension, Extension newExtension) async {
    updateCalled = true;
    final Object? error = updateError;
    if (error != null) throw error;
    installedAnime.remove(oldExtension);
    installedAnime.add(newExtension);
  }

  @override
  Future<List<PreferenceItem>> getExtensionPreferences(String pkg) async => <PreferenceItem>[];

  @override
  Future<void> setExtensionPreferences(String pkg, Map<String, dynamic> values) async {}
}

ExtensionModel _extension(String name, String pkg, String version) {
  return ExtensionModel(
    name: name,
    pkg: pkg,
    apk: 'https://example.test/$pkg-$version.apk',
    icon: 'https://example.test/$pkg.png',
    lang: 'all',
    version: version,
    nsfw: 0,
    type: ExtensionType.ANIYOMI,
    repositoryUrl: 'https://example.test/index.json',
  );
}

LocalUserModel _user() {
  return LocalUserModel(
    id: '1',
    name: 'test user',
    settings: SettingsModel.empty(),
    avatarImage: '',
    bannerImage: '',
  );
}


void main() {
  setUpAll(() {
    registerFallbackValue(Fixtures.emptyUser());
    registerFallbackValue(ExtensionModel.empty());
    registerFallbackValue(const NetworkImage('https://example.test/fallback.png'));
  });

  group('ExtensionsCubit repository flows', () {
    late FakeExtensionRepository repository;
    late MockUserNotifier notifier;
    late StreamController<User> users;

    setUp(() async {
      await sl.reset();
      sl.registerSingleton<Logger>(Logger(level: Level.off));
      repository = FakeExtensionRepository();
      notifier = MockUserNotifier();
      users = StreamController<User>.broadcast();
      when(() => notifier.userStream).thenAnswer((_) => users.stream);
    });

    tearDown(() async {
      await users.close();
    });

    Future<ExtensionsCubit> loadedCubit({ReloadNotifier? reloadNotifier}) async {
      final ExtensionsCubit cubit = ExtensionsCubit(
        repository,
        notifier,
        reloadNotifier: reloadNotifier,
      );
      final Future<ExtensionsState> loaded = cubit.stream.firstWhere((ExtensionsState s) => s.extensionsLoaded);
      users.add(_user());
      await loaded;
      return cubit;
    }

  test('an installed-extensions reload event refreshes the lists after a relink', () async {
    final ExtensionModel relinked = _extension('Relinked', 'relinked.pkg', '2.0.0');
    final ReloadNotifier reloadNotifier = ReloadNotifier();
    addTearDown(reloadNotifier.dispose);
    final ExtensionsCubit cubit = await loadedCubit(reloadNotifier: reloadNotifier);
    addTearDown(cubit.close);
    repository.installedAnime = <Extension>{relinked};
    repository.availableAnime = <Extension>{};

    reloadNotifier.emitReload(ReloadType.installedExtensionsChanged);
    await pumpEventQueue();

    expect(cubit.state.installedAnimeExtensions, contains(relinked));
    expect(cubit.state.availableAnimeExtensions, isEmpty);
  });

  test('a failed install shows an error and leaves the extension available', () async {
    final ExtensionModel extension = _extension('Broken', 'broken.pkg', '1.0.0');
    repository.availableAnime = <Extension>{extension};
    repository.addError = Exception('broken jar');
    final ExtensionsCubit cubit = await loadedCubit();
    addTearDown(cubit.close);

    await cubit.downloadExtension(extension);

    expect(repository.addCalled, isTrue);
    expect(cubit.state.installedAnimeExtensions, isEmpty);
    expect(cubit.state.availableAnimeExtensions, contains(extension));
    expect(cubit.state.effects.whereType<ShowSnackbarEffect>(), isNotEmpty);
    expect(cubit.state.busyExtensionPkgs, isEmpty);
  });

  test('a slow install exposes a busy marker until it finishes', () async {
    final ExtensionModel extension = _extension('Slow', 'slow.pkg', '1.0.0');
    repository.availableAnime = <Extension>{extension};
    repository.addGate = Completer<void>();
    final ExtensionsCubit cubit = await loadedCubit();
    addTearDown(cubit.close);

    final Future<void> install = cubit.downloadExtension(extension);
    await pumpEventQueue();

    expect(cubit.state.busyExtensionPkgs, contains(extension.pkg));

    repository.addGate!.complete();
    await install;

    expect(cubit.state.busyExtensionPkgs, isEmpty);
    expect(cubit.state.installedAnimeExtensions, contains(extension));
    expect(cubit.state.availableAnimeExtensions, isNot(contains(extension)));
  });

  test('a real second tap while the first install is pending does not start a second install', () async {
    final ExtensionModel extension = _extension('Slow', 'slow.pkg', '1.0.0');
    repository.availableAnime = <Extension>{extension};
    repository.addGate = Completer<void>();
    final ExtensionsCubit cubit = await loadedCubit();
    addTearDown(cubit.close);

    final Future<void> first = cubit.downloadExtension(extension);
    await pumpEventQueue();
    expect(cubit.state.busyExtensionPkgs, contains(extension.pkg));

    final Future<void> second = cubit.downloadExtension(extension);
    await second;
    expect(repository.addCalls, 1, reason: 'the second tap must hit the busy guard');

    repository.addGate!.complete();
    await first;
    expect(repository.addCalls, 1);
    expect(cubit.state.busyExtensionPkgs, isEmpty);
    expect(cubit.state.installedAnimeExtensions, contains(extension));
  });

  test('all repositories failing reaches the cubit error effect and settles loading', () async {
    repository.availableAnimeError = Exception('every configured repository failed');
    final ExtensionsCubit cubit = await loadedCubit();
    addTearDown(cubit.close);

    expect(cubit.state.extensionsLoaded, isTrue);
    expect(cubit.state.availableAnimeExtensions, isEmpty);
    final List<ShowSnackbarEffect> errors = cubit.state.effects.whereType<ShowSnackbarEffect>().toList();
    expect(errors, isNotEmpty);
    expect(errors.any((ShowSnackbarEffect e) => e.contentType == ContentType.failure), isTrue);
  });

  test('a failed update shows an error and keeps the installed extension', () async {
    final ExtensionModel oldExtension = _extension('Ext', 'ext.pkg', '1.0.0');
    final ExtensionModel newExtension = _extension('Ext', 'ext.pkg', '2.0.0');
    repository.installedAnime = <Extension>{oldExtension};
    repository.animeUpdates = <String, Extension>{oldExtension.pkg: newExtension};
    repository.updateError = Exception('broken update');
    final ExtensionsCubit cubit = await loadedCubit();
    addTearDown(cubit.close);

    await cubit.updateExtension(oldExtension);

    expect(repository.updateCalled, isTrue);
    expect(cubit.state.installedAnimeExtensions, contains(oldExtension));
    expect(cubit.state.effects.whereType<ShowSnackbarEffect>(), isNotEmpty);
    expect(cubit.state.busyExtensionPkgs, isEmpty);
  });
  });

  group('ExtensionsCubit effects and guards', () {
    late TestDeps deps;
    late MockExtensionRepositoryAniyomi extensionRepository;
    late StreamController<User> loggedUsers;

    final Extension animeExtension = const ExtensionModel(
      name: 'Anime Extension',
      pkg: 'com.test.anime',
      apk: 'anime.apk',
      icon: 'icon.png',
      lang: 'en',
      version: '1.0.0',
      nsfw: 0,
      type: ExtensionType.ANIYOMI,
    );
    final Extension updatedAnimeExtension = const ExtensionModel(
      name: 'Anime Extension',
      pkg: 'com.test.anime',
      apk: 'anime.apk',
      icon: 'icon.png',
      lang: 'en',
      version: '2.0.0',
      nsfw: 0,
      type: ExtensionType.ANIYOMI,
    );

    setUp(() async {
      loggedUsers = StreamController<User>.broadcast();
      deps = await TestDeps.setUp();
      extensionRepository = MockExtensionRepositoryAniyomi();
      deps.extensionRepository = extensionRepository;
      when(() => deps.loggedUserNotifier.userStream).thenAnswer(
        (_) => loggedUsers.stream,
      );
      when(
        () => extensionRepository.getAvailableAnimeExtensions(any()),
      ).thenAnswer((_) async => <Extension>{animeExtension});
      when(
        () => extensionRepository.getAvailableMangaExtensions(any()),
      ).thenAnswer((_) async => <Extension>{});
      when(
        () => extensionRepository.getInstalledAnimeExtensions(any()),
      ).thenAnswer((_) async => <Extension>{});
      when(
        () => extensionRepository.getInstalledMangaExtensions(any()),
      ).thenAnswer((_) async => <Extension>{});
      when(
        () => extensionRepository.getAnimeExtensionUpdates(any()),
      ).thenAnswer((_) async => <String, Extension>{});
      when(
        () => extensionRepository.getMangaExtensionUpdates(any()),
      ).thenAnswer((_) async => <String, Extension>{});
    });

    tearDown(() async {
      await loggedUsers.close();
      await TestDeps.tearDown();
    });

    Future<void> signIn(ExtensionsCubit cubit) async {
      loggedUsers.add(Fixtures.anilistUser());
      await pumpEventQueue();
    }

    blocTest<ExtensionsCubit, ExtensionsState>(
      'loads every extension list once the user is known',
      build: () => deps.cubit<ExtensionsCubit>(),
      act: signIn,
      verify: (ExtensionsCubit cubit) {
        expect(cubit.state.availableAnimeExtensions, hasLength(1));
        expect(cubit.state.extensionsLoaded, isTrue);
        expect(cubit.state.userLoaded, isTrue);
      },
    );

    test('downloading an extension installs it and confirms', () async {
      when(
        () => extensionRepository.addExtension(animeExtension),
      ).thenAnswer((_) async {});
      final ExtensionsCubit cubit = deps.cubit<ExtensionsCubit>();
      addTearDown(cubit.close);
      await signIn(cubit);

      await cubit.downloadExtension(animeExtension);

      verify(() => extensionRepository.addExtension(animeExtension)).called(1);
      expect(
        cubit.state.effects
            .whereType<ShowSnackbarEffect>()
            .map((ShowSnackbarEffect effect) => effect.titleKey),
        contains('ext_installed_title'),
      );
    });

    test('downloading an already installed version is rejected locally', () async {
      when(
        () => extensionRepository.getInstalledAnimeExtensions(any()),
      ).thenAnswer((_) async => <Extension>{animeExtension});
      final ExtensionsCubit cubit = deps.cubit<ExtensionsCubit>();
      addTearDown(cubit.close);
      await signIn(cubit);

      await cubit.downloadExtension(animeExtension);

      verifyNever(() => extensionRepository.addExtension(any()));
      expect(
        cubit.state.effects
            .whereType<ShowSnackbarEffect>()
            .any((ShowSnackbarEffect effect) => effect.messageKey == 'ext_already_installed'),
        isTrue,
      );
    });

    test('removing a version that is not installed is rejected locally', () async {
      final ExtensionsCubit cubit = deps.cubit<ExtensionsCubit>();
      addTearDown(cubit.close);
      await signIn(cubit);

      await cubit.removeExtension(animeExtension);

      verifyNever(() => extensionRepository.removeExtension(any()));
      expect(
        cubit.state.effects
            .whereType<ShowSnackbarEffect>()
            .any((ShowSnackbarEffect effect) => effect.messageKey == 'ext_already_uninstalled'),
        isTrue,
      );
    });

    test('updating without a published update is rejected locally', () async {
      final ExtensionsCubit cubit = deps.cubit<ExtensionsCubit>();
      addTearDown(cubit.close);
      await signIn(cubit);

      await cubit.updateExtension(animeExtension);

      verifyNever(() => extensionRepository.updateExtension(any(), any()));
      expect(
        cubit.state.effects
            .whereType<ShowSnackbarEffect>()
            .any((ShowSnackbarEffect effect) => effect.messageKey == 'ext_no_update_available'),
        isTrue,
      );
    });

    test('updating a published extension installs the new version', () async {
      when(
        () => extensionRepository.getAnimeExtensionUpdates(any()),
      ).thenAnswer(
        (_) async => <String, Extension>{
          animeExtension.pkg: updatedAnimeExtension,
        },
      );
      when(
        () => extensionRepository.updateExtension(any(), any()),
      ).thenAnswer((_) async {});
      final ExtensionsCubit cubit = deps.cubit<ExtensionsCubit>();
      addTearDown(cubit.close);
      await signIn(cubit);

      await cubit.updateExtension(animeExtension);

      verify(
        () => extensionRepository.updateExtension(
          animeExtension,
          updatedAnimeExtension,
        ),
      ).called(1);
    });

    test('repository names are derived from both settings lists', () async {
      final Settings settings = SettingsModel.empty().copyWith(
        aniyomiExtensionsRepositories: <String>[
          'https://raw.githubusercontent.com/foo/repo/main/index.min.json',
        ],
        tachiyomiExtensionsRepositories: <String>[
          'https://example.com/repo.json',
        ],
      );
      final ExtensionsCubit cubit = deps.cubit<ExtensionsCubit>();
      addTearDown(cubit.close);
      loggedUsers.add(Fixtures.anilistUser(settings: settings));
      await pumpEventQueue();

      expect(cubit.getAvailableRepositories(), <String>{'Foo', 'Example'});
    });
  });
}
