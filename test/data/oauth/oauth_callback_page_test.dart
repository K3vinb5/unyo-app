// External dependencies
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:shelf/shelf.dart' as shelf;

// Internal dependencies
import 'package:unyo/data/oauth/oauth_callback_handler.dart';
import 'package:unyo/data/oauth/oauth_callback_page.dart';

/// Keeps the logger quiet; the handler's log lines are not under test.
class _SilentLogger implements Logger {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    return null;
  }
}

/// Records every log line so a test can prove request material never reaches
/// the log.
class _RecordingLogger implements Logger {
  final List<String> lines = <String>[];

  void _record(dynamic message, Object? error) {
    lines.add('${message ?? ''} ${error ?? ''}');
  }

  @override
  void d(dynamic message, {DateTime? time, Object? error, StackTrace? stackTrace}) =>
      _record(message, error);

  @override
  void i(dynamic message, {DateTime? time, Object? error, StackTrace? stackTrace}) =>
      _record(message, error);

  @override
  void w(dynamic message, {DateTime? time, Object? error, StackTrace? stackTrace}) =>
      _record(message, error);

  @override
  void e(dynamic message, {DateTime? time, Object? error, StackTrace? stackTrace}) =>
      _record(message, error);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    return null;
  }
}

void main() {
  group('OAuthCallbackPage markup', () {
    test('success names the provider in the title and heading', () async {
      final shelf.Response response = OAuthCallbackPage.success(
        provider: OAuthCallbackPage.anilistProviderName,
      );
      final String body = await response.readAsString();

      expect(response.statusCode, 200);
      expect(body, contains('<title>Signed in · Unyo</title>'));
      expect(body, contains('<h1>Signed in to AniList</h1>'));
      expect(body, contains('You can close this tab and return to Unyo.'));
      expect(body, contains('lang="en"'));
      expect(body, startsWith('<!DOCTYPE html>'));
    });

    test('cancelled error has its own title, a non-500 status and no technical wording', () async {
      final shelf.Response response = OAuthCallbackPage.error(
        provider: OAuthCallbackPage.shikimoriProviderName,
        failure: OAuthCallbackFailure.cancelled,
      );
      final String body = await response.readAsString();

      expect(response.statusCode, 200);
      expect(body, contains('<title>Sign-in cancelled · Unyo</title>'));
      expect(body, contains('<h1>Sign-in was cancelled</h1>'));
      expect(body, contains('Nothing changed'));
    });

    test('exchange-failure error names the provider', () async {
      final shelf.Response response = OAuthCallbackPage.error(
        provider: OAuthCallbackPage.anilistProviderName,
        failure: OAuthCallbackFailure.exchangeFailed,
      );
      final String body = await response.readAsString();

      expect(response.statusCode, 500);
      expect(body, contains('<title>Sign-in failed · Unyo</title>'));
      expect(body, contains("<h1>Sign-in to AniList didn't finish</h1>"));
    });

    test('state mismatch is a neutral 400 page that does not echo the state', () async {
      final shelf.Response response = OAuthCallbackPage.error(
        provider: OAuthCallbackPage.myAnimeListProviderName,
        failure: OAuthCallbackFailure.stateMismatch,
      );
      final String body = await response.readAsString();

      expect(response.statusCode, 400);
      expect(body, contains('<title>Sign-in can\'t continue · Unyo</title>'));
      expect(body, contains("<h1>This sign-in link didn't match</h1>"));
      expect(body, contains('Nothing changed'));
    });

    test('fallback says nothing happened without claiming a failure', () async {
      final shelf.Response response = OAuthCallbackPage.fallback(
        provider: OAuthCallbackPage.shikimoriProviderName,
      );
      final String body = await response.readAsString();

      expect(response.statusCode, 400);
      expect(body, contains('<title>Nothing to do here · Unyo</title>'));
      expect(body, contains("<h1>This page isn't a sign-in</h1>"));
      expect(body, contains('Shikimori'));
    });

    test('escapes a hostile provider name instead of executing it', () async {
      const String hostile = '"><script>alert(1)</script>';
      final String body = await OAuthCallbackPage.success(provider: hostile).readAsString();

      expect(body, contains('&quot;&gt;&lt;script&gt;alert(1)&lt;/script&gt;'));
      expect(body, isNot(contains('<script>')));
      expect(body, isNot(contains(hostile)));
    });

    test('sets exactly the HTML content type and no-store cache policy', () async {
      final shelf.Response response = OAuthCallbackPage.success(provider: 'AniList');

      expect(response.headers['content-type'], 'text/html; charset=utf-8');
      expect(response.headers['cache-control'], 'no-store');
      expect(
        response.headers.keys.toSet().difference(<String>{
          'content-type',
          'cache-control',
          'content-length',
        }),
        isEmpty,
        reason: 'shelf only adds content-length; nothing else may be attached',
      );
    });

    test('has no external asset or network reference', () async {
      final List<shelf.Response> responses = <shelf.Response>[
        OAuthCallbackPage.success(provider: 'AniList'),
        OAuthCallbackPage.error(provider: 'AniList', failure: OAuthCallbackFailure.exchangeFailed),
        OAuthCallbackPage.error(provider: 'AniList', failure: OAuthCallbackFailure.cancelled),
        OAuthCallbackPage.error(provider: 'AniList', failure: OAuthCallbackFailure.stateMismatch),
        OAuthCallbackPage.fallback(provider: 'AniList'),
      ];
      for (final shelf.Response response in responses) {
        final String body = await response.readAsString();
        for (final String forbidden in <String>[
          'http://',
          'https://',
          '<link',
          '<img',
          ' src=',
          '@import',
          'url(',
        ]) {
          expect(body, isNot(contains(forbidden)), reason: 'the page must render offline');
        }
      }
    });

    test('talks to prefers-color-scheme for light and dark surfaces', () async {
      final String body = await OAuthCallbackPage.success(provider: 'AniList').readAsString();

      expect(body, contains('prefers-color-scheme: dark'));
      expect(body, contains('color-scheme: light dark'));
      expect(body, contains('viewport'));
    });
  });

  group('OAuthCallbackHandler', () {
    late int succeededCalls;
    late List<String> cancelledErrors;
    late String expectedState;
    late Logger logger;

    OAuthCallbackHandler handler({String provider = OAuthCallbackPage.anilistProviderName}) {
      succeededCalls = 0;
      cancelledErrors = <String>[];
      expectedState = 'expected-state';
      return OAuthCallbackHandler(
        providerName: provider,
        logger: logger,
        currentState: () => expectedState,
        onLoginSucceeded: () {
          succeededCalls++;
        },
        onLoginCancelled: (String error) {
          cancelledErrors.add(error);
        },
      );
    }

    shelf.Request request(String query) {
      return shelf.Request('GET', Uri.parse('http://localhost:9999/auth$query'));
    }

    setUp(() {
      logger = _SilentLogger();
    });

    test('a code exchange lands on the success page and ends the login', () async {
      final OAuthCallbackHandler callback = handler();
      final List<String> exchangedCodes = <String>[];

      final shelf.Response response = await callback.handle(
        request('?code=fake-code&state=expected-state'),
        (String code) async {
          exchangedCodes.add(code);
        },
      );

      expect(response.statusCode, 200);
      expect(await response.readAsString(), contains('<h1>Signed in to AniList</h1>'));
      expect(exchangedCodes, <String>['fake-code']);
      expect(succeededCalls, 1, reason: 'the login only ends after exchange and save succeed');
      expect(cancelledErrors, isEmpty);
    });

    test('a matching provider error lands on the cancelled page without echoing it', () async {
      final OAuthCallbackHandler callback = handler(provider: OAuthCallbackPage.shikimoriProviderName);

      final shelf.Response response = await callback.handle(
        request('?error=access_denied&error_description=secret-detail&state=expected-state'),
        (String code) async {
          fail('the exchange must not run without a code');
        },
      );
      final String body = await response.readAsString();

      expect(response.statusCode, 200);
      expect(body, contains('<h1>Sign-in was cancelled</h1>'));
      expect(body, isNot(contains('access_denied')));
      expect(body, isNot(contains('secret-detail')));
      expect(succeededCalls, 0);
      expect(cancelledErrors, <String>['access_denied']);
    });

    test('a bare hit with no state lands on the neutral state page and keeps listening', () async {
      final OAuthCallbackHandler callback = handler();

      final shelf.Response response = await callback.handle(request(''), (String code) async {});

      expect(response.statusCode, 400);
      expect(await response.readAsString(), contains("<h1>This sign-in link didn't match</h1>"));
      expect(succeededCalls, 0);
      expect(cancelledErrors, isEmpty, reason: 'a stray request must not end the login');
    });

    test('a wrong state lands on the neutral state page and keeps listening', () async {
      final OAuthCallbackHandler callback = handler();

      final shelf.Response response = await callback.handle(
        request('?code=fake-code&state=wrong-state'),
        (String code) async {
          fail('a wrong state must not exchange the code');
        },
      );

      expect(response.statusCode, 400);
      expect(await response.readAsString(), contains("<h1>This sign-in link didn't match</h1>"));
      expect(succeededCalls, 0);
      expect(cancelledErrors, isEmpty);
    });

    test('a valid state without a code lands on the fallback page and keeps listening', () async {
      final OAuthCallbackHandler callback = handler();

      final shelf.Response response = await callback.handle(
        request('?state=expected-state'),
        (String code) async {
          fail('there is no code to exchange');
        },
      );

      expect(response.statusCode, 400);
      expect(await response.readAsString(), contains("<h1>This page isn't a sign-in</h1>"));
      expect(succeededCalls, 0);
      expect(cancelledErrors, isEmpty);
    });

    test('a failed exchange lands on the error page and allows a retry', () async {
      final OAuthCallbackHandler callback = handler();
      int attempts = 0;

      final shelf.Response first = await callback.handle(
        request('?code=fake-code&state=expected-state'),
        (String code) async {
          attempts++;
          throw StateError('AniList said no');
        },
      );
      final String firstBody = await first.readAsString();

      expect(first.statusCode, 500);
      expect(firstBody, contains('<h1>Sign-in to AniList didn\'t finish</h1>'));
      expect(firstBody, isNot(contains('AniList said no')));
      expect(firstBody, isNot(contains('Authorization successful')));
      expect(succeededCalls, 0);

      final shelf.Response retry = await callback.handle(
        request('?code=fake-code&state=expected-state'),
        (String code) async {
          attempts++;
        },
      );
      expect(retry.statusCode, 200);
      expect(attempts, 2);
      expect(succeededCalls, 1);
    });

    test('an injected script in error_description is escaped and never rendered', () async {
      final OAuthCallbackHandler callback = handler();

      final shelf.Response response = await callback.handle(
        request(
          '?state=expected-state&error=access_denied'
          '&error_description=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
        ),
        (String code) async {
          fail('a denied login must not exchange a code');
        },
      );
      final String body = await response.readAsString();

      expect(response.statusCode, 200);
      expect(body, isNot(contains('<script>')));
      expect(body, isNot(contains('alert(1)')));
      expect(cancelledErrors, <String>['access_denied']);
    });

    test('never reflects or logs the code, state, tokens or exception text', () async {
      const String accessToken = 'access-token-do-not-leak';
      const String refreshToken = 'refresh-token-do-not-leak';
      const String state = 'state-do-not-reflect';
      const String code = 'code-do-not-reflect';
      final _RecordingLogger recorder = _RecordingLogger();
      logger = recorder;
      final OAuthCallbackHandler callback = handler();
      expectedState = state;

      final shelf.Response response = await callback.handle(
        request('?code=$code&state=$state'),
        (String code) async {
          throw StateError('exchange failed: $accessToken $refreshToken $code $state');
        },
      );
      final String body = await response.readAsString();

      for (final String secret in <String>[
        code,
        state,
        accessToken,
        refreshToken,
        'exchange failed',
      ]) {
        expect(body, isNot(contains(secret)));
        expect(recorder.lines.join('\n'), isNot(contains(secret)));
      }
    });
  });

  group('shared implementation', () {
    test('all three repositories serve their callback through OAuthCallbackHandler', () {
      final List<String> sources = <String>[
        File('lib/data/repositories/user_repository_anilist.dart').readAsStringSync(),
        File('lib/data/repositories/user_repository_shikimori.dart').readAsStringSync(),
        File('lib/data/repositories/user_repository_mal.dart').readAsStringSync(),
      ];

      for (final String source in sources) {
        expect(source, contains('OAuthCallbackHandler('));
        expect(source, isNot(contains('Authorization successful')));
        expect(source, isNot(contains('Something went wrong D:')));
        expect(source, isNot(contains('shelf.Response.ok(')));
      }
      expect(sources[0], contains('OAuthCallbackPage.anilistProviderName'));
      expect(sources[1], contains('OAuthCallbackPage.shikimoriProviderName'));
      expect(sources[2], contains('OAuthCallbackPage.myAnimeListProviderName'));
    });
  });
}
