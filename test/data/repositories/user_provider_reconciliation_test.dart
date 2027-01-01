// External dependencies
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:logger/logger.dart';

// Internal dependencies
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/data/adapters/type_adapters/color_adapter.dart';
import 'package:unyo/data/adapters/type_adapters/settings_model_migration_adapter.dart';
import 'package:unyo/data/models/mal/user/mal_user_model.dart';
import 'package:unyo/data/models/shikimori/user/shikimori_user_model.dart';
import 'package:unyo/data/repositories/user_provider_reconciliation.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/hive_registrar.g.dart';

/// Hive's adapter registry is process-global; register the real adapters once.
bool _adaptersRegistered = false;

/// A box whose reads work but whose writes fail.
class _FailingPutBox implements Box<ShikimoriUserModel> {
  _FailingPutBox(this._values);

  final Map<dynamic, ShikimoriUserModel> _values;

  @override
  Map<dynamic, ShikimoriUserModel> toMap() => _values;

  @override
  bool containsKey(dynamic key) => _values.containsKey(key);

  @override
  Future<void> put(dynamic key, ShikimoriUserModel value) =>
      Future<void>.error(HiveError('disk full'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A box whose snapshot is read before a concurrent delete changes its rows.
class _SnapshotBox implements Box<ShikimoriUserModel> {
  _SnapshotBox({
    required Map<dynamic, ShikimoriUserModel> snapshot,
    required Set<dynamic> remainingKeys,
    required void Function(dynamic key) onPut,
  })  : _snapshot = snapshot,
        _remainingKeys = remainingKeys,
        _onPut = onPut;

  final Map<dynamic, ShikimoriUserModel> _snapshot;
  final Set<dynamic> _remainingKeys;
  final void Function(dynamic key) _onPut;
  final List<dynamic> putKeys = <dynamic>[];

  @override
  Map<dynamic, ShikimoriUserModel> toMap() => _snapshot;

  @override
  bool containsKey(dynamic key) => _remainingKeys.contains(key);

  @override
  Future<void> put(dynamic key, ShikimoriUserModel value) async {
    putKeys.add(key);
    _onPut(key);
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

/// WP #123: legacy rows carry the pre-split AniList default even when the
/// account is Shikimori-backed; the account record is the source of truth.
void main() {
  late Directory tempDir;
  late Box<ShikimoriUserModel> box;
  late Box<MalUserModel> malBox;
  final Logger logger = Logger(level: Level.off);

  ShikimoriUserModel user({required String name, required Service userService}) => ShikimoriUserModel(
        id: '1819521',
        name: name,
        settings: SettingsModel.empty().copyWith(userService: userService),
        avatarImage: '',
        bannerImage: '',
        accessToken: '',
        refreshToken: '',
        accessTokenExpiresAt: '',
        profileUrl: '',
      );

  Future<List<User>> reconcile() => UserProviderReconciliation.reconcile<ShikimoriUserModel>(
        box: box,
        provider: Service.shikimori,
        logger: logger,
        withSettings: (ShikimoriUserModel user, SettingsModel settings) => user.copyWith(settings: settings),
      );

  MalUserModel malUser({required String name, required Service userService}) => MalUserModel(
        id: '56789',
        name: name,
        settings: SettingsModel.empty().copyWith(userService: userService),
        avatarImage: '',
        bannerImage: '',
        accessToken: '',
        refreshToken: '',
        accessTokenExpiresAt: '',
        profileUrl: '',
      );

  Future<List<User>> reconcileMal() => UserProviderReconciliation.reconcile<MalUserModel>(
        box: malBox,
        provider: Service.mal,
        logger: logger,
        withSettings: (MalUserModel user, SettingsModel settings) => user.copyWith(settings: settings),
      );

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('unyo_user_provider_');
    Hive.init(tempDir.path);
    if (!_adaptersRegistered) {
      Hive
        ..registerAdapter(ColorAdapter())
        ..registerAdapters()
        ..registerAdapter<SettingsModel>(SettingsModelMigrationAdapter(), override: true);
      _adaptersRegistered = true;
    }
    box = await Hive.openBox<ShikimoriUserModel>('shikimoriUsers');
    malBox = await Hive.openBox<MalUserModel>('malUsers');
  });

  tearDown(() async {
    await Hive.close();
    tempDir.deleteSync(recursive: true);
  });

  test('a legacy AniList default on a Shikimori account is corrected and persisted', () async {
    final ShikimoriUserModel legacy = user(name: 'Kiwib5', userService: Service.anilist);
    await box.put(legacy.name, legacy);

    final List<User> users = await reconcile();

    expect(users, hasLength(1));
    expect(users.single.settings.userService, Service.shikimori);
    expect(box.get('Kiwib5')!.settings.userService, Service.shikimori);
  });

  test('a row that already names its provider is not rewritten', () async {
    final ShikimoriUserModel correct = user(name: 'Kiwib5', userService: Service.shikimori);
    final ShikimoriUserModel legacy = user(name: 'RodrigoXDDD', userService: Service.anilist);
    await box.put(correct.name, correct);
    await box.put(legacy.name, legacy);

    final List<User> users = await reconcile();

    expect(users, hasLength(2));
    expect(users.where((User user) => user.name == 'Kiwib5').single, same(box.get('Kiwib5')));
    expect(box.get('Kiwib5')!.settings.userService, Service.shikimori);
    expect(box.get('RodrigoXDDD')!.settings.userService, Service.shikimori);
  });

  test('a second run is a no-op', () async {
    await box.put('Kiwib5', user(name: 'Kiwib5', userService: Service.anilist));

    final List<User> first = await reconcile();
    final List<User> second = await reconcile();

    expect(second, hasLength(1));
    expect(identical(second.single, first.single), isTrue);
  });

  test('a failed write still returns the corrected user in memory and logs the error', () async {
    final ShikimoriUserModel legacy = user(name: 'Kiwib5', userService: Service.anilist);
    final _FailingPutBox failingBox = _FailingPutBox(<dynamic, ShikimoriUserModel>{'Kiwib5': legacy});
    final _RecordingLogOutput output = _RecordingLogOutput();
    final Logger recordingLogger = Logger(output: output, level: Level.all);

    final List<User> users = await UserProviderReconciliation.reconcile<ShikimoriUserModel>(
      box: failingBox,
      provider: Service.shikimori,
      logger: recordingLogger,
      withSettings: (ShikimoriUserModel user, SettingsModel settings) => user.copyWith(settings: settings),
    );

    expect(users, hasLength(1));
    expect(users.single.settings.userService, Service.shikimori);
    expect(output.events.where((OutputEvent event) => event.level == Level.error), hasLength(1));
  });

  test('a row deleted while the loop awaits a put is skipped and not returned', () async {
    final ShikimoriUserModel alice = user(name: 'alice', userService: Service.anilist);
    final ShikimoriUserModel bob = user(name: 'bob', userService: Service.anilist);
    final Set<dynamic> remaining = <dynamic>{'alice', 'bob'};
    final _SnapshotBox snapshotBox = _SnapshotBox(
      snapshot: <dynamic, ShikimoriUserModel>{'alice': alice, 'bob': bob},
      remainingKeys: remaining,
      onPut: (dynamic key) {
        if (key == 'alice') remaining.remove('bob');
      },
    );

    final List<User> users = await UserProviderReconciliation.reconcile<ShikimoriUserModel>(
      box: snapshotBox,
      provider: Service.shikimori,
      logger: logger,
      withSettings: (ShikimoriUserModel user, SettingsModel settings) => user.copyWith(settings: settings),
    );

    expect(snapshotBox.putKeys, <dynamic>['alice']);
    expect(users.map((User user) => user.name), <String>['alice']);
  });
  group('MyAnimeList accounts', () {
    test('a legacy AniList default on a MAL account is corrected and persisted', () async {
      final MalUserModel legacy = malUser(name: 'mal-tester', userService: Service.anilist);
      await malBox.put(legacy.name, legacy);

      final List<User> users = await reconcileMal();

      expect(users, hasLength(1));
      expect(users.single.settings.userService, Service.mal);
      expect(malBox.get('mal-tester')!.settings.userService, Service.mal);
    });

    test('a second run is a no-op for a MAL account', () async {
      await malBox.put('mal-tester', malUser(name: 'mal-tester', userService: Service.anilist));

      final List<User> first = await reconcileMal();
      final List<User> second = await reconcileMal();

      expect(second, hasLength(1));
      expect(identical(second.single, first.single), isTrue);
    });

    test('a failed MAL write still returns the corrected user in memory and logs the error', () async {
      final MalUserModel legacy = malUser(name: 'mal-tester', userService: Service.anilist);
      final _RecordingLogOutput output = _RecordingLogOutput();
      final Logger recordingLogger = Logger(output: output, level: Level.all);
      final _FailingMalPutBox malFailingBox =
          _FailingMalPutBox(<dynamic, MalUserModel>{'mal-tester': legacy});
      final List<User> users = await UserProviderReconciliation.reconcile<MalUserModel>(
        box: malFailingBox,
        provider: Service.mal,
        logger: recordingLogger,
        withSettings: (MalUserModel user, SettingsModel settings) => user.copyWith(settings: settings),
      );

      expect(users, hasLength(1));
      expect(users.single.settings.userService, Service.mal);
      expect(output.events.where((OutputEvent event) => event.level == Level.error), hasLength(1));
    });

    test('a MAL row deleted while the loop awaits a put is skipped and not returned', () async {
      final MalUserModel alice = malUser(name: 'alice', userService: Service.anilist);
      final MalUserModel bob = malUser(name: 'bob', userService: Service.anilist);
      final Set<dynamic> remaining = <dynamic>{'alice', 'bob'};
      final _SnapshotMalBox snapshotBox = _SnapshotMalBox(
        snapshot: <dynamic, MalUserModel>{'alice': alice, 'bob': bob},
        remainingKeys: remaining,
        onPut: (dynamic key) {
          if (key == 'alice') remaining.remove('bob');
        },
      );

      final List<User> users = await UserProviderReconciliation.reconcile<MalUserModel>(
        box: snapshotBox,
        provider: Service.mal,
        logger: logger,
        withSettings: (MalUserModel user, SettingsModel settings) => user.copyWith(settings: settings),
      );

      expect(snapshotBox.putKeys, <dynamic>['alice']);
      expect(users.map((User user) => user.name), <String>['alice']);
    });
  });
}

class _FailingMalPutBox implements Box<MalUserModel> {
  _FailingMalPutBox(this._values);

  final Map<dynamic, MalUserModel> _values;

  @override
  Map<dynamic, MalUserModel> toMap() => _values;

  @override
  bool containsKey(dynamic key) => _values.containsKey(key);

  @override
  Future<void> put(dynamic key, MalUserModel value) => Future<void>.error(HiveError('disk full'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SnapshotMalBox implements Box<MalUserModel> {
  _SnapshotMalBox({
    required Map<dynamic, MalUserModel> snapshot,
    required Set<dynamic> remainingKeys,
    required void Function(dynamic key) onPut,
  })  : _snapshot = snapshot,
        _remainingKeys = remainingKeys,
        _onPut = onPut;

  final Map<dynamic, MalUserModel> _snapshot;
  final Set<dynamic> _remainingKeys;
  final void Function(dynamic key) _onPut;
  final List<dynamic> putKeys = <dynamic>[];

  @override
  Map<dynamic, MalUserModel> toMap() => _snapshot;

  @override
  bool containsKey(dynamic key) => _remainingKeys.contains(key);

  @override
  Future<void> put(dynamic key, MalUserModel value) async {
    putKeys.add(key);
    _onPut(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
