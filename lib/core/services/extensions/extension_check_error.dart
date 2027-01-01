/// Whether [error] came from an extension stopped by a Cloudflare or captcha
/// check that the app cannot complete.
///
/// Kept narrow and case-insensitive: the core reports these as ordinary JNI
/// exception text (eventually a `String` on the Dart side), and retrying will
/// not help, so the user has to pick another extension.
bool isExtensionCheckError(Object? error) {
  final String text = (error?.toString() ?? '').toLowerCase();
  return text.contains('captcha needs interaction') ||
      text.contains('cloudflare challenge could not be completed');
}
