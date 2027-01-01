// Internal dependencies
import 'package:flutter_test/flutter_test.dart';
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/domain/entities/user/settings.dart';

void main() {
  group('SettingsModel.fromJson', () {
    test('pre-split payload migrates the old service into metadataService', () {
      final SettingsModel settings = SettingsModel.fromJson(<String, dynamic>{
        'service': 'shikimori',
        'language': 'en',
      });

      expect(settings.metadataService, Service.shikimori);
      expect(settings.userService, Service.anilist,
          reason: 'existing installs used AniList for the account, that default must survive the split');
    });

    test('post-split payload keeps both services independent', () {
      final SettingsModel settings = SettingsModel.fromJson(<String, dynamic>{
        'service': 'anilist',
        'userService': 'anilist',
        'metadataService': 'shikimori',
      });

      expect(settings.userService, Service.anilist);
      expect(settings.metadataService, Service.shikimori);
    });

    test('payload without any service key falls back to the anilist defaults', () {
      final SettingsModel settings = SettingsModel.fromJson(<String, dynamic>{});

      expect(settings.userService, Service.anilist);
      expect(settings.metadataService, Service.anilist);
    });

    test('an AniList metadataService next to a non-AniList legacy service is pre-split data', () {
      // Writes always mirror metadataService into the legacy service field, so
      // this combination cannot come from a post-split build: read it as the
      // pre-split choice (same rule the Hive adapter applies).
      final SettingsModel settings = SettingsModel.fromJson(<String, dynamic>{
        'service': 'shikimori',
        'metadataService': 'anilist',
      });

      expect(settings.metadataService, Service.shikimori);
    });

    test('a genuine post-split AniList metadata choice is preserved', () {
      final SettingsModel settings = SettingsModel.fromJson(<String, dynamic>{
        'service': 'anilist',
        'userService': 'anilist',
        'metadataService': 'anilist',
      });

      expect(settings.metadataService, Service.anilist);
    });

    test('a migrated settings object round-trips through toJson', () {
      final SettingsModel settings = SettingsModel.empty().copyWith(metadataService: Service.shikimori);
      final SettingsModel reloaded = SettingsModel.fromJson(settings.toJson());

      expect(reloaded.metadataService, Service.shikimori);
      expect(reloaded.userService, Service.anilist);
    });

    test('the JSON writer keeps the legacy service field mirrored to metadataService', () {
      final SettingsModel settings = SettingsModel.empty().copyWith(metadataService: Service.shikimori);

      final Map<String, dynamic> json = const SettingsConverter().toJson(settings);

      expect(json['service'], json['metadataService']);
      expect(json['service'], 'shikimori');
    });
  });

  group('SettingsModel.reconcileExtensionRepositories', () {
    test('swaps both dead mirrors for the live defaults', () {
      const SettingsModel old = SettingsModel(
        aniyomiExtensionsRepositories: <String>[config.aniyomiExtensionsLegacyRepositoryUrl],
        tachiyomiExtensionsRepositories: <String>[config.tachiyomiExtensionsLegacyRepositoryUrl],
      );

      final SettingsModel migrated = SettingsModel.reconcileExtensionRepositories(old);

      expect(migrated.aniyomiExtensionsRepositories, <String>[config.aniyomiExtensionsDefaultRepositoryUrl]);
      expect(migrated.tachiyomiExtensionsRepositories, <String>[config.tachiyomiExtensionsDefaultRepositoryUrl]);
    });

    test('keeps custom repositories and removes duplicates in order', () {
      const String customAnime = 'https://example.test/custom-anime/index.json';
      const String customManga = 'https://example.test/custom-manga/index.json';
      const SettingsModel old = SettingsModel(
        aniyomiExtensionsRepositories: <String>[
          config.aniyomiExtensionsLegacyRepositoryUrl,
          customAnime,
          config.aniyomiExtensionsDefaultRepositoryUrl,
          customAnime,
        ],
        tachiyomiExtensionsRepositories: <String>[
          customManga,
          config.tachiyomiExtensionsLegacyRepositoryUrl,
          config.tachiyomiExtensionsLegacyRepositoryUrl,
        ],
      );

      final SettingsModel migrated = SettingsModel.reconcileExtensionRepositories(old);

      expect(migrated.aniyomiExtensionsRepositories, <String>[
        config.aniyomiExtensionsDefaultRepositoryUrl,
        customAnime,
      ]);
      expect(migrated.tachiyomiExtensionsRepositories, <String>[
        customManga,
        config.tachiyomiExtensionsDefaultRepositoryUrl,
      ]);
    });

    test('leaves custom-only repository lists alone', () {
      const SettingsModel old = SettingsModel(
        aniyomiExtensionsRepositories: <String>['https://example.test/custom-anime/index.json'],
        tachiyomiExtensionsRepositories: <String>['https://example.test/custom-manga/index.json'],
      );

      final SettingsModel migrated = SettingsModel.reconcileExtensionRepositories(old);

      expect(identical(migrated, old), isTrue);
    });

    test('is idempotent', () {
      const SettingsModel old = SettingsModel(
        aniyomiExtensionsRepositories: <String>[
          config.aniyomiExtensionsLegacyRepositoryUrl,
          'https://example.test/custom/index.json',
        ],
        tachiyomiExtensionsRepositories: <String>[
          config.tachiyomiExtensionsLegacyRepositoryUrl,
          config.tachiyomiExtensionsLegacyRepositoryUrl,
        ],
      );

      final SettingsModel once = SettingsModel.reconcileExtensionRepositories(old);
      final SettingsModel twice = SettingsModel.reconcileExtensionRepositories(once);

      expect(twice.aniyomiExtensionsRepositories, once.aniyomiExtensionsRepositories);
      expect(twice.tachiyomiExtensionsRepositories, once.tachiyomiExtensionsRepositories);
      expect(identical(twice, once), isTrue);
    });

    test('empty and JSON defaults use the live repository URLs', () {
      final SettingsModel empty = SettingsModel.empty();
      final SettingsModel fromJson = SettingsModel.fromJson(<String, dynamic>{});

      expect(empty.aniyomiExtensionsRepositories, <String>[config.aniyomiExtensionsDefaultRepositoryUrl]);
      expect(empty.tachiyomiExtensionsRepositories, <String>[config.tachiyomiExtensionsDefaultRepositoryUrl]);
      expect(fromJson.aniyomiExtensionsRepositories, <String>[config.aniyomiExtensionsDefaultRepositoryUrl]);
      expect(fromJson.tachiyomiExtensionsRepositories, <String>[config.tachiyomiExtensionsDefaultRepositoryUrl]);
    });

    test('fromJson applies the repository migration too', () {
      final SettingsModel settings = SettingsModel.fromJson(<String, dynamic>{
        'aniyomiExtensionsRepositories': <String>[config.aniyomiExtensionsLegacyRepositoryUrl],
        'tachiyomiExtensionsRepositories': <String>[config.tachiyomiExtensionsLegacyRepositoryUrl],
      });

      expect(settings.aniyomiExtensionsRepositories, <String>[config.aniyomiExtensionsDefaultRepositoryUrl]);
      expect(settings.tachiyomiExtensionsRepositories, <String>[config.tachiyomiExtensionsDefaultRepositoryUrl]);
    });
  });
}
