// External dependencies
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

// Internal dependencies
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/extension_type.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/api/http/response_cache_scope.dart';
import 'package:unyo/data/models/local/user/local_user_model.dart';
import 'package:unyo/data/repositories/extension_index_parser.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/hive_registrar.g.dart';
import 'package:unyo_lib/aniyomi_bridge.dart';

class MockUserNotifier extends Mock implements UserNotifier {}

class MockAniyomiBridge extends Mock implements AniyomiBridge {}

class ControlledIndexParser extends ExtensionIndexParser {
  ControlledIndexParser(this.onFetch) : super(HttpService(), Logger(level: Level.off));

  final Future<Set<Extension>> Function(String repoUrl, String type) onFetch;

  @override
  Future<Set<Extension>> fetchIndex(String repoUrl, {required String type}) {
    return onFetch(repoUrl, type);
  }
}

bool _adaptersRegistered = false;

String _fixture(String name) => File('test/data/fixtures/extensions/$name').readAsStringSync();

LocalUserModel _user({
  List<String>? aniyomiRepositories,
  List<String>? tachiyomiRepositories,
}) {
  return LocalUserModel(
    id: '1',
    name: 'test user',
    settings: SettingsModel(
      aniyomiExtensionsRepositories: aniyomiRepositories ?? <String>[config.aniyomiExtensionsDefaultRepositoryUrl],
      tachiyomiExtensionsRepositories: tachiyomiRepositories ?? <String>[config.tachiyomiExtensionsDefaultRepositoryUrl],
    ),
    avatarImage: '',
    bannerImage: '',
  );
}

ExtensionModel _extension({
  required String name,
  required String pkg,
  required String version,
  required String type,
  String apk = 'https://example.test/ext.apk',
  String icon = 'https://example.test/icon.png',
  String lang = 'all',
  int nsfw = 0,
  String repositoryUrl = '',
}) {
  return ExtensionModel(
    name: name,
    pkg: pkg,
    apk: apk,
    icon: icon,
    lang: lang,
    version: version,
    nsfw: nsfw,
    type: type,
    repositoryUrl: repositoryUrl,
  );
}

void main() {
  late Directory tempDir;
  const String boxName = 'aniyomiExtensions';
  late MockUserNotifier notifier;
  late MockAniyomiBridge bridge;
  late StreamController<User> userStream;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('unyo_extension_repo_');
    Hive.init(tempDir.path);
    if (!_adaptersRegistered) {
      Hive.registerAdapters();
      _adaptersRegistered = true;
    }
    await sl.reset();
    sl.registerSingleton<Logger>(Logger(level: Level.off));
    sl.registerSingleton<ResponseCacheScope>(ResponseCacheScope());
    bridge = MockAniyomiBridge();
    when(() => bridge.isReady()).thenReturn(true);
    when(() => bridge.loadAnimeExtension(any(), any())).thenAnswer((_) async {});
    when(() => bridge.loadMangaExtension(any(), any())).thenAnswer((_) async {});
    when(() => bridge.unloadAnimeExtension(any())).thenAnswer((_) async {});
    when(() => bridge.unloadMangaExtension(any())).thenAnswer((_) async {});
    sl.registerSingleton<AniyomiBridge>(bridge);
    notifier = MockUserNotifier();
    userStream = StreamController<User>.broadcast();
    when(() => notifier.userStream).thenAnswer((_) => userStream.stream);
  });

  tearDown(() async {
    await userStream.close();
    await Hive.close();
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  ExtensionRepositoryAniyomi repositoryWithRoutes(
    Map<String, http.Response Function()> routes, {
    ExtensionIndexParser? parser,
    ReloadNotifier? reloadNotifier,
  }) {
    final http.Client client = MockClient((http.Request request) async {
      final http.Response Function()? handler = routes[request.url.toString()];
      if (handler == null) return http.Response('404: Not Found', 404);
      return handler();
    });
    sl.registerSingleton<HttpService>(HttpService(client: client));
    return ExtensionRepositoryAniyomi(
      notifier,
      indexParser: parser,
      reloadNotifier: reloadNotifier,
    );
  }

  http.Response jsonFixture(String name) {
    return http.Response(
      _fixture(name),
      200,
      headers: const <String, String>{'content-type': 'application/json; charset=utf-8'},
    );
  }

  test('one failing repository still returns the working repository extensions', () async {
    const String badUrl = 'https://example.test/broken/index.json';
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{
      badUrl: () => http.Response('Server error', 500),
      config.aniyomiExtensionsDefaultRepositoryUrl: () => jsonFixture('yuzono_anime_index_small.json'),
    });
    final User user = _user(aniyomiRepositories: <String>[badUrl, config.aniyomiExtensionsDefaultRepositoryUrl]);

    final Set<Extension> extensions = await repository.getAvailableAnimeExtensions(user);

    expect(extensions.length, 4);
    expect(extensions.every((Extension e) => e.repositoryUrl == config.aniyomiExtensionsDefaultRepositoryUrl), isTrue);
  });

  test('throws when every configured repository fails', () async {
    const String badOne = 'https://example.test/one/index.json';
    const String badTwo = 'https://example.test/two/index.json';
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{
      badOne: () => http.Response('<html>Sign In</html>', 200),
      badTwo: () => http.Response('Server error', 500),
    });
    final User user = _user(aniyomiRepositories: <String>[badOne, badTwo]);

    await expectLater(
      repository.getAvailableAnimeExtensions(user),
      throwsA(
        predicate(
          (Object error) => error.toString().contains(badOne) && error.toString().contains(badTwo),
          'names both failing repositories',
        ),
      ),
    );
  });

  test('startup relinks a dead-mirror row to the current index entry', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel oldExtension = _extension(
      name: 'AnimeOnsen',
      pkg: 'eu.kanade.tachiyomi.animeextension.all.animeonsen',
      version: '14.10',
      type: ExtensionType.ANIYOMI,
      apk: 'https://gitea.k3vinb5.dev/Backups/kohi-den-extensions/raw/branch/main/apk/aniyomi-all.animeonsen-v14.10.apk',
      repositoryUrl: config.aniyomiExtensionsLegacyRepositoryUrl,
    );
    await box.put('AnimeOnsen-14.10', oldExtension);
    final List<String> loadedApks = <String>[];
    final Completer<void> relinked = Completer<void>();
    when(() => bridge.loadAnimeExtension(any(), any())).thenAnswer((invocation) async {
      final String apk = invocation.positionalArguments[0] as String;
      loadedApks.add(apk);
      if (apk.contains('v16.12')) relinked.complete();
    });
    final ReloadNotifier reloadNotifier = ReloadNotifier();
    final List<ReloadType> reloads = <ReloadType>[];
    final StreamSubscription<ReloadType> reloadSubscription =
        reloadNotifier.reloadStream.listen(reloads.add);
    addTearDown(reloadSubscription.cancel);
    addTearDown(reloadNotifier.dispose);
    repositoryWithRoutes(
      <String, http.Response Function()>{
        config.aniyomiExtensionsDefaultRepositoryUrl: () => jsonFixture('yuzono_anime_index_small.json'),
      },
      reloadNotifier: reloadNotifier,
    );

    userStream.add(_user());
    await relinked.future.timeout(const Duration(seconds: 5));

    expect(loadedApks.first, contains('v14.10'), reason: 'existing rows load before the background relink');
    expect(box.containsKey('AnimeOnsen-14.10'), isFalse, reason: 'the old box key is deleted after the new row is written');
    final Extension? current = box.get('Aniyomi-eu.kanade.tachiyomi.animeextension.all.animeonsen');
    expect(current, isNotNull);
    expect(current!.version, '16.12');
    expect(current.repositoryUrl, config.aniyomiExtensionsDefaultRepositoryUrl);
    expect(current.apk, contains('/apk/aniyomi-all.animeonsen-v16.12.apk'));
    expect(reloads, contains(ReloadType.installedExtensionsChanged));
  });

  test('startup leaves a dead-mirror row untouched when the pkg is not in the new index', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel oldExtension = _extension(
      name: 'Missing',
      pkg: 'eu.kept.missing',
      version: '1.0.0',
      type: ExtensionType.ANIYOMI,
      apk: 'https://gitea.k3vinb5.dev/Backups/kohi-den-extensions/raw/branch/main/apk/missing.apk',
      repositoryUrl: config.aniyomiExtensionsLegacyRepositoryUrl,
    );
    await box.put('Missing-1.0.0', oldExtension);
    final Completer<void> loaded = Completer<void>();
    when(() => bridge.loadAnimeExtension(any(), any())).thenAnswer((_) async => loaded.complete());
    repositoryWithRoutes(<String, http.Response Function()>{
      config.aniyomiExtensionsDefaultRepositoryUrl: () => jsonFixture('yuzono_anime_index_small.json'),
    });

    userStream.add(_user());
    await loaded.future.timeout(const Duration(seconds: 5));

    expect(box.containsKey('Missing-1.0.0'), isTrue);
    final Extension? row = box.get('Missing-1.0.0');
    expect(row!.repositoryUrl, config.aniyomiExtensionsLegacyRepositoryUrl);
    expect(row.apk, contains('gitea.k3vinb5.dev/Backups/kohi-den-extensions'));
  });

  test('startup leaves a dead-mirror row untouched when the index is offline', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel oldExtension = _extension(
      name: 'AnimeOnsen',
      pkg: 'eu.kanade.tachiyomi.animeextension.all.animeonsen',
      version: '14.10',
      type: ExtensionType.ANIYOMI,
      apk: 'https://gitea.k3vinb5.dev/Backups/kohi-den-extensions/raw/branch/main/apk/aniyomi-all.animeonsen-v14.10.apk',
      repositoryUrl: config.aniyomiExtensionsLegacyRepositoryUrl,
    );
    await box.put('AnimeOnsen-14.10', oldExtension);
    final Completer<void> loaded = Completer<void>();
    when(() => bridge.loadAnimeExtension(any(), any())).thenAnswer((_) async => loaded.complete());
    repositoryWithRoutes(<String, http.Response Function()>{
      config.aniyomiExtensionsDefaultRepositoryUrl: () => http.Response('<html>Sign In</html>', 200),
    });

    userStream.add(_user());
    await loaded.future.timeout(const Duration(seconds: 5));

    expect(box.containsKey('AnimeOnsen-14.10'), isTrue);
    expect(box.get('AnimeOnsen-14.10')!.repositoryUrl, config.aniyomiExtensionsLegacyRepositoryUrl);
  });

  test('addExtension does not persist a row when loading the extension fails', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    when(() => bridge.loadAnimeExtension(any(), any())).thenThrow(Exception('broken jar'));
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{});
    final Extension extension = _extension(
      name: 'Broken',
      pkg: 'broken.pkg',
      version: '1.0.0',
      type: ExtensionType.ANIYOMI,
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );

    await expectLater(repository.addExtension(extension), throwsException);
    expect(box.isEmpty, isTrue, reason: 'a failed load must not look installed');
  });

  test('updateExtension keeps the old row and does not unload when the new load fails', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel oldExtension = _extension(
      name: 'Ext',
      pkg: 'ext.pkg',
      version: '1.0.0',
      type: ExtensionType.ANIYOMI,
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    final ExtensionModel newExtension = _extension(
      name: 'Ext',
      pkg: 'ext.pkg',
      version: '2.0.0',
      type: ExtensionType.ANIYOMI,
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    await box.put('Ext-1.0.0', oldExtension);
    when(() => bridge.loadAnimeExtension(any(), any())).thenThrow(Exception('broken update'));
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{});

    await expectLater(repository.updateExtension(oldExtension, newExtension), throwsException);

    expect(box.containsKey('Ext-1.0.0'), isTrue);
    expect(box.containsKey('Ext-2.0.0'), isFalse);
    verifyNever(() => bridge.unloadAnimeExtension(any()));
  });

  test('updateExtension deletes the old row only after the new load succeeds and never unloads', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel oldExtension = _extension(
      name: 'Ext',
      pkg: 'ext.pkg',
      version: '1.0.0',
      type: ExtensionType.TACHIYOMI,
      repositoryUrl: config.tachiyomiExtensionsDefaultRepositoryUrl,
    );
    final ExtensionModel newExtension = _extension(
      name: 'Ext',
      pkg: 'ext.pkg',
      version: '2.0.0',
      type: ExtensionType.TACHIYOMI,
      repositoryUrl: config.tachiyomiExtensionsDefaultRepositoryUrl,
    );
    await box.put('Ext-1.0.0', oldExtension);
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{});

    await repository.updateExtension(oldExtension, newExtension);

    expect(box.containsKey('Ext-1.0.0'), isFalse);
    expect(box.get('Tachiyomi-ext.pkg'), newExtension);
    verify(() => bridge.loadMangaExtension(newExtension.apk, newExtension.pkg)).called(1);
    verifyNever(() => bridge.unloadMangaExtension(any()));
  });

  test('startup logs and skips one failing installed extension without stopping the rest', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel bad = _extension(
      name: 'Bad',
      pkg: 'bad.pkg',
      version: '1.0.0',
      type: ExtensionType.ANIYOMI,
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    final ExtensionModel good = _extension(
      name: 'Good',
      pkg: 'good.pkg',
      version: '1.0.0',
      type: ExtensionType.ANIYOMI,
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    await box.put('Bad-1.0.0', bad);
    await box.put('Good-1.0.0', good);
    final Completer<void> loaded = Completer<void>();
    when(() => bridge.loadAnimeExtension(any(), 'bad.pkg')).thenThrow(Exception('boom'));
    when(() => bridge.loadAnimeExtension(any(), 'good.pkg')).thenAnswer((_) async => loaded.complete());
    repositoryWithRoutes(<String, http.Response Function()>{});

    userStream.add(_user());
    await loaded.future.timeout(const Duration(seconds: 5));

    verify(() => bridge.loadAnimeExtension(bad.apk, 'bad.pkg')).called(1);
    verify(() => bridge.loadAnimeExtension(good.apk, 'good.pkg')).called(1);
  });

  test('install keeps same-name same-version packages separate and uninstall removes only one', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel extAr = _extension(
      name: 'MangaCloud',
      pkg: 'eu.kanade.tachiyomi.extension.ar.mangacloud',
      version: '1.6.4',
      type: ExtensionType.TACHIYOMI,
      apk: 'https://example.test/ar.jar',
      repositoryUrl: config.tachiyomiExtensionsDefaultRepositoryUrl,
    );
    final ExtensionModel extEn = _extension(
      name: 'MangaCloud',
      pkg: 'eu.kanade.tachiyomi.extension.en.mangacloud',
      version: '1.6.4',
      type: ExtensionType.TACHIYOMI,
      apk: 'https://example.test/en.jar',
      repositoryUrl: config.tachiyomiExtensionsDefaultRepositoryUrl,
    );
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{});

    await repository.addExtension(extAr);
    await repository.addExtension(extEn);

    expect(box.length, 2);
    expect(box.get('Tachiyomi-${extAr.pkg}'), extAr);
    expect(box.get('Tachiyomi-${extEn.pkg}'), extEn);

    await repository.removeExtension(extAr);

    expect(box.length, 1);
    expect(box.get('Tachiyomi-${extEn.pkg}'), extEn);
    verify(() => bridge.unloadMangaExtension(extAr.pkg)).called(1);
    verifyNever(() => bridge.unloadMangaExtension(extEn.pkg));
  });

  test('update replaces an old-key row and leaves same-name sibling packages alone', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel oldAr = _extension(
      name: 'MangaCloud',
      pkg: 'eu.kanade.tachiyomi.extension.ar.mangacloud',
      version: '1.6.4',
      type: ExtensionType.TACHIYOMI,
      repositoryUrl: config.tachiyomiExtensionsDefaultRepositoryUrl,
    );
    final ExtensionModel newAr = _extension(
      name: 'MangaCloud',
      pkg: oldAr.pkg,
      version: '1.6.5',
      type: ExtensionType.TACHIYOMI,
      repositoryUrl: config.tachiyomiExtensionsDefaultRepositoryUrl,
    );
    final ExtensionModel sibling = _extension(
      name: 'MangaCloud',
      pkg: 'eu.kanade.tachiyomi.extension.en.mangacloud',
      version: '1.6.4',
      type: ExtensionType.TACHIYOMI,
      repositoryUrl: config.tachiyomiExtensionsDefaultRepositoryUrl,
    );
    await box.put('MangaCloud-1.6.4', oldAr);
    await box.put('legacy-en-key', sibling);
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{});

    await repository.updateExtension(oldAr, newAr);

    expect(box.containsKey('MangaCloud-1.6.4'), isFalse);
    expect(box.containsKey('legacy-en-key'), isTrue);
    expect(box.get('legacy-en-key'), sibling);
    expect(box.get('Tachiyomi-${newAr.pkg}'), newAr);
  });

  test('removeExtension finds rows by package even under an old name-version key', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel stored = _extension(
      name: 'Old Display Name',
      pkg: 'old.key.pkg',
      version: '9.9.9',
      type: ExtensionType.ANIYOMI,
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    final ExtensionModel clicked = _extension(
      name: 'Current Name',
      pkg: 'old.key.pkg',
      version: '1.0.0',
      type: ExtensionType.ANIYOMI,
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    await box.put('Old Display Name-9.9.9', stored);
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{});

    await repository.removeExtension(clicked);

    expect(box.isEmpty, isTrue);
    verify(() => bridge.unloadAnimeExtension(clicked.pkg)).called(1);
  });

  test('getInstalled keeps the highest version when a package has several rows', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel low = _extension(
      name: 'Ext',
      pkg: 'multi.pkg',
      version: '1.0.0',
      type: ExtensionType.ANIYOMI,
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    final ExtensionModel high = _extension(
      name: 'Ext',
      pkg: 'multi.pkg',
      version: '2.0.0',
      type: ExtensionType.ANIYOMI,
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    final ExtensionModel other = _extension(
      name: 'Other',
      pkg: 'other.pkg',
      version: '1.0.0',
      type: ExtensionType.ANIYOMI,
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    await box.put('Ext-1.0.0', low);
    await box.put('Ext-legacy-2.0.0', high);
    await box.put('Other-1.0.0', other);
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{});

    final Set<Extension> installed = await repository.getInstalledAnimeExtensions(_user());

    expect(installed.length, 2);
    expect(installed.any((Extension e) => e.pkg == 'multi.pkg' && e.version == '2.0.0'), isTrue);
    expect(installed.any((Extension e) => e.pkg == 'multi.pkg' && e.version == '1.0.0'), isFalse);
    expect(installed.any((Extension e) => e.pkg == 'other.pkg'), isTrue);
  });

  test('relink replaces same-name same-version packages without collapsing them', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel deadAr = _extension(
      name: 'MangaCloud',
      pkg: 'eu.kanade.tachiyomi.extension.ar.mangacloud',
      version: '1.6.4',
      type: ExtensionType.TACHIYOMI,
      apk: 'https://gitea.k3vinb5.dev/Backups/keiyoushi-extensions/raw/branch/repo/apk/ar.apk',
      repositoryUrl: config.tachiyomiExtensionsLegacyRepositoryUrl,
    );
    final ExtensionModel deadEn = _extension(
      name: 'MangaCloud',
      pkg: 'eu.kanade.tachiyomi.extension.en.mangacloud',
      version: '1.6.4',
      type: ExtensionType.TACHIYOMI,
      apk: 'https://gitea.k3vinb5.dev/Backups/keiyoushi-extensions/raw/branch/repo/apk/en.apk',
      repositoryUrl: config.tachiyomiExtensionsLegacyRepositoryUrl,
    );
    await box.put('MangaCloud-1.6.4', deadAr);
    await box.put('MangaCloud-en-1.6.4', deadEn);
    final Completer<void> relinked = Completer<void>();
    int replacementLoads = 0;
    when(() => bridge.loadMangaExtension(any(), any())).thenAnswer((invocation) async {
      final String apk = invocation.positionalArguments[0] as String;
      if (apk.endsWith('.jar')) {
        replacementLoads++;
        if (replacementLoads == 2) relinked.complete();
      }
    });
    repositoryWithRoutes(<String, http.Response Function()>{
      config.tachiyomiExtensionsDefaultRepositoryUrl: () => jsonFixture('keiyoushi_manga_index_small.json'),
    });

    userStream.add(_user());
    await relinked.future.timeout(const Duration(seconds: 5));

    final Extension? currentAr = box.get('Tachiyomi-${deadAr.pkg}');
    final Extension? currentEn = box.get('Tachiyomi-${deadEn.pkg}');
    expect(currentAr, isNotNull);
    expect(currentEn, isNotNull);
    expect(currentAr!.repositoryUrl, config.tachiyomiExtensionsDefaultRepositoryUrl);
    expect(currentEn!.repositoryUrl, config.tachiyomiExtensionsDefaultRepositoryUrl);
    expect(currentAr.apk, endsWith('.jar'));
    expect(currentEn.apk, endsWith('.jar'));
    expect(box.containsKey('MangaCloud-1.6.4'), isFalse);
    expect(box.containsKey('MangaCloud-en-1.6.4'), isFalse);
  });

  test('uninstall during a relink fetch stays uninstalled', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel dead = _extension(
      name: 'AnimeOnsen',
      pkg: 'eu.kanade.tachiyomi.animeextension.all.animeonsen',
      version: '14.10',
      type: ExtensionType.ANIYOMI,
      apk: 'https://gitea.k3vinb5.dev/Backups/kohi-den-extensions/raw/branch/main/apk/aniyomi-all.animeonsen-v14.10.apk',
      repositoryUrl: config.aniyomiExtensionsLegacyRepositoryUrl,
    );
    await box.put('AnimeOnsen-14.10', dead);
    final Completer<void> fetchStarted = Completer<void>();
    final Completer<Set<Extension>> fetchResult = Completer<Set<Extension>>();
    final ControlledIndexParser parser = ControlledIndexParser((String repoUrl, String type) {
      if (!fetchStarted.isCompleted) fetchStarted.complete();
      return fetchResult.future;
    });
    final ReloadNotifier reloadNotifier = ReloadNotifier();
    final List<ReloadType> reloads = <ReloadType>[];
    final StreamSubscription<ReloadType> reloadSubscription =
        reloadNotifier.reloadStream.listen(reloads.add);
    addTearDown(reloadSubscription.cancel);
    addTearDown(reloadNotifier.dispose);
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(
      <String, http.Response Function()>{},
      parser: parser,
      reloadNotifier: reloadNotifier,
    );

    userStream.add(_user());
    await fetchStarted.future.timeout(const Duration(seconds: 5));
    await repository.removeExtension(dead);
    expect(box.isEmpty, isTrue);

    fetchResult.complete(<Extension>{
      _extension(
        name: 'AnimeOnsen',
        pkg: dead.pkg,
        version: '16.12',
        type: ExtensionType.ANIYOMI,
        apk: 'https://new.test/aniyomi-all.animeonsen-v16.12.apk',
        repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
      ),
    });
    await pumpEventQueue();

    expect(box.isEmpty, isTrue, reason: 'an uninstall during the fetch must not be undone');
    verifyNever(
      () => bridge.loadAnimeExtension('https://new.test/aniyomi-all.animeonsen-v16.12.apk', dead.pkg),
    );
    expect(reloads, isNot(contains(ReloadType.installedExtensionsChanged)));
  });

  test('manga relink fetches the manga index and loads the jar replacement', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel dead = _extension(
      name: 'AchyManga',
      pkg: 'eu.kanade.tachiyomi.extension.all.achymanga',
      version: '1.0.0',
      type: ExtensionType.TACHIYOMI,
      apk: 'https://gitea.k3vinb5.dev/Backups/keiyoushi-extensions/raw/branch/repo/apk/achy.apk',
      repositoryUrl: config.tachiyomiExtensionsLegacyRepositoryUrl,
    );
    await box.put('AchyManga-1.0.0', dead);
    final Completer<void> relinked = Completer<void>();
    when(() => bridge.loadMangaExtension(any(), any())).thenAnswer((invocation) async {
      final String apk = invocation.positionalArguments[0] as String;
      if (apk.contains('achymanga') && apk.endsWith('.jar')) relinked.complete();
    });
    repositoryWithRoutes(<String, http.Response Function()>{
      config.tachiyomiExtensionsDefaultRepositoryUrl: () => jsonFixture('keiyoushi_manga_index_small.json'),
    });

    userStream.add(_user());
    await relinked.future.timeout(const Duration(seconds: 5));

    final Extension? current = box.get('Tachiyomi-${dead.pkg}');
    expect(current, isNotNull);
    expect(current!.version, '1.6.2');
    expect(current.repositoryUrl, config.tachiyomiExtensionsDefaultRepositoryUrl);
    expect(current.apk, endsWith('.jar'));
    expect(box.containsKey('AchyManga-1.0.0'), isFalse);
  });

  test('a live row or index entry beats a higher-version dead-mirror row', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel deadHigher = _extension(
      name: 'AnimeOnsen',
      pkg: 'eu.kanade.tachiyomi.animeextension.all.animeonsen',
      version: '99.0.0',
      type: ExtensionType.ANIYOMI,
      apk: 'https://gitea.k3vinb5.dev/Backups/kohi-den-extensions/raw/branch/main/apk/old.apk',
      repositoryUrl: config.aniyomiExtensionsLegacyRepositoryUrl,
    );
    final ExtensionModel liveLower = _extension(
      name: 'AnimeOnsen',
      pkg: deadHigher.pkg,
      version: '1.6.4',
      type: ExtensionType.ANIYOMI,
      apk: 'https://live.test/live.apk',
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    await box.put('AnimeOnsen-99.0.0', deadHigher);
    await box.put('Aniyomi-${liveLower.pkg}', liveLower);
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{});

    final Set<Extension> installed = await repository.getInstalledAnimeExtensions(_user());

    expect(installed.single, liveLower);
    expect(box.containsKey('AnimeOnsen-99.0.0'), isFalse);
    expect(box.get('Aniyomi-${liveLower.pkg}'), liveLower);
  });

  test('installing a live row replaces a higher-version dead row, not the other way around', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel deadHigher = _extension(
      name: 'Ext',
      pkg: 'dead.pkg',
      version: '9.9.9',
      type: ExtensionType.ANIYOMI,
      apk: 'https://gitea.k3vinb5.dev/Backups/kohi-den-extensions/raw/branch/main/apk/dead.apk',
      repositoryUrl: config.aniyomiExtensionsLegacyRepositoryUrl,
    );
    final ExtensionModel liveLower = _extension(
      name: 'Ext',
      pkg: deadHigher.pkg,
      version: '1.0.0',
      type: ExtensionType.ANIYOMI,
      apk: 'https://live.test/live.apk',
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    await box.put('Ext-9.9.9', deadHigher);
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{});

    await repository.addExtension(liveLower);

    expect(box.containsKey('Ext-9.9.9'), isFalse);
    expect(box.get('Aniyomi-${liveLower.pkg}'), liveLower);
  });

  test('relink replaces a higher-version dead row with the live index entry', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel deadHigher = _extension(
      name: 'AnimeOnsen',
      pkg: 'eu.kanade.tachiyomi.animeextension.all.animeonsen',
      version: '99.0.0',
      type: ExtensionType.ANIYOMI,
      apk: 'https://gitea.k3vinb5.dev/Backups/kohi-den-extensions/raw/branch/main/apk/old.apk',
      repositoryUrl: config.aniyomiExtensionsLegacyRepositoryUrl,
    );
    await box.put('AnimeOnsen-99.0.0', deadHigher);
    final Completer<void> relinked = Completer<void>();
    when(() => bridge.loadAnimeExtension(any(), any())).thenAnswer((invocation) async {
      final String apk = invocation.positionalArguments[0] as String;
      if (apk.contains('v16.12')) relinked.complete();
    });
    repositoryWithRoutes(<String, http.Response Function()>{
      config.aniyomiExtensionsDefaultRepositoryUrl: () => jsonFixture('yuzono_anime_index_small.json'),
    });

    userStream.add(_user());
    await relinked.future.timeout(const Duration(seconds: 5));

    final Extension? current = box.get('Aniyomi-${deadHigher.pkg}');
    expect(current, isNotNull);
    expect(current!.version, '16.12');
    expect(current.repositoryUrl, config.aniyomiExtensionsDefaultRepositoryUrl);
    expect(current.apk, isNot(contains('gitea.k3vinb5.dev')));
  });

  test('startup skips an extension uninstalled while an earlier load is still in flight', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel first = _extension(
      name: 'First',
      pkg: 'first.pkg',
      version: '1.0.0',
      type: ExtensionType.ANIYOMI,
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    final ExtensionModel second = _extension(
      name: 'Second',
      pkg: 'second.pkg',
      version: '1.0.0',
      type: ExtensionType.ANIYOMI,
      repositoryUrl: config.aniyomiExtensionsDefaultRepositoryUrl,
    );
    await box.put('First-1.0.0', first);
    await box.put('Second-1.0.0', second);
    final Completer<void> firstLoadStarted = Completer<void>();
    final Completer<void> firstLoadGate = Completer<void>();
    final List<String> loadedPkgs = <String>[];
    when(() => bridge.loadAnimeExtension(any(), any())).thenAnswer((invocation) async {
      final String pkg = invocation.positionalArguments[1] as String;
      loadedPkgs.add(pkg);
      if (!firstLoadStarted.isCompleted) {
        firstLoadStarted.complete();
        await firstLoadGate.future;
      }
    });
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{});

    userStream.add(_user());
    await firstLoadStarted.future.timeout(const Duration(seconds: 5));
    final ExtensionModel other = loadedPkgs.first == first.pkg ? second : first;
    await repository.removeExtension(other);
    firstLoadGate.complete();
    await pumpEventQueue();

    expect(loadedPkgs, isNot(contains(other.pkg)));
    expect(loadedPkgs.length, 1);
  });

  test('relink skips loading a replacement uninstalled while an earlier replacement load is in flight', () async {
    final Box<Extension> box = await Hive.openBox<Extension>(boxName);
    final ExtensionModel deadOne = _extension(
      name: 'AnimeOnsen',
      pkg: 'eu.kanade.tachiyomi.animeextension.all.animeonsen',
      version: '14.10',
      type: ExtensionType.ANIYOMI,
      apk: 'https://gitea.k3vinb5.dev/Backups/kohi-den-extensions/raw/branch/main/apk/one.apk',
      repositoryUrl: config.aniyomiExtensionsLegacyRepositoryUrl,
    );
    final ExtensionModel deadTwo = _extension(
      name: 'AnimeXin',
      pkg: 'eu.kanade.tachiyomi.animeextension.all.animexin',
      version: '14.10',
      type: ExtensionType.ANIYOMI,
      apk: 'https://gitea.k3vinb5.dev/Backups/kohi-den-extensions/raw/branch/main/apk/two.apk',
      repositoryUrl: config.aniyomiExtensionsLegacyRepositoryUrl,
    );
    await box.put('AnimeOnsen-14.10', deadOne);
    await box.put('AnimeXin-14.10', deadTwo);
    final Completer<void> replacementStarted = Completer<void>();
    final Completer<void> replacementGate = Completer<void>();
    final List<String> liveLoads = <String>[];
    when(() => bridge.loadAnimeExtension(any(), any())).thenAnswer((invocation) async {
      final String apk = invocation.positionalArguments[0] as String;
      final String pkg = invocation.positionalArguments[1] as String;
      if (apk.contains('cdn.jsdelivr.net')) {
        liveLoads.add(pkg);
        if (!replacementStarted.isCompleted) {
          replacementStarted.complete();
          await replacementGate.future;
        }
      }
    });
    final ExtensionRepositoryAniyomi repository = repositoryWithRoutes(<String, http.Response Function()>{
      config.aniyomiExtensionsDefaultRepositoryUrl: () => jsonFixture('yuzono_anime_index_small.json'),
    });

    userStream.add(_user());
    await replacementStarted.future.timeout(const Duration(seconds: 5));
    final Extension other = box.values.firstWhere(
      (Extension e) => e.pkg != liveLoads.first && (e.pkg == deadOne.pkg || e.pkg == deadTwo.pkg),
    );
    await repository.removeExtension(other);
    replacementGate.complete();
    await pumpEventQueue();

    expect(liveLoads.length, 1);
    expect(liveLoads, isNot(contains(other.pkg)));
  });
}
