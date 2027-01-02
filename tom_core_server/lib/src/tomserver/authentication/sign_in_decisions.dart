/// The sign-in decision point and the sign-in callouts: the two hooks through
/// which an application (Tom UAM's sign-in policies and a tenant's callout
/// services) takes part in a sign-in.
///
/// - The **decision point** ([TomSignInPolicy]) is asked after the credential
///   check and before the second factor — allow, block, or require a second
///   factor (optionally a phishing-resistant one) — from the request's
///   address, the device (which the policy reads from the request) and the
///   account. It is asked again at a refresh and at a single sign-on from
///   another address ([TomSignInPolicies.checkSession]). An allow that reports
///   a remembered device leaves out the second factor the settings
///   (`Tom2FAPolicy`) require — never one the policy requires.
/// - The **callouts** ([TomSignInCallouts]) are asked after the second factor
///   and before a session opens, before an application's tokens are issued
///   after a sign-in or a token exchange, and at a switch of the sign-in
///   organization; never for tokens by client credentials, nor for
///   break-glass, account-recovery, setup or key-recovery sessions
///   ([TomSignInCallouts.asksFor]). Their claims are kept on the session
///   (`TomSessionRecord.calloutClaims`) and a refreshed token carries them
///   without a new callout.
///
/// Both are installed as beans (`TomBean.withType`); with none installed a
/// sign-in is allowed and no callout is asked.
library;

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../audit/audit_record.dart';
import '../audit/audit_trail.dart';
import '../ratelimit/rate_limit.dart';
import 'anonymizing_networks.dart';
import 'sessions.dart';

// ---------------------------------------------------------------------------
// The decision point
// ---------------------------------------------------------------------------

/// Where in a sign-in the decision point is asked.
enum TomSignInStage {
  /// After the credential check, before the second factor.
  signIn,

  /// At the renewal of a session by its refresh token.
  refresh,

  /// At a single sign-on into another application from another address than
  /// the session's.
  singleSignOn,
}

/// What the decision point is asked about.
class TomSignInAttempt {
  /// An attempt.
  const TomSignInAttempt({
    required this.stage,
    required this.username,
    this.principal,
    this.address,
    this.request,
    this.session,
    this.kind = TomSessionKind.interactive,
    this.client,
    this.application,
  });

  /// Where in the sign-in it is asked.
  final TomSignInStage stage;

  /// The account, as the session names it.
  final String username;

  /// The signed-in principal, when known (at sign-in, and at a refresh that
  /// resolves it).
  final TomPrincipal? principal;

  /// The request's client address ([TomSignInPolicies.addressOf]), or `null`.
  final String? address;

  /// The risk signals of [address] — where it is and whether it is on an
  /// anonymizing-network list, from the installed `TomIpLocations` and
  /// [TomAnonymizingNetworks] — or `null` without an address.
  Future<TomAddressSignals?> addressSignals() async {
    final of = address;
    return of == null ? null : TomAddressSignals.of(of);
  }

  /// The HTTP request, from which a policy reads what identifies the device
  /// (its own cookie or header); `null` outside a request.
  final Request? request;

  /// At a refresh or a single sign-on: the session being used.
  final TomSessionRecord? session;

  /// The kind of session the sign-in opens, or of [session].
  final TomSessionKind kind;

  /// The client the sign-in comes through, when named.
  final String? client;

  /// The application the sign-in is for, when named.
  final String? application;
}

/// The decision point's answer.
sealed class TomSignInDecision {
  const TomSignInDecision();
}

/// The sign-in goes on. [rememberedDevice]: the device is one the user had
/// the application remember, so the second factor the settings require is
/// left out.
final class TomSignInAllowed extends TomSignInDecision {
  /// An allow.
  const TomSignInAllowed({this.rememberedDevice = false});

  /// Whether the device is remembered.
  final bool rememberedDevice;
}

/// The sign-in is refused (`login.error.signin.blocked`); [reason] — a rule's
/// name, say — is recorded in the audit trail, never shown.
final class TomSignInBlocked extends TomSignInDecision {
  /// A block.
  const TomSignInBlocked(this.reason);

  /// Why, for the audit trail.
  final String reason;
}

/// The sign-in needs a second factor — a phishing-resistant one with
/// [phishingResistant] — whatever the settings say and whether or not the
/// device is remembered.
final class TomSignInSecondFactorRequired extends TomSignInDecision {
  /// A requirement.
  const TomSignInSecondFactorRequired({this.phishingResistant = false});

  /// Whether only a phishing-resistant factor counts
  /// ([TomAmr.phishingResistantMechanisms]).
  final bool phishingResistant;
}

/// The decision point: the application's sign-in policies.
abstract interface class TomSignInPolicy {
  /// The decision on [attempt].
  Future<TomSignInDecision> decide(TomSignInAttempt attempt);

  /// The installed policy, or `null`.
  static TomSignInPolicy? resolve() {
    final installed = TomBean.getBeanByType(TomSignInPolicy);
    return installed is TomSignInPolicy ? installed : null;
  }
}

/// How the framework asks the decision point and applies its answer.
abstract final class TomSignInPolicies {
  /// The audit target a blocked sign-in is recorded under.
  static const String blockedAuditTarget = 'signin.blocked';

  /// Whether [mechanism] is phishing-resistant
  /// ([TomAmr.phishingResistantMechanisms]).
  static bool isPhishingResistant(String mechanism) =>
      TomAmr.phishingResistantMechanisms.contains(mechanism);

  /// The client address of [request] (the current request's by default), as
  /// the rate limits read it: the socket's peer, or the `X-Forwarded-For`
  /// chain behind their trusted proxies; `null` outside a request.
  static String? addressOf([Request? request]) {
    final current = request ?? getFromCurrentZone<Request>();
    if (current == null) return null;
    return TomClientAddress.of(
      current,
      trustedProxies: TomRateLimits.current?.trustedProxies ?? const [],
    );
  }

  /// Whether [session] proved a second factor that meets [requirement].
  static bool satisfies(
    TomSessionRecord session,
    TomSignInSecondFactorRequired requirement,
  ) {
    if (session.secondFactorAt == null &&
        !session.methods.contains(TomAmr.multiFactor)) {
      return false;
    }
    return !requirement.phishingResistant ||
        session.methods.contains(TomAmr.hardwareKey);
  }

  /// The decision on [attempt]: allowed with no policy installed; a block is
  /// recorded in the audit trail.
  static Future<TomSignInDecision> decide(TomSignInAttempt attempt) async {
    final policy = TomSignInPolicy.resolve();
    if (policy == null) return const TomSignInAllowed();
    final decision = await policy.decide(attempt);
    if (decision is TomSignInBlocked) {
      await TomAuditTrail.recordAction(
        action: TomAuditAction.execute,
        target: blockedAuditTarget,
        targetKey: attempt.username,
        outcome: TomAuditOutcome.denied,
        detail: '${attempt.stage.name}: ${decision.reason}',
      );
    }
    return decision;
  }

  /// The decision at a refresh or a single sign-on ([stage]) with the live
  /// [session]: [TomSignInAllowed] when it may go on — also when a factor is
  /// required and the session proved one that meets it —, [TomSignInBlocked],
  /// or the [TomSignInSecondFactorRequired] the session does not meet. An
  /// allowed address is recorded on the session ([TomSessions.noteAddress]).
  static Future<TomSignInDecision> checkSession(
    TomSessionRecord session,
    TomSignInStage stage, {
    Request? request,
    TomPrincipal? principal,
    TomSessions? sessions,
  }) async {
    final address = addressOf(request);
    final decision = await decide(
      TomSignInAttempt(
        stage: stage,
        username: session.username,
        principal: principal,
        address: address,
        request: request ?? getFromCurrentZone<Request>(),
        session: session,
        kind: session.kind,
        client: session.client,
        application: session.application,
      ),
    );
    switch (decision) {
      case TomSignInBlocked():
        return decision;
      case TomSignInSecondFactorRequired() when !satisfies(session, decision):
        return decision;
      default:
        await (sessions ?? TomSessions.current)?.noteAddress(
          session.id,
          address,
        );
        return const TomSignInAllowed();
    }
  }

  /// The decision at a single sign-on with the session [sessionId]: asked
  /// only when the request comes from another address than the one the
  /// policies last decided for; [TomSignInAllowed] without sessions, without
  /// a session id, or for a session that is not live.
  static Future<TomSignInDecision> checkSingleSignOn(
    String? sessionId, {
    Request? request,
    TomSessions? sessions,
  }) async {
    final live = sessions ?? TomSessions.current;
    if (live == null || sessionId == null) return const TomSignInAllowed();
    final session = await live.store.read(
      TomTenantContext.currentId,
      sessionId,
    );
    if (session == null || session.isEnded) return const TomSignInAllowed();
    if (session.address == addressOf(request)) return const TomSignInAllowed();
    return checkSession(
      session,
      TomSignInStage.singleSignOn,
      request: request,
      sessions: live,
    );
  }
}

// ---------------------------------------------------------------------------
// The callouts
// ---------------------------------------------------------------------------

/// Where a callout is asked.
enum TomCalloutStage {
  /// After the second factor, before the session opens (sign-in callouts).
  signIn,

  /// Before an application's tokens are issued after a sign-in or a token
  /// exchange (token-issuance callouts).
  tokenIssuance,

  /// At a switch of the sign-in organization: the tokens of the new
  /// organization are about to be issued.
  organizationSwitch,
}

/// What the callouts are asked about.
class TomCalloutRequest {
  /// A request.
  const TomCalloutRequest({
    required this.stage,
    required this.username,
    this.principal,
    this.organization,
    this.client,
    this.application,
    this.scopes = const {},
    this.address,
    this.session,
    this.kind = TomSessionKind.interactive,
  });

  /// Where it is asked.
  final TomCalloutStage stage;

  /// The account.
  final String username;

  /// The signed-in principal, when known.
  final TomPrincipal? principal;

  /// The sign-in organization the tokens are for.
  final String? organization;

  /// The client the tokens are issued to.
  final String? client;

  /// The application they are for.
  final String? application;

  /// The scopes granted, for a token issuance.
  final Set<String> scopes;

  /// The request's client address, or `null`.
  final String? address;

  /// The session the tokens belong to, when it exists already.
  final TomSessionRecord? session;

  /// The kind of session.
  final TomSessionKind kind;
}

/// A callout's answer.
sealed class TomCalloutAnswer {
  const TomCalloutAnswer();
}

/// The sign-in or the tokens go on, carrying [claims] — which the callouts
/// place under their own namespace; a claim the server sets itself (`sub`,
/// `sid`, `acr`, the principal's) is never replaced by one.
final class TomCalloutAllowed extends TomCalloutAnswer {
  /// An allow.
  const TomCalloutAllowed([this.claims = const {}]);

  /// The claims the tokens carry.
  final Map<String, Object?> claims;
}

/// The sign-in or the tokens are refused (`login.error.signin.callout-denied`,
/// OAuth `access_denied`); [reason] is recorded in the audit trail.
final class TomCalloutDenied extends TomCalloutAnswer {
  /// A denial.
  const TomCalloutDenied(this.reason);

  /// Why, for the audit trail.
  final String reason;
}

/// The callouts: the tenant's sign-in and token-issuance callout services,
/// all of an application asked by one call.
abstract interface class TomSignInCallouts {
  /// The answer to [request].
  Future<TomCalloutAnswer> ask(TomCalloutRequest request);

  /// The installed callouts, or `null`.
  static TomSignInCallouts? resolve() {
    final installed = TomBean.getBeanByType(TomSignInCallouts);
    return installed is TomSignInCallouts ? installed : null;
  }

  /// The audit target a denied callout is recorded under.
  static const String deniedAuditTarget = 'signin.calloutDenied';

  /// Whether a session of [kind] asks callouts: an interactive one only —
  /// never break-glass, account-recovery, setup or key-recovery sessions.
  static bool asksFor(TomSessionKind kind) =>
      kind == TomSessionKind.interactive;

  /// Asks the installed callouts about [request]: the claims of their
  /// answer, `null` with none installed or for a session kind that asks
  /// none, or the [TomCalloutDenied] — recorded in the audit trail — thrown
  /// handed to [onDenied], which throws the caller's refusal.
  static Future<Map<String, Object?>?> consult(
    TomCalloutRequest request, {
    required Never Function(TomCalloutDenied denial) onDenied,
  }) async {
    final callouts = resolve();
    if (callouts == null || !asksFor(request.kind)) return null;
    final answer = await callouts.ask(request);
    switch (answer) {
      case TomCalloutAllowed(:final claims):
        return Map.of(claims);
      case TomCalloutDenied():
        await TomAuditTrail.recordAction(
          action: TomAuditAction.execute,
          target: deniedAuditTarget,
          targetKey: request.username,
          outcome: TomAuditOutcome.denied,
          detail: '${request.stage.name}: ${answer.reason}',
        );
        onDenied(answer);
    }
  }

  /// [claims] with [callout]'s claims added — those it does not set already.
  static Map<String, Object?> merge(
    Map<String, Object?> claims,
    Map<String, Object?>? callout,
  ) {
    if (callout == null || callout.isEmpty) return claims;
    return {
      for (final entry in callout.entries)
        if (!claims.containsKey(entry.key)) entry.key: entry.value,
      ...claims,
    };
  }
}
