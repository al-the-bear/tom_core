import 'package:shelf/shelf.dart' show Request;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../audit/audit_record.dart';
import '../audit/audit_trail.dart';
import '../authorization/authorization_cache.dart';
import '../little_things/server_exception.dart';
import '../preferences/user_preferences_service.dart';
import 'jwt_keys.dart';
import 'key_recovery_session.dart';
import 'sessions.dart';
import 'tenant_issuers.dart';
import 'application_encryption_keys.dart';
import 'sign_in_organization.dart';
import 'key_challenge_sign_in.dart';
import 'workload_identity_sign_in.dart';
import 'passkey_sign_in.dart';
import 'pending_sign_in.dart';
import 'sign_in_decisions.dart';
import 'two_factor.dart';
import 'two_factor_attempts.dart';
import 'two_factor_enrolment.dart';
import 'two_factor_policy.dart';
import 'two_factor_recovery_codes.dart';

/// Marks a class as an authentication adaptor and constrains which login flows
/// it participates in.
///
/// [guestOnly] restricts the adaptor to guest logins; [userOnly] restricts it
/// to authenticated-user logins. Leaving both `false` (the default) makes the
/// adaptor eligible for either flow. The annotation is reflection-discoverable,
/// so a runtime can enumerate the registered adaptors and route a login to the
/// right one.
@tomReflector
class TomAuthenticationAdaptor {
  /// Whether this adaptor handles only guest logins.
  final bool guestOnly;

  /// Whether this adaptor handles only authenticated-user logins.
  final bool userOnly;

  /// Creates an adaptor marker; defaults make it eligible for both flows.
  TomAuthenticationAdaptor({this.guestOnly = false, this.userOnly = false});
}

/// The data carried into a single authentication attempt.
///
/// A [TomAuthenticationServer] builds this from an incoming
/// `TomAuthenticationMessage` and passes it to the configured
/// [TomAuthenticationService]. It identifies *what* is being logged into
/// (organization / application / process / client) and *who* ([username]),
/// plus the credential ([key], e.g. the password) and the client locale
/// (language / country / timezone). The fields are mutable so a service can
/// enrich them while resolving the login.
@tomReflector
class TomAuthenticationData {
  /// The organization being logged into.
  String organization;

  /// The application being logged into.
  String application;

  /// The process (sub-context of the application) being logged into.
  String process;

  /// The client's language code.
  String language;

  /// The client's country code.
  String country;

  /// The client's timezone identifier.
  String timezone;

  /// The client (front-end) identifier the login originates from.
  String client;

  /// The login name of the user (or `"GUEST"` for guest logins).
  String username;

  /// The credential to verify (typically the password); `null` for guests.
  Object? key;

  /// Creates the data for one authentication attempt.
  TomAuthenticationData({
    required this.username,
    this.key,
    required this.organization,
    required this.application,
    required this.process,
    required this.language,
    required this.country,
    required this.timezone,
    required this.client,
  });
}

/// The contract an application implements to authenticate a login.
///
/// Implementations resolve the [TomAuthenticationData] against their user store
/// (database, directory, etc.) and return a [TomAuthenticationInfo] carrying the
/// authenticated principal and its access-control definition. On failure they
/// throw a [TomLoginException]. The default implementation,
/// [TomDummyAuthenticationService], accepts everything and is for scaffolding
/// only.
///
/// ## The implementation is the source of what the principal asserts
///
/// Everything the returned [TomPrincipal] carries is the implementation's
/// answer: the identity and its ids, the locale, the access-control
/// information, and the client limits — [TomPrincipal.cli], the enabled modules
/// and quotas the client's subscription grants. [TomAuthenticationServer]
/// reads no subscription store and consults no environment; it encodes what it
/// was handed into the tokens.
///
/// Two values are resolved after the credential is accepted, each because the
/// implementation is not their authority:
///
/// - [TomPrincipal.timezone], from the user's stored preference — a
///   server-held *preference* rather than a fact about the identity being
///   asserted; see `_applyStoredTimezone`.
/// - [TomPrincipal.cli], from the installed [TomClientLimitsProvider], when one
///   is installed — the seam a subscription service fills, so that what a
///   client bought is answered by the service that sells it. With no provider,
///   the implementation's answer stands; see `_applyClientLimits`.
@tomReflector
abstract class TomAuthenticationService {
  /// Authenticates [authData], returning the principal and its access rights,
  /// or throwing a [TomLoginException] when the login is rejected.
  Future<TomAuthenticationInfo> authenticateUser(
    TomAuthenticationData authData,
  );
}

/// The successful outcome of a [TomAuthenticationService.authenticateUser] call.
///
/// Pairs the authenticated [principal] (identity, locale, user record) with the
/// [acd] — the access-control definition (groups/roles) that
/// [TomAuthenticationServer] encodes into the issued authorization token.
class TomAuthenticationInfo {
  /// The authenticated principal (identity, locale, and user record).
  TomPrincipal principal;

  /// The principal's access-control definition (groups and roles).
  TomAccessControlDefinition acd;

  /// Whether the credential that produced this login already proved a second
  /// factor, so the login completes without a challenge — a passkey verified
  /// with user verification is something held *and* something known or
  /// biometric. Only a service that verified such a credential sets it.
  bool secondFactorSatisfied;

  /// Pairs an authenticated [principal] with its access-control definition.
  TomAuthenticationInfo(
    this.principal,
    this.acd, {
    this.secondFactorSatisfied = false,
  });
}

/// A no-op [TomAuthenticationService] that authenticates any non-`"GUEST"` user.
///
/// Provided as the default so a freshly scaffolded server can issue tokens
/// without a user store wired up. It logs an error on every call (unless
/// [showErrorMessage] is cleared) because relying on it outside scaffolding is a
/// mistake — replace it with a real [TomAuthenticationService] via
/// [TomAuthenticationServer.globalSettingUserAuthenticationService] /
/// [TomAuthenticationServer.globalSettingGuestAuthenticationService].
class TomDummyAuthenticationService implements TomAuthenticationService {
  /// Whether to log the "you are using the dummy service" error on each call.
  bool showErrorMessage = true;

  @override
  Future<TomAuthenticationInfo> authenticateUser(
    TomAuthenticationData authData,
  ) {
    TomPrincipal result = TomPrincipal(
      authenticated: authData.username != "GUEST",
      context: {},
      requires2FA: false,
      twoFactorType: null,
      clientId: 0,
      organization: authData.organization,
      organizationId: 0,
      application: authData.application,
      applicationId: 0,
      process: authData.process,
      processId: 0,
      language: authData.language,
      country: authData.country,
      clientCountry: authData.country,
      clientLanguage: authData.language,
      clientTimezone: authData.timezone,
      user: TomUser(
        id: '0',
        username: authData.username,
        firstname: "guest",
        lastname: "guest",
        attributes: {},
        timezone: "utc",
      ),
      aci: TomAccessControlInformation(),
    );
    if (showErrorMessage) {
      tomLog.error(
        "You are using TomDummyAuthenticationService. This is only acceptable while scaffolding the project. In any productive or product test situation this is an error.",
      );
    }
    return Future.syncValue(
      TomAuthenticationInfo(result, TomAccessControlDefinition()),
    );
  }
}

/// Orchestrates the server-side login flow and issues JWT tokens.
///
/// A server endpoint subclasses this and exposes [authenticateGuest] /
/// [authenticatePass1] / [authenticatePass2] as HTTP endpoints. Each takes a
/// `TomAuthenticationMessage` (the wire request), delegates credential checking
/// to the configured [TomAuthenticationService], and — on success — encodes the
/// resulting principal into two JWTs in the returned [TomAuthenticationResult]:
/// an authentication token (public claims) and an authorization token (public
/// claims plus the encrypted access-control payload).
///
/// Which service is used is selected per flow via the static
/// [globalSettingGuestAuthenticationService] /
/// [globalSettingUserAuthenticationService]; the tokens' issuer, audience and
/// key are [TomJwtSigning.current]'s.
@tomReflector
class TomAuthenticationServer {
  /// The service used for authenticated-user logins (pass 1).
  static TomAuthenticationService globalSettingUserAuthenticationService =
      TomDummyAuthenticationService();

  /// The service used for guest logins.
  static TomAuthenticationService globalSettingGuestAuthenticationService =
      TomDummyAuthenticationService();

  /// Authenticates a guest login via [globalSettingGuestAuthenticationService].
  Future<TomAuthenticationResult> authenticateGuest(
    TomAuthenticationMessage m,
  ) async {
    return await authenticateUser(m, true);
  }

  /// First authentication pass: validates user credentials via
  /// [globalSettingUserAuthenticationService] and issues tokens on success.
  ///
  /// [kind] opens a session of that kind — break-glass access, account
  /// recovery or installation setup: restricted to what [TomSessionKinds]
  /// allows, and asking no sign-in callout.
  Future<TomAuthenticationResult> authenticatePass1(
    TomAuthenticationMessage m, {
    TomSessionKind kind = TomSessionKind.interactive,
  }) async {
    return await authenticateUser(m, false, kind: kind);
  }

  /// Second authentication pass: answers the challenge issued by
  /// [authenticatePass1] and, on success, returns the completed token pair.
  ///
  /// The submitted factor travels in [TomAuthenticationMessage.password] — the
  /// message's credential slot — and the challenge itself is recovered from the
  /// **interim token the client presents as its bearer**, so no field had to be
  /// added to either wire type and no server-side pending-login record exists.
  /// [challengeToken] overrides that lookup; it defaults to the request zone's
  /// token, and tests pass one explicitly to run the pass without a zone.
  ///
  /// ## Outcomes
  ///
  /// - **Accepted** — a result whose token pair is exactly what a 2FA-free login
  ///   would have produced for this user: same claims, `requires2FA` cleared.
  /// - **Wrong answer, attempts left** — a result carrying
  ///   `login.error.2fa.invalid-code` *and a re-issued interim token* with the
  ///   attempt counter advanced. The client retries with that token.
  /// - **Wrong answer, attempts exhausted** — `login.error.2fa.attempts-exhausted`
  ///   and no token. That chain of tokens is burned; the client must restart at
  ///   pass 1.
  /// - **Lapsed or absent challenge** — `login.error.2fa.expired` /
  ///   `login.error.2fa.no-challenge`, likewise with no token.
  ///
  /// ## What the attempt counter does and does not bound
  ///
  /// The counter lives in the token and advances only along the chain of
  /// re-issued tokens. A **stateless** server holds no record of which interim
  /// tokens it has already answered, so it cannot tell a replay of an *earlier*
  /// token in the chain from the original presentation of it — and an earlier
  /// token is still within its validity and still carries its lower count.
  ///
  /// So the counter bounds a cooperative client (and gives a UI its "2 tries
  /// left"); it is **not** by itself a brute-force defence.
  ///
  /// What closes that is one recorded fact per token: *this one has been
  /// answered*. [Tom2FAAttemptStore] holds it, and this pass consults it before
  /// asking the mechanism anything, so each token in the chain is answerable
  /// exactly once and the chain admits exactly [Tom2FAChallenge.attemptsAllowed]
  /// guesses however the attacker orders it. A replay is refused with
  /// `login.error.2fa.challenge-already-answered` — including a replay of a
  /// *correct* answer, so one interim token cannot mint two sessions.
  ///
  /// The store is resolved rather than required: [Tom2FAMemoryAttemptStore] is
  /// the default and is per process, so a cluster bounds per node until a shared
  /// store is installed. The challenge's own short
  /// [Tom2FAChallengeSpec.validity] still bounds the chain in time on top of
  /// that.
  Future<TomAuthenticationResult> authenticatePass2(
    TomAuthenticationMessage m, {
    TomClientJwtToken? challengeToken,
  }) => _answerChallenge(m, challengeToken, (
    challenge,
    context,
    verificationData,
  ) async {
    final adaptor = Tom2FARegistry.lookup(challenge.type);
    if (adaptor == null) {
      throw TomLoginException(
        'login.error.2fa.unsupported-mechanism',
        'No adaptor is registered for two-factor mechanism '
            '"${challenge.type}"',
        reason: TomLoginFailure.providerError,
      );
    }
    return adaptor.verifySubmission(
      context,
      Tom2FASubmission(
        submitted: m.password,
        challenge: challenge.withConsumedAttempt(),
        verificationData: verificationData,
      ),
    );
  });

  /// Answers a pending two-factor challenge with one of the user's recovery
  /// codes ([TomRecoveryCodes]) instead of the challenged factor — the way in
  /// for a user whose phone or security key is lost.
  ///
  /// Everything but the check is [authenticatePass2]'s: the code travels in
  /// [TomAuthenticationMessage.password], the challenge in the interim token
  /// ([challengeToken] for tests), each token is answerable once, a wrong code
  /// spends an attempt and re-issues the token, and an accepted one completes
  /// the login. A code that signs in is used up.
  Future<TomAuthenticationResult> authenticateRecoveryCode(
    TomAuthenticationMessage m, {
    TomClientJwtToken? challengeToken,
  }) => _answerChallenge(
    m,
    challengeToken,
    (_, context, _) => TomRecoveryCodes.consume(context, m.password),
    recoveryCode: true,
  );

  /// The checks every answer to a pending challenge passes — a challenge is
  /// presented, has not lapsed, has attempts left, and this token has not been
  /// answered before — then [verify], then the outcome: tokens, a retry token,
  /// or exhaustion.
  Future<TomAuthenticationResult> _answerChallenge(
    TomAuthenticationMessage m,
    TomClientJwtToken? challengeToken,
    Future<bool> Function(
      Tom2FAChallenge challenge,
      Tom2FAContext context,
      Map<String, Object?> verificationData,
    )
    verify, {
    bool recoveryCode = false,
  }) async {
    try {
      final token = challengeToken ?? getFromCurrentZone<TomClientJwtToken>();
      if (token == null) {
        throw TomLoginException(
          'login.error.2fa.no-challenge',
          'No pending two-factor challenge was presented',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }

      final challenge = Tom2FAChallenge.fromClaims(token.payload);
      if (challenge == null) {
        throw TomLoginException(
          'login.error.2fa.no-challenge',
          'The presented token carries no two-factor challenge',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }
      if (challenge.isExpired()) {
        throw TomLoginException(
          'login.error.2fa.expired',
          'The two-factor challenge has expired',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }

      // The interim token carries the access-control payload pass 1 resolved,
      // so the completed session needs no second trip to the user store — and
      // the principal cannot be swapped for another between the passes.
      // Resolved here rather than after verification because the attempt store
      // is told whose attempt it is refusing, and decoding a payload has no
      // side effect to sequence against.
      final principal = TomBearerAuthentication.convertTokenPayloadToPrincipal(
        token,
      );

      // The pending sign-in the token names, on whichever node it began: the
      // challenge's mechanism, its verification data and its count live there.
      final pendingStore = TomPendingSignInStore.resolve();
      final pending = await _pendingRecordOf(
        token,
        principal,
        TomPendingStep.challenge,
        pendingStore,
      );
      if (pending.isExpired()) {
        await pendingStore.take(pending.tenant, pending.id);
        throw TomLoginException(
          'login.error.2fa.expired',
          'The two-factor challenge has expired',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }
      final type = pending.challengeType ?? challenge.type;
      // A sign-in policy that asked for a phishing-resistant factor is met by
      // none other — not by a recovery code either.
      if (pending.phishingResistant &&
          (recoveryCode || !TomSignInPolicies.isPhishingResistant(type))) {
        throw TomLoginException(
          'login.error.2fa.phishing-resistant-required',
          'A sign-in policy requires a phishing-resistant second factor',
          reason: TomLoginFailure.secondFactorRequired,
        );
      }

      // Before the record is touched: a replay of this very token is refused
      // at the cost of a request. The count itself is the pending record's.
      final fresh = await Tom2FAAttemptStore.resolve().spend(
        Tom2FAAttempt(
          fingerprint: tom2FATokenFingerprint(token.tokenString),
          username: principal.username,
          challengeType: challenge.type,
          notAfter: challenge.expiresAt,
        ),
      );
      if (!fresh) {
        throw TomLoginException(
          'login.error.2fa.challenge-already-answered',
          'This two-factor challenge token has already been answered',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }

      // The attempt is spent before the mechanism is asked anything, as one
      // compare-and-swap on the shared record: the wrong-code count holds
      // across nodes, and two answers cannot both spend the last attempt.
      final spent = await _spendAttempt(pendingStore, pending);
      final current = Tom2FAChallenge(
        type: type,
        hint: challenge.hint,
        attempt: spent.attempts - 1,
        attemptsAllowed: spent.attemptsAllowed,
        expiresAt: spent.expiresAt,
        clientData: challenge.clientData,
      );
      final consumed = current.withConsumedAttempt();
      final context = _contextFor(principal, m);
      final accepted = await verify(current, context, spent.verificationData);

      if (accepted) {
        // Used once: of two right answers racing on one challenge, only the
        // one that takes the record completes the sign-in.
        if (!await pendingStore.take(spent.tenant, spent.id)) {
          throw TomLoginException(
            'login.error.2fa.challenge-already-answered',
            'This two-factor challenge has already been answered',
            reason: TomLoginFailure.secondFactorInvalid,
          );
        }
        return await _issueTokens(
          principal,
          null,
          m,
          twoFactorSatisfied: true,
          methods: [..._methodsOf(token), TomAmr.forSecondFactor(type)],
          stepUpSession: spent.stepUpSession,
          stepUpMethod: type,
          pending: spent,
        );
      }

      if (spent.isExhausted) {
        await pendingStore.take(spent.tenant, spent.id);
        throw TomLoginException(
          'login.error.2fa.attempts-exhausted',
          'No two-factor attempts remain',
          reason: TomLoginFailure.rateLimited,
        );
      }

      // Retry: the same pending sign-in, its attempt spent, under a new token
      // (the attempt store refuses a replay of the one just answered).
      final retry = await _issueTokens(
        principal,
        null,
        m,
        challenge: consumed,
        methods: _methodsOf(token),
        stepUpSession: spent.stepUpSession,
        pending: spent,
      );
      retry.error = 'login.error.2fa.invalid-code';
      retry.loginFailureReason = TomLoginFailure.secondFactorInvalid;
      return retry;
    } catch (ex, s) {
      return _failedResult(ex, s);
    }
  }

  /// Runs a login: builds [TomAuthenticationData] from the message, delegates to
  /// the guest or user service per [guestLogin], and encodes the principal into
  /// the authentication/authorization JWTs of the returned result.
  ///
  /// Whether a second factor is owed is [Tom2FAPolicy]'s decision, not a field
  /// read: the resolved policy is asked once, here, and anything but
  /// [Tom2FARequirement.disabled] takes the login down the challenge path. The
  /// mechanism's adaptor issues a challenge and the returned result carries an
  /// interim token plus [TomAuthenticationResult.requires2FA], to be completed
  /// by [authenticatePass2].
  ///
  /// ## The four shapes a deployment can be in
  ///
  /// | Policy | User has a usable factor | Outcome |
  /// | --- | --- | --- |
  /// | `disabled` | — | tokens, no mention of 2FA |
  /// | `required` / `optional` | yes | interim token + challenge, answered by [authenticatePass2] |
  /// | `required` | no | interim token + **enrolment offer**, answered by [beginTwoFactorEnrolment] |
  /// | `optional` (or `required` with grace left) | no | the same offer, additionally declinable via [skipTwoFactorEnrolment] |
  ///
  /// "Has a usable factor" is [Tom2FAEnrolmentStore]'s answer, narrowed to the
  /// mechanisms the policy permits. A deployment that installed **no** store
  /// keeps the pre-enrolment behaviour exactly — it is challenged for its
  /// factor, and the adaptor remains the only authority on whether the user has
  /// one — because there would be nowhere to record an enrolment, and offering
  /// one that could not be saved would be a lie.
  ///
  /// A [TomLoginException] yields a failed result carrying its `key`; any other
  /// error yields a `"login.error.unknown"` result.
  Future<TomAuthenticationResult> authenticateUser(
    TomAuthenticationMessage m,
    bool guestLogin, {
    TomSessionKind kind = TomSessionKind.interactive,
  }) async {
    var authData = TomAuthenticationData(
      client: m.client,
      username: m.userName,
      organization: m.organization,
      application: m.application,
      process: m.process,
      language: m.clientLanguage,
      country: m.clientCountry,
      key: m.password,
      // The client's assertion, and necessarily so: this data is what
      // *identifies* the user to the authentication service, so it is assembled
      // before there is a principal — and without a principal there is no
      // stored preference to read. The user's own timezone is resolved once the
      // credentials have been accepted, in `_applyStoredTimezone`.
      timezone: m.clientTimezone,
    );
    try {
      // This call is where the principal's client limits come from — the
      // subscription rides on the principal the service returns, and the server
      // adds nothing to it. See the TomAuthenticationService contract above for
      // why that is the whole answer and not merely the current behaviour.
      var authInfo =
          await (guestLogin
                  ? globalSettingGuestAuthenticationService
                  : globalSettingUserAuthenticationService)
              .authenticateUser(authData);

      return await _completeLogin(authInfo, m, kind: kind);
    } catch (ex, s) {
      return _failedResult(ex, s);
    }
  }

  /// Authenticates a login whose credential was established by an **external**
  /// identity provider, and completes it exactly as a password login completes.
  ///
  /// [credential] travels in [TomAuthenticationData.key] — the slot that carries
  /// a password for a password login, typed `Object?` for precisely this reason
  /// — and is verified by the configured
  /// [globalSettingUserAuthenticationService], which a deployment offering
  /// external identity wraps in a `TomOAuthAuthenticationService`. This method
  /// therefore adds **no** second way to authenticate: it hands a differently
  /// shaped credential to the same contract.
  ///
  /// What it deliberately does not do is decide anything about the resulting
  /// session. The 2FA policy, the enrolment offer, the stored-timezone
  /// resolution and the claim set all come from [_completeLogin], the same
  /// continuation [authenticateUser] reaches — so an externally authenticated
  /// principal is challenged for its second factor and issued exactly the claims
  /// a password login would have produced for it. See the module readme: the day
  /// this method issues its own tokens, the two copies start to drift, and the
  /// copy that drifts is the one that stops asking for a second factor.
  ///
  /// [method] is the authentication methods reference (`amr`) the
  /// credential proves; federated unless the caller knows better.
  Future<TomAuthenticationResult> authenticateExternal(
    TomAuthenticationMessage m,
    Object credential, {
    String method = TomAmr.federated,
  }) => _authenticateExternal(m, credential, method: method);

  Future<TomAuthenticationResult> _authenticateExternal(
    TomAuthenticationMessage m,
    Object credential, {
    String method = TomAmr.federated,
    bool callouts = true,
  }) async {
    final authData = TomAuthenticationData(
      client: m.client,
      username: m.userName,
      organization: m.organization,
      application: m.application,
      process: m.process,
      language: m.clientLanguage,
      country: m.clientCountry,
      key: credential,
      timezone: m.clientTimezone,
    );
    try {
      final authInfo = await globalSettingUserAuthenticationService
          .authenticateUser(authData);
      return await _completeLogin(
        authInfo,
        m,
        method: method,
        callouts: callouts,
      );
    } catch (ex, s) {
      return _failedResult(ex, s);
    }
  }

  /// The request options of a passkey sign-in without a username
  /// ([TomPasskeySignIn.beginSignIn]): a fresh challenge, user verification
  /// required, conditional mediation. The browser's answer goes to
  /// [authenticatePasskey].
  Future<TomWebAuthnRequestOptions> beginPasskeySignIn() =>
      TomPasskeySignIn.beginSignIn();

  /// Signs in with a passkey's answer to [beginPasskeySignIn]'s options.
  ///
  /// The answer travels in [TomAuthenticationMessage.password] in its
  /// submission form ([TomWebAuthnAuthenticationResponse.toSubmission]), and
  /// the username is not needed: the passkey names its account. It is handed
  /// to the configured service as a [TomPasskeyCredential] through
  /// [authenticateExternal], so a deployment that signs in with passkeys
  /// installs a [TomPasskeyAuthenticationService]. A passkey verified with
  /// user verification completes the login without a second-factor
  /// challenge.
  Future<TomAuthenticationResult> authenticatePasskey(
    TomAuthenticationMessage m,
  ) => authenticateExternal(
    m,
    TomPasskeyCredential(m.password),
    method: TomAmr.hardwareKey,
  );

  /// A fresh single-use challenge for the device key [keyId]
  /// ([TomKeyChallengeAuthentication.beginChallenge]). The device signs
  /// [TomKeyChallenge.message] and answers through [authenticateKeyChallenge].
  Future<TomKeyChallenge> beginKeyChallenge(String keyId) =>
      TomKeyChallengeAuthentication.beginChallenge(keyId);

  /// Signs in with a device's answer to [beginKeyChallenge].
  ///
  /// The answer travels in [TomAuthenticationMessage.password] in its
  /// submission form ([TomKeyChallengeCredential.toSubmission]); the username
  /// is not needed, the key names its principal. It is handed to the configured
  /// service as a [TomKeyChallengeCredential] through [authenticateExternal],
  /// so a deployment that signs devices in installs a
  /// [TomKeyChallengeAuthenticationService]. A malformed answer is refused
  /// with `login.error.device-key.invalid`.
  Future<TomAuthenticationResult> authenticateKeyChallenge(
    TomAuthenticationMessage m,
  ) async {
    final credential = TomKeyChallengeCredential.fromSubmission(m.password);
    if (credential == null) {
      return _failedResult(
        TomKeyChallengeAuthentication.refused('the answer is malformed'),
        StackTrace.current,
      );
    }
    return authenticateExternal(m, credential, method: TomAmr.hardwareKey);
  }

  /// Signs a workload in by its platform identity: an AWS signed
  /// `GetCallerIdentity` request or instance identity document, a Google or
  /// Azure identity token, a Kubernetes service-account token.
  ///
  /// The proof travels in [TomAuthenticationMessage.password] in its
  /// submission form ([TomWorkloadIdentityCredential.toSubmission]); the
  /// username is not needed, the policy names the principal. It is handed to
  /// the configured service as a [TomWorkloadIdentityCredential] through
  /// [authenticateExternal], so a deployment that admits workloads installs a
  /// [TomWorkloadIdentityAuthenticationService]. A malformed submission is
  /// refused with `login.error.workload-identity.invalid`.
  Future<TomAuthenticationResult> authenticateWorkloadIdentity(
    TomAuthenticationMessage m,
  ) async {
    final credential = TomWorkloadIdentityCredential.fromSubmission(m.password);
    if (credential == null) {
      return _failedResult(
        TomWorkloadIdentityAuthentication.refused(
          'the submission is malformed',
        ),
        StackTrace.current,
      );
    }
    // A workload signs in as a service does by client credentials: no
    // sign-in callout is asked for it.
    return _authenticateExternal(m, credential, callouts: false);
  }

  /// Everything that happens *after* a credential has been verified: the
  /// sign-in decision point ([TomSignInPolicies]), the 2FA policy decision,
  /// the challenge-or-enrolment branch, and token issuance.
  ///
  /// Extracted so that there is exactly one of it. [authenticateUser] and
  /// [authenticateExternal] resolve a principal by different means and then join
  /// here; nothing below this line knows or asks which of them called it, so a
  /// third way of resolving a principal acquires the whole of this behaviour by
  /// *calling* it rather than by agreeing with it.
  ///
  /// Exceptions propagate: both callers already wrap their own resolution step
  /// in the `try` that turns a [TomLoginException] into a failed result, and a
  /// second catch here would make the failure path two places as well.
  Future<TomAuthenticationResult> _completeLogin(
    TomAuthenticationInfo resolved,
    TomAuthenticationMessage m, {
    String method = TomAmr.password,
    TomSessionKind kind = TomSessionKind.interactive,
    bool callouts = true,
  }) async {
    // The organization first: the 2FA policy and every right below are the
    // settled organization's.
    final authInfo = await _settleOrganization(resolved);
    // The sign-in decision point: after the credential check, before the
    // second factor.
    final policy = await _decideSignIn(authInfo.principal, m, kind);
    final required = policy is TomSignInSecondFactorRequired ? policy : null;
    final phishingResistant = required?.phishingResistant ?? false;
    if (resolved.secondFactorSatisfied && !phishingResistant) {
      return _issueTokens(
        authInfo.principal,
        authInfo.acd,
        m,
        twoFactorSatisfied: true,
        methods: [method, TomAmr.multiFactor],
        sessionKind: kind,
        callouts: callouts,
      );
    }
    // A remembered device leaves out the factor the settings require —
    // never one the policy requires.
    if (policy case TomSignInAllowed(rememberedDevice: true)) {
      return _issueTokens(
        authInfo.principal,
        authInfo.acd,
        m,
        methods: [method],
        sessionKind: kind,
        callouts: callouts,
      );
    }
    final context = _contextFor(authInfo.principal, m);
    var decision = await Tom2FAPolicy.resolve().decideFor(context);
    // A user whose source required a second factor, or whose factors are all
    // of disabled methods, must hold one: enrolled inside the pending sign-in
    // when none is usable.
    final owed = await _factorOwed(context, authInfo.principal, decision);
    if (owed != null) decision = _owedDecision(decision, owed);
    if (required != null) decision = _requiredBy(decision, required);
    if (decision.isSatisfiedWithoutFactor) {
      return _issueTokens(
        authInfo.principal,
        authInfo.acd,
        m,
        methods: [method],
        sessionKind: kind,
        callouts: callouts,
      );
    }

    // The first mechanism the policy permits *and* this deployment has an
    // adaptor for. Both halves of that are needed: a policy names permissions,
    // and permissions the deployment cannot honour must fail here rather than
    // as a null adaptor further down.
    final offerable = decision.offerableMechanisms;
    if (offerable.isEmpty) {
      throw TomLoginException(
        'login.error.2fa.unsupported-mechanism',
        decision.allowedMechanisms.isEmpty
            ? 'The account requires a second factor but names no mechanism'
            : 'No adaptor is registered for any two-factor mechanism this '
                  'account may use: ${decision.allowedMechanisms.join(', ')}',
        reason: TomLoginFailure.providerError,
      );
    }
    // What this user has actually set up, narrowed to what they may use.
    // `null` means "no store installed", which is not the same as "none
    // enrolled" and must not be treated as it: the first keeps the legacy
    // challenge path, the second is what forces enrolment.
    final enrolled = await _usableEnrolments(context, offerable);
    if (enrolled != null && enrolled.isEmpty) {
      return _offerEnrolment(
        authInfo,
        m,
        decision,
        offerable,
        method,
        kind: kind,
        phishingResistant: phishingResistant,
        callouts: callouts,
      );
    }

    // The user's primary factor among the permitted ones — not simply the
    // policy's first choice, so a user with several factors is challenged for
    // the one they nominated rather than for whichever the policy happens to
    // list first.
    //
    // Only two of the three outcomes reach this line: empty returned above, so
    // `null` here means *no store installed* and nothing else. That is what
    // makes the fallback legitimate — a deployment that tracks no enrolments
    // has no nomination to honour, so the policy's first choice is the only
    // answer available. It is not a stand-in for "this user has none".
    final type = enrolled == null ? offerable.first : _primaryOf(enrolled).type;
    // Non-null by construction: `offerable` is the intersection with the
    // registry's own keys, and `enrolled` was filtered against it.
    final adaptor = Tom2FARegistry.lookup(type)!;

    final spec = await adaptor.issueChallenge(context);
    final challenge = Tom2FAChallenge(
      type: type,
      hint: spec.hint,
      attemptsAllowed: spec.attemptsAllowed,
      expiresAt: tomNow().add(spec.validity),
      clientData: spec.clientData,
    );
    return _issueTokens(
      authInfo.principal,
      authInfo.acd,
      m,
      challenge: challenge,
      twoFactorVerification: spec.verificationData,
      methods: [method],
      sessionKind: kind,
      phishingResistantRequired: phishingResistant,
      callouts: callouts,
    );
  }

  /// Asks the sign-in decision point ([TomSignInPolicies.decide]) about the
  /// sign-in of [principal]: a block is thrown
  /// (`login.error.signin.blocked`). A guest is not asked.
  Future<TomSignInDecision> _decideSignIn(
    TomPrincipal principal,
    TomAuthenticationMessage m,
    TomSessionKind kind,
  ) async {
    if (principal.username == TomUser.guestUsername) {
      return const TomSignInAllowed();
    }
    final decision = await TomSignInPolicies.decide(
      TomSignInAttempt(
        stage: TomSignInStage.signIn,
        username: principal.username,
        principal: principal,
        address: TomSignInPolicies.addressOf(),
        request: getFromCurrentZone<Request>(),
        kind: kind,
        client: m.client.isEmpty ? null : m.client,
        application: m.application.isEmpty ? null : m.application,
      ),
    );
    if (decision is TomSignInBlocked) throw signInBlocked();
    return decision;
  }

  /// The refusal of a sign-in a policy blocked.
  static TomLoginException signInBlocked() => TomLoginException(
    'login.error.signin.blocked',
    'A sign-in policy refused the sign-in.',
    reason: TomLoginFailure.accountProblem,
  );

  /// The refusal of a renewal or single sign-on whose session lacks the
  /// second factor a sign-in policy requires.
  static TomLoginException signInFactorRequired() => TomLoginException(
    'login.error.signin.second-factor-required',
    'A sign-in policy requires a second factor the session did not prove; '
        'sign in again.',
    reason: TomLoginFailure.secondFactorRequired,
  );

  /// The refusal of a sign-in or of tokens a callout denied.
  static TomLoginException calloutDenied() => TomLoginException(
    'login.error.signin.callout-denied',
    'The sign-in was refused.',
    reason: TomLoginFailure.accountProblem,
  );

  /// [decision] made a requirement, as the policy's [required] asks: the
  /// mechanisms it permits (every registered one when it permits none),
  /// narrowed to the phishing-resistant ones where asked — and where the
  /// settings permit none of those, every registered phishing-resistant one.
  static Tom2FADecision _requiredBy(
    Tom2FADecision decision,
    TomSignInSecondFactorRequired required,
  ) {
    var mechanisms = decision.allowedMechanisms.isEmpty
        ? Tom2FARegistry.registeredTypes.toList()
        : decision.allowedMechanisms;
    if (required.phishingResistant) {
      final resistant = mechanisms
          .where(TomSignInPolicies.isPhishingResistant)
          .toList();
      mechanisms = resistant.isNotEmpty
          ? resistant
          : Tom2FARegistry.registeredTypes
                .where(TomSignInPolicies.isPhishingResistant)
                .toList();
    }
    return Tom2FADecision(
      requirement: Tom2FARequirement.required,
      allowedMechanisms: mechanisms,
    );
  }

  /// [info] signed in for the organization the installed
  /// [TomSignInOrganizationDirectory] settles: the one the authentication
  /// service put on the principal when the user is a member of it, else per
  /// [TomSignInOrganizations.settle]. Unchanged with no directory installed,
  /// and for a guest.
  Future<TomAuthenticationInfo> _settleOrganization(
    TomAuthenticationInfo info,
  ) async {
    final directory = TomSignInOrganizationDirectory.resolve();
    final principal = info.principal;
    if (directory == null || principal.username == TomUser.guestUsername) {
      return info;
    }
    final organizations = await directory.organizationsFor(principal);
    final settled = organizations.settle(principal.organization);
    if (settled == principal.organization) return info;
    return directory.signInFor(principal, settled);
  }

  /// The organizations the signed-in [principal] may sign in for — the
  /// session's principal unless given — as the installed
  /// [TomSignInOrganizationDirectory] answers.
  ///
  /// Throws `login.error.organization.no-directory` when none is installed,
  /// and `login.error.not-authenticated` for a principal that is not fully
  /// signed in.
  Future<TomSignInOrganizations> signInOrganizations({
    TomPrincipal? principal,
  }) async {
    final current = _signedIn(principal);
    return _requireDirectory().organizationsFor(current);
  }

  /// Issues new tokens for the signed-in session's principal — the session's
  /// unless [principal] is given — signed in for the organization [m] names,
  /// without a credential check.
  ///
  /// The organization must be one the principal may sign in for, and the list
  /// must offer a choice (`login.error.organization.not-member`,
  /// `login.error.organization.choice-not-offered`). The principal and its
  /// rights for the organization come from
  /// [TomSignInOrganizationDirectory.signInFor]; the tokens are minted where
  /// every other token is, so they carry the same claim set as a sign-in's,
  /// and the session's second factor carries over. The sign-in callouts are
  /// asked again ([TomCalloutStage.organizationSwitch]; a denial is
  /// `login.error.signin.callout-denied`), and their claims replace the
  /// session's. The switch is audited as
  /// `session.organizationSwitched`, with the previous and the new
  /// organization. [m] supplies the organization and the client's locale.
  ///
  /// A [TomLoginException] yields a failed result carrying its `key`.
  Future<TomAuthenticationResult> switchOrganization(
    TomAuthenticationMessage m, {
    TomPrincipal? principal,
  }) async {
    try {
      final current = _signedIn(principal);
      final directory = _requireDirectory();
      final organizations = await directory.organizationsFor(current);
      if (!organizations.contains(m.organization)) {
        throw TomSignInOrganizations.notMember(m.organization);
      }
      if (!organizations.choiceOffered) {
        throw TomLoginException(
          'login.error.organization.choice-not-offered',
          'This account may not choose its sign-in organization.',
          reason: TomLoginFailure.accountProblem,
        );
      }
      final previous = current.organization;
      final info = await directory.signInFor(current, m.organization);
      final session = await _zoneSession();
      // The callouts are asked again for the new organization's tokens; their
      // answer replaces the session's, which later refreshes carry.
      final claims = await TomSignInCallouts.consult(
        TomCalloutRequest(
          stage: TomCalloutStage.organizationSwitch,
          username: info.principal.username,
          principal: info.principal,
          organization: m.organization,
          client: m.client.isEmpty ? null : m.client,
          application: m.application.isEmpty ? null : m.application,
          address: TomSignInPolicies.addressOf(),
          session: session,
          kind: session?.kind ?? TomSessionKind.interactive,
        ),
        onDenied: (_) => throw calloutDenied(),
      );
      if (claims != null && session != null) {
        await TomSessions.current?.setCalloutClaims(session.id, claims);
      }
      final result = await _issueTokens(
        info.principal,
        info.acd,
        m,
        twoFactorSatisfied: true,
        session: session,
        calloutClaims: claims,
      );
      await TomAuditTrail.recordAction(
        action: TomAuditAction.execute,
        target: switchAuditTarget,
        targetKey: m.organization,
        outcome: TomAuditOutcome.succeeded,
        detail: 'from ${previous ?? ''} to ${m.organization}',
      );
      return result;
    } catch (ex, s) {
      return _failedResult(ex, s);
    }
  }

  /// The audit target a switch of the sign-in organization is recorded under.
  static const String switchAuditTarget = 'session.organizationSwitched';

  /// [principal], or the session's, refused unless fully signed in.
  static TomPrincipal _signedIn(TomPrincipal? principal) {
    final current = principal ?? getFromCurrentZone<TomPrincipal>();
    if (current == null ||
        !current.authenticated ||
        current.username == TomUser.guestUsername) {
      throw TomLoginException(
        'login.error.not-authenticated',
        'Changing the sign-in organization needs a signed-in session.',
        reason: TomLoginFailure.accountProblem,
      );
    }
    return current;
  }

  static TomSignInOrganizationDirectory _requireDirectory() {
    final directory = TomSignInOrganizationDirectory.resolve();
    if (directory == null) {
      throw TomLoginException(
        'login.error.organization.no-directory',
        'No TomSignInOrganizationDirectory is installed, so the organizations '
            'of a principal are unknown.',
        reason: TomLoginFailure.providerError,
      );
    }
    return directory;
  }

  // ---------------------------------------------------------------------------
  // Enrolment passes
  // ---------------------------------------------------------------------------

  /// Enrolment pass 1: begins setting up the mechanism the user chose.
  ///
  /// The chosen mechanism key travels in [TomAuthenticationMessage.password] —
  /// the message's one payload slot, used here exactly as [authenticatePass2]
  /// uses it for the submitted code. Every pass in this flow carries a single
  /// user-supplied value, and giving each its own wire field would say the
  /// passes are more different than they are.
  ///
  /// The offer token is recovered from the **interim token the client
  /// presents**, as everywhere else in this flow; [enrolmentToken] overrides
  /// that lookup for tests running without a request zone.
  ///
  /// Returns an interim token whose public claims carry the mechanism's
  /// [Tom2FAEnrolmentOffer.clientData] — for TOTP, the secret and the
  /// `otpauth://` URI the user scans. The whole offer is kept in the pending
  /// sign-in the token names, so [completeTwoFactorEnrolment] — on this node or
  /// another — checks the typed code against material the client never held.
  ///
  /// Refuses a mechanism that was not in the offer this token was issued with:
  /// the authority for what may be enrolled is the list *the server* named,
  /// never the key the client sends back.
  Future<TomAuthenticationResult> beginTwoFactorEnrolment(
    TomAuthenticationMessage m, {
    TomClientJwtToken? enrolmentToken,
  }) async {
    try {
      final (token, state, record) = await _pendingEnrolment(enrolmentToken);

      final type = m.password.trim();
      if (!state.offeredTypes.contains(type)) {
        throw TomLoginException(
          'login.error.2fa.enrolment-not-offered',
          'Two-factor mechanism "$type" was not offered for enrolment',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }
      final support = Tom2FARegistry.enrolmentSupportFor(type);
      if (support == null) {
        throw TomLoginException(
          'login.error.2fa.unsupported-mechanism',
          'No enrollable adaptor is registered for two-factor mechanism '
              '"$type"',
          reason: TomLoginFailure.providerError,
        );
      }

      final principal = TomBearerAuthentication.convertTokenPayloadToPrincipal(
        token,
      );
      final context = _contextFor(principal, m);
      final offer = await support.beginEnrolment(context);
      final begun = state.withOffer(offer);
      // The offer — for a code sent to the delivery target, the code's hash —
      // goes into the pending record; its attempts start again. The offer
      // ends with the enrolment window at the latest.
      final deadline = begun.expiresAt!.isBefore(record.expiresAt)
          ? begun.expiresAt!
          : record.expiresAt;
      final updated = await TomPendingSignInStore.resolve().update(
        record.copyWith(
          offer: offer,
          offerExpiresAt: deadline,
          attempts: 0,
          attemptsAllowed: offer.attemptsAllowed,
        ),
      );
      if (updated == null) {
        throw TomLoginException(
          'login.error.2fa.enrolment-already-answered',
          'The pending enrolment changed while it was begun',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }

      return await _issueTokens(
        principal,
        null,
        m,
        enrolment: Tom2FAEnrolmentState(
          offeredTypes: begun.offeredTypes,
          skippable: begun.skippable,
          skipSpendsGrace: begun.skipSpendsGrace,
          offer: offer,
          expiresAt: deadline,
        ),
        pending: updated,
      );
    } catch (ex, s) {
      return _failedResult(ex, s);
    }
  }

  /// Enrolment pass 2: confirms the offer and completes the login.
  ///
  /// The typed confirmation travels in [TomAuthenticationMessage.password].
  ///
  /// On success the factor is written to the [Tom2FAEnrolmentStore] and the
  /// **full token pair is issued immediately**, with no further challenge. A
  /// user who has just derived a code from the secret they were handed has
  /// demonstrated possession of the factor; challenging them for a second code
  /// a moment later would prove nothing that this pass has not already proved.
  ///
  /// A wrong code stores nothing and returns a retry — the same offer with one
  /// attempt spent, exactly as [authenticatePass2] does for a wrong challenge
  /// answer — until [Tom2FAEnrolmentOffer.attemptsAllowed] is exhausted. And as
  /// there, the count alone would bound only a cooperative client, so the offer
  /// token is spent against [Tom2FAAttemptStore] before the mechanism is asked
  /// anything: a replay is refused with
  /// `login.error.2fa.enrolment-already-answered`.
  Future<TomAuthenticationResult> completeTwoFactorEnrolment(
    TomAuthenticationMessage m, {
    TomClientJwtToken? enrolmentToken,
  }) async {
    try {
      final (token, state, record) = await _pendingEnrolment(enrolmentToken);

      final offer = state.offer;
      if (offer == null) {
        throw TomLoginException(
          'login.error.2fa.enrolment-offer-invalid',
          'No two-factor enrolment has been begun on this token',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }
      if (state.isExpired()) {
        throw TomLoginException(
          'login.error.2fa.enrolment-expired',
          'The two-factor enrolment has expired',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }

      // As in [authenticatePass2]: a replay of this very token is refused
      // before the record is touched, and every confirmation spends an
      // attempt of the pending record's count. It matters for the mechanisms
      // whose confirmation is a code sent out of band — an emailed code is
      // exactly as brute-forceable here as a challenge code is there.
      final fresh = await Tom2FAAttemptStore.resolve().spend(
        Tom2FAAttempt(
          fingerprint: tom2FATokenFingerprint(token.tokenString),
          username: TomBearerAuthentication.convertTokenPayloadToPrincipal(
            token,
          ).username,
          challengeType: offer.type,
          // Never null here: a begun state with no deadline reads as expired,
          // and the check above has already refused it. The fallback records a
          // lapsed attempt — pruned at once, and about a request that is
          // refused either way — rather than inventing a window.
          notAfter: state.expiresAt ?? tomNow(),
        ),
      );
      if (!fresh) {
        throw TomLoginException(
          'login.error.2fa.enrolment-already-answered',
          'This two-factor enrolment token has already been answered',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }

      final support = Tom2FARegistry.enrolmentSupportFor(offer.type);
      if (support == null) {
        throw TomLoginException(
          'login.error.2fa.unsupported-mechanism',
          'No enrollable adaptor is registered for two-factor mechanism '
              '"${offer.type}"',
          reason: TomLoginFailure.providerError,
        );
      }
      final store = Tom2FAEnrolmentStore.resolve();
      if (store == null) {
        throw TomLoginException(
          'login.error.2fa.enrolment-unavailable',
          'This deployment has no two-factor enrolment store, so the factor '
              'cannot be recorded',
          reason: TomLoginFailure.providerError,
        );
      }

      final principal = TomBearerAuthentication.convertTokenPayloadToPrincipal(
        token,
      );
      final context = _contextFor(principal, m);
      // Spent before the confirmation is checked, on the shared record.
      final pendingStore = TomPendingSignInStore.resolve();
      final spent = await _spendAttempt(pendingStore, record);
      final consumed = Tom2FAEnrolmentState(
        offeredTypes: state.offeredTypes,
        skippable: state.skippable,
        skipSpendsGrace: state.skipSpendsGrace,
        offer: offer,
        expiresAt: state.expiresAt,
        attempt: spent.attempts,
      );

      final Tom2FAEnrolment confirmed;
      try {
        confirmed = await support.confirmEnrolment(context, offer, m.password);
      } on TomLoginException catch (ex) {
        // The confirmation contract signals every failure by throwing, so a
        // throw here is treated the way a `false` from `verifySubmission` is:
        // one attempt spent, then the same offer handed back.
        if (spent.isExhausted) {
          await pendingStore.take(spent.tenant, spent.id);
          throw TomLoginException(
            'login.error.2fa.enrolment-attempts-exhausted',
            'No two-factor enrolment attempts remain',
            reason: TomLoginFailure.rateLimited,
          );
        }
        final retry = await _issueTokens(
          principal,
          null,
          m,
          enrolment: consumed,
          pending: spent,
        );
        retry.error = ex.key;
        retry.loginFailureReason = ex.reason;
        return retry;
      }

      // Used once: the enrolment completes for the one answer that takes the
      // pending record.
      if (!await pendingStore.take(spent.tenant, spent.id)) {
        throw TomLoginException(
          'login.error.2fa.enrolment-already-answered',
          'This two-factor enrolment has already been answered',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }

      // The user's first factor becomes their primary one, so the next login
      // has something to challenge without anyone having to nominate it.
      final existing = await store.enrolmentsFor(context);
      await store.store(
        context,
        existing.isEmpty ? confirmed.copyWith(isPrimary: true) : confirmed,
      );

      return await _issueTokens(
        principal,
        null,
        m,
        twoFactorSatisfied: true,
        methods: [..._methodsOf(token), TomAmr.forSecondFactor(confirmed.type)],
        pending: spent,
      );
    } catch (ex, s) {
      return _failedResult(ex, s);
    }
  }

  /// Declines a skippable enrolment offer and completes the login with no
  /// factor.
  ///
  /// A pass of its own rather than a flag on [completeTwoFactorEnrolment],
  /// because "I set up a factor" and "I chose not to" are different events with
  /// different consequences — only the second spends a grace login — and a
  /// boolean that switched between them would make the audit trail depend on a
  /// parameter's default.
  ///
  /// Refuses unless the presented token says the offer was skippable. That flag
  /// is one this server signed, so a client that decides for itself that it may
  /// decline achieves nothing — but only because the signature is *checked*:
  /// `verifyBearerToken` does that on the inbound path, and without it the flag
  /// would be plain base64 the caller could edit. See `jwt_signing.dart`.
  Future<TomAuthenticationResult> skipTwoFactorEnrolment(
    TomAuthenticationMessage m, {
    TomClientJwtToken? enrolmentToken,
  }) async {
    try {
      final (token, state, record) = await _pendingEnrolment(enrolmentToken);
      if (!state.skippable) {
        throw TomLoginException(
          'login.error.2fa.enrolment-required',
          'This two-factor enrolment cannot be declined',
          reason: TomLoginFailure.secondFactorRequired,
        );
      }

      final principal = TomBearerAuthentication.convertTokenPayloadToPrincipal(
        token,
      );
      final context = _contextFor(principal, m);

      // Declined once: the pending record is taken.
      if (!await TomPendingSignInStore.resolve().take(
        record.tenant,
        record.id,
      )) {
        throw TomLoginException(
          'login.error.2fa.enrolment-already-answered',
          'This two-factor enrolment has already been answered',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }

      if (state.skipSpendsGrace) {
        if (Tom2FAPolicy.resolve() case final Tom2FAGraceAccounting policy) {
          await policy.recordGraceLoginConsumed(context);
        }
      }

      return await _issueTokens(
        principal,
        null,
        m,
        twoFactorSatisfied: true,
        methods: _methodsOf(token),
        pending: record,
      );
    } catch (ex, s) {
      return _failedResult(ex, s);
    }
  }

  /// The interim token and the enrolment it carries, or a thrown
  /// [TomLoginException] when it carries none.
  ///
  /// This is what stops the enrolment passes from being an unauthenticated way
  /// to attach a factor to an account: a completed token has no pending
  /// enrolment, so presenting one is refused here before any mechanism is
  /// reached. Only a token this server minted while branching a login into
  /// enrolment gets past.
  Future<(TomClientJwtToken, Tom2FAEnrolmentState, TomPendingSignIn)>
  _pendingEnrolment(TomClientJwtToken? presented) async {
    final token = presented ?? getFromCurrentZone<TomClientJwtToken>();
    if (token == null) {
      throw TomLoginException(
        'login.error.2fa.no-enrolment',
        'No pending two-factor enrolment was presented',
        reason: TomLoginFailure.secondFactorInvalid,
      );
    }
    if (!Tom2FAClaims.isTrue(
      token.payload?[Tom2FAEnrolmentClaims.pendingEnrolment],
    )) {
      throw TomLoginException(
        'login.error.2fa.no-enrolment',
        'The presented token carries no pending two-factor enrolment',
        reason: TomLoginFailure.secondFactorInvalid,
      );
    }
    final principal = TomBearerAuthentication.convertTokenPayloadToPrincipal(
      token,
    );
    final store = TomPendingSignInStore.resolve();
    final record = await _pendingRecordOf(
      token,
      principal,
      TomPendingStep.enrolment,
      store,
    );
    // The enrolment window: from the accepted password to the confirmed
    // factor, bounded in time.
    if (record.isExpired()) {
      await store.take(record.tenant, record.id);
      throw TomLoginException(
        'login.error.2fa.enrolment-expired',
        'The two-factor enrolment has expired',
        reason: TomLoginFailure.secondFactorInvalid,
      );
    }
    final state = Tom2FAEnrolmentState(
      offeredTypes: record.offeredTypes,
      skippable: record.skippable,
      skipSpendsGrace: record.skipSpendsGrace,
      offer: record.offer,
      expiresAt: record.offerExpiresAt,
      attempt: record.attempts,
    );
    return (token, state, record);
  }

  /// Branches the login into enrolment: an interim token offering every
  /// permitted mechanism this deployment can actually set up.
  ///
  /// `async` so the "nothing here can be enrolled" refusal is a rejected future
  /// rather than a synchronous throw. Today the sole call site is inside an
  /// `async` body, which captures it either way; the declared return type is
  /// the contract a second call site would rely on.
  Future<TomAuthenticationResult> _offerEnrolment(
    TomAuthenticationInfo authInfo,
    TomAuthenticationMessage m,
    Tom2FADecision decision,
    List<String> offerable,
    String method, {
    TomSessionKind kind = TomSessionKind.interactive,
    bool phishingResistant = false,
    bool callouts = true,
  }) async {
    final enrollable = [
      for (final type in offerable)
        if (Tom2FARegistry.enrolmentSupportFor(type) != null) type,
    ];
    if (enrollable.isEmpty) {
      throw TomLoginException(
        'login.error.2fa.unsupported-mechanism',
        'The account requires a second factor it has not set up, and none of '
            'the mechanisms it may use can be enrolled here: '
            '${offerable.join(', ')}',
        reason: TomLoginFailure.providerError,
      );
    }

    // Grace softens `required` into a declinable offer; `optional` is
    // declinable by definition and costs nothing.
    final optional = decision.requirement == Tom2FARequirement.optional;
    final onGrace = !optional && decision.graceLogins > 0;

    return _issueTokens(
      authInfo.principal,
      authInfo.acd,
      m,
      enrolment: Tom2FAEnrolmentState(
        offeredTypes: enrollable,
        skippable: optional || onGrace,
        skipSpendsGrace: onGrace,
      ),
      methods: [method],
      sessionKind: kind,
      phishingResistantRequired: phishingResistant,
      callouts: callouts,
    );
  }

  /// This principal's set-up factors among [offerable], or `null` when no
  /// [Tom2FAEnrolmentStore] is installed.
  ///
  /// The three outcomes are deliberately distinguishable: `null` is *nobody
  /// tracks enrolments here*, an empty list is *tracked, and this user has
  /// none*, and a non-empty list names what to challenge. Collapsing the first
  /// two would force enrolment on every deployment that never opted in.
  Future<List<Tom2FAEnrolment>?> _usableEnrolments(
    Tom2FAContext context,
    List<String> offerable,
  ) async {
    final store = Tom2FAEnrolmentStore.resolve();
    if (store == null) return null;
    final enrolments = await store.enrolmentsFor(context);
    return [
      for (final enrolment in enrolments)
        if (offerable.contains(enrolment.type)) enrolment,
    ];
  }

  /// Whether the sign-in of [principal] owes a second factor whatever the
  /// settings ([decision]) say: the mechanisms its source required
  /// ([TomSourceSecondFactors]), or an empty list when every factor the user
  /// holds is of a disabled method — one the settings no longer permit or
  /// this deployment no longer has. `null` when neither holds.
  Future<List<String>?> _factorOwed(
    Tom2FAContext context,
    TomPrincipal principal,
    Tom2FADecision decision,
  ) async {
    final source = await TomSourceSecondFactors.resolve()?.secondFactorsOf(
      principal,
    );
    if (source != null && source.isNotEmpty) return source;
    final store = Tom2FAEnrolmentStore.resolve();
    if (store == null) return null;
    final held = [
      for (final enrolment in await store.enrolmentsFor(context))
        if (enrolment.type != TomRecoveryCodes.mechanismType &&
            enrolment.type != TomKeyRecoveryCodes.mechanismType)
          enrolment.type,
    ];
    if (held.isEmpty) return null;
    final enabled = _enabledMechanisms(decision);
    return held.any(enabled.contains) ? null : const [];
  }

  /// The mechanisms the settings permit and this deployment has — every
  /// registered one when the settings name none.
  static List<String> _enabledMechanisms(Tom2FADecision decision) =>
      decision.allowedMechanisms.isEmpty
      ? Tom2FARegistry.registeredTypes.toList()
      : decision.offerableMechanisms;

  /// [decision] made a requirement no grace softens, offering the enabled
  /// mechanisms, [preferred] first.
  static Tom2FADecision _owedDecision(
    Tom2FADecision decision,
    List<String> preferred,
  ) {
    final enabled = _enabledMechanisms(decision);
    return Tom2FADecision(
      requirement: Tom2FARequirement.required,
      allowedMechanisms: [
        for (final type in preferred)
          if (enabled.contains(type)) type,
        for (final type in enabled)
          if (!preferred.contains(type)) type,
      ],
    );
  }

  /// The enrolment to challenge: the one the user nominated, or the first if
  /// none is nominated. [enrolments] must not be empty.
  Tom2FAEnrolment _primaryOf(List<Tom2FAEnrolment> enrolments) =>
      enrolments.firstWhere(
        (enrolment) => enrolment.isPrimary,
        orElse: () => enrolments.first,
      );

  /// Binds [principal] to the tenant the login runs in, which the token then
  /// carries as its `tenant` claim.
  ///
  /// A principal the authentication service already placed in another tenant
  /// is refused (`login.error.tenant-mismatch`): an account of one tenant
  /// signing in through another's host would otherwise receive a token for
  /// the tenant it reached.
  static void _bindTenant(TomPrincipal principal) {
    final tenant = TomTenantContext.currentId;
    if (tenant == null) return;
    if (principal.tenant != null && principal.tenant != tenant) {
      throw TomLoginException(
        'login.error.tenant-mismatch',
        'The account belongs to another tenant than the one signed in to.',
        reason: TomLoginFailure.accountProblem,
      );
    }
    principal.tenant = tenant;
  }

  /// Projects [principal] onto the token pair of a [TomAuthenticationResult].
  ///
  /// The single point at which this server mints tokens, so a completed pass 2
  /// and a 2FA-free pass 1 provably produce the same claim set: the only
  /// difference between them is the [challenge] / [enrolment] /
  /// [twoFactorSatisfied] triple fed into the projection.
  ///
  /// [challenge] and [enrolment] are mutually exclusive by construction — a
  /// login is either answering a factor or setting one up — and each turns the
  /// pair into an *interim* token that grants no session.
  ///
  /// It is also where the principal's stored preferences are applied
  /// ([_applyStoredTimezone]) and its client limits are asked of the installed
  /// [TomClientLimitsProvider] ([_applyClientLimits]), for the same reason:
  /// every token this server mints, on every pass, then carries the same
  /// resolved values.
  Future<TomAuthenticationResult> _issueTokens(
    TomPrincipal principal,
    TomAccessControlDefinition? definition,
    TomAuthenticationMessage m, {
    Tom2FAChallenge? challenge,
    Map<String, Object?>? twoFactorVerification,
    Tom2FAEnrolmentState? enrolment,
    bool twoFactorSatisfied = false,
    List<String>? methods,
    String? stepUpSession,
    String? stepUpMethod,
    TomSessionRecord? session,
    String? refreshToken,
    TomSessionKind sessionKind = TomSessionKind.interactive,
    bool phishingResistantRequired = false,
    bool callouts = true,
    Map<String, Object?>? calloutClaims,
    TomPendingSignIn? pending,
  }) async {
    // A pass continuing a pending sign-in takes what its record holds: the
    // session kind, a phishing-resistant requirement, whether callouts are
    // asked.
    if (pending != null) {
      sessionKind = pending.sessionKind;
      phishingResistantRequired = pending.phishingResistant;
      callouts = pending.callouts;
    }
    _bindTenant(principal);
    await _applyStoredTimezone(principal, m);
    await _applyClientLimits(principal);

    var (
      publicInfo,
      privateInfo,
    ) = TomBearerAuthentication.convertPrincipalToTokenPayload(
      principal,
      definition,
      m.clientCountry,
      m.clientLanguage,
      challenge: challenge,
      // The verification data (a sent code's hash) is kept in the pending
      // record, not in the token.
      twoFactorSatisfied: twoFactorSatisfied,
    );

    if (enrolment != null) {
      // A pending enrolment must not grant a session either, and the claim that
      // withholds one is the same claim a pending challenge sets: everything
      // downstream asks "may this token act?", and for both states the answer
      // is no. Set before the enrolment's own claims so neither can be
      // shadowed by the projection's default.
      publicInfo[Tom2FAClaims.requires2FA] = 'true';
      // The offer's material (a sent code's hash) is kept in the pending
      // record, not in the token.
      publicInfo.addAll(enrolment.toClaims());
    }

    final interim = challenge != null || enrolment != null;
    final proved =
        methods ?? _methodsOf(getFromCurrentZone<TomClientJwtToken>());
    publicInfo[TomSessionClaims.amr] = proved;
    TomOpenedSession? opened;
    Map<String, Object?>? carried;
    if (interim) {
      // A step-up answers its challenge into the session it steps up.
      if (stepUpSession != null) {
        publicInfo[TomSessionClaims.stepUpSession] = stepUpSession;
      }
      // The token names the pending sign-in; the record — kept where every
      // node finds it — holds the rest.
      final record =
          pending ??
          await _newPending(
            principal,
            challenge: challenge,
            verificationData: twoFactorVerification,
            enrolment: enrolment,
            stepUpSession: stepUpSession,
            sessionKind: sessionKind,
            phishingResistant: phishingResistantRequired,
            callouts: callouts,
          );
      publicInfo[TomPendingSignIns.idClaim] = record.id;
    } else if (principal.username != TomUser.guestUsername) {
      final secondFactor =
          twoFactorSatisfied &&
          (proved.length > 1 || proved.contains(TomAmr.multiFactor));
      final sessions = TomSessions.current;
      var current = session;
      // The sign-in callouts: after the second factor, before the session
      // opens — never for a session kind that asks none.
      Map<String, Object?>? fresh;
      if (current == null && stepUpSession == null && callouts) {
        fresh = await TomSignInCallouts.consult(
          TomCalloutRequest(
            stage: TomCalloutStage.signIn,
            username: principal.username,
            principal: principal,
            organization: principal.organization,
            client: m.client.isEmpty ? null : m.client,
            application: m.application.isEmpty ? null : m.application,
            address: TomSignInPolicies.addressOf(),
            kind: sessionKind,
          ),
          onDenied: (_) => throw calloutDenied(),
        );
      }
      if (current == null && sessions != null) {
        opened = stepUpSession != null
            ? await sessions.stepUp(
                stepUpSession,
                method: stepUpMethod ?? TomAmr.oneTimePassword,
              )
            : await sessions.open(
                username: principal.username,
                methods: proved,
                acr: secondFactor ? TomAcr.multiFactor : TomAcr.singleFactor,
                secondFactor: secondFactor,
                kind: sessionKind,
                administrator:
                    globalSettingIsAdministrator?.call(principal) ?? false,
                staySignedIn: m.staySignedIn,
                client: m.client.isEmpty ? null : m.client,
                address: TomSignInPolicies.addressOf(),
                calloutClaims: fresh,
              );
        current = opened.session;
      }
      // A session in hand carries its last callout's claims; a switch of the
      // organization hands the new answer in.
      carried = fresh ?? calloutClaims ?? current?.calloutClaims;
      final authTime = current?.authTime ?? tomNow();
      publicInfo[TomSessionClaims.authTime] =
          authTime.toUtc().millisecondsSinceEpoch ~/ 1000;
      publicInfo[TomSessionClaims.acr] =
          current?.acr ??
          (secondFactor ? TomAcr.multiFactor : TomAcr.singleFactor);
      if (current != null) {
        publicInfo[TomSessionClaims.amr] = current.methods;
        publicInfo[TomSessionClaims.sid] = current.id;
        if (current.kind != TomSessionKind.interactive) {
          publicInfo[TomSessionClaims.kind] = current.kind.name;
        }
      }
      session = current;
    }
    if (carried != null) {
      for (final entry in carried.entries) {
        publicInfo.putIfAbsent(entry.key, () => entry.value);
      }
    }

    var result = TomAuthenticationResult();
    result.refreshToken = refreshToken ?? opened?.refreshToken ?? '';
    if (opened != null) _sessionSecrets[result] = opened.secret;
    // Issuer and audience are the configured ones (`installJwtSigning`), the
    // same the inbound check requires; a verify-only server refuses here.
    // A tenant with an issuer of its own (TomTenantIssuers) signs with its
    // own key under its own issuer and audience.
    final tenant = principal.tenant;
    final String issuer;
    final String? audience;
    final TomJwtConfiguration? signingConfiguration;
    if (session != null && session.kind == TomSessionKind.keyRecovery) {
      // A key-recovery session signs with a key of its own, published
      // nowhere: no application can verify its tokens, and the tenant's own
      // keys, which cannot be read, are not needed.
      final issuers = TomTenantIssuers.current;
      final signing = TomJwtSigning.current;
      final tenantIssuer = tenant == null ? null : issuers?.issuerFor(tenant);
      issuer = tenantIssuer ?? signing.issuer;
      audience = tenantIssuer == null
          ? signing.audience
          : issuers!.audienceFor(tenant!);
      signingConfiguration = TomSessionSigningKeys.current
          .create(session.id, lifetime: session.absoluteLimit)
          .configuration;
    } else {
      final tenantSigning = tenant == null
          ? null
          : await TomTenantIssuers.current?.signingFor(tenant);
      if (tenantSigning != null) {
        issuer = tenantSigning.issuer;
        audience = tenantSigning.audience;
      } else {
        final signing = TomJwtSigning.current..requireSigning();
        issuer = signing.issuer;
        audience = signing.audience;
      }
      signingConfiguration = tenantSigning?.configuration;
    }
    result.authenticationToken = TomServerJwtToken(
      publicInfo,
      audience: audience,
      signingConfiguration: signingConfiguration,
    ).getJWT(issuer);
    final authorization = TomServerJwtToken(
      publicInfo,
      encryptedData: privateInfo,
      audience: audience,
      signingConfiguration: signingConfiguration,
    ).getJWT(issuer);
    // An application that registered an encryption key receives its
    // authorization token encrypted to it (a JWE around the signed JWT).
    final application = principal.application;
    final encryptTo = application == null || application.isEmpty
        ? null
        : await TomApplicationEncryptionKeys.current?.keyFor(application);
    result.authorizationToken =
        encryptTo?.encryptToken(authorization) ?? authorization;
    if (challenge != null) {
      result.requires2FA = true;
      result.twoFactorType = challenge.type;
    }
    if (enrolment != null) {
      result.requires2FAEnrolment = true;
      result.availableTwoFactorMethods = _descriptorsFor(
        enrolment.offeredTypes,
      );
      result.twoFactorEnrolmentSkippable = enrolment.skippable;
    }
    return result;
  }

  /// The authentication methods (`amr`) [token] records, or a password when
  /// it records none.
  static List<String> _methodsOf(TomClientJwtToken? token) {
    final amr = token?.payload?[TomSessionClaims.amr];
    if (amr is List && amr.isNotEmpty) return [for (final a in amr) '$a'];
    return const [TomAmr.password];
  }

  /// Stores a new pending sign-in for the interim token of [principal]: the
  /// open [challenge] with its [verificationData], or the [enrolment] bounded
  /// by the enrolment window; and what the policies decided.
  Future<TomPendingSignIn> _newPending(
    TomPrincipal principal, {
    Tom2FAChallenge? challenge,
    Map<String, Object?>? verificationData,
    Tom2FAEnrolmentState? enrolment,
    String? stepUpSession,
    required TomSessionKind sessionKind,
    required bool phishingResistant,
    required bool callouts,
  }) async {
    final now = tomNow();
    final record = TomPendingSignIn(
      id: TomPendingSignIns.newId(),
      tenant: principal.tenant,
      username: principal.username,
      step: challenge != null
          ? TomPendingStep.challenge
          : TomPendingStep.enrolment,
      createdAt: now,
      expiresAt:
          challenge?.expiresAt ?? now.add(TomPendingSignIns.enrolmentWindow),
      attempts: challenge?.attempt ?? enrolment?.attempt ?? 0,
      attemptsAllowed:
          challenge?.attemptsAllowed ?? enrolment?.offer?.attemptsAllowed ?? 0,
      challengeType: challenge?.type,
      verificationData: verificationData ?? const {},
      offeredTypes: enrolment?.offeredTypes ?? const [],
      skippable: enrolment?.skippable ?? false,
      skipSpendsGrace: enrolment?.skipSpendsGrace ?? false,
      offer: enrolment?.offer,
      offerExpiresAt: enrolment?.expiresAt,
      stepUpSession: stepUpSession,
      sessionKind: sessionKind,
      phishingResistant: phishingResistant,
      callouts: callouts,
    );
    await TomPendingSignInStore.resolve().insert(record);
    return record;
  }

  /// The pending sign-in [token] names for [step], read for [principal]:
  /// refused when the token names none (`no-challenge`, `no-enrolment`) or the
  /// record is gone, of another step or of another user (the step's
  /// already-answered key).
  static Future<TomPendingSignIn> _pendingRecordOf(
    TomClientJwtToken token,
    TomPrincipal principal,
    TomPendingStep step,
    TomPendingSignInStore store,
  ) async {
    final id = token.payload?[TomPendingSignIns.idClaim];
    if (id is! String) {
      if (step == TomPendingStep.enrolment) {
        throw TomLoginException(
          'login.error.2fa.no-enrolment',
          'The presented token names no pending enrolment',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }
      throw TomLoginException(
        'login.error.2fa.no-challenge',
        'The presented token names no pending challenge',
        reason: TomLoginFailure.secondFactorInvalid,
      );
    }
    final record = await store.read(principal.tenant, id);
    if (record == null ||
        record.step != step ||
        record.username != principal.username) {
      _pendingGone(step);
    }
    return record;
  }

  /// [record] with one more attempt spent, by a compare-and-swap that is
  /// retried while other answers race it: refused when none is left (the
  /// record is taken) or when it disappeared in between.
  static Future<TomPendingSignIn> _spendAttempt(
    TomPendingSignInStore store,
    TomPendingSignIn record,
  ) async {
    var current = record;
    for (var round = 0; round < 8; round++) {
      if (current.isExhausted) {
        await store.take(current.tenant, current.id);
        if (current.step == TomPendingStep.enrolment) {
          throw TomLoginException(
            'login.error.2fa.enrolment-attempts-exhausted',
            'No enrolment confirmation attempts remain',
            reason: TomLoginFailure.rateLimited,
          );
        }
        throw TomLoginException(
          'login.error.2fa.attempts-exhausted',
          'No two-factor attempts remain',
          reason: TomLoginFailure.rateLimited,
        );
      }
      final spent = await store.update(
        current.copyWith(attempts: current.attempts + 1),
      );
      if (spent != null) return spent;
      final again = await store.read(current.tenant, current.id);
      if (again == null) break;
      current = again;
    }
    _pendingGone(record.step);
  }

  /// Refuses a pending sign-in that was answered already or has gone.
  static Never _pendingGone(TomPendingStep step) {
    if (step == TomPendingStep.enrolment) {
      throw TomLoginException(
        'login.error.2fa.enrolment-already-answered',
        'The pending enrolment has already been answered or has gone',
        reason: TomLoginFailure.secondFactorInvalid,
      );
    }
    throw TomLoginException(
      'login.error.2fa.challenge-already-answered',
      'The pending challenge has already been answered or has gone',
      reason: TomLoginFailure.secondFactorInvalid,
    );
  }

  /// The live session the request's token names, or `null` without sessions
  /// or without a `sid`.
  static Future<TomSessionRecord?> _zoneSession([
    TomClientJwtToken? token,
  ]) async {
    final sessions = TomSessions.current;
    final sid = (token ?? getFromCurrentZone<TomClientJwtToken>())
        ?.payload?[TomSessionClaims.sid];
    if (sessions == null || sid is! String) return null;
    return sessions.requireLive(sid);
  }

  static final Expando<String> _sessionSecrets = Expando('session secret');

  /// The cookie secret of the session [result] opened or stepped up, or
  /// `null`: what `TomSessionCookie.attachSession` sets on the response.
  /// Held beside the result, never in it, so it does not travel in the body.
  static String? sessionSecretOf(TomAuthenticationResult result) =>
      _sessionSecrets[result];

  /// Answers whether [principal] signs in as an administrator — the
  /// administrator limits of `TomSessionSettings`. Tom UAM's check; `null`:
  /// nobody does.
  static bool Function(TomPrincipal principal)? globalSettingIsAdministrator;

  /// Resolves the principal of a session being renewed ([refresh]): its
  /// current identity and grants. `null`: the principal the presented token
  /// carries, refused when its grants were revoked since.
  static Future<TomAuthenticationInfo> Function(TomSessionRecord session)?
  globalSettingSessionPrincipalResolver;

  /// Renews a session: [TomAuthenticationMessage.password] carries its
  /// refresh token, which is spent; the result carries a new token pair and
  /// the next refresh token ([TomSessions.refresh]: a reused token ends the
  /// session, a DPoP-bound family needs [keyThumbprint]).
  ///
  /// The principal is [globalSettingSessionPrincipalResolver]'s answer, else
  /// the one [token] (the request's) carries — it must name the session, and
  /// is refused (`login.error.session.reauthorize`) when the user's grants
  /// were revoked after it was issued.
  ///
  /// The sign-in decision point is asked again first
  /// ([TomSignInStage.refresh]): a block is `login.error.signin.blocked`, a
  /// second factor it requires that the session did not prove
  /// `login.error.signin.second-factor-required`, and the token is not
  /// spent. The new tokens carry the session's last callout claims, with no
  /// callout asked.
  Future<TomAuthenticationResult> refresh(
    TomAuthenticationMessage m, {
    String? keyThumbprint,
    TomClientJwtToken? token,
  }) async {
    try {
      final sessions = _requireSessions();
      // The sign-in decision point, asked again before the family rotates: a
      // block, or a factor the session did not prove, refuses the renewal
      // and leaves the token as it was. A spent or unknown token is the
      // rotation's to refuse.
      final live = await sessions.liveByRefreshToken(m.password);
      if (live != null) {
        final verdict = await TomSignInPolicies.checkSession(
          live,
          TomSignInStage.refresh,
          sessions: sessions,
        );
        if (verdict is TomSignInBlocked) throw signInBlocked();
        if (verdict is TomSignInSecondFactorRequired) {
          throw signInFactorRequired();
        }
      }
      final TomRefreshedSession refreshed;
      try {
        refreshed = await sessions.refresh(
          m.password,
          keyThumbprint: keyThumbprint,
        );
      } on TomSessionException catch (ex) {
        throw _refusedRenewal(ex);
      }
      final session = refreshed.session;
      final resolver = globalSettingSessionPrincipalResolver;
      if (resolver != null) {
        final info = await resolver(session);
        return await _issueTokens(
          info.principal,
          info.acd,
          m,
          twoFactorSatisfied: true,
          session: session,
          refreshToken: refreshed.refreshToken,
        );
      }
      final presented = token ?? getFromCurrentZone<TomClientJwtToken>();
      final sid = presented?.payload?[TomSessionClaims.sid];
      if (presented == null ||
          sid != session.id ||
          TomAuthorizationCache.isRevoked(presented)) {
        throw TomLoginException(
          'login.error.session.reauthorize',
          'The session is renewed only with its own token, issued after the '
              "user's grants last changed.",
          reason: TomLoginFailure.accountProblem,
        );
      }
      return await _issueTokens(
        TomBearerAuthentication.convertTokenPayloadToPrincipal(presented),
        null,
        m,
        twoFactorSatisfied: true,
        session: session,
        refreshToken: refreshed.refreshToken,
      );
    } catch (ex, s) {
      return _failedResult(ex, s);
    }
  }

  /// Signs out on the server: ends the session [token] (the request's)
  /// names ([TomSessionEndCause.signOut]) with its application sessions, on
  /// every node. Answers whether a session ended.
  Future<bool> logout({TomClientJwtToken? token}) async {
    final sessions = TomSessions.current;
    final sid = (token ?? getFromCurrentZone<TomClientJwtToken>())
        ?.payload?[TomSessionClaims.sid];
    if (sessions == null || sid is! String) return false;
    await sessions.end(sid, TomSessionEndCause.signOut);
    return true;
  }

  /// "Sign out everywhere": ends every session of the user [token] (the
  /// request's) names; answers how many.
  Future<int> logoutEverywhere({TomClientJwtToken? token}) async {
    final sessions = TomSessions.current;
    final user = (token ?? getFromCurrentZone<TomClientJwtToken>())
        ?.payload?['username'];
    if (sessions == null || user is! String) return 0;
    return sessions.endAllFor(user, TomSessionEndCause.signOut);
  }

  /// Begins a step-up of the session [token] (the request's) names: a
  /// challenge for the user's second factor, answered through
  /// [authenticatePass2], which steps the session up ([TomSessions.stepUp]:
  /// `auth_time` and `acr` renewed, the cookie secret replaced, the method
  /// recorded) instead of opening another. A user with no second factor is
  /// refused `login.error.step_up.no_factor` — in a key-recovery session the
  /// step-up is then [stepUpWithKeyRecoveryCode].
  Future<TomAuthenticationResult> beginStepUp(
    TomAuthenticationMessage m, {
    TomClientJwtToken? token,
  }) async {
    try {
      final presented = token ?? getFromCurrentZone<TomClientJwtToken>();
      final session = await _zoneSession(presented);
      if (presented == null || session == null) {
        throw TomLoginException(
          'login.error.step_up.no_session',
          'A step-up needs a signed-in session.',
          reason: TomLoginFailure.accountProblem,
        );
      }
      final principal = TomBearerAuthentication.convertTokenPayloadToPrincipal(
        presented,
      );
      final context = _contextFor(principal, m);
      final enrolled = await _secondFactorsOf(context);
      if (enrolled.isEmpty) {
        throw TomLoginException(
          'login.error.step_up.no_factor',
          'The user has no second factor to step up with.',
          reason: TomLoginFailure.secondFactorRequired,
        );
      }
      final type = _primaryOf(enrolled).type;
      final adaptor = Tom2FARegistry.lookup(type)!;
      final spec = await adaptor.issueChallenge(context);
      return await _issueTokens(
        principal,
        null,
        m,
        challenge: Tom2FAChallenge(
          type: type,
          hint: spec.hint,
          attemptsAllowed: spec.attemptsAllowed,
          expiresAt: tomNow().add(spec.validity),
          clientData: spec.clientData,
        ),
        twoFactorVerification: spec.verificationData,
        methods: session.methods,
        stepUpSession: session.id,
      );
    } catch (ex, s) {
      return _failedResult(ex, s);
    }
  }

  /// The user's enrolled second factors this deployment can challenge —
  /// the recovery sets excluded.
  Future<List<Tom2FAEnrolment>> _secondFactorsOf(Tom2FAContext context) async {
    final store = Tom2FAEnrolmentStore.resolve();
    if (store == null) return const [];
    return [
      for (final enrolment in await store.enrolmentsFor(context))
        if (enrolment.type != TomRecoveryCodes.mechanismType &&
            enrolment.type != TomKeyRecoveryCodes.mechanismType &&
            Tom2FARegistry.lookup(enrolment.type) != null)
          enrolment,
    ];
  }

  /// Signs in for key recovery (`TomKeyRecoverySignIn`): while the tenant's
  /// own key cannot be used, by the password of an account holding the
  /// tenant's key right and one of its key-recovery one-time passwords,
  /// both in [TomAuthenticationMessage.password] in their submission form
  /// ([TomKeyRecoveryCredential.toSubmission]).
  ///
  /// The session is of [TomSessionKind.keyRecovery]: an administrator's
  /// limits, no refresh token and no single sign-on, its tokens signed by a
  /// key made for it alone and accepted only by the operations
  /// [TomSessionKinds] allows it. Refusals:
  /// `login.error.key_recovery.not_needed` (the tenant's key can be used, or
  /// no tenant), `.invalid` (a malformed submission), `.no_right` (the
  /// holder's set is revoked then), `.code_invalid` (counted as a wrong
  /// second-factor code), and `.blocked` (a sign-in policy's block outcome,
  /// its own key in the parameter `policyKey`).
  Future<TomAuthenticationResult> authenticateKeyRecovery(
    TomAuthenticationMessage m,
  ) async {
    try {
      final tenant = TomTenantContext.currentId;
      if (tenant == null || !await TomKeyRecoverySignIn.keyUnusable(tenant)) {
        throw TomKeyRecoverySignIn.refused(
          'not_needed',
          'Key recovery opens only while the tenant\'s own key cannot be used.',
        );
      }
      final credential = TomKeyRecoveryCredential.fromSubmission(m.password);
      if (credential == null) {
        throw TomKeyRecoverySignIn.refused(
          'invalid',
          'The key-recovery submission is malformed.',
        );
      }
      final authInfo = await globalSettingUserAuthenticationService
          .authenticateUser(
            TomAuthenticationData(
              client: m.client,
              username: m.userName,
              organization: m.organization,
              application: m.application,
              process: m.process,
              language: m.clientLanguage,
              country: m.clientCountry,
              key: credential.password,
              timezone: m.clientTimezone,
            ),
          );
      final principal = authInfo.principal;
      _bindTenant(principal);
      final context = _contextFor(principal, m);
      if (!await TomKeyRecoverySignIn.holdsKeyRight(principal)) {
        await TomKeyRecoveryCodes.revoke(context);
        throw TomKeyRecoverySignIn.refused(
          'no_right',
          'The account does not hold the tenant\'s key right.',
        );
      }
      if (!await TomKeyRecoveryCodes.consume(context, credential.code)) {
        await TomKeyRecoverySignIn.wrongCode(principal);
        throw TomKeyRecoverySignIn.refused(
          'code_invalid',
          'The key-recovery one-time password is not valid.',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }
      final blocked = await TomKeyRecoverySignIn.signInPolicyBlock(principal);
      if (blocked != null) {
        throw TomLoginException(
          'login.error.key_recovery.blocked',
          'A sign-in policy blocks this key-recovery sign-in.',
          reason: TomLoginFailure.accountProblem,
          parameters: {'policyKey': blocked},
        );
      }
      final sessions = _requireSessions();
      final opened = await sessions.open(
        username: principal.username,
        methods: const [TomAmr.password, TomAmr.oneTimePassword],
        acr: TomAcr.multiFactor,
        secondFactor: true,
        kind: TomSessionKind.keyRecovery,
        administrator: true,
        client: m.client.isEmpty ? null : m.client,
        refresh: false,
      );
      return await _issueTokens(
        principal,
        authInfo.acd,
        m,
        twoFactorSatisfied: true,
        session: opened.session,
      ).then((result) {
        _sessionSecrets[result] = opened.secret;
        return result;
      });
    } catch (ex, s) {
      return _failedResult(ex, s);
    }
  }

  /// Steps a key-recovery session up with another of the holder's
  /// key-recovery one-time passwords ([TomAuthenticationMessage.password]),
  /// for a holder with no enrolled second factor — one who has one steps up
  /// with it ([beginStepUp], `login.error.step_up.factor_required` here).
  /// The session records `key_recovery_code` as the method that met it; a
  /// wrong code counts as a wrong second-factor code.
  Future<TomAuthenticationResult> stepUpWithKeyRecoveryCode(
    TomAuthenticationMessage m, {
    TomClientJwtToken? token,
  }) async {
    try {
      final presented = token ?? getFromCurrentZone<TomClientJwtToken>();
      final session = await _zoneSession(presented);
      if (presented == null ||
          session == null ||
          session.kind != TomSessionKind.keyRecovery) {
        throw TomLoginException(
          'login.error.step_up.refused',
          'Only a key-recovery session steps up with a key-recovery code.',
          reason: TomLoginFailure.accountProblem,
        );
      }
      final principal = TomBearerAuthentication.convertTokenPayloadToPrincipal(
        presented,
      );
      final context = _contextFor(principal, m);
      if ((await _secondFactorsOf(context)).isNotEmpty) {
        throw TomLoginException(
          'login.error.step_up.factor_required',
          'The holder steps up with an enrolled second factor.',
          reason: TomLoginFailure.secondFactorRequired,
        );
      }
      if (!await TomKeyRecoveryCodes.consume(context, m.password)) {
        await TomKeyRecoverySignIn.wrongCode(principal);
        throw TomKeyRecoverySignIn.refused(
          'code_invalid',
          'The key-recovery one-time password is not valid.',
          reason: TomLoginFailure.secondFactorInvalid,
        );
      }
      return await _issueTokens(
        principal,
        null,
        m,
        twoFactorSatisfied: true,
        methods: session.methods,
        stepUpSession: session.id,
        stepUpMethod: TomKeyRecoveryCodes.mechanismType,
      );
    } catch (ex, s) {
      return _failedResult(ex, s);
    }
  }

  /// The login refusal of a renewal the sessions refused: `session.<x>`
  /// answered as `login.error.session.<x>`.
  static TomLoginException _refusedRenewal(TomSessionException refusal) =>
      switch (refusal.key) {
        'session.refresh.reused' => TomLoginException(
          'login.error.session.refresh.reused',
          'A used refresh token was presented again; the session is ended.',
          reason: TomLoginFailure.accountProblem,
        ),
        'session.refresh.key_mismatch' => TomLoginException(
          'login.error.session.refresh.key_mismatch',
          'The refresh token is bound to another key.',
          reason: TomLoginFailure.accountProblem,
        ),
        'session.ended' => TomLoginException(
          'login.error.session.ended',
          'The session ended.',
          reason: TomLoginFailure.accountProblem,
        ),
        _ => TomLoginException(
          'login.error.session.refresh.invalid',
          'The refresh token is not a live token of this server.',
          reason: TomLoginFailure.accountProblem,
        ),
      };

  static TomSessions _requireSessions() {
    final sessions = TomSessions.current;
    if (sessions == null) {
      throw TomLoginException(
        'login.error.session.none',
        'No TomSessions is installed: this server keeps no sessions.',
        reason: TomLoginFailure.providerError,
      );
    }
    return sessions;
  }

  /// Resolves [principal]'s effective timezone before it is minted into a
  /// token: the preference stored for the user, else the one the client
  /// asserted.
  ///
  /// The two are different claims and both survive.
  /// [TomPrincipal.clientTimezone] is what the *device* says it is in — a fact
  /// only the device knows, and one that changes when the user travels.
  /// [TomPrincipal.timezone] is what the *user chose*, which follows them onto
  /// the next device and is therefore the server's to answer. With no stored
  /// preference there is nowhere to read the second from, so the client's
  /// assertion serves as both.
  ///
  /// The preference wins when it exists because it is the only one of the two
  /// the user set deliberately; the device's assertion remains the fallback,
  /// so a user who has never set the preference keeps the device's answer.
  Future<void> _applyStoredTimezone(
    TomPrincipal principal,
    TomAuthenticationMessage m,
  ) async {
    principal.clientTimezone = m.clientTimezone;
    principal.timezone = await _storedTimezone(principal) ?? m.clientTimezone;
  }

  /// Replaces [principal]'s client limits with the installed
  /// [TomClientLimitsProvider]'s answer, when there is a provider and it has
  /// one.
  ///
  /// The provider is the seam a subscription service fills; with none
  /// installed, the limits stay what the authentication service put on the
  /// principal. A provider that fails costs no one their login, for the same
  /// reason as a stored-preference failure: an unreachable subscription service
  /// would otherwise stop every sign-in. The failure is logged and the
  /// authentication service's answer is minted — exactly what a deployment
  /// without a provider issues.
  Future<void> _applyClientLimits(TomPrincipal principal) async {
    final provider = TomClientLimitsProvider.installed;
    if (provider == null) return;
    try {
      final limits = await provider.clientLimitsFor(principal);
      if (limits != null) principal.cli = limits;
    } catch (error) {
      tomLog.warn(
        'TomAuthenticationServer: the client limits of '
        '"${principal.username}" could not be read from the installed '
        'TomClientLimitsProvider; minting the limits the authentication '
        'service returned. Cause: $error',
      );
    }
  }

  /// [principal]'s stored timezone preference, or `null` when there is none to
  /// be had.
  ///
  /// Read through [TomUserPreferences.getFor] because there is no request zone
  /// carrying this principal yet — it has only just been authenticated — and
  /// that method installs one, so the read is scoped like every other.
  ///
  /// Why: a failure here must not cost the user their login. A deployment that
  /// has not run the preferences migration, or a preference someone stored as
  /// the wrong type, would otherwise turn an unrelated data problem into "no
  /// one can sign in". The failure is logged and the client's assertion is
  /// used, which is exactly the behaviour of a deployment that stores no
  /// preferences at all.
  Future<String?> _storedTimezone(TomPrincipal principal) async {
    final preferences = TomUserPreferences.resolve();
    if (preferences == null) return null;
    try {
      return await preferences.getFor<String>(
        principal,
        TomUserPreferenceKeys.timezone,
      );
    } catch (error) {
      tomLog.warn(
        'TomAuthenticationServer: the stored timezone preference of '
        '"${principal.username}" could not be read; falling back to the '
        'timezone the client asserted. Cause: $error',
      );
      return null;
    }
  }

  /// How the offered mechanisms describe themselves, in the order they were
  /// offered.
  ///
  /// Asks the registry rather than carrying descriptors in the token: the
  /// catalog is a property of the running deployment, and a token minted before
  /// a mechanism's resource keys were corrected would otherwise keep handing out
  /// the old ones.
  List<Tom2FAMethodDescriptor> _descriptorsFor(List<String> types) => [
    for (final type in types)
      if (Tom2FARegistry.lookup(type) case final adaptor?) adaptor.descriptor,
  ];

  /// Builds the adaptor-facing context from the principal and the request.
  Tom2FAContext _contextFor(
    TomPrincipal principal,
    TomAuthenticationMessage m,
  ) => Tom2FAContext(
    principal: principal,
    client: m.client,
    organization: m.organization,
    application: m.application,
    process: m.process,
    language: m.clientLanguage,
    country: m.clientCountry,
  );

  /// Maps a thrown error onto a failed result: a [TomLoginException] surfaces
  /// its stable `key` and its [TomLoginException.reason]; anything else is
  /// masked behind `"login.error.unknown"` so an internal fault never describes
  /// itself to the caller, and classified as
  /// [TomLoginFailure.providerError] — a failure on the deployment's side,
  /// which is all the caller may learn about it.
  TomAuthenticationResult _failedResult(Object ex, StackTrace s) {
    if (ex is TomLoginException) {
      tomLog.info("Login failed ${ex.key} ${ex.parameters}");
      return TomAuthenticationResult(ex.key)..loginFailureReason = ex.reason;
    }
    tomLog.error("Login failed with unexpected error $ex");
    tomPrintStackTrace(s);
    return TomAuthenticationResult("login.error.unknown")
      ..loginFailureReason = TomLoginFailure.providerError;
  }
}
