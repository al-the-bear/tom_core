/// The key-recovery sign-in: a restricted session for an account holding the
/// tenant's key right while the tenant's own key cannot be used.
///
/// `TomAuthenticationServer.authenticateKeyRecovery` opens it; this library
/// holds what it asks and the credential it reads. The right itself, the
/// lockout a wrong code counts towards and the tenant's sign-in policies are
/// the application's (Tom UAM's), handed to the framework as the hooks below.
library;

import 'dart:convert';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../little_things/server_exception.dart';

import 'sessions.dart';
import 'tenant_key_encryption.dart';
import 'two_factor.dart';
import 'two_factor_recovery_codes.dart';

/// What a key-recovery sign-in presents: the account's [password] and one
/// of its key-recovery one-time passwords ([code]).
class TomKeyRecoveryCredential {
  /// The credential.
  const TomKeyRecoveryCredential({required this.password, required this.code});

  /// The account's password.
  final String password;

  /// A key-recovery one-time password (`TomKeyRecoveryCodes`).
  final String code;

  /// The submission form: JSON `{"password": ..., "code": ...}`, carried in
  /// `TomAuthenticationMessage.password`.
  String toSubmission() => jsonEncode({'password': password, 'code': code});

  /// The credential of [submission], or `null` when it is malformed.
  static TomKeyRecoveryCredential? fromSubmission(String submission) {
    try {
      final decoded = jsonDecode(submission);
      if (decoded is! Map) return null;
      final password = decoded['password'];
      final code = decoded['code'];
      if (password is! String || code is! String) return null;
      return TomKeyRecoveryCredential(password: password, code: code);
    } on FormatException {
      return null;
    }
  }
}

/// The hooks and checks of a key-recovery sign-in.
abstract final class TomKeyRecoverySignIn {
  /// Answers whether [principal] holds the tenant's key right
  /// (`uam.tenant.keys` in Tom UAM). `null`: nobody does — key recovery is
  /// closed until an application installs its check.
  static Future<bool> Function(TomPrincipal principal)?
  globalSettingHoldsKeyRight;

  /// Counts a wrong key-recovery code as a wrong second-factor code towards
  /// the account's lockout. `null`: nothing counts it.
  static Future<void> Function(TomPrincipal principal)? globalSettingWrongCode;

  /// The tenant's sign-in policies on a key-recovery sign-in: answers the
  /// key of a block outcome, or `null` to let it in. A factor requirement is
  /// met — the one-time password is the second factor. `null`: no policy.
  static Future<String?> Function(TomPrincipal principal)?
  globalSettingSignInPolicy;

  /// Answers whether [tenant]'s own key cannot be used. `null`: the
  /// installed `TomTenantKeyEncryption` decides — its check fails, or the
  /// emergency key stands in.
  static Future<bool> Function(String tenant)? globalSettingKeyUnusable;

  /// Whether [principal] holds the key right.
  static Future<bool> holdsKeyRight(TomPrincipal principal) async =>
      await globalSettingHoldsKeyRight?.call(principal) ?? false;

  /// Counts a wrong code for [principal].
  static Future<void> wrongCode(TomPrincipal principal) async =>
      globalSettingWrongCode?.call(principal);

  /// The block key a sign-in policy answers for [principal], or `null`.
  static Future<String?> signInPolicyBlock(TomPrincipal principal) async =>
      globalSettingSignInPolicy?.call(principal);

  /// Whether [tenant]'s own key cannot be used.
  static Future<bool> keyUnusable(String tenant) async {
    final hook = globalSettingKeyUnusable;
    if (hook != null) return hook(tenant);
    final encryption = TomTenantKeyEncryption.current;
    if (encryption == null) return false;
    final check = await encryption.check(tenant);
    return !check.ok || check.isTemporary;
  }

  /// The holder [context]'s principal lost the key right: its whole set of
  /// key-recovery codes is revoked and its key-recovery sessions end
  /// ([TomSessionEndCause.revoked]).
  static Future<void> revokeHolder(Tom2FAContext context) async {
    await TomKeyRecoveryCodes.revoke(context);
    final sessions = TomSessions.current;
    if (sessions == null) return;
    for (final session in await sessions.listFor(context.principal.username)) {
      if (session.kind == TomSessionKind.keyRecovery) {
        await sessions.end(session.id, TomSessionEndCause.revoked);
      }
    }
  }

  /// A refusal keyed `login.error.key_recovery.<suffix>`.
  static TomLoginException refused(
    String suffix,
    String message, {
    TomLoginFailure reason = TomLoginFailure.accountProblem,
  }) => TomLoginException(
    'login.error.key_recovery.$suffix',
    message,
    reason: reason,
  );
}
