/// Recovery codes: the way back into an account whose second factor is lost.
///
/// A user who signs in with an authenticator app or a passkey loses the
/// account with the phone, unless they hold something else. Recovery codes are
/// that something: a set of one-time codes, shown once when they are made, to
/// be printed or kept in a password manager.
///
/// ## What is stored
///
/// Only their SHA-256 hashes, in the user's [Tom2FAEnrolmentStore] as one
/// enrolment of type [TomRecoveryCodes.mechanismType]. A fast hash is the right
/// one here, as for API keys: each code carries 80 random bits, so there is no
/// dictionary to search and nothing a slow hash would add.
///
/// ## The rules
///
/// - **Single use.** A code that signs in is removed from the set.
/// - **Regenerated as a set.** [TomRecoveryCodes.regenerate] replaces every
///   code the user held with a fresh set; there is no adding one code.
/// - **An answer to a challenge, not a factor of its own.** A pending
///   challenge for any mechanism is answered with a recovery code through
///   `TomAuthenticationServer.authenticateRecoveryCode`, under the same
///   attempt counting as the challenged factor. The recovery enrolment is
///   never the one a login is challenged for.
library;

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../little_things/server_exception.dart';
import 'two_factor.dart';
import 'two_factor_enrolment.dart';

/// Makes, checks and spends a user's recovery codes.
///
/// The set of [mechanismType]; [TomKeyRecoveryCodes] is a second set of the
/// same kind, the one-time passwords of a key-recovery sign-in.
abstract final class TomRecoveryCodes {
  /// The enrolment type the hashed set is stored under.
  static const String mechanismType = 'recovery_code';

  /// The enrolment id of the set: one per user, so a regeneration replaces it.
  static const String enrolmentId = mechanismType;

  /// The key of the hash list in [Tom2FAEnrolment.secretData].
  static const String codeHashesKey = TomOneTimeCodeSet.codeHashesKey;

  static final TomOneTimeCodeSet _set = TomOneTimeCodeSet(mechanismType);

  /// How many codes a set holds.
  static int get globalSettingCount => _set.count;
  static set globalSettingCount(int count) => _set.count = count;

  /// Makes a fresh set of [globalSettingCount] codes for [context]'s principal,
  /// stores their hashes in place of any set held before, and returns the
  /// codes — the only time they exist in plain text. Show them once.
  ///
  /// Throws `login.error.2fa.no-enrolment-store` when no
  /// [Tom2FAEnrolmentStore] is installed: a code that cannot be stored would
  /// be one the user writes down and can never use.
  static Future<List<String>> regenerate(Tom2FAContext context) =>
      _set.regenerate(context);

  /// How many unused codes [context]'s principal holds; 0 without a set or
  /// without a store.
  static Future<int> remaining(Tom2FAContext context) =>
      _set.remaining(context);

  /// Whether [submitted] is one of [context]'s principal's unused codes; when
  /// it is, it is removed, so it never works again.
  ///
  /// The code is read as typed on paper: case, spaces and hyphens do not
  /// matter.
  static Future<bool> consume(Tom2FAContext context, String submitted) =>
      _set.consume(context, submitted);

  /// The hash a code is stored as: SHA-256, hex, of the code with case,
  /// spaces and hyphens removed.
  static String hash(String code) => TomOneTimeCodeSet.hash(code);

  /// [code] as it is hashed: upper case, without spaces and hyphens.
  static String normalise(String code) => TomOneTimeCodeSet.normalise(code);
}

/// The one-time passwords of a key-recovery sign-in
/// (`TomKeyRecoverySignIn`): a set of the holder's own, stored hashed like
/// [TomRecoveryCodes] under [mechanismType], each good for one use, the whole
/// set revoked at once when the holder loses the tenant's key right.
abstract final class TomKeyRecoveryCodes {
  /// The enrolment type the hashed set is stored under.
  static const String mechanismType = 'key_recovery_code';

  static final TomOneTimeCodeSet _set = TomOneTimeCodeSet(mechanismType);

  /// How many codes a set holds.
  static int get globalSettingCount => _set.count;
  static set globalSettingCount(int count) => _set.count = count;

  /// Makes a fresh set for [context]'s principal in place of any held
  /// before and returns the codes, the only time they exist in plain text.
  static Future<List<String>> regenerate(Tom2FAContext context) =>
      _set.regenerate(context);

  /// How many unused codes [context]'s principal holds.
  static Future<int> remaining(Tom2FAContext context) =>
      _set.remaining(context);

  /// Whether [submitted] is one of the unused codes; a match is spent.
  static Future<bool> consume(Tom2FAContext context, String submitted) =>
      _set.consume(context, submitted);

  /// Revokes the holder's whole set: no code of it works any more.
  static Future<void> revoke(Tom2FAContext context) => _set.revoke(context);
}

/// A set of one-time codes of one user, stored as their hashes in the user's
/// [Tom2FAEnrolmentStore] as the single enrolment of [mechanismType] — the
/// storage of [TomRecoveryCodes] and [TomKeyRecoveryCodes].
class TomOneTimeCodeSet {
  /// The set stored under [mechanismType], [count] codes when made.
  TomOneTimeCodeSet(this.mechanismType, {this.count = 10});

  /// The enrolment type (and id) the hashed set is stored under.
  final String mechanismType;

  /// How many codes a set holds.
  int count;

  /// The key of the hash list in [Tom2FAEnrolment.secretData].
  static const String codeHashesKey = 'codeHashes';

  /// The alphabet of a code: RFC 4648 base32 without the padding, so a code
  /// read aloud or typed from paper has no case to get wrong.
  static const String _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  /// Characters per code: 16 base32 characters, 80 bits.
  static const int _length = 16;

  /// Accounts with a spend in progress, so two requests presenting one code
  /// in this process cannot both be answered before either removed it.
  static final Map<String, Completer<void>> _inProgress = {};

  /// A fresh set in place of any held before; the codes in plain text.
  Future<List<String>> regenerate(Tom2FAContext context) async {
    final store = _requireStore();
    final codes = [for (var i = 0; i < count; i++) _newCode()];
    await _write(store, context, [for (final code in codes) hash(code)]);
    return codes;
  }

  /// How many unused codes [context]'s principal holds.
  Future<int> remaining(Tom2FAContext context) async =>
      (await _hashesOf(context)).length;

  /// Removes the whole set.
  Future<void> revoke(Tom2FAContext context) async {
    final store = Tom2FAEnrolmentStore.resolve();
    if (store == null) return;
    await store.remove(context, mechanismType);
  }

  /// Whether [submitted] is one of the unused codes; a match is removed.
  Future<bool> consume(Tom2FAContext context, String submitted) async {
    final store = Tom2FAEnrolmentStore.resolve();
    if (store == null) return false;
    final account =
        '$mechanismType/${Tom2FAEnrolmentStore.principalKeyOf(context)}';
    final submittedHash = hash(submitted);

    // Serialised per account in this process: the read and the write below
    // are two calls on the store, and the second presentation of one code
    // must read what the first wrote.
    for (
      var running = _inProgress[account];
      running != null;
      running = _inProgress[account]
    ) {
      await running.future;
    }
    final spent = Completer<void>();
    _inProgress[account] = spent;
    try {
      final hashes = await _hashesOf(context);
      final match = hashes.indexWhere(
        (stored) => _constantTimeEquals(stored, submittedHash),
      );
      if (match < 0) return false;
      await _write(store, context, [...hashes]..removeAt(match));
      return true;
    } finally {
      _inProgress.remove(account);
      spent.complete();
    }
  }

  /// The hash a code is stored as: SHA-256, hex, of the code with case,
  /// spaces and hyphens removed.
  static String hash(String code) =>
      sha256.convert(utf8.encode(normalise(code))).toString();

  /// [code] as it is hashed: upper case, without spaces and hyphens.
  static String normalise(String code) =>
      code.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');

  Future<void> _write(
    Tom2FAEnrolmentStore store,
    Tom2FAContext context,
    List<String> hashes,
  ) => store.store(
    context,
    Tom2FAEnrolment(
      type: mechanismType,
      enrolmentId: mechanismType,
      secretData: {codeHashesKey: hashes},
    ),
  );

  Future<List<String>> _hashesOf(Tom2FAContext context) async {
    final store = Tom2FAEnrolmentStore.resolve();
    if (store == null) return const [];
    for (final enrolment in await store.enrolmentsFor(context)) {
      if (enrolment.type != mechanismType) continue;
      final hashes = enrolment.secretData[codeHashesKey];
      if (hashes is List) return [for (final h in hashes) '$h'];
    }
    return const [];
  }

  static Tom2FAEnrolmentStore _requireStore() {
    final store = Tom2FAEnrolmentStore.resolve();
    if (store == null) {
      throw TomLoginException(
        'login.error.2fa.no-enrolment-store',
        'One-time codes need a Tom2FAEnrolmentStore, and none is installed',
        reason: TomLoginFailure.providerError,
      );
    }
    return store;
  }

  /// A code in four groups of four, `ABCD-EFGH-IJKL-MNOP`, from the
  /// framework's CSPRNG.
  static String _newCode() {
    // 16 base32 characters need 80 bits: 10 bytes.
    final bytes = RsaKeyHelper.getSecureRandom().nextBytes(10);
    var bits = 0;
    var value = 0;
    final out = StringBuffer();
    for (final byte in bytes) {
      value = (value << 8) | byte;
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        out.write(_alphabet[(value >> bits) & 31]);
      }
    }
    final code = out.toString();
    assert(code.length == _length);
    return [
      for (var i = 0; i < _length; i += 4) code.substring(i, i + 4),
    ].join('-');
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return difference == 0;
  }
}
