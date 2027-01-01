import 'dart:async';

import 'package:hive_ce/hive.dart';
import 'package:unyo_lib/aniyomi_bridge.dart';
import 'package:unyo_lib/jmodels/jpage.dart';
import 'package:unyo_lib/jmodels/jsanime.dart';
import 'package:unyo_lib/jmodels/jschapter.dart';
import 'package:unyo_lib/jmodels/jsepisode.dart';
import 'package:unyo_lib/jmodels/jsmanga.dart';
import 'package:unyo_lib/jmodels/jvideo.dart';
import 'package:logger/logger.dart';
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/extension_type.dart';
import 'package:unyo/core/notification/reload/reload_notifier.dart';
import 'package:unyo/core/notification/reload/reload_type.dart';
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/extensions/extension_identity.dart';
import 'package:unyo/core/services/extensions/extension_repository_urls.dart';
import 'package:unyo/data/repositories/extension_index_parser.dart';
import 'package:unyo/domain/entities/extension/extension.dart';
import 'package:unyo/domain/entities/extension/preference_item.dart';
import 'package:unyo/domain/entities/user/user.dart';
import 'package:unyo/domain/repositories/extension_repository.dart';
import 'package:unyo_lib/jmodels/jpreferenceitem.dart';
import 'package:jni/jni.dart' as jni;

class ExtensionRepositoryAniyomi implements ExtensionRepository {
  // Services
  final Logger _logger = sl<Logger>();
  final HttpService _httpService = sl<HttpService>();
  final AniyomiBridge _aniyomiBridge = sl<AniyomiBridge>();
  late final ExtensionIndexParser _indexParser;
  final ReloadNotifier? _reloadNotifier;
  // Boxes
  late Box<Extension> _aniyomiExtensionsBox;
  // Notifiers
  final UserNotifier _loggedUserNotifier;
  late StreamSubscription<User> _loggedUserSubscription;
  // Startup relink runs once per type, even if the bridge-ready retry fires.
  bool _relinkedAnimeExtensions = false;
  bool _relinkedMangaExtensions = false;

  ExtensionRepositoryAniyomi(
    this._loggedUserNotifier, {
    ExtensionIndexParser? indexParser,
    ReloadNotifier? reloadNotifier,
  }) : _reloadNotifier =
           reloadNotifier ?? (sl.isRegistered<ReloadNotifier>() ? sl<ReloadNotifier>() : null) {
    _indexParser = indexParser ?? ExtensionIndexParser(_httpService, _logger);
    _init();
  }

  Future<void> _init() async {
    _loggedUserSubscription = _loggedUserNotifier.userStream.listen((loggedUser) async {
        await _closeLoggedUserSubscription();
        _loadInstalledAnimeExtensions(loggedUser);
        _loadInstalledMangaExtensions(loggedUser);
    });
  }

  Future<Set<Extension>> _fetchAllAnimeExtensions(User user) {
    return _fetchAllExtensions(user.settings.aniyomiExtensionsRepositories, ExtensionType.ANIYOMI);
  }

  Future<Set<Extension>> _fetchAllMangaExtensions(User user) {
    return _fetchAllExtensions(user.settings.tachiyomiExtensionsRepositories, ExtensionType.TACHIYOMI);
  }

  Future<Set<Extension>> _fetchAllExtensions(List<String> repositoryUrls, String type) async {
    final Set<Extension> allExtensions = <Extension>{};
    final List<String> failures = <String>[];
    for (final String repoUrl in repositoryUrls) {
      try {
        final Set<Extension> repositoryExtensions = await _indexParser.fetchIndex(
          repoUrl,
          type: type,
        );
        allExtensions.addAll(repositoryExtensions);
      } catch (e, stackTrace) {
        failures.add('$repoUrl: $e');
        _logger.w("Failed to fetch $type extensions from $repoUrl: $e", stackTrace: stackTrace);
      }
    }
    if (repositoryUrls.isNotEmpty && failures.length == repositoryUrls.length) {
      throw Exception(
        'Failed to fetch extensions from every configured $type repository: ${failures.join('; ')}',
      );
    }
    return allExtensions;
  }

  @override
  Future<Set<Extension>> getAvailableAnimeExtensions(User user) async {
    _logger.d("Fetching available anime extensions for AniyomiBridge.");
    final allExtensions = await _fetchAllAnimeExtensions(user);
    final installedPkgs = (await getInstalledAnimeExtensions(user)).map((e) => e.pkg).toSet();
    return allExtensions.where((e) => !installedPkgs.contains(e.pkg)).toSet();
  }

  @override
  Future<Set<Extension>> getAvailableMangaExtensions(User user) async {
    _logger.i("Fetching available manga extensions for AniyomiBridge.");
    final allExtensions = await _fetchAllMangaExtensions(user);
    final installedPkgs = (await getInstalledMangaExtensions(user)).map((e) => e.pkg).toSet();
    return allExtensions.where((e) => !installedPkgs.contains(e.pkg)).toSet();
  }

  @override
  Future<Map<String, Extension>> getAnimeExtensionUpdates(User user) async {
    _logger.d("Checking for anime extension updates.");
    final allAvailable = await _fetchAllAnimeExtensions(user);
    final installed = await getInstalledAnimeExtensions(user);
    return _computeUpdates(allAvailable, installed);
  }

  @override
  Future<Map<String, Extension>> getMangaExtensionUpdates(User user) async {
    _logger.d("Checking for manga extension updates.");
    final allAvailable = await _fetchAllMangaExtensions(user);
    final installed = await getInstalledMangaExtensions(user);
    return _computeUpdates(allAvailable, installed);
  }

  Map<String, Extension> _computeUpdates(Set<Extension> allAvailable, Set<Extension> installed) {
    final Map<String, Extension> updates = {};
    for (final ext in installed) {
      // Only look for updates from the SAME repository the extension was installed from
      Extension? latest;
      for (final avail in allAvailable) {
        if (avail.pkg == ext.pkg && avail.repositoryUrl == ext.repositoryUrl) {
          if (latest == null || ExtensionIdentity.compareVersions(avail.version, latest.version) > 0) {
            latest = avail;
          }
        }
      }
      if (latest != null && ExtensionIdentity.compareVersions(latest.version, ext.version) > 0) {
        updates[ext.pkg] = latest;
      }
    }
    return updates;
  }

  @override
  Future<Set<Extension>> getInstalledAnimeExtensions(User user) {
    return _readInstalledExtensions(ExtensionType.ANIYOMI);
  }

  @override
  Future<Set<Extension>> getInstalledMangaExtensions(User user) {
    return _readInstalledExtensions(ExtensionType.TACHIYOMI);
  }

  Future<Set<Extension>> _readInstalledExtensions(String type) async {
    _aniyomiExtensionsBox = await Hive.openBox<Extension>('aniyomiExtensions');
    final Map<dynamic, Extension> rows = _aniyomiExtensionsBox.toMap();
    final Map<String, List<MapEntry<dynamic, Extension>>> byPackage =
        <String, List<MapEntry<dynamic, Extension>>>{};
    for (final MapEntry<dynamic, Extension> entry in rows.entries) {
      if (entry.value.type != type) continue;
      byPackage.putIfAbsent(entry.value.pkg, () => <MapEntry<dynamic, Extension>>[]).add(entry);
    }
    final Set<Extension> installed = <Extension>{};
    for (final List<MapEntry<dynamic, Extension>> packageRows in byPackage.values) {
      if (packageRows.length == 1) {
        installed.add(packageRows.single.value);
        continue;
      }
      final Extension best = _selectBestExtension(
        packageRows.map((MapEntry<dynamic, Extension> entry) => entry.value),
      );
      final String keepKey = ExtensionIdentity.rowKey(best);
      await _aniyomiExtensionsBox.put(keepKey, best);
      for (final MapEntry<dynamic, Extension> entry in packageRows) {
        if (entry.key != keepKey) {
          await _aniyomiExtensionsBox.delete(entry.key);
        }
      }
      installed.add(best);
    }
    return installed;
  }

  @override
  Future<void> addExtension(Extension extension) async {
    _aniyomiExtensionsBox = await Hive.openBox<Extension>('aniyomiExtensions');
    if (extension.type == ExtensionType.ANIYOMI) {
      await _aniyomiBridge.loadAnimeExtension(extension.apk, extension.pkg);
    } else if (extension.type == ExtensionType.TACHIYOMI) {
      await _aniyomiBridge.loadMangaExtension(extension.apk, extension.pkg);
    } else {
      _logger.w("Unknown extension type: ${extension.type}");
      throw Exception("Unknown extension type: ${extension.type}");
    }
    await _storeHighestVersionRow(extension);
  }

  @override
  Future<void> removeExtension(Extension extension) async {
    _aniyomiExtensionsBox = await Hive.openBox<Extension>('aniyomiExtensions');
    await _deleteRowsForPackage(extension.type, extension.pkg);
    if (extension.type == ExtensionType.ANIYOMI) {
      await _aniyomiBridge.unloadAnimeExtension(extension.pkg);
    } else if (extension.type == ExtensionType.TACHIYOMI) {
      await _aniyomiBridge.unloadMangaExtension(extension.pkg);
    } else {
      _logger.w("Unknown extension type: ${extension.type}");
      throw Exception("Unknown extension type: ${extension.type}");
    }
  }

  @override
  Future<void> updateExtension(Extension oldExtension, Extension newExtension) async {
    _logger.i("Updating extension ${oldExtension.pkg} from ${oldExtension.version} to ${newExtension.version}");
    // Load the new version before touching the old row. Do not unload the old
    // package afterwards: core tracks loaded jars by package name and unload
    // would delete the freshly downloaded jar.
    await addExtension(newExtension);
  }

  /// Writes [extension] under its type+package key before removing every other
  /// row for the same package (including legacy name-version keys), keeping the
  /// highest version if several rows already exist. Rows of other packages are
  /// never touched.
  Future<void> _storeHighestVersionRow(Extension extension) async {
    final List<MapEntry<dynamic, Extension>> packageRows = _rowsForPackage(
      extension.type,
      extension.pkg,
    );
    final List<Extension> candidates = <Extension>[
      extension,
      ...packageRows.map((MapEntry<dynamic, Extension> entry) => entry.value),
    ];
    final Extension best = _selectBestExtension(candidates);
    final String keepKey = ExtensionIdentity.rowKey(best);
    await _aniyomiExtensionsBox.put(keepKey, best);
    for (final MapEntry<dynamic, Extension> entry in packageRows) {
      if (entry.key != keepKey) {
        await _aniyomiExtensionsBox.delete(entry.key);
      }
    }
    if (keepKey != ExtensionIdentity.rowKey(extension) && extension.version != best.version) {
      _logger.w(
        "Kept installed ${best.name} (${best.pkg}) version ${best.version} over ${extension.version}",
      );
    }
  }

  List<MapEntry<dynamic, Extension>> _rowsForPackage(String type, String pkg) {
    final Map<dynamic, Extension> rows = _aniyomiExtensionsBox.toMap();
    return rows.entries
        .where(
          (MapEntry<dynamic, Extension> entry) =>
              ExtensionIdentity.matchesTypeAndPackage(entry.value, type, pkg),
        )
        .toList();
  }

  Future<void> _deleteRowsForPackage(String type, String pkg) async {
    for (final MapEntry<dynamic, Extension> entry in _rowsForPackage(type, pkg)) {
      await _aniyomiExtensionsBox.delete(entry.key);
    }
  }

  bool _isDeadMirrorExtension(Extension extension) {
    return ExtensionRepositoryUrls.isDeadMirror(extension.repositoryUrl) ||
        ExtensionRepositoryUrls.isDeadMirror(extension.apk);
  }

  /// A live row or index entry always beats a dead-mirror row; versions only
  /// decide among live rows, or among dead rows when no live one exists.
  Extension _selectBestExtension(Iterable<Extension> candidates) {
    final List<Extension> all = candidates.toList();
    final List<Extension> live = all.where((Extension e) => !_isDeadMirrorExtension(e)).toList();
    final List<Extension> pool = live.isNotEmpty ? live : all;
    return ExtensionIdentity.highestVersion(pool);
  }

  /// Re-reads the box before a deferred load: an extension uninstalled or
  /// changed while an earlier load/fetch was in flight must not be loaded.
  bool _isRowStillCurrent(Extension extension) {
    final Map<dynamic, Extension> rows = _aniyomiExtensionsBox.toMap();
    return rows.values.any(
      (Extension row) =>
          row == extension && ExtensionIdentity.matchesTypeAndPackage(row, extension.type, extension.pkg),
    );
  }

  @override
  Future<List<PreferenceItem>> getExtensionPreferences(String pkg) async {
    _logger.d("Fetching preferences for extension $pkg");
    final List<JPreferenceItem> jPrefs = await _aniyomiBridge.getAnimePreferences(pkg);
    return jPrefs.map((jp) {
      final type = jp.type$1?.toDartString() ?? 'Preference';
      final dartValue = _castPreferenceValue(type, jp.value, jp.key?.toDartString() ?? '');

      return PreferenceItem(
        key: jp.key?.toDartString() ?? '',
        title: jp.title?.toDartString() ?? '',
        type: type,
        value: dartValue,
        summary: jp.summary?.toDartString(),
        entries: _toStringList(jp.entries),
        entryValues: _toStringList(jp.entryValues),
      );
    }).toList();
  }

  @override
  Future<void> setExtensionPreferences(String pkg, Map<String, dynamic> values) async {
    _logger.d("Saving preferences for extension $pkg");
    await _aniyomiBridge.setAnimePreferences(pkg, values);
  }

  dynamic _castPreferenceValue(String type, jni.JObject? jValue, String key) {
    if (jValue == null) return null;
    try {
      switch (type) {
        case 'SwitchPreferenceCompat':
          final jBool = jValue.as<jni.JBoolean>(jni.JBoolean.type);
          return jBool.booleanValue();
        case 'ListPreference':
        case 'EditTextPreference':
          final jStr = jValue.as<jni.JString>(jni.JString.type);
          return jStr.toDartString();
        case 'MultiSelectListPreference':
          final jSet = jValue.as<jni.JSet<jni.JString?>>(
            jni.JSet.type(jni.JString.nullableType),
          );
          final iter = jSet.iterator;
          final setValues = <String>{};
          while (iter.moveNext()) {
            final str = iter.current?.toDartString();
            if (str != null) setValues.add(str);
          }
          return setValues;
      }
    } catch (e, stackTrace) {
      _logger.w("Failed to cast preference value for $key: $e", stackTrace: stackTrace);
    }
    return null;
  }

  List<String>? _toStringList(List<jni.JString?>? jList) {
    if (jList == null) return null;
    final result = <String>[];
    for (final e in jList) {
      final str = e?.toDartString();
      if (str != null) result.add(str);
    }
    return result.isEmpty ? null : result;
  }

  Future<List<JSAnime>> getAnimeSearchResults(String query, Extension extension) async {
    return _aniyomiBridge.getAnimeSearchResults(query, 1, extension.pkg);
  }

  Future<List<JSEpisode>> getAnimeEpisodeList(JSAnime anime, Extension extension) async {
    return _aniyomiBridge.getEpisodeList(anime, extension.pkg);
  }

  Future<List<JVideo>> getAnimeVideoList(JSEpisode episode, Extension extension) async {
    return _aniyomiBridge.getVideoList(episode, extension.pkg);
  }

  Future<List<JSManga>> getMangaSearchResults(String query, Extension extension) async {
    return _aniyomiBridge.getMangaSearchResults(query, 1, extension.pkg);
  }

  Future<List<JSChapter>> getMangaChapterList(JSManga manga, Extension extension) async {
    return _aniyomiBridge.getChapterList(manga, extension.pkg);
  }

  Future<List<JPage>> getMangaPageList(JSChapter chapter, Extension extension) async {
    return _aniyomiBridge.getPageList(chapter, extension.pkg);
  }

  Future<void> _loadInstalledAnimeExtensions(User loggedUser) async {
    final Set<Extension> installedExtensions = await getInstalledAnimeExtensions(loggedUser);
    if (!_aniyomiBridge.isReady()) {
      Timer(const Duration(milliseconds: 500), () {
        _loadInstalledAnimeExtensions(loggedUser);
      });
      return;
    }
    for (final Extension extension in installedExtensions) {
      if (!_isRowStillCurrent(extension)) continue;
      try {
        await _aniyomiBridge.loadAnimeExtension(extension.apk, extension.pkg);
      } catch (e, stackTrace) {
        _logger.w(
          "Failed to load installed anime extension ${extension.name} (${extension.pkg}): $e",
          stackTrace: stackTrace,
        );
      }
    }
    _scheduleRelinkInBackground(loggedUser, ExtensionType.ANIYOMI);
  }

  Future<void> _loadInstalledMangaExtensions(User loggedUser) async {
    final Set<Extension> installedExtensions = await getInstalledMangaExtensions(loggedUser);
    if (!_aniyomiBridge.isReady()) {
      Timer(const Duration(milliseconds: 500), () {
        _loadInstalledMangaExtensions(loggedUser);
      });
      return;
    }
    for (final Extension extension in installedExtensions) {
      if (!_isRowStillCurrent(extension)) continue;
      try {
        await _aniyomiBridge.loadMangaExtension(extension.apk, extension.pkg);
      } catch (e, stackTrace) {
        _logger.w(
          "Failed to load installed manga extension ${extension.name} (${extension.pkg}): $e",
          stackTrace: stackTrace,
        );
      }
    }
    _scheduleRelinkInBackground(loggedUser, ExtensionType.TACHIYOMI);
  }

  void _scheduleRelinkInBackground(User loggedUser, String type) {
    if (type == ExtensionType.ANIYOMI) {
      if (_relinkedAnimeExtensions) return;
      _relinkedAnimeExtensions = true;
    } else if (type == ExtensionType.TACHIYOMI) {
      if (_relinkedMangaExtensions) return;
      _relinkedMangaExtensions = true;
    } else {
      return;
    }
    unawaited(_relinkDeadInstalledExtensions(loggedUser, type));
  }

  /// Background migration for rows still pointing at the removed Gitea mirrors.
  /// Existing rows were already loaded by the startup path; here each matching
  /// row is replaced by the current entry for the same package from the
  /// replacement index for [type], then the replacement is loaded. Missing
  /// packages, an offline index and rows removed/changed during the fetch leave
  /// the current box contents untouched.
  Future<void> _relinkDeadInstalledExtensions(User loggedUser, String type) async {
    try {
      _aniyomiExtensionsBox = await Hive.openBox<Extension>('aniyomiExtensions');
      final Map<dynamic, Extension> snapshot = _aniyomiExtensionsBox.toMap();
      final List<MapEntry<dynamic, Extension>> deadRows = snapshot.entries.where((entry) {
        final Extension extension = entry.value;
        return extension.type == type &&
            (ExtensionRepositoryUrls.isDeadMirror(extension.repositoryUrl) ||
                ExtensionRepositoryUrls.isDeadMirror(extension.apk));
      }).toList();
      if (deadRows.isEmpty) return;
      final String indexUrl = type == ExtensionType.ANIYOMI
          ? config.aniyomiExtensionsDefaultRepositoryUrl
          : config.tachiyomiExtensionsDefaultRepositoryUrl;
      final Set<Extension> currentEntries;
      try {
        currentEntries = await _indexParser.fetchIndex(indexUrl, type: type);
      } catch (e, stackTrace) {
        _logger.w(
          "Failed to relink installed $type extensions from $indexUrl: $e",
          stackTrace: stackTrace,
        );
        return;
      }
      final Map<String, Extension> byPackage = <String, Extension>{
        for (final Extension extension in ExtensionIdentity.dedupeByPackage(currentEntries))
          extension.pkg: extension,
      };
      final Map<String, List<MapEntry<dynamic, Extension>>> deadByPackage =
          <String, List<MapEntry<dynamic, Extension>>>{};
      for (final MapEntry<dynamic, Extension> entry in deadRows) {
        deadByPackage.putIfAbsent(entry.value.pkg, () => <MapEntry<dynamic, Extension>>[]).add(entry);
      }
      bool changed = false;
      final Map<String, Extension> replacementsToLoad = <String, Extension>{};
      for (final MapEntry<String, List<MapEntry<dynamic, Extension>>> group in deadByPackage.entries) {
        final List<MapEntry<dynamic, Extension>> stillDeadRows = <MapEntry<dynamic, Extension>>[];
        for (final MapEntry<dynamic, Extension> entry in group.value) {
          final Extension? current = _aniyomiExtensionsBox.containsKey(entry.key)
              ? _aniyomiExtensionsBox.get(entry.key)
              : null;
          if (current == null || current != entry.value) {
            // Removed or changed while the index was in flight: skip so an
            // uninstall during the fetch stays uninstalled.
            continue;
          }
          stillDeadRows.add(entry);
        }
        if (stillDeadRows.isEmpty) continue;
        final Extension? replacement = byPackage[group.key];
        if (replacement == null) {
          _logger.w(
            "Installed $type extension ${stillDeadRows.first.value.name} (${group.key}) points at a dead repository and is not in $indexUrl; leaving it untouched",
          );
          continue;
        }
        final List<MapEntry<dynamic, Extension>> currentPackageRows = _rowsForPackage(type, group.key);
        final Extension best = _selectBestExtension(<Extension>[
          replacement,
          ...currentPackageRows.map((MapEntry<dynamic, Extension> entry) => entry.value),
        ]);
        final String keepKey = ExtensionIdentity.rowKey(best);
        await _aniyomiExtensionsBox.put(keepKey, best);
        for (final MapEntry<dynamic, Extension> entry in currentPackageRows) {
          if (entry.key != keepKey) {
            await _aniyomiExtensionsBox.delete(entry.key);
            changed = true;
          }
        }
        if (keepKey != stillDeadRows.first.key || best != stillDeadRows.first.value) {
          changed = true;
        }
        replacementsToLoad[keepKey] = best;
      }
      if (!changed) return;
      _reloadNotifier?.emitReload(ReloadType.installedExtensionsChanged);
      for (final Extension replacement in replacementsToLoad.values) {
        if (!_isRowStillCurrent(replacement)) continue;
        if (!_aniyomiBridge.isReady()) continue;
        try {
          if (type == ExtensionType.ANIYOMI) {
            await _aniyomiBridge.loadAnimeExtension(replacement.apk, replacement.pkg);
          } else {
            await _aniyomiBridge.loadMangaExtension(replacement.apk, replacement.pkg);
          }
        } catch (e, stackTrace) {
          _logger.w(
            "Failed to load relinked $type extension ${replacement.name} (${replacement.pkg}): $e",
            stackTrace: stackTrace,
          );
        }
      }
    } catch (e, stackTrace) {
      _logger.w("Failed to relink installed $type extensions: $e", stackTrace: stackTrace);
    }
  }

  Future<void> _closeLoggedUserSubscription() async {
    await _loggedUserSubscription.cancel();
  }
}
