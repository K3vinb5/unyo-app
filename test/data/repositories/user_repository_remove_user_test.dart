// External dependencies
import 'dart:convert';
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
import 'package:unyo/core/services/api/graphql/graphql_service.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/api/mal/mal_auth_service.dart';
import 'package:unyo/core/services/api/shikimori/shikimori_auth_service.dart';
import 'package:unyo/data/adapters/type_adapters/color_adapter.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/data/models/local/user/local_user_model.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/repositories/user_box_removal.dart';
import 'package:unyo/data/repositories/user_repository_anilist.dart';
import 'package:unyo/data/repositories/user_repository_local.dart';
import 'package:unyo/data/repositories/user_repository_mal.dart';
import 'package:unyo/data/repositories/user_repository_shikimori.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/hive_registrar.g.dart';

class MockHttpService extends Mock implements HttpService {}

class MockGraphQLService extends Mock implements GraphQLService {}

class MockShikimoriAuthService extends Mock implements ShikimoriAuthService {}

class MockUserNotifier extends Mock implements UserNotifier {}

class _FakeUser extends Fake implements User {}

/// A box whose delete and compact outcomes are scripted, so both the explicit
/// and the automatic compaction failure shapes can be exercised without disk
/// permissions.
class _ScriptedBox implements Box<ShikimoriUserModel> {
  _ScriptedBox({
    Map<dynamic, ShikimoriUserModel>? entries,
    this.deleteError,
    this.compactError,
    this.deleteCommits = true,
  }) : _entries = entries ?? <dynamic, ShikimoriUserModel>{};

  final Map<dynamic, ShikimoriUserModel> _entries;
  final Object? deleteError;
  final Object? compactError;
  final bool deleteCommits;
  int deleteCalls = 0;
  int compactCalls = 0;

  @override
  bool containsKey(dynamic key) => _entries.containsKey(key);

  @override
  Future<void> delete(dynamic key) async {
    deleteCalls++;
    if (deleteError != null) {
      if (deleteCommits) _entries.remove(key);
      throw deleteError!;
    }
    _entries.remove(key);
  }

  @override
  Future<void> compact() async {
    compactCalls++;
    if (compactError != null) throw compactError!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Collects log events so a test can assert the failure was logged.
class _RecordingLogOutput extends LogOutput {
  final List<OutputEvent> events = <OutputEvent>[];

  @override
  void output(OutputEvent event) => events.add(event);
}

/// `removeUser` (WP #151) is the storage half of unlinking an account: the row
/// has to leave the provider box it was written to, and nothing else may change.
void main() {
  late Directory tempDir;
  late MockUserNotifier loggedUserNotifier;

  AnilistUserModel anilistUser({
    required String name,
    required String id,
    String accessToken = 'token',
    String refreshToken = 'refresh',
  }) => AnilistUserModel(
    id: id,
    name: name,
    settings: SettingsModel.empty().copyWith(userService: Service.anilist),
    avatarImage: '',
    bannerImage: '',
    accessCode: 'code',
    accessToken: accessToken,
    refreshToken: refreshToken,
  );

  ShikimoriUserModel shikimoriUser({
    required String name,
    required String id,
    String accessToken = 'token',
    String refreshToken = 'refresh',
  }) => ShikimoriUserModel(
    id: id,
    name: name,
    settings: SettingsModel.empty().copyWith(userService: Service.shikimori),
    avatarImage: '',
    bannerImage: '',
    accessToken: accessToken,
    refreshToken: refreshToken,
    accessTokenExpiresAt: '',
    profileUrl: '',
  );

  MalUserModel malUser({
    required String name,
    required String id,
    String accessToken = 'token',
    String refreshToken = 'refresh',
  }) => MalUserModel(
    id: id,
    name: name,
    settings: SettingsModel.empty().copyWith(userService: Service.mal),
    avatarImage: '',
    bannerImage: '',
    accessToken: accessToken,
    refreshToken: refreshToken,
    accessTokenExpiresAt: '',
    profileUrl: '',
  );

  bool boxFileContains(Box<dynamic> box, String needle) {
    final List<int> bytes = File(box.path!).readAsBytesSync();
    return latin1.decode(bytes).contains(needle);
  }

  setUpAll(() {
    registerFallbackValue(_FakeUser());
    // Hive refuses a second adapter for the same typeId across tests.
    Hive
      ..registerAdapter(ColorAdapter())
      ..registerAdapters();
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('unyo_remove_user_');
    Hive.init(tempDir.path);
    await sl.reset();
    sl.registerSingleton<Logger>(Logger(level: Level.off));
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
    sl.registerSingleton<MalAuthService>(MalAuthService());
    loggedUserNotifier = MockUserNotifier();
  });

  tearDown(() async {
    await Hive.close();
    tempDir.deleteSync(recursive: true);
    await sl.reset();
  });

  group('AniList accounts', () {
    test('removes only the named account from the anilistUsers box', () async {
      final Box<AnilistUserModel> box = await Hive.openBox<AnilistUserModel>(
        UserRepositoryAnilist.usersBoxName,
      );
      await box.put('alice', anilistUser(name: 'alice', id: '1'));
      await box.put('bob', anilistUser(name: 'bob', id: '2'));
      final UserRepositoryAnilist repository = UserRepositoryAnilist(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await repository.removeUser(anilistUser(name: 'alice', id: '1'));

      expect(box.containsKey('alice'), isFalse);
      expect(box.containsKey('bob'), isTrue);
      // The removal is storage-only: the notifier cleanup belongs to
      // AccountUnlinkService, so the repository must not signal a user update.
      verifyNever(() => loggedUserNotifier.updateUser(any()));
    });

    test('an account that is not stored is a logged no-op', () async {
      final Box<AnilistUserModel> box = await Hive.openBox<AnilistUserModel>(
        UserRepositoryAnilist.usersBoxName,
      );
      await box.put('alice', anilistUser(name: 'alice', id: '1'));
      final UserRepositoryAnilist repository = UserRepositoryAnilist(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await repository.removeUser(anilistUser(name: 'ghost', id: '9'));

      expect(box.containsKey('alice'), isTrue);
      expect(box.length, 1);
    });

    test('an automatic compaction failure after delete still clears the tokens', () async {
      int strategyThrows = 0;
      final Box<AnilistUserModel> box = await Hive.openBox<AnilistUserModel>(
        UserRepositoryAnilist.usersBoxName,
        compactionStrategy: (int entries, int deletedEntries) {
          if (deletedEntries > 60) {
            strategyThrows++;
            throw HiveError('automatic compaction failed');
          }
          return false;
        },
      );
      await box.put('bob', anilistUser(name: 'bob', id: '2'));
      for (int i = 0; i < 60; i++) {
        await box.put('bob', anilistUser(name: 'bob', id: '2', accessToken: 'bob-$i'));
      }
      await box.put(
        'alice',
        anilistUser(
          name: 'alice',
          id: '1',
          accessToken: 'alice-access-secret',
          refreshToken: 'alice-refresh-secret',
        ),
      );
      final UserRepositoryAnilist repository = UserRepositoryAnilist(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await expectLater(
        repository.removeUser(anilistUser(name: 'alice', id: '1')),
        completes,
      );

      expect(strategyThrows, 1);
      expect(box.containsKey('alice'), isFalse);
      expect(boxFileContains(box, 'alice-access-secret'), isFalse);
      expect(boxFileContains(box, 'alice-refresh-secret'), isFalse);
    });

    test('compaction drops the removed account tokens from the box file', () async {
      final Box<AnilistUserModel> box = await Hive.openBox<AnilistUserModel>(
        UserRepositoryAnilist.usersBoxName,
      );
      await box.put(
        'alice',
        anilistUser(
          name: 'alice',
          id: '1',
          accessToken: 'alice-access-secret',
          refreshToken: 'alice-refresh-secret',
        ),
      );
      await box.put('bob', anilistUser(name: 'bob', id: '2'));
      final UserRepositoryAnilist repository = UserRepositoryAnilist(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await repository.removeUser(anilistUser(name: 'alice', id: '1'));

      expect(boxFileContains(box, 'alice-access-secret'), isFalse);
      expect(boxFileContains(box, 'alice-refresh-secret'), isFalse);
    });

    test('an update finishing after the unlink does not restore the row or session', () async {
      final Box<AnilistUserModel> box = await Hive.openBox<AnilistUserModel>(
        UserRepositoryAnilist.usersBoxName,
      );
      await box.put('alice', anilistUser(name: 'alice', id: '1'));
      final UserRepositoryAnilist repository = UserRepositoryAnilist(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await repository.removeUser(anilistUser(name: 'alice', id: '1'));
      await repository.updateUserInfo(
        anilistUser(name: 'alice', id: '1', accessToken: 'stale-token'),
      );

      expect(box.containsKey('alice'), isFalse);
      expect(box, isEmpty);
      verifyNever(() => loggedUserNotifier.updateUser(any()));
    });
  });

  group('Shikimori accounts', () {
    test('removes only the named account from the shikimoriUsers box', () async {
      final Box<ShikimoriUserModel> box = await Hive.openBox<ShikimoriUserModel>(
        UserRepositoryShikimori.usersBoxName,
      );
      await box.put('alice', shikimoriUser(name: 'alice', id: '1'));
      await box.put('bob', shikimoriUser(name: 'bob', id: '2'));
      final UserRepositoryShikimori repository = UserRepositoryShikimori(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await repository.removeUser(shikimoriUser(name: 'alice', id: '1'));

      expect(box.containsKey('alice'), isFalse);
      expect(box.containsKey('bob'), isTrue);
      verifyNever(() => loggedUserNotifier.updateUser(any()));
    });

    test('a retry with the row already missing still compacts leftover tokens', () async {
      final Box<ShikimoriUserModel> box = await Hive.openBox<ShikimoriUserModel>(
        UserRepositoryShikimori.usersBoxName,
      );
      await box.put(
        'alice',
        shikimoriUser(
          name: 'alice',
          id: '1',
          accessToken: 'alice-access-secret',
          refreshToken: 'alice-refresh-secret',
        ),
      );
      await box.delete('alice');
      expect(box.containsKey('alice'), isFalse);
      expect(boxFileContains(box, 'alice-access-secret'), isTrue);
      final UserRepositoryShikimori repository = UserRepositoryShikimori(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await repository.removeUser(shikimoriUser(name: 'alice', id: '1'));

      expect(boxFileContains(box, 'alice-access-secret'), isFalse);
      expect(boxFileContains(box, 'alice-refresh-secret'), isFalse);
    });

    test('compaction drops the removed account tokens from the box file', () async {
      final Box<ShikimoriUserModel> box = await Hive.openBox<ShikimoriUserModel>(
        UserRepositoryShikimori.usersBoxName,
      );
      await box.put(
        'alice',
        shikimoriUser(
          name: 'alice',
          id: '1',
          accessToken: 'alice-access-secret',
          refreshToken: 'alice-refresh-secret',
        ),
      );
      await box.put('bob', shikimoriUser(name: 'bob', id: '2'));
      final UserRepositoryShikimori repository = UserRepositoryShikimori(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await repository.removeUser(shikimoriUser(name: 'alice', id: '1'));

      expect(boxFileContains(box, 'alice-access-secret'), isFalse);
      expect(boxFileContains(box, 'alice-refresh-secret'), isFalse);
    });

    test('an update finishing after the unlink does not restore the row or session', () async {
      final Box<ShikimoriUserModel> box = await Hive.openBox<ShikimoriUserModel>(
        UserRepositoryShikimori.usersBoxName,
      );
      await box.put('alice', shikimoriUser(name: 'alice', id: '1'));
      final UserRepositoryShikimori repository = UserRepositoryShikimori(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await repository.removeUser(shikimoriUser(name: 'alice', id: '1'));
      await repository.updateUserInfo(
        shikimoriUser(name: 'alice', id: '1', accessToken: 'stale-token'),
      );

      expect(box.containsKey('alice'), isFalse);
      expect(box, isEmpty);
      verifyNever(() => loggedUserNotifier.updateUser(any()));
    });
  });

  group('MyAnimeList accounts', () {
    test('removes only the named account from the malUsers box', () async {
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(
        UserRepositoryMal.usersBoxName,
      );
      await box.put('alice', malUser(name: 'alice', id: '1'));
      await box.put('bob', malUser(name: 'bob', id: '2'));
      final UserRepositoryMal repository = UserRepositoryMal(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await repository.removeUser(malUser(name: 'alice', id: '1'));

      expect(box.containsKey('alice'), isFalse);
      expect(box.containsKey('bob'), isTrue);
      verifyNever(() => loggedUserNotifier.updateUser(any()));
    });

    test('a retry with the row already missing still compacts leftover tokens', () async {
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(
        UserRepositoryMal.usersBoxName,
      );
      await box.put(
        'alice',
        malUser(
          name: 'alice',
          id: '1',
          accessToken: 'alice-access-secret',
          refreshToken: 'alice-refresh-secret',
        ),
      );
      await box.delete('alice');
      expect(box.containsKey('alice'), isFalse);
      expect(boxFileContains(box, 'alice-access-secret'), isTrue);
      final UserRepositoryMal repository = UserRepositoryMal(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await repository.removeUser(malUser(name: 'alice', id: '1'));

      expect(boxFileContains(box, 'alice-access-secret'), isFalse);
      expect(boxFileContains(box, 'alice-refresh-secret'), isFalse);
    });

    test('compaction drops the removed account tokens from the box file', () async {
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(
        UserRepositoryMal.usersBoxName,
      );
      await box.put(
        'alice',
        malUser(
          name: 'alice',
          id: '1',
          accessToken: 'alice-access-secret',
          refreshToken: 'alice-refresh-secret',
        ),
      );
      await box.put('bob', malUser(name: 'bob', id: '2'));
      final UserRepositoryMal repository = UserRepositoryMal(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await repository.removeUser(malUser(name: 'alice', id: '1'));

      expect(boxFileContains(box, 'alice-access-secret'), isFalse);
      expect(boxFileContains(box, 'alice-refresh-secret'), isFalse);
    });

    test('an update finishing after the unlink does not restore the row or session', () async {
      final Box<MalUserModel> box = await Hive.openBox<MalUserModel>(
        UserRepositoryMal.usersBoxName,
      );
      await box.put('alice', malUser(name: 'alice', id: '1'));
      final UserRepositoryMal repository = UserRepositoryMal(
        MockUserNotifier(),
        loggedUserNotifier,
      );

      await repository.removeUser(malUser(name: 'alice', id: '1'));
      await repository.updateUserInfo(
        malUser(name: 'alice', id: '1', accessToken: 'stale-token'),
      );

      expect(box.containsKey('alice'), isFalse);
      expect(box, isEmpty);
      verifyNever(() => loggedUserNotifier.updateUser(any()));
    });
  });

  group('shared box removal', () {
    test('an explicit compact failure is logged and does not fail the removal', () async {
      final _ScriptedBox box = _ScriptedBox(
        entries: <dynamic, ShikimoriUserModel>{
          'alice': shikimoriUser(name: 'alice', id: '1'),
        },
        compactError: HiveError('compact failed'),
      );
      final _RecordingLogOutput output = _RecordingLogOutput();
      final Logger recordingLogger = Logger(output: output, level: Level.all);

      await expectLater(
        UserBoxRemoval.remove<ShikimoriUserModel>(
          box: box,
          name: 'alice',
          boxLabel: 'registered shikimori users',
          logger: recordingLogger,
        ),
        completes,
      );

      expect(box.containsKey('alice'), isFalse);
      expect(box.deleteCalls, 1);
      expect(box.compactCalls, 1);
      expect(output.events.where((OutputEvent event) => event.level == Level.error), hasLength(1));
    });

    test('a delete error after the row was removed is logged and still compacts', () async {
      final _ScriptedBox box = _ScriptedBox(
        entries: <dynamic, ShikimoriUserModel>{
          'alice': shikimoriUser(name: 'alice', id: '1'),
        },
        deleteError: HiveError('automatic compaction failed'),
        deleteCommits: true,
      );
      final _RecordingLogOutput output = _RecordingLogOutput();
      final Logger recordingLogger = Logger(output: output, level: Level.all);

      await expectLater(
        UserBoxRemoval.remove<ShikimoriUserModel>(
          box: box,
          name: 'alice',
          boxLabel: 'registered shikimori users',
          logger: recordingLogger,
        ),
        completes,
      );

      expect(box.containsKey('alice'), isFalse);
      expect(box.compactCalls, 1);
      expect(output.events.where((OutputEvent event) => event.level == Level.error), hasLength(1));
    });

    test('a delete that really failed still rethrows and skips compaction', () async {
      final _ScriptedBox box = _ScriptedBox(
        entries: <dynamic, ShikimoriUserModel>{
          'alice': shikimoriUser(name: 'alice', id: '1'),
        },
        deleteError: HiveError('disk write failed'),
        deleteCommits: false,
      );

      await expectLater(
        UserBoxRemoval.remove<ShikimoriUserModel>(
          box: box,
          name: 'alice',
          boxLabel: 'registered shikimori users',
          logger: Logger(level: Level.off),
        ),
        throwsA(isA<HiveError>()),
      );

      expect(box.containsKey('alice'), isTrue);
      expect(box.compactCalls, 0);
    });
  });

  group('local accounts', () {
    test('have no stored row, so removal completes without opening a box', () async {
      final UserRepositoryLocal repository = UserRepositoryLocal();
      final User localUser = LocalUserModel(
        id: 'local-1',
        name: 'offline',
        settings: SettingsModel.empty(),
        avatarImage: '',
        bannerImage: '',
      );

      await expectLater(repository.removeUser(localUser), completes);
      expect(Hive.isBoxOpen(UserRepositoryAnilist.usersBoxName), isFalse);
    });
  });
}
