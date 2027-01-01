// External dependencies
import 'package:flutter_test/flutter_test.dart';

// Internal dependencies
import 'package:unyo/core/services/extensions/extension_check_error.dart';

void main() {
  group('isExtensionCheckError', () {
    test('recognises a captcha message from a JNI exception string', () {
      const String error =
          'Exception in Java code called through JNI: java.lang.IllegalStateException: '
          "Captcha needs interaction, but the app isn't in the foreground\n\n"
          'java.lang.IllegalStateException: Captcha needs interaction, but the app isn\'t in the foreground\n'
          '\tat eu.kanade.tachiyomi.aniyomi.AniyomiBridge.getAnimeSearchResults(AniyomiBridge.java:1)';

      expect(isExtensionCheckError(error), isTrue);
    });

    test('recognises a Cloudflare message case-insensitively, including a thrown String', () {
      const String cloudflare =
          'Exception in Java code called through JNI: eu.kanade.tachiyomi.network.interceptor.CloudflareBypassException: '
          'Cloudflare challenge could not be completed in WebView\n\n'
          'eu.kanade.tachiyomi.network.interceptor.CloudflareBypassException: Cloudflare challenge could not be completed in WebView';

      expect(isExtensionCheckError(cloudflare), isTrue);
      expect(
        isExtensionCheckError('captcha NEEDS interaction, but the app isn\'t in the foreground'),
        isTrue,
      );
      expect(
        isExtensionCheckError('CLOUDFLARE CHALLENGE COULD NOT BE COMPLETED IN WEBVIEW'),
        isTrue,
      );
    });

    test('does not match unrelated errors or cloudflare mentions', () {
      expect(isExtensionCheckError(null), isFalse);
      expect(isExtensionCheckError(Exception('boom')), isFalse);
      expect(isExtensionCheckError('Cloudflare is temporarily down'), isFalse);
      expect(isExtensionCheckError('Captcha required'), isFalse);
      expect(
        isExtensionCheckError('Error fetching Anime Info from selected extension: SocketException: Connection refused'),
        isFalse,
      );
    });
  });
}
