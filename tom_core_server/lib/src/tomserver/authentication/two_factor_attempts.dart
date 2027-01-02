/// The record of which interim two-factor tokens were already answered.
///
/// ## What the pending sign-in already bounds
///
/// The wrong-code count of a challenge is the pending sign-in's
/// (`TomPendingSignIn`): a record every node shares, whose count is spent with
/// a compare-and-swap before the mechanism is asked, and which the accepted
/// answer takes. However a client orders its requests, and whichever node
/// receives them, a challenge admits at most its `attemptsAllowed` answers.
///
/// ## What this store adds
///
/// Each interim token answered once. A wrong answer mints the next token of
/// the chain; presenting an earlier token again is a replay, and the store
/// refuses it with `login.error.2fa.challenge-already-answered` before the
/// count is touched. The fact it records — *this token has been answered* — is
/// keyed by the token's fingerprint, so it needs no challenge id and no
/// per-user counter.
///
/// [Tom2FAAttemptStore] is a seam: [Tom2FAMemoryAttemptStore] is installed by
/// default and is per process; a cluster installs `TomSqlTwoFactorAttemptStore`, so
/// a replay to another node is refused too. A deployment that wants no replay
/// record installs a store whose [Tom2FAAttemptStore.spend] always answers
/// `true`; the pending sign-in's count still bounds the guesses.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

/// One presentation of an interim two-factor token, offered to the store.
///
/// Carries more than the fingerprint the default store keys on, because the
/// seam is also where a deployment would put a per-principal rate limit — the
/// other remedy for the same attack — and such a limiter needs to know whose
/// attempt it is refusing.
class Tom2FAAttempt {
  /// Describes one presentation.
  const Tom2FAAttempt({
    required this.fingerprint,
    required this.username,
    required this.challengeType,
    required this.notAfter,
  });

  /// A stable, opaque identifier for the presented token.
  ///
  /// A digest rather than the token — see [tom2FATokenFingerprint]. An attempt
  /// log is not a place to keep usable bearer credentials, and a store is
  /// exactly the sort of thing a deployment points at shared infrastructure.
  final String fingerprint;

  /// Who the chain belongs to, as the token's subject names them.
  final String username;

  /// The mechanism the challenge belongs to (`'totp'`, `'sms'`, …).
  final String challengeType;

  /// When the challenge lapses.
  ///
  /// After it, every token in the chain is refused for being expired, so a
  /// record older than this bounds nothing and a store may drop it.
  final DateTime notAfter;

  @override
  String toString() =>
      'Tom2FAAttempt($username/$challengeType, expires $notAfter)';
}

/// Records which interim two-factor tokens have already been answered.
///
/// Resolved through [resolve], so a deployment installs one as a bean the way
/// it installs a `Tom2FAEnrolmentStore` (G-DI-3). Unlike that one, a missing
/// installation does not mean "the feature is off": the default is
/// [Tom2FAMemoryAttemptStore], because a bound that has to be opted into is a
/// bound most deployments will not have.
abstract class Tom2FAAttemptStore {
  /// Records [attempt] and reports whether this token had **not** been answered
  /// before.
  ///
  /// `true` lets the verification proceed; `false` refuses it with
  /// `login.error.2fa.challenge-already-answered`. One call rather than a
  /// separate check and write, so that two requests racing on one token cannot
  /// both be told they are the first — an implementation over shared storage
  /// makes this atomic (an insert whose unique key is the fingerprint, and a
  /// duplicate-key error read as `false`).
  ///
  /// Called **before** the mechanism is asked, so a refused replay costs the
  /// attacker a request and buys them no information.
  Future<bool> spend(Tom2FAAttempt attempt);

  /// The installed store, or the process-wide default.
  ///
  /// Never `null`: an absent installation is a single-process deployment, not a
  /// deployment that wants no bound. A deployment that does want none installs
  /// a store that always answers `true`.
  static Tom2FAAttemptStore resolve() {
    final installed = TomBean.getBeanByType(Tom2FAAttemptStore);
    return installed is Tom2FAAttemptStore
        ? installed
        : Tom2FAMemoryAttemptStore.shared;
  }
}

/// The default store: a map in this process.
///
/// **Per process, and says so.** In a load-balanced cluster each node bounds
/// only the answers that reach it, so the effective allowance is the
/// challenge's times the number of nodes. Finite, which is the property that
/// matters, and a deployment that wants the exact cap installs a store its
/// nodes share.
///
/// Entries are pruned as they are written rather than on a timer: a record
/// whose challenge has lapsed bounds nothing — every token in that chain is
/// already refused as expired — so the map cannot grow beyond the tokens
/// answered inside one challenge validity.
class Tom2FAMemoryAttemptStore implements Tom2FAAttemptStore {
  /// The process-wide instance [Tom2FAAttemptStore.resolve] falls back to.
  static final Tom2FAMemoryAttemptStore shared = Tom2FAMemoryAttemptStore();

  final Map<String, DateTime> _answered = {};

  /// How many records are held. Test-support, and a size to assert on.
  int get size => _answered.length;

  @override
  Future<bool> spend(Tom2FAAttempt attempt) async {
    _pruneLapsed();
    if (_answered.containsKey(attempt.fingerprint)) return false;
    // Recorded even when already lapsed, then pruned by the next call: the
    // branch that skipped recording it would be one more thing to get right,
    // and this path costs one map write on a token that was refused anyway.
    _answered[attempt.fingerprint] = attempt.notAfter;
    _pruneLapsed();
    return true;
  }

  /// Discards every record. Test-support only.
  void clear() => _answered.clear();

  void _pruneLapsed() {
    final now = tomNow();
    _answered.removeWhere((_, notAfter) => !now.isBefore(notAfter));
  }
}

/// A stable, opaque identifier for [tokenString].
///
/// SHA-256 of the encoded token. The digest, not the token: a store is a place
/// a deployment points at shared infrastructure, and an attempt log holding
/// usable bearer credentials would be a worse hazard than the one it closes.
///
/// Two byte-identical tokens have one fingerprint, which is the right reading —
/// they are the same token, and the second presentation of it is the replay
/// this exists to refuse.
String tom2FATokenFingerprint(String tokenString) =>
    sha256.convert(utf8.encode(tokenString)).toString();
