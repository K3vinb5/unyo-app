// External dependencies
import 'dart:convert';
import 'dart:math';

/// Generates the OAuth 2.0 `state` value that protects a login against CSRF.
///
/// Each login attempt gets a fresh value from a cryptographically secure
/// source. 32 bytes is 256 bits — twice the 128-bit minimum OAuth 2.0 asks for
/// — and base64url without padding keeps it in the unreserved URL alphabet the
/// provider echoes back verbatim.
class OAuthState {
  const OAuthState._();

  /// Entropy per generated state: 32 bytes = 256 bits.
  static const int byteLength = 32;

  /// Returns a new random `state` value. [random] is injectable for tests;
  /// production always uses [Random.secure].
  static String generate([Random? random]) {
    final Random source = random ?? Random.secure();
    final List<int> bytes = List<int>.generate(
      byteLength,
      (int _) => source.nextInt(256),
    );
    return base64UrlEncode(bytes).replaceAll('=', '');
  }
}
