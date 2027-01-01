// External dependencies
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';

// Internal dependencies
import 'package:unyo/core/di/locator.dart';
import 'package:unyo/core/enums/extension_type.dart';
import 'package:unyo/core/services/api/http/http_service.dart';
import 'package:unyo/core/services/api/http/response_cache_scope.dart';
import 'package:unyo/data/repositories/extension_index_parser.dart';
import 'package:unyo/domain/entities/extension/extension.dart';

void main() {
  const String yuzonoUrl = 'https://raw.githubusercontent.com/yuzono/anime-repo/repo/index.json';
  const String keiyoushiUrl = 'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.json';

  late Logger logger;

  setUp(() async {
    await sl.reset();
    logger = Logger(level: Level.off);
    sl.registerSingleton<Logger>(logger);
    sl.registerSingleton<ResponseCacheScope>(ResponseCacheScope());
  });

  ExtensionIndexParser parserFor(String body, {int statusCode = 200}) {
    final http.Client client = MockClient((http.Request request) async {
      return http.Response(
        body,
        statusCode,
        headers: const <String, String>{'content-type': 'application/json; charset=utf-8'},
      );
    });
    return ExtensionIndexParser(HttpService(client: client), logger);
  }

  String fixture(String name) => File('test/data/fixtures/extensions/$name').readAsStringSync();

  test('parses the saved v2 anime index shape', () async {
    final ExtensionIndexParser parser = parserFor(fixture('yuzono_anime_index_small.json'));

    final Set<Extension> extensions = await parser.fetchIndex(
      yuzonoUrl,
      type: ExtensionType.ANIYOMI,
    );
    final Map<String, Extension> byPkg = <String, Extension>{
      for (final Extension extension in extensions) extension.pkg: extension,
    };

    expect(byPkg.length, 4);
    final Extension animeOnsen = byPkg['eu.kanade.tachiyomi.animeextension.all.animeonsen']!;
    expect(animeOnsen.name, 'AnimeOnsen');
    expect(animeOnsen.apk, contains('/apk/aniyomi-all.animeonsen-v16.12.apk'));
    expect(animeOnsen.icon, contains('/icon/eu.kanade.tachiyomi.animeextension.all.animeonsen.png'));
    expect(animeOnsen.version, '16.12');
    expect(animeOnsen.lang, 'all');
    expect(animeOnsen.nsfw, 0);
    expect(animeOnsen.type, ExtensionType.ANIYOMI);
    expect(animeOnsen.repositoryUrl, yuzonoUrl);

    final Extension castleTv = byPkg['eu.kanade.tachiyomi.animeextension.all.castletv']!;
    expect(castleTv.nsfw, 1, reason: 'CONTENT_WARNING_MIXED is not SAFE');

    final Extension jable = byPkg['eu.kanade.tachiyomi.animeextension.all.jable']!;
    expect(jable.lang, 'all', reason: 'several source languages collapse to all');
    expect(jable.nsfw, 1);

    final Extension anime4up = byPkg['eu.kanade.tachiyomi.animeextension.ar.anime4up']!;
    expect(anime4up.lang, 'ar', reason: 'a single source language is kept');
    expect(anime4up.nsfw, 0);
  });

  test('parses the saved v2 manga index shape and prefers jarUrl', () async {
    final ExtensionIndexParser parser = parserFor(fixture('keiyoushi_manga_index_small.json'));

    final Set<Extension> extensions = await parser.fetchIndex(
      keiyoushiUrl,
      type: ExtensionType.TACHIYOMI,
    );
    final Map<String, Extension> byPkg = <String, Extension>{
      for (final Extension extension in extensions) extension.pkg: extension,
    };

    expect(byPkg.length, 5);
    final Extension achy = byPkg['eu.kanade.tachiyomi.extension.all.achymanga']!;
    expect(achy.apk, contains('.jar'), reason: 'the current core loads the jarUrl when present');
    expect(achy.version, '1.6.2');
    expect(achy.lang, 'all');
    expect(achy.nsfw, 1);
    expect(achy.type, ExtensionType.TACHIYOMI);

    final Extension mangaUp = byPkg['eu.kanade.tachiyomi.extension.all.mangaup']!;
    expect(mangaUp.lang, 'en');
    expect(mangaUp.nsfw, 0);

    final Extension alphapolis = byPkg['eu.kanade.tachiyomi.extension.ja.alphapolis']!;
    expect(alphapolis.lang, 'ja');
    expect(alphapolis.nsfw, 1);

    final Extension mangaCloudAr = byPkg['eu.kanade.tachiyomi.extension.ar.mangacloud']!;
    final Extension mangaCloudEn = byPkg['eu.kanade.tachiyomi.extension.en.mangacloud']!;
    expect(mangaCloudAr.name, 'MangaCloud');
    expect(mangaCloudEn.name, 'MangaCloud');
    expect(mangaCloudAr.version, mangaCloudEn.version, reason: 'same name and version, different packages');
    expect(byPkg.keys.where((String pkg) => pkg.endsWith('.mangacloud')).length, 2);
  });

  test('parses the v1 array shape with apk/ and icon/ folders beside the index', () async {
    final ExtensionIndexParser parser = parserFor(fixture('legacy_v1_aniyomi_index.json'));

    final Set<Extension> extensions = await parser.fetchIndex(
      'https://example.test/repo/index.min.json',
      type: ExtensionType.ANIYOMI,
    );
    final Map<String, Extension> byPkg = <String, Extension>{
      for (final Extension extension in extensions) extension.pkg: extension,
    };

    expect(byPkg.length, 2);
    final Extension foo = byPkg['eu.kanade.tachiyomi.animeextension.en.foo']!;
    expect(foo.name, 'Foo Anime', reason: 'the "Aniyomi: " prefix is stripped');
    expect(foo.apk, 'https://example.test/repo/apk/aniyomi-en.foo-v1.2.3.apk');
    expect(foo.icon, 'https://example.test/repo/icon/eu.kanade.tachiyomi.animeextension.en.foo.png');
    expect(foo.lang, 'en');
    expect(foo.version, '1.2.3');
    expect(foo.nsfw, 0);
    expect(foo.repositoryUrl, 'https://example.test/repo/index.min.json');

    final Extension bar = byPkg['eu.kanade.tachiyomi.animeextension.all.bar']!;
    expect(bar.nsfw, 1);
  });

  test('strips the Tachiyomi prefix from v1 entries and tolerates a raw list', () {
    final ExtensionIndexParser parser = ExtensionIndexParser(HttpService(), logger);

    final Set<Extension> extensions = parser.parseIndex(
      <dynamic>[
        <String, dynamic>{
          'name': 'Tachiyomi: Bar Manga',
          'pkg': 'eu.kanade.tachiyomi.extension.en.bar',
          'apk': 'bar.apk',
          'lang': 'en',
          'version': '1.0.0',
          'nsfw': 0,
        },
      ],
      repoUrl: 'https://example.test/repo/index.json',
      type: ExtensionType.TACHIYOMI,
    );

    expect(extensions.single.name, 'Bar Manga');
    expect(extensions.single.apk, 'https://example.test/repo/apk/bar.apk');
  });

  test('skips malformed entries and keeps the rest in both shapes', () {
    final ExtensionIndexParser parser = ExtensionIndexParser(HttpService(), logger);

    final Set<Extension> v2 = parser.parseIndex(
      <String, dynamic>{
        'extensionList': <String, dynamic>{
          'extensions': <dynamic>[
            'not an object',
            <String, dynamic>{
              'name': 'Broken',
              'packageName': 'broken.pkg',
              'versionName': '1.0.0',
            },
            <String, dynamic>{
              'name': 'Good',
              'packageName': 'good.pkg',
              'resources': <String, dynamic>{
                'apkUrl': 'https://example.test/good.apk',
                'iconUrl': 'https://example.test/good.png',
              },
              'versionName': '2.0.0',
              'contentWarning': 'CONTENT_WARNING_SAFE',
              'sources': <dynamic>[
                <String, dynamic>{'language': 'en'},
              ],
            },
          ],
        },
      },
      repoUrl: yuzonoUrl,
      type: ExtensionType.ANIYOMI,
    );

    expect(v2.map((Extension e) => e.name), <String>['Good']);

    final Set<Extension> v1 = parser.parseIndex(
      <String, dynamic>{
        'list': <dynamic>[
          <String, dynamic>{'name': 'Missing version', 'pkg': 'x', 'apk': 'x.apk'},
          <String, dynamic>{'name': 'Aniyomi: Valid', 'pkg': 'valid', 'apk': 'valid.apk', 'version': '1.0'},
        ],
      },
      repoUrl: 'https://example.test/repo/index.min.json',
      type: ExtensionType.ANIYOMI,
    );

    expect(v1.map((Extension e) => e.name), <String>['Valid']);
  });

  test('HTML with HTTP 200 is an error that names the repository URL', () async {
    final ExtensionIndexParser parser = parserFor(
      '<!DOCTYPE html><html><head><title>Sign In - Gitea</title></head><body>Sign In</body></html>',
    );

    await expectLater(
      parser.fetchIndex(yuzonoUrl, type: ExtensionType.ANIYOMI),
      throwsA(
        predicate(
          (Object error) => error.toString().contains(yuzonoUrl),
          'names $yuzonoUrl',
        ),
      ),
    );
  });

  test('JSON with neither shape is an error that names the repository URL', () async {
    final ExtensionIndexParser parser = parserFor(json.encode(<String, dynamic>{'hello': 'world'}));

    await expectLater(
      parser.fetchIndex(keiyoushiUrl, type: ExtensionType.TACHIYOMI),
      throwsA(
        predicate(
          (Object error) => error.toString().contains(keiyoushiUrl),
          'names $keiyoushiUrl',
        ),
      ),
    );
  });
}
