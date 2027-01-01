// External dependencies
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

// Internal dependencies
import 'package:unyo/config/config.dart' as config;
import 'package:unyo/data/oauth/oauth_state.dart';

void main() {
  group('OAuthState', () {
    test('generates at least 128 bits of URL-safe state, different each call', () {
      final List<String> states = List<String>.generate(8, (int _) => OAuthState.generate());

      expect(states.toSet(), hasLength(states.length), reason: 'every attempt needs a fresh state');
      for (final String state in states) {
        expect(state, matches(RegExp(r'^[A-Za-z0-9_-]+$')));
        expect(state, isNot(contains('=')), reason: 'no base64 padding in a query value');
        final List<int> bytes = base64Url.decode('$state${'=' * ((4 - state.length % 4) % 4)}');
        expect(bytes.length * 8, greaterThanOrEqualTo(128));
      }
      expect(OAuthState.byteLength * 8, greaterThanOrEqualTo(128));
    });
  });

  group('authorization URLs carry the state', () {
    test('AniList authorization URL includes client id, redirect and state', () {
      final Uri uri = config.anilistAuthorizationUri('anilist-state');

      expect(uri.toString(), startsWith(config.anilistAuthorizeEndpoint));
      expect(uri.queryParameters['client_id'], config.anilistClientId);
      expect(uri.queryParameters['redirect_uri'], config.anilistRedirectUri);
      expect(uri.queryParameters['response_type'], 'code');
      expect(uri.queryParameters['state'], 'anilist-state');
    });

    test('Shikimori authorization URL includes scope and state', () {
      final Uri uri = config.shikimoriAuthorizationUri('shikimori-state');

      expect(uri.toString(), startsWith(config.shikimoriAuthorizeEndpoint));
      expect(uri.queryParameters['client_id'], config.shikimoriClientId);
      expect(uri.queryParameters['redirect_uri'], config.shikimoriRedirectUri);
      expect(uri.queryParameters['response_type'], 'code');
      expect(uri.queryParameters['scope'], 'user_rates');
      expect(uri.queryParameters['state'], 'shikimori-state');
    });
  });
}
