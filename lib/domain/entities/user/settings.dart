import 'package:material_ui/material_ui.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:hive_ce/hive.dart';
import 'package:unyo/core/enums/episode_service.dart';
import 'package:unyo/core/enums/service.dart';
import 'package:unyo/core/enums/video_display_mode.dart';
import 'package:unyo/data/adapters/adapters_names.dart' as names;
import 'package:unyo/data/adapters/adapters_types.dart' as types;
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/data/adapters/type_adapters/color_adapter.dart';
import 'package:unyo/core/services/extensions/extension_repository_urls.dart';
import 'package:unyo/domain/entities/extension/extension.dart';

part 'settings.freezed.dart';

part 'settings.g.dart';

abstract class Settings {
  // Configurable
  final String language;
  final String mediaTitleLanguage;
  final String episodeTitleLanguage;

  /// Legacy single service knob. Only kept so pre-split Hive payloads stay
  /// readable; nothing reads it outside of the [SettingsModel.fromJson]
  /// migration. Use [userService] / [metadataService] instead.
  final Service service;

  /// Provider that owns account identity, lists, progress and score.
  final Service userService;

  /// Provider that owns presentation details (synopsis, covers, genres, ...).
  final Service metadataService;
  final EpisodeService episodeService;
  final List<String> aniyomiExtensionsRepositories;
  final List<String> tachiyomiExtensionsRepositories;
  final bool enableDiscordRichPresence;
  final bool automaticallySkipOpening;
  final bool automaticallySkipEnding;
  final int manualSkipTime;
  final bool autoPlayNextEpisode;
  final bool enableOpenSubtitlesIntegration;
  final bool enableNsfwContent;
  final Color themeColor;
  final bool useWallpaperAsThemeColor;
  /// How the video surface fills the player area (WP #114).
  final VideoDisplayMode videoDisplayMode;
  // Not configurable
  final List<Extension> installedAnimeExtensions;
  final List<Extension> installedMangaExtensions;
  final Map<String, Extension> mediaExtensionConfigs;

  const Settings({
    required this.service,
    required this.userService,
    required this.metadataService,
    required this.episodeService,
    required this.language,
    required this.mediaTitleLanguage,
    required this.episodeTitleLanguage,
    required this.aniyomiExtensionsRepositories,
    required this.tachiyomiExtensionsRepositories,
    required this.enableDiscordRichPresence,
    required this.automaticallySkipOpening,
    required this.automaticallySkipEnding,
    required this.manualSkipTime,
    required this.autoPlayNextEpisode,
    required this.enableOpenSubtitlesIntegration,
    required this.enableNsfwContent,
    required this.themeColor,
    required this.useWallpaperAsThemeColor,
    required this.videoDisplayMode,

    required this.installedAnimeExtensions,
    required this.installedMangaExtensions,
    required this.mediaExtensionConfigs,
  });
}

@freezed
@HiveType(typeId: types.settingsAdapterType, adapterName: names.settingsModelAdapterName)
abstract class SettingsModel with _$SettingsModel implements Settings {
  const factory SettingsModel({
    @HiveField(0) @Default('en') String language,
    /// Deprecated legacy knob (pre user/metadata split). Read only by the
    /// [SettingsModel.fromJson] migration below.
    @HiveField(1) @Default(Service.anilist) Service service,
    @HiveField(2) @Default(EpisodeService.anizip) EpisodeService episodeService,
    @HiveField(3) @ExtensionConverter() @Default([]) List<Extension> installedAnimeExtensions,
    @HiveField(4) @ExtensionConverter() @Default([]) List<Extension> installedMangaExtensions,
    @HiveField(7) @ExtensionConverter() @Default({}) Map<String, Extension> mediaExtensionConfigs,
    @HiveField(8) @Default('userPreferred') String mediaTitleLanguage,
    @HiveField(9) @Default('en') String episodeTitleLanguage,
    @HiveField(10) @Default(true) bool enableDiscordRichPresence,
    @HiveField(11) @Default(false) bool automaticallySkipOpening,
    @HiveField(12) @Default(false) bool automaticallySkipEnding,
    @HiveField(13) @Default(85) int manualSkipTime,
    @HiveField(14) @Default(false) bool autoPlayNextEpisode,
    @HiveField(15) @Default(false) bool enableOpenSubtitlesIntegration,
    @HiveField(16) @Default(false) bool enableNsfwContent,
    @HiveField(17) @ColorConverter() @Default(Color(0xFF2196F3)) Color themeColor,
    @HiveField(18) @Default(true) bool useWallpaperAsThemeColor,
    @HiveField(19) @Default([config.aniyomiExtensionsDefaultRepositoryUrl]) List<String> aniyomiExtensionsRepositories,
    @HiveField(20) @Default([config.tachiyomiExtensionsDefaultRepositoryUrl]) List<String> tachiyomiExtensionsRepositories,
    @HiveField(21) @Default(Service.anilist) Service userService,
    @HiveField(22) @Default(Service.anilist) Service metadataService,
    @HiveField(23) @Default(VideoDisplayMode.fit) VideoDisplayMode videoDisplayMode,
  }) = _SettingsModel;

  factory SettingsModel.empty() =>
      migrateLanguage(const SettingsModel());

  /// Pre-split installs only carry [service]; that value was always the media
  /// metadata provider, so it migrates into [metadataService] and
  /// [userService] keeps its AniList default. Key presence — not the value —
  /// decides whether this install was ever migrated.
  factory SettingsModel.fromJson(Map<String, dynamic> json) =>
      reconcileExtensionRepositories(
        migrateLanguage(reconcileLegacyService(_$SettingsModelFromJson(_migrateLegacyServiceKeys(json)))),
      );

  static Map<String, dynamic> _migrateLegacyServiceKeys(Map<String, dynamic> json) {    if (json.containsKey('metadataService') || !json.containsKey('service') || json['service'] == null) {
      return json;
    }
    return <String, dynamic>{...json, 'metadataService': json['service']};
  }

  /// Read-time rule for the UI language (WP #124 decision 3): installs written
  /// before the 29-locale rollout stored the bare code `en`, which is not a
  /// valid `Settings.language` value any more. `en` becomes `en_GB`; every
  /// other value — including the "follow the OS" sentinel `''` — is left alone.
  ///
  /// Applied on both read paths ([SettingsModel.fromJson] and the Hive
  /// [SettingsModelMigrationAdapter]) and by [SettingsModel.empty], so no stale
  /// `en` reaches `context.setLocale` or `DateFormat`.
  static SettingsModel migrateLanguage(SettingsModel settings) {
    if (settings.language != 'en') return settings;
    return settings.copyWith(language: 'en_GB');
  }

  /// Read-time rule shared by the JSON entry point and the Hive adapter:
  /// pre-split rows stored the old `service` knob and no `metadataService`, so
  /// they deserialise with the `anilist` default even though the user had
  /// picked another provider. Every write mirrors [metadataService] into
  /// [service], which makes this rule unambiguous: an `anilist`
  /// [metadataService] next to a non-AniList [service] can only be pre-split
  /// data.
  static SettingsModel reconcileLegacyService(SettingsModel settings) {
    if (settings.metadataService != Service.anilist) return settings;
    if (settings.service == Service.anilist) return settings;
    return settings.copyWith(metadataService: settings.service);
  }

  /// Read-time rule for the account provider (WP #123): the account record that
  /// owns these settings — which user box and model it was read from — is the
  /// source of truth for [userService], not the persisted value. Rows written
  /// before the field existed (or before a provider existed) carry the AniList
  /// default even when the account is Shikimori-backed.
  static SettingsModel reconcileUserService(SettingsModel settings, Service provider) {
    if (settings.userService == provider) return settings;
    return settings.copyWith(userService: provider);
  }

  /// Read-time rule for the removed extension mirrors: stored settings still
  /// point at the two deleted Gitea repositories (which answer HTTP 200 with a
  /// login page). Each legacy URL is swapped for its live replacement, and
  /// duplicate URLs are dropped while the first occurrence order is kept.
  /// Every other URL is left alone, and running it twice is a no-op.
  static SettingsModel reconcileExtensionRepositories(SettingsModel settings) {
    final List<String> aniyomi = _reconcileExtensionRepositoryList(
      settings.aniyomiExtensionsRepositories,
    );
    final List<String> tachiyomi = _reconcileExtensionRepositoryList(
      settings.tachiyomiExtensionsRepositories,
    );
    if (_sameStringList(aniyomi, settings.aniyomiExtensionsRepositories) &&
        _sameStringList(tachiyomi, settings.tachiyomiExtensionsRepositories)) {
      return settings;
    }
    return settings.copyWith(
      aniyomiExtensionsRepositories: aniyomi,
      tachiyomiExtensionsRepositories: tachiyomi,
    );
  }

  static List<String> _reconcileExtensionRepositoryList(List<String> urls) {
    final List<String> reconciled = <String>[];
    final Set<String> seen = <String>{};
    for (final String url in urls) {
      final String replaced = ExtensionRepositoryUrls.replaceLegacy(url);
      if (seen.add(replaced)) reconciled.add(replaced);
    }
    return reconciled;
  }

  static bool _sameStringList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Keeps the legacy `service` field a mirror of [metadataService] on every
  /// write, so [reconcileLegacyService] never has to guess between a genuine
  /// post-split AniList choice and stale pre-split data.
  static SettingsModel mirrorLegacyService(SettingsModel settings) =>
      settings.service == settings.metadataService ? settings : settings.copyWith(service: settings.metadataService);

  /// Freezed generates `toJson()` for this class, so the legacy mirror lives in
  /// [SettingsConverter] — the only place settings are serialised.
  @override
  Map<String, dynamic> toJson() => _$SettingsModelToJson(this as _SettingsModel);
}

class SettingsConverter implements JsonConverter<Settings, Map<String, dynamic>> {
  const SettingsConverter();

  @override
  Settings fromJson(Map<String, dynamic> json) => SettingsModel.fromJson(json);

  @override
  Map<String, dynamic> toJson(Settings object) =>
      SettingsModel.mirrorLegacyService(object as SettingsModel).toJson();
}
