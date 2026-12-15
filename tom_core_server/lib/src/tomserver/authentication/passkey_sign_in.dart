/// Passkeys as a sign-in of their own: no username, no password, no further
/// factor.
///
/// [TomWebAuthn2FAService] asks for a passkey **after** a password. A passkey
/// can carry the whole sign-in instead, when two things hold:
///
/// - it is **discoverable** (made with a required resident key), so the
///   authenticator finds it without the server naming it — the page asks for
///   "a passkey for this site" before anyone typed a username;
/// - it is used with **user verification** required, so the answer proves the
///   device (something held) and its PIN or biometric (something known or
///   inherent). That is two factors, and the login completes without a
///   challenge ([TomAuthenticationInfo.secondFactorSatisfied]).
///
/// ## The ceremony
///
/// 1. A signed-in user registers a sign-in passkey:
///    [TomPasskeySignIn.beginRegistration], then
///    [TomPasskeySignIn.confirmRegistration], which stores it in the user's
///    [Tom2FAEnrolmentStore] as a `webauthn` enrolment — so it also answers a
///    passkey second-factor challenge.
/// 2. The sign-in page asks [TomPasskeySignIn.beginSignIn] for request options:
///    a fresh challenge, no allowed credentials, user verification required and
///    conditional mediation, so the browser offers the passkeys in the username
///    field's autofill.
/// 3. The browser's answer goes to `TomAuthenticationServer.authenticatePasskey`,
///    which hands it as a [TomPasskeyCredential] to the configured
///    [TomAuthenticationService] — a [TomPasskeyAuthenticationService] wrapping
///    the deployment's own. It spends the challenge, finds the credential by
///    its id, verifies the signature, the user handle and the user-verified
///    flag, and asks the deployment's [TomExternalIdentityDirectory] for the
///    account — the same question an OAuth sign-in asks.
library;

import 'dart:convert';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../little_things/server_exception.dart';
import 'authentication_server.dart';
import 'oauth_authentication_service.dart';
import 'two_factor.dart';
import 'two_factor_enrolment.dart';
import 'two_factor_webauthn.dart';

// =============================================================================
// THE CREDENTIAL
// =============================================================================

/// A passkey's answer to a sign-in request, as the credential of a login
/// ([TomAuthenticationData.key]).
class TomPasskeyCredential {
  /// The browser's `PublicKeyCredential`, in the submission form
  /// ([TomWebAuthnAuthenticationResponse.toSubmission]).
  final String submission;

  /// Wraps an answer.
  const TomPasskeyCredential(this.submission);

  @override
  String toString() => 'TomPasskeyCredential';
}

// =============================================================================
// ISSUED CHALLENGES
// =============================================================================

/// The challenges [TomPasskeySignIn.beginSignIn] issued and not yet spent.
///
/// A sign-in without a username has no interim token to carry its challenge:
/// nobody is known yet. So the server remembers it, and spends it once — an
/// answer signed over a challenge this server did not issue, or one already
/// used, is refused. A seam for the same reason as `Tom2FAAttemptStore`: the
/// default is per process, and a cluster installs a store its nodes share.
abstract class TomPasskeyChallengeStore {
  /// Records [challenge] as issued, answerable until [notAfter].
  Future<void> issue(String challenge, DateTime notAfter);

  /// Removes [challenge] and answers whether it was issued and is still
  /// answerable. One call, so two answers racing on one challenge cannot both
  /// be told they are first.
  Future<bool> spend(String challenge);

  /// The installed store, or [TomMemoryPasskeyChallengeStore.shared].
  static TomPasskeyChallengeStore resolve() {
    final installed = TomBean.getBeanByType(TomPasskeyChallengeStore);
    return installed is TomPasskeyChallengeStore
        ? installed
        : TomMemoryPasskeyChallengeStore.shared;
  }
}

/// The default [TomPasskeyChallengeStore]: a map in this process.
///
/// **Per process**: on several nodes, the answer has to reach the node that
/// issued its challenge, or a shared store is installed.
class TomMemoryPasskeyChallengeStore implements TomPasskeyChallengeStore {
  /// The process-wide instance [TomPasskeyChallengeStore.resolve] falls back to.
  static final TomMemoryPasskeyChallengeStore shared =
      TomMemoryPasskeyChallengeStore();

  final Map<String, DateTime> _issued = {};

  /// How many challenges are held. Test support.
  int get size => _issued.length;

  @override
  Future<void> issue(String challenge, DateTime notAfter) async {
    _pruneLapsed();
    _issued[challenge] = notAfter.toUtc();
  }

  @override
  Future<bool> spend(String challenge) async {
    _pruneLapsed();
    return _issued.remove(challenge) != null;
  }

  /// Discards every challenge. Test support only.
  void clear() => _issued.clear();

  void _pruneLapsed() {
    final now = DateTime.now().toUtc();
    _issued.removeWhere((_, notAfter) => !now.isBefore(notAfter));
  }
}

// =============================================================================
// REGISTRATION AND REQUEST OPTIONS
// =============================================================================

/// Registers sign-in passkeys and issues the options of a sign-in.
abstract final class TomPasskeySignIn {
  /// How long a sign-in challenge stays answerable.
  static Duration globalSettingChallengeValidity = const Duration(minutes: 5);

  /// The request options of a sign-in without a username: a fresh challenge,
  /// recorded in the [TomPasskeyChallengeStore]; no allowed credentials, so
  /// the authenticator offers every discoverable passkey it holds for the
  /// relying party; user verification required; and [mediation] —
  /// [TomWebAuthnMediation.conditional] by default, the passkeys offered in the
  /// username field's autofill.
  ///
  /// Throws `login.error.passkey.not-configured` while
  /// [TomWebAuthn2FAService.globalSettingRelyingPartyId] is not set.
  static Future<TomWebAuthnRequestOptions> beginSignIn({
    TomWebAuthnMediation mediation = TomWebAuthnMediation.conditional,
  }) async {
    _requireRelyingParty();
    final challenge = TomWebAuthn2FAService.newChallenge();
    await TomPasskeyChallengeStore.resolve().issue(
      challenge,
      DateTime.now().toUtc().add(globalSettingChallengeValidity),
    );
    return TomWebAuthnRequestOptions(
      challenge: challenge,
      rpId: TomWebAuthn2FAService.globalSettingRelyingPartyId,
      timeoutMs: globalSettingChallengeValidity.inMilliseconds,
      userVerification: TomWebAuthnUserVerification.required,
      mediation: mediation,
    );
  }

  /// The creation options of a sign-in passkey for [context]'s principal,
  /// who is signed in: a required resident key, so it is discoverable, and
  /// required user verification.
  static Future<Tom2FAEnrolmentOffer> beginRegistration(Tom2FAContext context) {
    _requireRelyingParty();
    return TomWebAuthn2FAService.beginRegistration(
      context,
      residentKey: TomWebAuthnResidentKey.required,
      userVerification: TomWebAuthnUserVerification.required,
    );
  }

  /// Verifies the authenticator's answer to [offer] — the user-verified flag
  /// included — and stores the passkey in [context]'s principal's
  /// [Tom2FAEnrolmentStore]. Returns the stored enrolment.
  ///
  /// Throws `login.error.2fa.webauthn-registration-invalid` for an answer that
  /// does not verify, and `login.error.2fa.no-enrolment-store` when no store is
  /// installed.
  static Future<Tom2FAEnrolment> confirmRegistration(
    Tom2FAContext context,
    Tom2FAEnrolmentOffer offer,
    String submitted,
  ) async {
    final store = Tom2FAEnrolmentStore.resolve();
    if (store == null) {
      throw TomLoginException(
        'login.error.2fa.no-enrolment-store',
        'Passkeys need a Tom2FAEnrolmentStore, and none is installed',
        reason: TomLoginFailure.providerError,
      );
    }
    final enrolment = await TomWebAuthn2FAService.confirmRegistration(
      context,
      offer,
      submitted,
      userVerification: TomWebAuthnUserVerification.required,
      signIn: true,
    );
    await store.store(context, enrolment);
    return enrolment;
  }

  static void _requireRelyingParty() {
    if (TomWebAuthn2FAService.globalSettingRelyingPartyId.trim().isEmpty) {
      throw TomLoginException(
        'login.error.passkey.not-configured',
        'Passkey sign-in needs '
            'TomWebAuthn2FAService.globalSettingRelyingPartyId',
        reason: TomLoginFailure.providerError,
      );
    }
  }
}

// =============================================================================
// THE AUTHENTICATION SERVICE
// =============================================================================

/// A [TomAuthenticationService] that signs in with a [TomPasskeyCredential] and
/// hands every other credential to [delegate].
///
/// Installed in place of the deployment's service, wrapping it, as
/// `TomOAuthAuthenticationService` is:
///
/// ```dart
/// TomAuthenticationServer.globalSettingUserAuthenticationService =
///     TomPasskeyAuthenticationService(
///       directory: myAccounts,
///       delegate: myPasswordService,
///     );
/// ```
class TomPasskeyAuthenticationService implements TomAuthenticationService {
  /// The deployment's account lookup — given the username the passkey was
  /// registered for, the principal and its access-control definition.
  final TomExternalIdentityDirectory directory;

  /// The service that handles every other credential, typically the
  /// deployment's password service. `null` makes passkeys the only way in.
  final TomAuthenticationService? delegate;

  /// Creates the service.
  const TomPasskeyAuthenticationService({
    required this.directory,
    this.delegate,
  });

  @override
  Future<TomAuthenticationInfo> authenticateUser(
    TomAuthenticationData authData,
  ) async {
    final credential = authData.key;
    if (credential is! TomPasskeyCredential) return _passThrough(authData);

    final response = TomWebAuthnAuthenticationResponse.fromSubmission(
      credential.submission,
    );
    final challenge = response == null ? null : _challengeOf(response);
    // Spent before anything else is looked at: an answer to an unknown or used
    // challenge is refused without telling whose credential it named.
    if (response == null ||
        challenge == null ||
        !await TomPasskeyChallengeStore.resolve().spend(challenge)) {
      throw _refused('the sign-in request is unknown, expired or used');
    }

    final located = await _locate(response.id);
    final enrolment = located?.enrolment;
    final secret = enrolment?.secretData ?? const <String, Object?>{};
    final username = secret[TomWebAuthn2FAService.usernameKey];
    final userHandle = secret[TomWebAuthn2FAService.userHandleKey];
    if (located == null ||
        enrolment == null ||
        secret[TomWebAuthn2FAService.signInKey] != true ||
        username is! String ||
        username.isEmpty ||
        userHandle is! String ||
        // A discoverable credential names its user; one that names nobody, or
        // somebody else, is not this account's answer (WebAuthn Level 2 §7.2
        // step 6).
        response.userHandle != userHandle) {
      throw _refused('the passkey is not registered for sign-in');
    }

    final verified = TomWebAuthnVerifier.verifyAssertion(
      response: response,
      expectedChallenge: challenge,
      rpId: TomWebAuthn2FAService.globalSettingRelyingPartyId,
      allowedOrigins: TomWebAuthn2FAService.allowedOrigins,
      userVerification: TomWebAuthnUserVerification.required,
      publicKey: secret[TomWebAuthn2FAService.publicKeyKey] as String? ?? '',
      storedSignCount: TomWebAuthn2FAService.signCountOf(enrolment),
      expectedUserHandle: userHandle,
    );
    if (verified == null) throw _refused('the passkey answer does not verify');

    authData.username = username;
    final info = await directory.authenticatedPrincipalFor(username, authData);
    // The account the directory answers must be the one the passkey was
    // registered by: a username given to someone else since must not inherit
    // the passkey.
    if (info == null || info.principal.qualifiedId != located.principalKey) {
      throw _refused('the account of the passkey no longer exists');
    }

    await Tom2FAEnrolmentStore.resolve()?.store(
      Tom2FAContext(principal: info.principal),
      Tom2FAEnrolment(
        type: enrolment.type,
        enrolmentId: enrolment.enrolmentId,
        hint: enrolment.hint,
        enrolledAt: enrolment.enrolledAt,
        isPrimary: enrolment.isPrimary,
        secretData: {
          ...secret,
          TomWebAuthn2FAService.signCountKey: verified.signCount,
        },
      ),
    );
    info.secondFactorSatisfied = true;
    return info;
  }

  /// The challenge the browser signed, read from the client data; `null` when
  /// it is unreadable. Verified against what was signed by
  /// [TomWebAuthnVerifier.verifyAssertion].
  static String? _challengeOf(TomWebAuthnAuthenticationResponse response) {
    final bytes = TomBase64Url.decode(response.clientDataJson);
    if (bytes == null) return null;
    try {
      final clientData = jsonDecode(utf8.decode(bytes));
      final challenge = clientData is Map ? clientData['challenge'] : null;
      return challenge is String && challenge.isNotEmpty ? challenge : null;
    } on FormatException {
      return null;
    }
  }

  static Future<Tom2FALocatedEnrolment?> _locate(String credentialId) async {
    final store = Tom2FAEnrolmentStore.resolve();
    if (store is! Tom2FAEnrolmentLookup) {
      throw TomLoginException(
        'login.error.passkey.no-lookup',
        'Passkey sign-in needs a Tom2FAEnrolmentStore that implements '
            'Tom2FAEnrolmentLookup, and none is installed',
        reason: TomLoginFailure.providerError,
      );
    }
    return (store as Tom2FAEnrolmentLookup).findByEnrolmentId(
      TomWebAuthn2FAService.enrolmentIdOf(credentialId),
    );
  }

  /// One key for every refusal, so the answer does not tell an attacker which
  /// check failed; the reason goes to the server's log only.
  static TomLoginException _refused(String why) => TomLoginException(
    'login.error.passkey.invalid',
    'The passkey sign-in was refused: $why',
    reason: TomLoginFailure.accountProblem,
  );

  Future<TomAuthenticationInfo> _passThrough(
    TomAuthenticationData authData,
  ) async {
    final next = delegate;
    if (next == null) {
      throw TomLoginException(
        'login.error.passkey.credential-not-supported',
        'This deployment signs in with passkeys only, and the login carried a '
            '${authData.key.runtimeType}',
        reason: TomLoginFailure.providerError,
      );
    }
    return next.authenticateUser(authData);
  }
}
