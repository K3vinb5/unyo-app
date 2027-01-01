// External dependencies
import 'package:logger/logger.dart';
import 'package:shelf/shelf.dart' as shelf;

// Internal dependencies
import 'package:unyo/data/oauth/oauth_callback_page.dart';

/// Exchanges one authorization code for a stored account.
typedef OAuthLoginCompletion = Future<void> Function(String authorizationCode);

/// Turns one OAuth redirect request into the browser-facing callback page.
///
/// All three provider repositories serve their callback through this handler,
/// so the success, error and fallback branches exist in exactly one place. The
/// handler checks the request in the OAuth order — `state`, then `error`, then
/// `code` — and only [OAuthCallbackHandler.onLoginSucceeded] (token exchange
/// and account save succeeded) or a real provider denial with a valid state
/// ends the login. Stray requests and failed exchanges leave the server open
/// so the real redirect (or a retry) can still arrive.
///
/// Nothing from the request (code, state, raw provider error) is interpolated
/// into the markup or the log, which is why tokens cannot appear in the page.
class OAuthCallbackHandler {
  OAuthCallbackHandler({
    required this.providerName,
    required this.logger,
    required this.currentState,
    required this.onLoginSucceeded,
    required this.onLoginCancelled,
  });

  /// Display name shown on the page; escaped by [OAuthCallbackPage].
  final String providerName;
  final Logger logger;

  /// The `state` value generated for the login attempt currently in flight.
  /// Empty when no attempt is pending (before login, after success/cancel).
  final String Function() currentState;

  /// Runs after the token exchange and account save succeeded; the repository
  /// closes its callback server here.
  final void Function() onLoginSucceeded;

  /// Runs on a real provider denial (`?error=…`) carrying a valid `state`. The
  /// repository closes its callback server and tells the app the user cancelled
  /// so its waiting state ends. [error] is the provider's error code, never the
  /// authorization code, state or token.
  final void Function(String error) onLoginCancelled;

  Future<shelf.Response> handle(shelf.Request request, OAuthLoginCompletion completeLogin) async {
    final Map<String, String> query = request.requestedUri.queryParameters;
    final String expectedState = currentState();
    final String? state = query['state'];
    if (expectedState.isEmpty || state == null || state != expectedState) {
      // A favicon, probe, mistyped URL or stale callback is not an OAuth
      // result: answer neutrally and keep serving the real redirect.
      logger.w('$providerName callback did not match the state of the current login attempt');
      return OAuthCallbackPage.error(
        provider: providerName,
        failure: OAuthCallbackFailure.stateMismatch,
      );
    }
    final String? providerError = query['error'];
    if (providerError != null && providerError.isNotEmpty) {
      // The provider's error text stays out of both the page and the log:
      // it is user-facing noise at best and debug material at worst.
      logger.i('$providerName sign-in was not completed by the provider');
      onLoginCancelled(providerError);
      return OAuthCallbackPage.error(
        provider: providerName,
        failure: OAuthCallbackFailure.cancelled,
      );
    }
    final String? code = query['code'];
    if (code == null || code.isEmpty) {
      logger.w('$providerName callback was hit without an authorization code');
      return OAuthCallbackPage.fallback(provider: providerName);
    }
    try {
      await completeLogin(code);
    } catch (error, stackTrace) {
      // Keep serving on a failed exchange: the redirect can be replayed. The
      // exception text is not logged or rendered because a transport error can
      // carry request material and the response contains no token.
      logger.e(
        'Error handling $providerName login request (${error.runtimeType})',
        stackTrace: stackTrace,
      );
      return OAuthCallbackPage.error(
        provider: providerName,
        failure: OAuthCallbackFailure.exchangeFailed,
      );
    }
    logger.i('$providerName login succeeded, closing the callback server');
    onLoginSucceeded();
    return OAuthCallbackPage.success(provider: providerName);
  }
}
