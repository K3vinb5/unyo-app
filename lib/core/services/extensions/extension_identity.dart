import 'dart:math';

import 'package:unyo/domain/entities/extension/extension.dart';

/// Identity and lookup rules for installed extension rows.
///
/// A package name alone is the extension identity; two language editions can
/// share both a display name and a version (MangaCloud ar/en, Lezhin en/ja/ko),
/// so rows and selections must match on type + package, never on name/version.
class ExtensionIdentity {
  const ExtensionIdentity._();

  /// Hive box key for new rows.
  static String rowKey(Extension extension) => '${extension.type}-${extension.pkg}';

  /// Selection token used by the details dropdowns.
  static String choiceKey(Extension extension) => rowKey(extension);

  /// Human label for a details dropdown option. Same-name language editions
  /// get their language appended so they are distinguishable in the menu.
  static String displayLabel(Extension extension, Iterable<Extension> installed) {
    final List<Extension> sameName = installed
        .where((Extension candidate) => candidate.name == extension.name)
        .toList();
    if (sameName.length <= 1) return extension.name;
    final int sameLang = sameName
        .where((Extension candidate) => candidate.lang == extension.lang)
        .length;
    if (sameLang > 1) return '${extension.name} (${extension.lang}, ${extension.pkg})';
    return '${extension.name} (${extension.lang})';
  }

  static bool samePackage(Extension a, Extension b) {
    if (a.pkg.isEmpty || a.pkg != b.pkg) return false;
    return _sameType(a.type, b.type);
  }

  static bool matchesTypeAndPackage(Extension extension, String type, String pkg) {
    return extension.pkg == pkg && _sameType(extension.type, type);
  }

  /// Resolves a dropdown selection (token, package or legacy name) against
  /// [installed]. Package/token matches win so a duplicate display name never
  /// picks another language edition.
  static Extension? resolveSelection(Set<Extension> installed, String? selection) {
    if (selection == null || selection.isEmpty) return null;
    for (final Extension extension in installed) {
      if (choiceKey(extension) == selection) return extension;
    }
    final List<Extension> pkgMatches = installed
        .where((Extension extension) => extension.pkg == selection)
        .toList();
    if (pkgMatches.isNotEmpty) return highestVersion(pkgMatches);
    final List<Extension> nameMatches = installed
        .where((Extension extension) => extension.name == selection)
        .toList();
    if (nameMatches.isNotEmpty) return highestVersion(nameMatches);
    return null;
  }

  /// Resolves a saved choice against the currently installed extensions.
  /// Package wins when available; matching by name stays as the fallback for
  /// legacy rows saved before the package was stored.
  static Extension? resolveChoice(Set<Extension> installed, Extension? saved) {
    if (saved == null) return null;
    if (saved.pkg.isNotEmpty) {
      final List<Extension> pkgMatches = installed
          .where((Extension extension) => matchesTypeAndPackage(extension, saved.type, saved.pkg))
          .toList();
      if (pkgMatches.isNotEmpty) return highestVersion(pkgMatches);
      return null;
    }
    final List<Extension> nameMatches = installed
        .where(
          (Extension extension) =>
              extension.name == saved.name && _sameType(extension.type, saved.type),
        )
        .toList();
    if (nameMatches.isEmpty) return null;
    if (saved.lang.isNotEmpty) {
      final List<Extension> langMatches = nameMatches
          .where((Extension extension) => extension.lang == saved.lang)
          .toList();
      if (langMatches.isEmpty) return null;
      return highestVersion(langMatches);
    }
    return highestVersion(nameMatches);
  }

  static Extension highestVersion(Iterable<Extension> extensions) {
    Extension? best;
    for (final Extension extension in extensions) {
      if (best == null || compareVersions(extension.version, best.version) > 0) {
        best = extension;
      }
    }
    if (best == null) {
      throw StateError('Cannot pick the highest version of an empty extension list');
    }
    return best;
  }

  /// One row per type + package, keeping the highest version.
  static List<Extension> dedupeByPackage(Iterable<Extension> rows) {
    final Map<String, Extension> bestByKey = <String, Extension>{};
    for (final Extension extension in rows) {
      final String key = rowKey(extension);
      final Extension? existing = bestByKey[key];
      if (existing == null || compareVersions(extension.version, existing.version) > 0) {
        bestByKey[key] = extension;
      }
    }
    return bestByKey.values.toList();
  }

  static int compareVersions(String a, String b) {
    final List<int> pa = a.split('.').map(int.tryParse).map((int? v) => v ?? 0).toList();
    final List<int> pb = b.split('.').map(int.tryParse).map((int? v) => v ?? 0).toList();
    for (int i = 0; i < max(pa.length, pb.length); i++) {
      final int va = i < pa.length ? pa[i] : 0;
      final int vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  static bool _sameType(String a, String b) {
    if (a.isEmpty || b.isEmpty) return true;
    return a.toLowerCase() == b.toLowerCase();
  }
}
