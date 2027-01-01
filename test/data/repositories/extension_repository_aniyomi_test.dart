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
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/api/http/response_cache_scope.dart';
import 'package:unyo/data/models/local/user/local_user_model.dart';
import 'package:unyo/data/repositories/extension_repository_aniyomi.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/hive_registrar.g.dart';
import 'package:unyo_lib/aniyomi_bridge.dart';

class MockUserNotifier extends Mock implements UserNotifier {}

class MockAniyomiBridge extends Mock implements AniyomiBridge {}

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
    Map<String, http.Response Function()> routes,
  ) {
    final http.Client client = MockClient((http.Request request) async {
      final http.Response Function()? handler = routes[request.url.toString()];
      if (handler == null) return http.Response('404: Not Found', 404);
      return handler();
    });
    sl.registerSingleton<HttpService>(HttpService(client: client));
    return ExtensionRepositoryAniyomi(notifier);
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
    final Completer<void> loaded = Completer<void>();
    when(() => bridge.loadAnimeExtension(any(), any())).thenAnswer((_) async => loaded.complete());
    repositoryWithRoutes(<String, http.Response Function()>{
      config.aniyomiExtensionsDefaultRepositoryUrl: () => jsonFixture('yuzono_anime_index_small.json'),
    });

    userStream.add(_user());
    await loaded.future.timeout(const Duration(seconds: 5));

    expect(box.containsKey('AnimeOnsen-14.10'), isFalse, reason: 'the old box key is deleted after the new row is written');
    final Extension? current = box.get('AnimeOnsen-16.12');
    expect(current, isNotNull);
    expect(current!.version, '16.12');
    expect(current.repositoryUrl, config.aniyomiExtensionsDefaultRepositoryUrl);
    expect(current.apk, contains('/apk/aniyomi-all.animeonsen-v16.12.apk'));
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
    expect(box.get('Ext-2.0.0'), newExtension);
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
}
