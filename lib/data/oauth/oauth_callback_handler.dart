// External dependencies
import 'package:logger/logger.dart';
import 'package:shelf/shelf.dart' as shelf;

// Internal dependencies
import 'package:unyo/data/oauth/oauth_callback_page.dart';
import 'package:unyo/data/oauth/oauth_login_coordinator.dart';

/// Exchanges one authorization code for a stored account.
typedef OAuthLoginCompletion = Future<void> Function(
  String authorizationCode,
  OAuthLoginAttempt attempt,
);

/// Turns one OAuth redirect request into the browser-facing callback page.
///
/// All three provider repositories serve their callback through this handler,
/// so the success, error and fallback branches exist in exactly one place. The
/// handler checks the request in the OAuth order — path and `state`, then
/// `error`, then `code` — and only [onLoginSucceeded] (token exchange and
/// account save succeeded) or a real provider denial with a valid state ends
/// the login. Stray requests and failed exchanges leave the server open so the
/// real redirect (or a retry) can still arrive.
///
/// Nothing from the request (code, state, raw provider error) is interpolated
/// into the markup or the log, which is why tokens cannot appear in the page.
class OAuthCallbackHandler {
  OAuthCallbackHandler({
    required this.providerName,
    required this.logger,
    required this.currentAttempt,
    required this.redirectPath,
    required this.onLoginSucceeded,
    required this.onLoginCancelled,
    required this.onLoginFailed,
  });

  /// Display name shown on the page; escaped by [OAuthCallbackPage].
  final String providerName;
  final Logger logger;

  /// The login attempt currently in flight, or `null` when none is pending.
  final OAuthLoginAttempt? Function() currentAttempt;

  /// Path of the loopback redirect URI; every other path is a stray request.
  final String redirectPath;

  /// Runs after the token exchange and account save succeeded; the repository
  /// closes its callback server here when [attempt] is still current.
  final void Function(OAuthLoginAttempt attempt) onLoginSucceeded;

  /// Runs on a real provider denial (`?error=…`) carrying a valid `state`. The
  /// repository closes its callback server and tells the app the user cancelled
  /// so its waiting state ends. [error] is the provider's error code, never the
  /// authorization code, state or token.
  final void Function(OAuthLoginAttempt attempt, String error) onLoginCancelled;

  /// Runs when the code exchange or profile call failed, so the app can show a
  /// message tied to this attempt without closing the callback server.
  final void Function(OAuthLoginAttempt attempt) onLoginFailed;

  _ExchangeEntry? _inFlight;

  Future<shelf.Response> handle(shelf.Request request, OAuthLoginCompletion completeLogin) async {
    if (request.requestedUri.path != redirectPath) {
      logger.w('$providerName callback hit an unexpected path');
      return _neutralPage();
    }
    final OAuthLoginAttempt? attempt = currentAttempt();
    final String? state = request.requestedUri.queryParameters['state'];
    if (attempt == null || !attempt.isActive || state == null || state != attempt.state) {
      // A favicon, probe, mistyped URL or stale callback is not an OAuth
      // result: answer neutrally and keep serving the real redirect.
      logger.w('$providerName callback did not match the state of the current login attempt');
      return _neutralPage();
    }
    final Map<String, String> query = request.requestedUri.queryParameters;
    final String? providerError = query['error'];
    if (providerError != null && providerError.isNotEmpty) {
      // The provider's error text stays out of both the page and the log:
      // it is user-facing noise at best and debug material at worst.
      logger.i('$providerName sign-in was not completed by the provider');
      onLoginCancelled(attempt, providerError);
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
    final _ExchangeResult result = await _exchangeFor(attempt, code, completeLogin);
    switch (result) {
      case _ExchangeResult.success:
        return OAuthCallbackPage.success(provider: providerName);
      case _ExchangeResult.failed:
        return OAuthCallbackPage.error(
          provider: providerName,
          failure: OAuthCallbackFailure.exchangeFailed,
        );
      case _ExchangeResult.superseded:
        return _neutralPage();
    }
  }

  shelf.Response _neutralPage() {
    return OAuthCallbackPage.error(
      provider: providerName,
      failure: OAuthCallbackFailure.stateMismatch,
    );
  }

  /// Two simultaneous valid callbacks for the same attempt share one exchange
  /// and both render the same result. The in-flight slot is cleared when the
  /// exchange settles, so a failure can be retried.
  Future<_ExchangeResult> _exchangeFor(
    OAuthLoginAttempt attempt,
    String code,
    OAuthLoginCompletion completeLogin,
  ) {
    final _ExchangeEntry? existing = _inFlight;
    if (existing != null && identical(existing.attempt, attempt)) {
      return existing.future;
    }
    attempt.beginExchange();
    final Future<_ExchangeResult> future = _performExchange(attempt, code, completeLogin);
    final _ExchangeEntry entry = _ExchangeEntry(attempt, future);
    _inFlight = entry;
    future.whenComplete(() {
      attempt.endExchange();
      if (identical(_inFlight, entry)) {
        _inFlight = null;
      }
    });
    return future;
  }

  Future<_ExchangeResult> _performExchange(
    OAuthLoginAttempt attempt,
    String code,
    OAuthLoginCompletion completeLogin,
  ) async {
    try {
      await completeLogin(code, attempt);
    } catch (error, stackTrace) {
      if (error is OAuthAttemptSuperseded ||
          !attempt.isActive ||
          !identical(currentAttempt(), attempt)) {
        logger.i('$providerName login attempt was superseded');
        return _ExchangeResult.superseded;
      }
      // Keep serving on a failed exchange: the redirect can be replayed. The
      // exception text is not logged or rendered because a transport error can
      // carry request material and the response contains no token.
      logger.e(
        'Error handling $providerName login request (${error.runtimeType})',
        stackTrace: stackTrace,
      );
      attempt.failedNotified = true;
      onLoginFailed(attempt);
      return _ExchangeResult.failed;
    }
    if (!attempt.isActive || !identical(currentAttempt(), attempt)) {
      logger.i('$providerName login attempt was superseded');
      return _ExchangeResult.superseded;
    }
    logger.i('$providerName login succeeded, closing the callback server');
    onLoginSucceeded(attempt);
    return _ExchangeResult.success;
  }
}

enum _ExchangeResult { success, failed, superseded }

class _ExchangeEntry {
  _ExchangeEntry(this.attempt, this.future);

  final OAuthLoginAttempt attempt;
  final Future<_ExchangeResult> future;
}
