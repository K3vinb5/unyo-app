import 'package:unyo/config/config.dart' as config;

/// URL rules shared by the settings dialog, the settings read-time migration
/// and the extension index loader.
class ExtensionRepositoryUrls {
  const ExtensionRepositoryUrls._();

  /// Keiyoushi tells people to paste `.../index.pb`; the app reads the JSON
  /// index beside it (`.../index.json`).
  static String normalize(String url) {
    final String trimmed = url.trim();
    final Uri? uri = Uri.tryParse(trimmed);
    if (uri == null) return trimmed;
    final String path = uri.path;
    if (!path.toLowerCase().endsWith('/index.pb')) return trimmed;
    final String newPath = '${path.substring(0, path.length - '/index.pb'.length)}/index.json';
    return uri.replace(path: newPath).toString();
  }

  /// Absolute HTTPS URL that points at a JSON index. Call [normalize] first
  /// when the input may be an `index.pb` URL.
  static bool isValidIndexUrl(String url) {
    final Uri? uri = Uri.tryParse(url);
    if (uri == null) return false;
    if (!uri.isAbsolute) return false;
    if (uri.scheme != 'https') return false;
    if (uri.host.isEmpty) return false;
    return url.toLowerCase().endsWith('.json');
  }

  /// Maps the two removed Gitea mirrors onto their live replacements. Every
  /// other URL is returned unchanged.
  static String replaceLegacy(String url) {
    if (url == config.aniyomiExtensionsLegacyRepositoryUrl) {
      return config.aniyomiExtensionsDefaultRepositoryUrl;
    }
    if (url == config.tachiyomiExtensionsLegacyRepositoryUrl) {
      return config.tachiyomiExtensionsDefaultRepositoryUrl;
    }
    return url;
  }

  /// True when [url] is one of the removed mirrors or an asset URL derived
  /// from one (`.../apk/...`, `.../icon/...`).
  static bool isDeadMirror(String url) {
    if (url.isEmpty) return false;
    for (final String legacyUrl in <String>[
      config.aniyomiExtensionsLegacyRepositoryUrl,
      config.tachiyomiExtensionsLegacyRepositoryUrl,
    ]) {
      final int lastSlash = legacyUrl.lastIndexOf('/');
      final String legacyBase = lastSlash < 0 ? legacyUrl : legacyUrl.substring(0, lastSlash + 1);
      if (url == legacyUrl || url.startsWith(legacyBase)) return true;
    }
    return false;
  }
}
