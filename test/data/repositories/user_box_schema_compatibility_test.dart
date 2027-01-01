// External dependencies
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

// Internal dependencies
import 'package:unyo/data/adapters/adapters_types.dart' as types;
import 'package:unyo/data/adapters/type_adapters/color_adapter.dart';
import 'package:unyo/data/adapters/type_adapters/settings_model_migration_adapter.dart';
import 'package:unyo/data/models/anilist/user/anilist_user_model.dart';
import 'package:unyo/domain/entities/user/settings.dart';
import 'package:unyo/hive_registrar.g.dart';

/// Writes a settings frame with one field more than this build knows — field 24
/// whose value carries adapter typeId 13, stored as 45 (12/44 is now the
/// registered MyAnimeList user adapter). A newer build persists a field this
/// one does not ship, so its frame cannot be decoded here.
/// Write-only: the payload is never meant to be read here.
class _NewerSchemaSettingsAdapter extends TypeAdapter<SettingsModel> {
  @override
  int get typeId => types.settingsAdapterType;

  @override
  SettingsModel read(BinaryReader reader) => throw UnimplementedError('write-only test adapter');

  @override
  void write(BinaryWriter writer, SettingsModel obj) {
    writer
      ..writeByte(3)
      ..writeByte(0)
      ..write(obj.language)
      ..writeByte(1)
      ..write(obj.service)
      ..writeByte(24)
      ..writeByte(45)
      ..writeByte(1)
      ..writeByte(0)
      ..write(5);
  }
}

/// Hive's adapter registry is process-global; register the real adapters once.
bool _adaptersRegistered = false;

/// WP #122: hive_ce 2.28.1 ignores decode errors in superseded or deleted
/// frames, so a box that saw another schema generation opens with all current
/// users, while a newest unreadable frame still fails.
void main() {
  late Directory tempDir;

  AnilistUserModel user({required String name, required String id}) => AnilistUserModel(
        id: id,
        name: name,
        settings: SettingsModel.empty(),
        avatarImage: '',
        bannerImage: '',
        accessCode: '',
        accessToken: '',
        refreshToken: '',
      );

  void useNewerSchema() => Hive.registerAdapter<SettingsModel>(_NewerSchemaSettingsAdapter(), override: true);
  void useCurrentSchema() => Hive.registerAdapter<SettingsModel>(SettingsModelMigrationAdapter(), override: true);

  Matcher unknownTypeId() => throwsA(
        isA<HiveError>().having((HiveError error) => error.message, 'message', contains('unknown typeId')),
      );

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('unyo_user_box_compatibility_');
    Hive.init(tempDir.path);
    if (!_adaptersRegistered) {
      Hive
        ..registerAdapter(ColorAdapter())
        ..registerAdapters();
      _adaptersRegistered = true;
    }
    useCurrentSchema();
  });

  tearDown(() async {
    await Hive.close();
    tempDir.deleteSync(recursive: true);
  });

  test('a superseded frame of an unknown typeId does not block the current users', () async {
    final Box<dynamic> box = await Hive.openBox<dynamic>('anilistUsers');
    // A build that does not ship adapter 12 wrote this row first…
    useNewerSchema();
    await box.put('Kiwib5', user(name: 'Kiwib5', id: '859862'));
    // …then the current build saved both accounts, superseding that frame.
    useCurrentSchema();
    await box.put('Kiwib5', user(name: 'Kiwib5', id: '859862'));
    await box.put('RodrigoXDDD', user(name: 'RodrigoXDDD', id: '6687402'));
    await box.close();

    final Box<AnilistUserModel> loaded = await Hive.openBox<AnilistUserModel>('anilistUsers');
    expect(loaded.keys, containsAll(<String>['Kiwib5', 'RodrigoXDDD']));
    expect(loaded.get('Kiwib5')!.id, '859862');
    expect(loaded.get('RodrigoXDDD')!.id, '6687402');
  });

  test('a newest frame of an unknown typeId still throws', () async {
    final Box<dynamic> box = await Hive.openBox<dynamic>('anilistUsers');
    await box.put('Kiwib5', user(name: 'Kiwib5', id: '859862'));
    // The last write came from the other schema generation; nothing superseded it.
    useNewerSchema();
    await box.put('RodrigoXDDD', user(name: 'RodrigoXDDD', id: '6687402'));
    await box.close();
    useCurrentSchema();

    await expectLater(Hive.openBox<AnilistUserModel>('anilistUsers'), unknownTypeId());
  });
}
