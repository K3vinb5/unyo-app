import 'package:logger/logger.dart';
import 'package:unyo/core/services/api/http/api_response.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/domain/entities/extension/extension.dart';

/// Thrown when a repository index cannot be decoded or is neither the v1 nor
/// the v2 index shape. The message always names the repository URL.
class ExtensionIndexException implements Exception {
  final String repositoryUrl;
  final String message;

  const ExtensionIndexException(this.repositoryUrl, this.message);

  @override
  String toString() => message;
}

/// Fetches and parses an extension repository index.
///
/// Two shapes are supported and detected by content, never by file name:
///
/// - v1: a JSON array (wrapped by [HttpService] as `{'list': [...]}`), with
///   `apk/` and `icon/` folders beside the index file.
/// - v2: an object with `extensionList.extensions`, where every entry carries
///   `packageName`, `resources` (`apkUrl`, `iconUrl`, optional `jarUrl`),
///   `versionName`, `contentWarning` and `sources`.
class ExtensionIndexParser {
  final HttpService _httpService;
  final Logger _logger;

  ExtensionIndexParser(this._httpService, this._logger);

  Future<Set<Extension>> fetchIndex(String repoUrl, {required String type}) async {
    try {
      final ApiResponse<Map<String, dynamic>> response = await _httpService.get<Map<String, dynamic>>(
        repoUrl,
        fromJson: (Map<String, dynamic> json) => json,
      );
      return parseIndex(response.data, repoUrl: repoUrl, type: type);
    } on ExtensionIndexException {
      rethrow;
    } catch (e, stackTrace) {
      _logger.w("Failed to fetch extension index from $repoUrl: $e", stackTrace: stackTrace);
      throw ExtensionIndexException(repoUrl, 'Failed to fetch extension index from $repoUrl: $e');
    }
  }

  Set<Extension> parseIndex(
    Object? decoded, {
    required String repoUrl,
    required String type,
  }) {
    if (decoded is List<dynamic>) {
      return _parseV1List(decoded, repoUrl: repoUrl, type: type);
    }
    if (decoded is Map<String, dynamic>) {
      final Object? extensionList = decoded['extensionList'];
      if (extensionList is Map<String, dynamic>) {
        final Object? rawExtensions = extensionList['extensions'];
        if (rawExtensions is List<dynamic>) {
          return _parseV2List(rawExtensions, repoUrl: repoUrl, type: type);
        }
        throw ExtensionIndexException(
          repoUrl,
          'Invalid v2 extension index from $repoUrl: extensionList.extensions is not a list',
        );
      }
      final Object? list = decoded['list'];
      if (list is List<dynamic>) {
        return _parseV1List(list, repoUrl: repoUrl, type: type);
      }
    }
    throw ExtensionIndexException(repoUrl, 'Unrecognised extension index format from $repoUrl');
  }

  Set<Extension> _parseV2List(
    List<dynamic> rawItems, {
    required String repoUrl,
    required String type,
  }) {
    final Set<Extension> extensions = <Extension>{};
    for (final dynamic rawItem in rawItems) {
      final Extension? extension = _parseV2Entry(rawItem, repoUrl: repoUrl, type: type);
      if (extension != null) extensions.add(extension);
    }
    return extensions;
  }

  Extension? _parseV2Entry(
    Object? rawItem, {
    required String repoUrl,
    required String type,
  }) {
    if (rawItem is! Map) {
      _logger.w("Skipping malformed extension entry from $repoUrl: entry is not an object");
      return null;
    }
    final Map<dynamic, dynamic> item = rawItem;
    final Object? rawResources = item['resources'];
    if (rawResources is! Map) {
      _logger.w("Skipping malformed extension entry from $repoUrl: resources is missing");
      return null;
    }
    final Map<dynamic, dynamic> resources = rawResources;
    final String? name = _nonEmptyString(item['name']);
    final String? pkg = _nonEmptyString(item['packageName']);
    final String? version = _nonEmptyString(item['versionName']);
    final String? apkUrl = _nonEmptyString(resources['apkUrl']);
    final String? jarUrl = _nonEmptyString(resources['jarUrl']);
    final String? apk = jarUrl ?? apkUrl;
    if (name == null || pkg == null || version == null || apk == null) {
      _logger.w("Skipping malformed extension entry from $repoUrl: missing name, packageName, versionName or download URL");
      return null;
    }
    final String icon = _nonEmptyString(resources['iconUrl']) ?? '';
    final String lang = _v2Language(item['sources']);
    final int nsfw = item['contentWarning'] == 'CONTENT_WARNING_SAFE' ? 0 : 1;
    return ExtensionModel(
      name: name,
      pkg: pkg,
      apk: apk,
      icon: icon,
      lang: lang,
      version: version,
      nsfw: nsfw,
      type: type,
      repositoryUrl: repoUrl,
    );
  }

  String _v2Language(Object? rawSources) {
    if (rawSources is! List<dynamic>) return 'all';
    final Set<String> languages = <String>{};
    for (final dynamic rawSource in rawSources) {
      if (rawSource is! Map) continue;
      final Map<dynamic, dynamic> source = rawSource;
      final Object? language = source['language'];
      if (language is String && language.isNotEmpty) languages.add(language);
    }
    if (languages.length == 1) return languages.first;
    return 'all';
  }

  Set<Extension> _parseV1List(
    List<dynamic> rawItems, {
    required String repoUrl,
    required String type,
  }) {
    final Set<Extension> extensions = <Extension>{};
    for (final dynamic rawItem in rawItems) {
      final Extension? extension = _parseV1Entry(rawItem, repoUrl: repoUrl, type: type);
      if (extension != null) extensions.add(extension);
    }
    return extensions;
  }

  Extension? _parseV1Entry(
    Object? rawItem, {
    required String repoUrl,
    required String type,
  }) {
    if (rawItem is! Map) {
      _logger.w("Skipping malformed extension entry from $repoUrl: entry is not an object");
      return null;
    }
    final Map<dynamic, dynamic> item = rawItem;
    final String? rawName = _nonEmptyString(item['name']);
    final String? pkg = _nonEmptyString(item['pkg']);
    final String? apkFile = _nonEmptyString(item['apk']);
    final String? version = _nonEmptyString(item['version']);
    if (rawName == null || pkg == null || apkFile == null || version == null) {
      _logger.w("Skipping malformed extension entry from $repoUrl: missing name, pkg, apk or version");
      return null;
    }
    final String name = _stripV1Prefix(rawName);
    final Object? rawLang = item['lang'];
    final String lang = rawLang is String ? rawLang : '';
    final Object? rawNsfw = item['nsfw'];
    final int nsfw = rawNsfw is num ? rawNsfw.toInt() : 0;
    return ExtensionModel(
      name: name,
      pkg: pkg,
      apk: '${_assetBase(repoUrl, 'apk/')}$apkFile',
      icon: '${_assetBase(repoUrl, 'icon/')}$pkg.png',
      lang: lang,
      version: version,
      nsfw: nsfw,
      type: type,
      repositoryUrl: repoUrl,
    );
  }

  String _stripV1Prefix(String name) {
    for (final String prefix in <String>['Aniyomi: ', 'Tachiyomi: ']) {
      if (name.startsWith(prefix)) return name.substring(prefix.length);
    }
    return name;
  }

  String _assetBase(String repoUrl, String folder) {
    final int lastSlash = repoUrl.lastIndexOf('/');
    if (lastSlash < 0) return '$repoUrl/$folder';
    return '${repoUrl.substring(0, lastSlash + 1)}$folder';
  }

  String? _nonEmptyString(Object? value) {
    if (value is! String) return null;
    final String trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
