import 'package:flutter_test/flutter_test.dart';
import 'package:unyo/core/services/extensions/extension_identity.dart';
import 'package:unyo/domain/entities/extension/extension.dart';

ExtensionModel _extension({
  required String name,
  required String pkg,
  required String lang,
  required String version,
  String type = 'Aniyomi',
  String repositoryUrl = 'https://live.test/index.json',
}) {
  return ExtensionModel(
    name: name,
    pkg: pkg,
    apk: 'https://live.test/$pkg.apk',
    icon: 'https://live.test/$pkg.png',
    lang: lang,
    version: version,
    nsfw: 0,
    type: type,
    repositoryUrl: repositoryUrl,
  );
}

void main() {
  group('ExtensionIdentity.resolveChoice', () {
    const ExtensionModel savedEn = ExtensionModel(
      name: 'MangaCloud',
      pkg: 'eu.kanade.tachiyomi.extension.en.mangacloud',
      apk: 'old-en.apk',
      icon: 'en.png',
      lang: 'en',
      version: '1.6.3',
      nsfw: 0,
      type: 'Tachiyomi',
      repositoryUrl: 'https://dead.test/index.min.json',
    );

    test('matches the package before considering name and language', () {
      final ExtensionModel pkgMatch = _extension(
        name: 'MangaCloud',
        pkg: savedEn.pkg,
        lang: 'ja',
        version: '1.6.4',
        type: 'Tachiyomi',
      );

      expect(ExtensionIdentity.resolveChoice(<Extension>{pkgMatch}, savedEn), same(pkgMatch));
    });

    test('falls back to name only when both name and language match', () {
      final ExtensionModel sameNameLang = _extension(
        name: 'MangaCloud',
        pkg: 'eu.kanade.tachiyomi.extension.es.mangacloud',
        lang: 'en',
        version: '1.6.4',
        type: 'Tachiyomi',
      );

      expect(ExtensionIdentity.resolveChoice(<Extension>{sameNameLang}, savedEn), same(sameNameLang));
    });

    test('returns null when the package is missing and the name matches another language', () {
      final ExtensionModel wrongLanguage = _extension(
        name: 'MangaCloud',
        pkg: 'eu.kanade.tachiyomi.extension.ar.mangacloud',
        lang: 'ar',
        version: '1.6.4',
        type: 'Tachiyomi',
      );

      expect(ExtensionIdentity.resolveChoice(<Extension>{wrongLanguage}, savedEn), isNull);
    });
  });
}
