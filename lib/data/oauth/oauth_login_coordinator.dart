// External dependencies
import 'dart:async';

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

  bool get isActive => _active;

  void _deactivate() {
    _active = false;
  }
}

/// One in-flight OAuth attempt across all three account providers.
///
/// AniList, Shikimori and MyAnimeList all open a loopback listener; only one
/// attempt may own a login at a time. Starting a new attempt cancels the
/// previous provider's listener and clears its state before the new listener
/// binds, so a callback can never reach a stale handler.
class OAuthLoginCoordinator {
  OAuthLoginCoordinator();

  static final OAuthLoginCoordinator _fallback = OAuthLoginCoordinator();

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
  /// [cancel] closes the previous attempt's listener and clears its state; it
  /// runs to completion before the new attempt is returned so the new bind can
  /// reuse the same port.
  Future<OAuthLoginAttempt> start({
    required String provider,
    required String state,
    String codeVerifier = '',
    required Future<void> Function() cancel,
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
        } catch (_) {
          // A listener that is already gone must not block the new login.
        }
      }
      final OAuthLoginAttempt attempt = OAuthLoginAttempt(
        id: _nextId++,
        provider: provider,
        state: state,
        codeVerifier: codeVerifier,
      );
      _active = _ActiveLogin(attempt, cancel);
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
