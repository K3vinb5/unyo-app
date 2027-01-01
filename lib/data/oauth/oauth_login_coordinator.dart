// External dependencies
import 'dart:async';
import 'dart:io';

import 'package:logger/logger.dart';

// Internal dependencies
import 'package:unyo/core/di/locator.dart';

/// What happened to a login attempt that LoginCubit should tell the user about.
enum OAuthLoginNoticeType {
  /// The provider denied consent (`?error=…`).
  cancelled,

  /// The authorization-code exchange or the follow-up profile call failed.
  failed,

  /// Nobody finished the callback before the login server timeout.
  timedOut,
}

/// A login failure/cancel/timeout tied to the provider that produced it.
class OAuthLoginNotice {
  const OAuthLoginNotice({
    required this.provider,
    required this.type,
  });

  final String provider;
  final OAuthLoginNoticeType type;
}

/// Thrown by a repository when a login attempt was superseded while its token
/// exchange was in flight, so it neither saves an account nor reports success.
class OAuthAttemptSuperseded implements Exception {
  const OAuthAttemptSuperseded();
}

/// One provider login attempt. Identity stays stable even after the attempt is
/// superseded, so late async work can tell whether it still owns the login.
class OAuthLoginAttempt {
  OAuthLoginAttempt({
    required this.id,
    required this.provider,
    required this.state,
    this.codeVerifier = '',
  });

  final int id;
  final String provider;
  final String state;
  final String codeVerifier;

  bool _active = true;
  Completer<void>? _exchange;
  bool failedNotified = false;

  bool get isActive => _active;

  bool get isExchanging => _exchange != null;

  /// Completes when the exchange currently in flight settles, or `null` when
  /// no exchange is running.
  Future<void>? get exchangeDone => _exchange?.future;

  void beginExchange() {
    _exchange = Completer<void>();
  }

  void endExchange() {
    final Completer<void>? exchange = _exchange;
    _exchange = null;
    if (exchange != null && !exchange.isCompleted) {
      exchange.complete();
    }
  }

  void _deactivate() {
    _active = false;
    endExchange();
  }
}

/// Binds a loopback callback server, retrying [SocketException] briefly.
///
/// Windows can keep the port unavailable for a moment while an accepted
/// connection from the old listener is still being torn down. Five attempts
/// spaced by 250 ms cover about one second before the original failure is
/// rethrown.
Future<HttpServer> bindCallbackServerWithRetry(
  Future<HttpServer> Function() bind, {
  int attempts = 5,
  Duration retryDelay = const Duration(milliseconds: 250),
}) async {
  for (int attempt = 0; attempt < attempts; attempt++) {
    try {
      return await bind();
    } on SocketException {
      if (attempt == attempts - 1) rethrow;
      await Future<void>.delayed(retryDelay);
    }
  }
  throw StateError('unreachable');
}

/// One in-flight OAuth attempt across all three account providers.
///
/// AniList, Shikimori and MyAnimeList all open a loopback listener; only one
/// attempt may own a login at a time. Starting a new attempt cancels the
/// previous provider's listener and clears its state before the new listener
/// binds, so a callback can never reach a stale handler.
class OAuthLoginCoordinator {
  OAuthLoginCoordinator({Logger? logger}) : _logger = logger;

  final Logger? _logger;

  static final OAuthLoginCoordinator _fallback = OAuthLoginCoordinator();

  Logger? get _resolvedLogger {
    if (_logger != null) return _logger;
    if (sl.isRegistered<Logger>()) return sl<Logger>();
    return null;
  }

  void _logCloseError(Object error, StackTrace stackTrace) {
    _resolvedLogger?.e(
      'Error closing the previous OAuth login listener: $error',
      stackTrace: stackTrace,
    );
  }

  /// The locator singleton in the app, or a per-isolate fallback for tests
  /// that construct repositories directly without registering the locator.
  static OAuthLoginCoordinator resolve() {
    if (sl.isRegistered<OAuthLoginCoordinator>()) {
      return sl<OAuthLoginCoordinator>();
    }
    return _fallback;
  }

  Future<void> _tail = Future<void>.value();
  _ActiveLogin? _active;

  OAuthLoginAttempt? get activeAttempt => _active?.attempt;

  bool isCurrent(OAuthLoginAttempt? attempt) =>
      attempt != null && identical(_active?.attempt, attempt) && attempt.isActive;

  /// Starts [provider]'s attempt, superseding the previous owner first.
  ///
  /// [cancel] closes the previous attempt's listener and clears its state;
  /// [bind] runs inside the same queue so a later start waits for this listen
  /// to be ready before it cancels or binds. Errors while closing are caught
  /// and logged so a broken old listener never blocks the new login.
  Future<OAuthLoginAttempt> start({
    required String provider,
    required String state,
    String codeVerifier = '',
    required Future<void> Function() cancel,
    required Future<void> Function(OAuthLoginAttempt attempt) bind,
  }) async {
    final Future<void> previous = _tail;
    final Completer<void> gate = Completer<void>();
    _tail = gate.future;
    await previous;
    try {
      final _ActiveLogin? old = _active;
      if (old != null) {
        old.attempt._deactivate();
        _active = null;
        try {
          await old.cancel();
        } catch (error, stackTrace) {
          _logCloseError(error, stackTrace);
        }
      }
      final OAuthLoginAttempt attempt = OAuthLoginAttempt(
        id: _nextId++,
        provider: provider,
        state: state,
        codeVerifier: codeVerifier,
      );
      _active = _ActiveLogin(attempt, cancel);
      try {
        await bind(attempt);
      } catch (_) {
        attempt._deactivate();
        if (identical(_active?.attempt, attempt)) {
          _active = null;
        }
        rethrow;
      }
      return attempt;
    } finally {
      gate.complete();
    }
  }

  /// Marks [attempt] finished. Only clears the global owner when [attempt] is
  /// still the current one, so a late old attempt cannot release a new login.
  void finish(OAuthLoginAttempt attempt) {
    attempt._deactivate();
    if (identical(_active?.attempt, attempt)) {
      _active = null;
    }
  }

  int _nextId = 0;
}

class _ActiveLogin {
  _ActiveLogin(this.attempt, this.cancel);

  final OAuthLoginAttempt attempt;
  final Future<void> Function() cancel;
}
