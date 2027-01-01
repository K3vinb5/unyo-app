import 'dart:async';
import 'dart:math';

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
import 'package:unyo/core/notification/user_notifier.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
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
  // Boxes
  late Box<Extension> _aniyomiExtensionsBox;
  // Notifiers
  final UserNotifier _loggedUserNotifier;
  late StreamSubscription<User> _loggedUserSubscription;
  // Startup relink runs once per type, even if the bridge-ready retry fires.
  bool _relinkedAnimeExtensions = false;
  bool _relinkedMangaExtensions = false;

  ExtensionRepositoryAniyomi(this._loggedUserNotifier, {ExtensionIndexParser? indexParser}) {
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
          if (latest == null || _compareVersions(avail.version, latest.version) > 0) {
            latest = avail;
          }
        }
      }
      if (latest != null && _compareVersions(latest.version, ext.version) > 0) {
        updates[ext.pkg] = latest;
      }
    }
    return updates;
  }

  @override
  Future<Set<Extension>> getInstalledAnimeExtensions(User user) async {
    _aniyomiExtensionsBox = await Hive.openBox<Extension>('aniyomiExtensions');
    return _aniyomiExtensionsBox.values.where((extension) => extension.type == ExtensionType.ANIYOMI).toSet();
  }

  @override
  Future<Set<Extension>> getInstalledMangaExtensions(User user) async {
    _aniyomiExtensionsBox = await Hive.openBox<Extension>('aniyomiExtensions');
    return _aniyomiExtensionsBox.values
        .where((extension) => extension.type == ExtensionType.TACHIYOMI)
        .toSet();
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
    await _aniyomiExtensionsBox.put('${extension.name}-${extension.version}', extension);
  }

  @override
  Future<void> removeExtension(Extension extension) async {
    _aniyomiExtensionsBox = await Hive.openBox<Extension>('aniyomiExtensions');
    await _aniyomiExtensionsBox.delete('${extension.name}-${extension.version}');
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
    _aniyomiExtensionsBox = await Hive.openBox<Extension>('aniyomiExtensions');
    final String oldKey = '${oldExtension.name}-${oldExtension.version}';
    final String newKey = '${newExtension.name}-${newExtension.version}';
    if (oldKey != newKey) {
      await _aniyomiExtensionsBox.delete(oldKey);
    }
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

  int _compareVersions(String a, String b) {
    final pa = a.split('.').map(int.tryParse).map((v) => v ?? 0).toList();
    final pb = b.split('.').map(int.tryParse).map((v) => v ?? 0).toList();
    for (int i = 0; i < max(pa.length, pb.length); i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  Future<void> _loadInstalledAnimeExtensions(User loggedUser) async {
    if (!_relinkedAnimeExtensions) {
      _relinkedAnimeExtensions = true;
      await _relinkDeadInstalledExtensions(loggedUser, ExtensionType.ANIYOMI);
    }
    final Set<Extension> installedExtensions = await getInstalledAnimeExtensions(loggedUser);
    if (!_aniyomiBridge.isReady()) {
      Timer(const Duration(milliseconds: 500), () {
        _loadInstalledAnimeExtensions(loggedUser);
      });
      return;
    }
    for (final Extension extension in installedExtensions) {
      try {
        await _aniyomiBridge.loadAnimeExtension(extension.apk, extension.pkg);
      } catch (e, stackTrace) {
        _logger.w(
          "Failed to load installed anime extension ${extension.name} (${extension.pkg}): $e",
          stackTrace: stackTrace,
        );
      }
    }
  }

  Future<void> _loadInstalledMangaExtensions(User loggedUser) async {
    if (!_relinkedMangaExtensions) {
      _relinkedMangaExtensions = true;
      await _relinkDeadInstalledExtensions(loggedUser, ExtensionType.TACHIYOMI);
    }
    final Set<Extension> installedExtensions = await getInstalledMangaExtensions(loggedUser);
    if (!_aniyomiBridge.isReady()) {
      Timer(const Duration(milliseconds: 500), () {
        _loadInstalledMangaExtensions(loggedUser);
      });
      return;
    }
    for (final Extension extension in installedExtensions) {
      try {
        await _aniyomiBridge.loadMangaExtension(extension.apk, extension.pkg);
      } catch (e, stackTrace) {
        _logger.w(
          "Failed to load installed manga extension ${extension.name} (${extension.pkg}): $e",
          stackTrace: stackTrace,
        );
      }
    }
  }

  /// Startup migration for rows still pointing at the removed Gitea mirrors.
  /// Each matching row is replaced by the current entry for the same package
  /// from the replacement index for [type]. Missing packages or an offline
  /// index leave the row untouched; no row may block startup or its siblings.
  Future<void> _relinkDeadInstalledExtensions(User loggedUser, String type) async {
    try {
      _aniyomiExtensionsBox = await Hive.openBox<Extension>('aniyomiExtensions');
      final Map<dynamic, Extension> rows = _aniyomiExtensionsBox.toMap();
      final List<MapEntry<dynamic, Extension>> deadRows = rows.entries.where((entry) {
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
        for (final Extension extension in currentEntries) extension.pkg: extension,
      };
      for (final MapEntry<dynamic, Extension> entry in deadRows) {
        final Extension oldExtension = entry.value;
        final Extension? replacement = byPackage[oldExtension.pkg];
        if (replacement == null) {
          _logger.w(
            "Installed $type extension ${oldExtension.name} (${oldExtension.pkg}) points at a dead repository and is not in $indexUrl; leaving it untouched",
          );
          continue;
        }
        final String newKey = '${replacement.name}-${replacement.version}';
        await _aniyomiExtensionsBox.put(newKey, replacement);
        if (entry.key != newKey) {
          await _aniyomiExtensionsBox.delete(entry.key);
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
