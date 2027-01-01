/// Server-side sessions: one record per sign-in, refresh tokens rotated on
/// every use, sessions ended one at a time, per principal or per tenant on
/// every node, and the claims a session puts into its tokens.
///
/// A [TomSessionRecord] is what the server knows of a sign-in — how it was
/// proved ([TomSessionRecord.methods], [TomSessionRecord.acr]), when
/// ([TomSessionRecord.authTime], the last second factor), from which client
/// and device, acting for whom — under an opaque id, the `sid` claim of its
/// tokens. Its cookie secret and its refresh token are kept only as hashes.
/// [TomSessions] opens, renews, steps up and ends them; an ended session's
/// tokens are refused on every node within the invalidation channel's bound
/// (`TomCacheInvalidator.endSession`).
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../cache/cache_invalidation.dart';
import '../little_things/server_exception.dart';
import '../tenancy/tenancy.dart';
import 'tenant_issuers.dart';

/// Why a session ended — the values Tom UAM's `SessionEndCause` carries.
enum TomSessionEndCause {
  /// The user signed out ("sign out everywhere" included).
  signOut,

  /// The idle limit passed without the session being used.
  idleTimeout,

  /// The absolute limit passed.
  absoluteTimeout,

  /// Ended from the session list, by its user or an administrator, or by
  /// its client revoking its refresh token (RFC 7009).
  revoked,

  /// The account was frozen.
  frozen,

  /// The account was deleted.
  deleted,

  /// The tenant (or the account) was suspended.
  suspended,

  /// The tenant (or the account) was restored.
  restored,

  /// A used refresh token was presented again: the family is revoked.
  refreshReuse,

  /// A sign-in policy ended it.
  signInPolicy,

  /// A key it depended on was reported compromised.
  keyCompromised,

  /// The tenant's own key was renewed, the emergency key set, or the tenant
  /// went back to its own key.
  tenantKeyChanged,

  /// The external identity provider signed the user out.
  providerLogout,

  /// The application's concurrent-session limit ended the oldest session.
  concurrentLimit,

  /// The application (client) was disabled or removed.
  clientRemoved,

  /// The password was changed.
  passwordChanged;

  /// The cause named [name], or `null`.
  static TomSessionEndCause? tryParse(String? name) =>
      name == null ? null : values.asNameMap()[name];
}

/// What a session may do.
enum TomSessionKind {
  /// An ordinary sign-in: every operation its grants allow.
  interactive,

  /// A key-recovery sign-in (`TomKeyRecoverySignIn`): only the operations
  /// [TomSessionKinds] allows it, its tokens signed by a key of its own that
  /// no other party can verify; never renewed, never single sign-on.
  keyRecovery,

  /// Break-glass access: an emergency sign-in the application opens; only
  /// the operations [TomSessionKinds] allows it, no sign-in callout.
  breakGlass,

  /// An account-recovery sign-in: only the operations [TomSessionKinds]
  /// allows it, no sign-in callout.
  accountRecovery,

  /// An installation-setup sign-in: only the operations [TomSessionKinds]
  /// allows it, no sign-in callout.
  setup;

  /// The kind named [name], [interactive] when unknown.
  static TomSessionKind parse(String? name) =>
      values.asNameMap()[name] ?? interactive;
}

/// The claims a session puts into its tokens.
abstract final class TomSessionClaims {
  /// The session's opaque id.
  static const String sid = 'sid';

  /// When the user last authenticated (seconds since the epoch, OIDC).
  static const String authTime = 'auth_time';

  /// The authentication context class reference.
  static const String acr = 'acr';

  /// The authentication methods references, a list (RFC 8176).
  static const String amr = 'amr';

  /// The session kind, when not [TomSessionKind.interactive].
  static const String kind = 'skind';

  /// The session an interim step-up token belongs to.
  static const String stepUpSession = 'stepup_sid';
}

/// The authentication context classes the framework assigns.
abstract final class TomAcr {
  /// One factor proved (a password, a federated sign-in).
  static const String singleFactor = 'urn:tom:acr:1fa';

  /// Two factors proved.
  static const String multiFactor = 'urn:tom:acr:2fa';

  /// The rank of [acr]: a multi-factor class outranks a single-factor one;
  /// a class the framework does not know ranks lowest.
  static int rank(String? acr) => switch (acr) {
    multiFactor => 2,
    singleFactor => 1,
    _ => 0,
  };
}

/// The authentication methods references (RFC 8176) the framework writes.
abstract final class TomAmr {
  /// A password.
  static const String password = 'pwd';

  /// A one-time password: an authenticator app, a code sent or printed.
  static const String oneTimePassword = 'otp';

  /// A hardware-bound key: a passkey, a security key, a device key.
  static const String hardwareKey = 'hwk';

  /// A code sent by text message.
  static const String sms = 'sms';

  /// A sign-in federated from another identity provider.
  static const String federated = 'fed';

  /// Several factors.
  static const String multiFactor = 'mfa';

  /// The second-factor mechanisms that are phishing-resistant — their
  /// answer is bound to the page's origin (passkeys, security keys) —, whose
  /// reference is [hardwareKey].
  static Set<String> phishingResistantMechanisms = const {
    'webauthn',
    'passkey',
  };

  /// The reference of the second-factor mechanism [type].
  static String forSecondFactor(String type) =>
      phishingResistantMechanisms.contains(type)
      ? hardwareKey
      : type == 'sms'
      ? sms
      : oneTimePassword;
}

/// An idle and an absolute limit.
class TomSessionLimits {
  /// Limits of [idle] without use and [absolute] since the sign-in.
  const TomSessionLimits({required this.idle, required this.absolute});

  /// How long the session may go unused.
  final Duration idle;

  /// How long the session may last at most.
  final Duration absolute;
}

/// The session settings: the limits of ordinary, administrator and
/// stay-signed-in sessions, and how long a refresh token family lives.
class TomSessionSettings {
  /// The settings; the defaults are those of [fromConfiguration] with an
  /// empty configuration.
  const TomSessionSettings({
    this.limits = const TomSessionLimits(
      idle: Duration(minutes: 30),
      absolute: Duration(hours: 12),
    ),
    this.administratorLimits = const TomSessionLimits(
      idle: Duration(minutes: 15),
      absolute: Duration(hours: 8),
    ),
    this.staySignedInLimits = const TomSessionLimits(
      idle: Duration(days: 14),
      absolute: Duration(days: 30),
    ),
  });

  /// The configuration key the settings are read from.
  static const String configurationKey = 'sessions';

  /// The settings of [config] (the `sessions` key's map): `idleMinutes`,
  /// `absoluteHours`, `administratorIdleMinutes`,
  /// `administratorAbsoluteHours`, `staySignedInIdleDays`,
  /// `staySignedInAbsoluteDays`. A value that is no positive number is
  /// refused (`session.config.invalid`).
  factory TomSessionSettings.fromConfiguration(Object? config) {
    final map = config is Map ? config : const {};
    Duration read(String key, Duration fallback, Duration unit) {
      final value = map[key];
      if (value == null) return fallback;
      if (value is! num || value <= 0) {
        throw TomSessionException(
          'session.config.invalid',
          'sessions.$key must be a positive number, not $value.',
          parameters: {'key': key},
        );
      }
      return unit * value;
    }

    const defaults = TomSessionSettings();
    return TomSessionSettings(
      limits: TomSessionLimits(
        idle: read(
          'idleMinutes',
          defaults.limits.idle,
          const Duration(minutes: 1),
        ),
        absolute: read(
          'absoluteHours',
          defaults.limits.absolute,
          const Duration(hours: 1),
        ),
      ),
      administratorLimits: TomSessionLimits(
        idle: read(
          'administratorIdleMinutes',
          defaults.administratorLimits.idle,
          const Duration(minutes: 1),
        ),
        absolute: read(
          'administratorAbsoluteHours',
          defaults.administratorLimits.absolute,
          const Duration(hours: 1),
        ),
      ),
      staySignedInLimits: TomSessionLimits(
        idle: read(
          'staySignedInIdleDays',
          defaults.staySignedInLimits.idle,
          const Duration(days: 1),
        ),
        absolute: read(
          'staySignedInAbsoluteDays',
          defaults.staySignedInLimits.absolute,
          const Duration(days: 1),
        ),
      ),
    );
  }

  /// The limits of an ordinary session.
  final TomSessionLimits limits;

  /// The limits of an administrator's session, and of every key-recovery
  /// session.
  final TomSessionLimits administratorLimits;

  /// The limits of a session the user asked to stay signed in.
  final TomSessionLimits staySignedInLimits;

  /// The limits a session of [kind] gets.
  TomSessionLimits limitsFor({
    required TomSessionKind kind,
    required bool administrator,
    required bool staySignedIn,
  }) {
    if (administrator || kind == TomSessionKind.keyRecovery) {
      return administratorLimits;
    }
    return staySignedIn ? staySignedInLimits : limits;
  }
}

/// A session failure: an unknown, ended or expired session, a refresh token
/// refused or reused.
class TomSessionException extends TomServerException {
  /// Creates the exception; parameters mirror [TomServerException].
  TomSessionException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.stack,
    super.rootException,
    super.autoLog,
    super.clientThrow,
  });
}

/// What the server knows of one sign-in.
///
/// Mutable like a row: a [TomSessionStore] keeps its own copy ([copy]).
class TomSessionRecord {
  /// A session record.
  TomSessionRecord({
    required this.id,
    required this.tenant,
    required this.username,
    required this.kind,
    required this.methods,
    required this.acr,
    required this.authTime,
    required this.idleLimit,
    required this.absoluteLimit,
    required this.createdAt,
    required this.lastSeenAt,
    this.administrator = false,
    this.staySignedIn = false,
    this.secondFactorAt,
    this.stepUpMethod,
    this.client,
    this.device,
    this.actingFor,
    this.parent,
    this.application,
    this.samlSessionIndex,
    this.secretHash,
    this.refreshFamily,
    this.refreshGeneration = 0,
    this.refreshHash,
    this.refreshKeyThumbprint,
    this.address,
    this.calloutClaims,
    this.endedAt,
    this.endCause,
  });

  /// The opaque session id: the `sid` claim of its tokens, of the ID and
  /// logout tokens an application receives.
  final String id;

  /// The tenant, or `null` in a deployment without tenancy.
  final String? tenant;

  /// The user, as the authentication service named them.
  final String username;

  /// What the session may do.
  final TomSessionKind kind;

  /// Whether it is an administrator's session (the administrator limits).
  bool administrator;

  /// Whether the user asked to stay signed in (the stay-signed-in limits).
  bool staySignedIn;

  /// How the user authenticated (`amr`).
  List<String> methods;

  /// The authentication context class (`acr`).
  String acr;

  /// When the user last authenticated (`auth_time`): at sign-in and at each
  /// step-up.
  DateTime authTime;

  /// When a second factor was last proved, or `null`.
  DateTime? secondFactorAt;

  /// The method that met the last step-up, or `null` before one.
  String? stepUpMethod;

  /// The client signed in from.
  String? client;

  /// The device signed in from.
  String? device;

  /// The principal the user acts for, when acting for another.
  String? actingFor;

  /// For an application session: the session it runs under.
  String? parent;

  /// For an application session: the application (client id).
  String? application;

  /// For an application session opened by a SAML sign-on: its session
  /// index.
  String? samlSessionIndex;

  /// The SHA-256 of the session's cookie secret, hex; `null` once ended.
  String? secretHash;

  /// The refresh-token family, or `null` for a session that is not renewed.
  String? refreshFamily;

  /// How often the family has been rotated: the generation of its live
  /// token.
  int refreshGeneration;

  /// The SHA-256 of the family's live token, hex.
  String? refreshHash;

  /// The DPoP key thumbprint (`jkt`) the family is bound to, kept across
  /// rotations.
  String? refreshKeyThumbprint;

  /// The client address the sign-in policies last decided for
  /// (`TomSignInPolicies`): the sign-in's, then the address of a refresh or
  /// single sign-on they allowed; `null` when unknown.
  String? address;

  /// The claims of the last sign-in callout's answer (`TomSignInCallouts`),
  /// which a refreshed token carries without a new callout; `null` for none.
  Map<String, Object?>? calloutClaims;

  /// How long it may go unused.
  Duration idleLimit;

  /// How long it may last.
  Duration absoluteLimit;

  /// When it was opened.
  final DateTime createdAt;

  /// When it was last used.
  DateTime lastSeenAt;

  /// When it ended, or `null` while it lives.
  DateTime? endedAt;

  /// Why it ended.
  TomSessionEndCause? endCause;

  /// Whether it ended.
  bool get isEnded => endedAt != null;

  /// Whether it is an application session (runs under [parent]).
  bool get isApplicationSession => parent != null;

  /// When it ends unless used again.
  DateTime get idleExpiresAt => lastSeenAt.add(idleLimit);

  /// When it ends at the latest.
  DateTime get absoluteExpiresAt => createdAt.add(absoluteLimit);

  /// The limit passed at [now], or `null` when none has.
  TomSessionEndCause? limitPassedAt(DateTime now) {
    if (!now.isBefore(absoluteExpiresAt)) {
      return TomSessionEndCause.absoluteTimeout;
    }
    if (!now.isBefore(idleExpiresAt)) return TomSessionEndCause.idleTimeout;
    return null;
  }

  /// A copy.
  TomSessionRecord copy() => TomSessionRecord(
    id: id,
    tenant: tenant,
    username: username,
    kind: kind,
    methods: List.of(methods),
    acr: acr,
    authTime: authTime,
    idleLimit: idleLimit,
    absoluteLimit: absoluteLimit,
    createdAt: createdAt,
    lastSeenAt: lastSeenAt,
    administrator: administrator,
    staySignedIn: staySignedIn,
    secondFactorAt: secondFactorAt,
    stepUpMethod: stepUpMethod,
    client: client,
    device: device,
    actingFor: actingFor,
    parent: parent,
    application: application,
    samlSessionIndex: samlSessionIndex,
    secretHash: secretHash,
    refreshFamily: refreshFamily,
    refreshGeneration: refreshGeneration,
    refreshHash: refreshHash,
    refreshKeyThumbprint: refreshKeyThumbprint,
    address: address,
    calloutClaims: calloutClaims == null ? null : Map.of(calloutClaims!),
    endedAt: endedAt,
    endCause: endCause,
  );

  @override
  String toString() =>
      'TomSessionRecord($id ${kind.name} $username'
      '${tenant == null ? '' : ' of $tenant'}'
      '${isEnded ? ' ended ${endCause?.name}' : ''})';
}

/// Where session records live.
///
/// Every call names the tenant; a store of tenant tables reads and writes in
/// that tenant's place. [rotateRefresh] is the one conditional write: two
/// presentations of one refresh token must not both rotate it.
abstract interface class TomSessionStore {
  /// Stores a new record.
  Future<void> insert(TomSessionRecord record);

  /// Replaces the stored record of [record]'s id.
  Future<void> update(TomSessionRecord record);

  /// Replaces the stored record of [record]'s id only while its refresh
  /// generation is still [expectedGeneration]; answers whether it did.
  Future<bool> rotateRefresh(TomSessionRecord record, int expectedGeneration);

  /// The record [id] of [tenant], or `null`.
  Future<TomSessionRecord?> read(String? tenant, String id);

  /// The record whose cookie secret hashes to [secretHash], or `null`.
  Future<TomSessionRecord?> readBySecretHash(String? tenant, String secretHash);

  /// The record holding the refresh family [family], or `null`.
  Future<TomSessionRecord?> readByRefreshFamily(String? tenant, String family);

  /// The live records of [tenant], narrowed to [username], to those under
  /// [parent] and to [application]; with [includeEnded] the ended ones too.
  Future<List<TomSessionRecord>> list(
    String? tenant, {
    String? username,
    String? parent,
    String? application,
    bool includeEnded = false,
  });
}

/// [TomSessionStore] in memory: one process, and tests.
class TomMemorySessionStore implements TomSessionStore {
  final Map<(String?, String), TomSessionRecord> _records = {};

  @override
  Future<void> insert(TomSessionRecord record) async =>
      _records[(record.tenant, record.id)] = record.copy();

  @override
  Future<void> update(TomSessionRecord record) async =>
      _records[(record.tenant, record.id)] = record.copy();

  @override
  Future<bool> rotateRefresh(
    TomSessionRecord record,
    int expectedGeneration,
  ) async {
    final stored = _records[(record.tenant, record.id)];
    if (stored == null || stored.refreshGeneration != expectedGeneration) {
      return false;
    }
    _records[(record.tenant, record.id)] = record.copy();
    return true;
  }

  @override
  Future<TomSessionRecord?> read(String? tenant, String id) async =>
      _records[(tenant, id)]?.copy();

  @override
  Future<TomSessionRecord?> readBySecretHash(
    String? tenant,
    String secretHash,
  ) async => _first((r) => r.tenant == tenant && r.secretHash == secretHash);

  @override
  Future<TomSessionRecord?> readByRefreshFamily(
    String? tenant,
    String family,
  ) async => _first((r) => r.tenant == tenant && r.refreshFamily == family);

  @override
  Future<List<TomSessionRecord>> list(
    String? tenant, {
    String? username,
    String? parent,
    String? application,
    bool includeEnded = false,
  }) async => [
    for (final r in _records.values)
      if (r.tenant == tenant &&
          (username == null || r.username == username) &&
          (parent == null || r.parent == parent) &&
          (application == null || r.application == application) &&
          (includeEnded || !r.isEnded))
        r.copy(),
  ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  TomSessionRecord? _first(bool Function(TomSessionRecord) test) {
    for (final record in _records.values) {
      if (test(record)) return record.copy();
    }
    return null;
  }
}

/// A session just opened or stepped up, with the secrets that exist in
/// plain text only now: the cookie [secret] and the [refreshToken].
class TomOpenedSession {
  /// The session and its secrets.
  const TomOpenedSession(this.session, this.secret, this.refreshToken);

  /// The record.
  final TomSessionRecord session;

  /// The cookie secret (`TomSessionCookie.attachSession`).
  final String secret;

  /// The refresh token, or `null` for a session that is not renewed.
  final String? refreshToken;
}

/// Decides a reuse of a rotated refresh token within its grace window
/// ([TomSessions.refresh]): the token [presented] was rotated to, or `null`
/// when the reuse is not forgiven.
typedef TomRefreshReuseGrace =
    Future<String?> Function(TomSessionRecord record, String presented);

/// A refresh token rotated: the session and its next token.
class TomRefreshedSession {
  /// The session and its next refresh token.
  const TomRefreshedSession(this.session, this.refreshToken);

  /// The record.
  final TomSessionRecord session;

  /// The next refresh token; the one presented is spent.
  final String refreshToken;
}

/// A session that ended, handed to the [TomLogoutTokenDelivery]: the session
/// and the application sessions that ended with it — exactly the clients
/// that held an application session under it. An application session that
/// ended alone is its own [session] and its only entry of
/// [applicationSessions].
class TomSessionEnded {
  /// The ended [session] with its [applicationSessions], for [cause].
  const TomSessionEnded({
    required this.session,
    required this.applicationSessions,
    required this.cause,
  });

  /// The session that ended.
  final TomSessionRecord session;

  /// The application sessions that ended with it.
  final List<TomSessionRecord> applicationSessions;

  /// Why.
  final TomSessionEndCause cause;

  /// The applications to tell.
  Set<String> get applications => {
    for (final s in applicationSessions)
      if (s.application != null) s.application!,
  };

  /// The claims of an OpenID Connect back-channel logout token for
  /// [applicationSession], from [issuer] — `sid` the session's opaque id;
  /// the caller signs it.
  static Map<String, Object?> logoutTokenClaims(
    TomSessionRecord applicationSession, {
    required String issuer,
    DateTime? now,
  }) => {
    'iss': issuer,
    'aud': applicationSession.application,
    'iat': (now ?? tomNow()).toUtc().millisecondsSinceEpoch ~/ 1000,
    'jti': TomSessions._random(16),
    'sub': applicationSession.username,
    TomSessionClaims.sid: applicationSession.parent ?? applicationSession.id,
    'events': {'http://schemas.openid.net/event/backchannel-logout': {}},
  };
}

/// Where the end of a session is handed on to the applications — the
/// logout-token delivery an identity provider runs.
abstract interface class TomLogoutTokenDelivery {
  /// Delivers [ended]. A failure is logged; the session stays ended.
  Future<void> deliver(TomSessionEnded ended);
}

/// The installation's sessions: opens, renews, steps up, lists and ends them.
///
/// Installed once ([install]); `TomAuthenticationServer` then opens a session
/// for every completed sign-in and puts its claims into the tokens. Each end
/// is recorded with its cause, ends the session's application sessions, ends
/// its tokens on every node (`TomCacheInvalidator.endSession`) and is handed
/// to [delivery].
class TomSessions {
  /// Sessions in [store] under [settings], their ends handed to [delivery];
  /// [applicationSessionLimit] answers an application's concurrent-session
  /// limit per user (`null`: none).
  TomSessions({
    required this.store,
    this.settings = const TomSessionSettings(),
    this.delivery,
    this.applicationSessionLimit,
    DateTime Function()? clock,
  }) : _clock = clock ?? tomNow;

  static TomSessions? _installed;

  /// The installed sessions, or `null` when the server keeps none.
  static TomSessions? get current => _installed;

  /// Installs [sessions].
  static void install(TomSessions sessions) => _installed = sessions;

  /// Removes the installed sessions. Test support.
  static void reset() => _installed = null;

  /// The records.
  final TomSessionStore store;

  /// The limits.
  final TomSessionSettings settings;

  /// Where ends are handed on.
  final TomLogoutTokenDelivery? delivery;

  /// An application's concurrent-session limit per user.
  final int? Function(String application)? applicationSessionLimit;

  final DateTime Function() _clock;

  static final Random _secure = Random.secure();

  static String _random(int bytes) => base64Url
      .encode([for (var i = 0; i < bytes; i++) _secure.nextInt(256)])
      .replaceAll('=', '');

  /// The SHA-256 of [secret], hex: how secrets and refresh tokens are kept.
  static String hashOf(String secret) =>
      sha256.convert(utf8.encode(secret)).toString();

  static String? get _tenant => TomTenantContext.currentId;

  /// Opens a session for [username] in the tenant in context, proved by
  /// [methods] to the class [acr]. [secondFactor] marks a sign-in that
  /// proved a second factor. A key-recovery session is never renewed;
  /// [refresh] false opens no refresh family either. [refreshKeyThumbprint]
  /// binds the refresh family to a DPoP key. [address] is the client address
  /// the sign-in policies decided for, [calloutClaims] the sign-in callout's
  /// claims.
  Future<TomOpenedSession> open({
    required String username,
    List<String> methods = const [TomAmr.password],
    String acr = TomAcr.singleFactor,
    bool secondFactor = false,
    TomSessionKind kind = TomSessionKind.interactive,
    bool administrator = false,
    bool staySignedIn = false,
    String? client,
    String? device,
    String? actingFor,
    bool refresh = true,
    String? refreshKeyThumbprint,
    String? address,
    Map<String, Object?>? calloutClaims,
  }) async {
    final now = _clock();
    final keyRecovery = kind == TomSessionKind.keyRecovery;
    final limits = settings.limitsFor(
      kind: kind,
      administrator: administrator,
      staySignedIn: staySignedIn && !keyRecovery,
    );
    final secret = _random(32);
    final record = TomSessionRecord(
      id: _random(18),
      tenant: _tenant,
      username: username,
      kind: kind,
      methods: List.of(methods),
      acr: acr,
      authTime: now,
      secondFactorAt: secondFactor ? now : null,
      idleLimit: limits.idle,
      absoluteLimit: limits.absolute,
      createdAt: now,
      lastSeenAt: now,
      administrator: administrator || keyRecovery,
      staySignedIn: staySignedIn && !keyRecovery,
      client: client,
      device: device,
      actingFor: actingFor,
      secretHash: hashOf(secret),
      address: address,
      calloutClaims: calloutClaims,
    );
    final refreshToken = refresh && !keyRecovery
        ? _newFamily(record, refreshKeyThumbprint)
        : null;
    await store.insert(record);
    return TomOpenedSession(record, secret, refreshToken);
  }

  /// Opens an application session of [application] under the live session
  /// [parent] (single sign-on): its own `sid`, its own refresh family, the
  /// [samlSessionIndex] of a SAML sign-on recorded. Over the application's
  /// concurrent-session limit the user's oldest application session of it
  /// ends ([TomSessionEndCause.concurrentLimit]), handed to the delivery
  /// alone. Only an interactive session has them
  /// (`session.single_sign_on.refused`). It takes the owner's [address];
  /// [calloutClaims] are the token-issuance callout's claims its refreshed
  /// tokens carry.
  Future<TomOpenedSession> openApplicationSession({
    required String parent,
    required String application,
    String? samlSessionIndex,
    String? refreshKeyThumbprint,
    Map<String, Object?>? calloutClaims,
  }) async {
    final owner = await requireLive(parent);
    if (owner.kind != TomSessionKind.interactive) {
      throw TomSessionException(
        'session.single_sign_on.refused',
        'A ${owner.kind.name} session opens no application session.',
        parameters: {'kind': owner.kind.name},
      );
    }
    final limit = applicationSessionLimit?.call(application);
    if (limit != null) {
      final held = await store.list(
        owner.tenant,
        username: owner.username,
        application: application,
      );
      for (var i = 0; i <= held.length - limit; i++) {
        await end(held[i].id, TomSessionEndCause.concurrentLimit);
      }
    }
    final now = _clock();
    final secret = _random(32);
    final record = TomSessionRecord(
      id: _random(18),
      tenant: owner.tenant,
      username: owner.username,
      kind: owner.kind,
      methods: List.of(owner.methods),
      acr: owner.acr,
      authTime: owner.authTime,
      secondFactorAt: owner.secondFactorAt,
      idleLimit: owner.idleLimit,
      absoluteLimit: owner.absoluteLimit,
      createdAt: now,
      lastSeenAt: now,
      administrator: owner.administrator,
      staySignedIn: owner.staySignedIn,
      client: application,
      device: owner.device,
      actingFor: owner.actingFor,
      parent: owner.id,
      application: application,
      samlSessionIndex: samlSessionIndex,
      secretHash: hashOf(secret),
      address: owner.address,
      calloutClaims: calloutClaims,
    );
    final refreshToken = _newFamily(record, refreshKeyThumbprint);
    await store.insert(record);
    return TomOpenedSession(record, secret, refreshToken);
  }

  String _newFamily(TomSessionRecord record, String? keyThumbprint) {
    final family = _random(18);
    final token = '$family.0.${_random(32)}';
    record
      ..refreshFamily = family
      ..refreshGeneration = 0
      ..refreshHash = hashOf(token)
      ..refreshKeyThumbprint = keyThumbprint;
    return token;
  }

  /// The live session [id] of the tenant in context, its limits checked: a
  /// session past a limit is ended with that cause and refused like an ended
  /// one (`session.ended`); an unknown one is `session.unknown`.
  Future<TomSessionRecord> requireLive(String id) async {
    final record = await store.read(_tenant, id);
    if (record == null) {
      throw TomSessionException(
        'session.unknown',
        'No session $id is known.',
        parameters: {'session': id},
      );
    }
    return _checkLive(record);
  }

  /// The live session whose cookie secret is [secret], marked as used now;
  /// `session.unknown` / `session.ended` as [requireLive].
  Future<TomSessionRecord> bySecret(String secret) async {
    final record = await store.readBySecretHash(_tenant, hashOf(secret));
    if (record == null) {
      throw TomSessionException(
        'session.unknown',
        'The session secret names no session.',
      );
    }
    final live = await _checkLive(record);
    live.lastSeenAt = _clock();
    await store.update(live);
    return live;
  }

  /// Marks the live session [id] as used now (its idle limit starts again).
  Future<TomSessionRecord> touch(String id) async {
    final live = await requireLive(id);
    live.lastSeenAt = _clock();
    await store.update(live);
    return live;
  }

  Future<TomSessionRecord> _checkLive(TomSessionRecord record) async {
    if (!record.isEnded) {
      final passed = record.limitPassedAt(_clock());
      if (passed != null) {
        await end(record.id, passed);
        record
          ..endedAt = _clock()
          ..endCause = passed;
      }
    }
    if (record.isEnded) {
      throw TomSessionException(
        'session.ended',
        'The session ${record.id} ended (${record.endCause?.name}).',
        parameters: {'session': record.id, 'cause': record.endCause?.name},
      );
    }
    return record;
  }

  /// Steps the live session [id] up: [method] (a second-factor mechanism, or
  /// `key_recovery_code`) was just proved. The session's `auth_time` and
  /// second factor become now, its class [acr], [method] is recorded as the
  /// one that met the step-up, and its cookie secret is replaced — answered
  /// in plain text this once. The `sid` stays.
  Future<TomOpenedSession> stepUp(
    String id, {
    required String method,
    String acr = TomAcr.multiFactor,
  }) async {
    final live = await requireLive(id);
    final now = _clock();
    final secret = _random(32);
    final reference = TomAmr.forSecondFactor(method);
    live
      ..authTime = now
      ..secondFactorAt = now
      ..lastSeenAt = now
      ..acr = acr
      ..stepUpMethod = method
      ..methods = {...live.methods, reference}.toList()
      ..secretHash = hashOf(secret);
    await store.update(live);
    return TomOpenedSession(live, secret, null);
  }

  /// Renews by [refreshToken]: answers the session and the family's next
  /// token, and the token presented is spent.
  ///
  /// - A token of the family that was already rotated past is a reuse: the
  ///   family's session ends ([TomSessionEndCause.refreshReuse]) — on every
  ///   node — and `session.refresh.reused` is thrown.
  /// - A family bound to a DPoP key is renewed only with that key's
  ///   thumbprint [keyThumbprint] (`session.refresh.key_mismatch`); the next
  ///   token stays bound to it.
  /// - Anything else that is not the family's live token is
  ///   `session.refresh.invalid`; a session past a limit is ended and
  ///   `session.ended`.
  ///
  /// [reuseGrace] lets a reuse of the family's previous token within a grace
  /// window succeed instead: asked before the family would end, it answers
  /// the token that one was rotated to (the session is answered with it,
  /// nothing rotates and nothing ends), or `null` — outside the window, or
  /// the grace already used — and the family ends as above.
  Future<TomRefreshedSession> refresh(
    String refreshToken, {
    String? keyThumbprint,
    TomRefreshReuseGrace? reuseGrace,
  }) async {
    final parts = refreshToken.split('.');
    final generation = parts.length == 3 ? int.tryParse(parts[1]) : null;
    if (generation == null) throw _invalidRefresh();
    final record = await store.readByRefreshFamily(_tenant, parts[0]);
    if (record == null) throw _invalidRefresh();
    if (record.isEnded) {
      throw TomSessionException(
        'session.ended',
        'The session ${record.id} ended (${record.endCause?.name}).',
        parameters: {'session': record.id, 'cause': record.endCause?.name},
      );
    }
    if (generation < record.refreshGeneration) {
      if (generation == record.refreshGeneration - 1 && reuseGrace != null) {
        final successor = await reuseGrace(record, refreshToken);
        if (successor != null) return TomRefreshedSession(record, successor);
      }
      await end(record.id, TomSessionEndCause.refreshReuse);
      throw TomSessionException(
        'session.refresh.reused',
        'A refresh token was presented again; the session is ended.',
        parameters: {'session': record.id},
      );
    }
    if (generation != record.refreshGeneration ||
        record.refreshHash != hashOf(refreshToken)) {
      throw _invalidRefresh();
    }
    final bound = record.refreshKeyThumbprint;
    if (bound != null && bound != keyThumbprint) {
      throw TomSessionException(
        'session.refresh.key_mismatch',
        'The refresh token is bound to another key.',
        parameters: {'session': record.id},
      );
    }
    final live = await _checkLive(record);
    final next = '${live.refreshFamily}.${generation + 1}.${_random(32)}';
    live
      ..refreshGeneration = generation + 1
      ..refreshHash = hashOf(next)
      ..lastSeenAt = _clock();
    if (!await store.rotateRefresh(live, generation)) {
      // Another presentation of the same token rotated it first: a reuse.
      if (reuseGrace != null) {
        final successor = await reuseGrace(live, refreshToken);
        if (successor != null) return TomRefreshedSession(live, successor);
      }
      await end(live.id, TomSessionEndCause.refreshReuse);
      throw TomSessionException(
        'session.refresh.reused',
        'A refresh token was presented twice; the session is ended.',
        parameters: {'session': live.id},
      );
    }
    return TomRefreshedSession(live, next);
  }

  /// Records [address] as the one the sign-in policies last decided for on
  /// session [id]; nothing for an unknown session or an unchanged address.
  Future<void> noteAddress(String id, String? address) async {
    final record = await store.read(_tenant, id);
    if (record == null || address == null || record.address == address) {
      return;
    }
    record.address = address;
    await store.update(record);
  }

  /// Replaces the callout claims of session [id] with [claims] — the last
  /// callout's answer, which its refreshed tokens carry; nothing for an
  /// unknown session.
  Future<void> setCalloutClaims(String id, Map<String, Object?>? claims) async {
    final record = await store.read(_tenant, id);
    if (record == null) return;
    record.calloutClaims = claims == null ? null : Map.of(claims);
    await store.update(record);
  }

  /// The live session whose family's current refresh token is
  /// [refreshToken], or `null`: an unknown family, a spent or foreign token,
  /// an ended session, or one past a limit. Reads only: nothing rotates or
  /// ends (an introspection asks it).
  Future<TomSessionRecord?> liveByRefreshToken(String refreshToken) async {
    final parts = refreshToken.split('.');
    if (parts.length != 3) return null;
    final record = await store.readByRefreshFamily(_tenant, parts[0]);
    if (record == null ||
        record.isEnded ||
        record.refreshHash != hashOf(refreshToken) ||
        record.limitPassedAt(_clock()) != null) {
      return null;
    }
    return record;
  }

  /// Ends, for [cause], the session holding the refresh family of
  /// [refreshToken] — current or already spent; every token of the family
  /// belongs to it. Answers whether a live session ended; an unknown family
  /// or an ended session is nothing to end.
  Future<bool> endByRefreshToken(
    String refreshToken,
    TomSessionEndCause cause,
  ) async {
    final parts = refreshToken.split('.');
    if (parts.length != 3) return false;
    final record = await store.readByRefreshFamily(_tenant, parts[0]);
    if (record == null || record.isEnded) return false;
    await end(record.id, cause);
    return true;
  }

  TomSessionException _invalidRefresh() => TomSessionException(
    'session.refresh.invalid',
    'The refresh token is not a live token of this server.',
  );

  /// Ends the session [id] for [cause], with the application sessions under
  /// it; nothing for an unknown or ended one. Every node refuses their
  /// tokens within the invalidation channel's bound, their session keys end,
  /// and the end is handed to [delivery].
  Future<void> end(String id, TomSessionEndCause cause) async {
    final record = await store.read(_tenant, id);
    if (record == null || record.isEnded) return;
    final ended = [await _endOne(record, cause)];
    final children = <TomSessionRecord>[];
    for (final child in await store.list(record.tenant, parent: record.id)) {
      children.add(await _endOne(child, cause));
    }
    ended.addAll(children);
    for (final session in ended) {
      await TomCacheInvalidator.endSession(session.id);
      TomSessionSigningKeys.current.end(session.id);
    }
    final handOver = delivery;
    if (handOver == null) return;
    try {
      await handOver.deliver(
        TomSessionEnded(
          session: record,
          applicationSessions: record.isApplicationSession
              ? [record]
              : children,
          cause: cause,
        ),
      );
    } catch (error) {
      tomLog.warn(
        'TomSessions: handing on the end of session ${record.id} failed: '
        '$error',
      );
    }
  }

  Future<TomSessionRecord> _endOne(
    TomSessionRecord record,
    TomSessionEndCause cause,
  ) async {
    record
      ..endedAt = _clock()
      ..endCause = cause
      ..secretHash = null
      ..refreshHash = null;
    await store.update(record);
    return record;
  }

  /// Ends every live session of [username] in the tenant in context for
  /// [cause]; answers how many.
  Future<int> endAllFor(String username, TomSessionEndCause cause) async {
    final live = await store.list(_tenant, username: username);
    for (final session in live) {
      await end(session.id, cause);
    }
    return live.length;
  }

  /// Ends every live session of [tenant] for [cause], and revokes every
  /// token of the tenant issued until now on every node — a token that names
  /// no session as well; answers how many sessions.
  Future<int> endAllForTenant(String tenant, TomSessionEndCause cause) async {
    Future<int> body() async {
      final live = await store.list(tenant);
      for (final session in live) {
        await end(session.id, cause);
      }
      await TomCacheInvalidator.revokeTenant(tenant);
      return live.length;
    }

    if (TomTenantContext.currentId == tenant) return body();
    final tenancy = TomTenancy.current;
    return tenancy == null
        ? TomTenantContext.run(tenant, body)
        : tenancy.runFor(tenant, body);
  }

  /// Ends every application session of [application] in the tenant in
  /// context — the client disabled or removed
  /// ([TomSessionEndCause.clientRemoved]) — each handed to the delivery
  /// alone; answers how many.
  Future<int> endApplication(
    String application, {
    TomSessionEndCause cause = TomSessionEndCause.clientRemoved,
  }) async {
    final live = await store.list(_tenant, application: application);
    for (final session in live) {
      await end(session.id, cause);
    }
    return live.length;
  }

  /// The sessions of [username] in the tenant in context, oldest first: the
  /// live ones, with [includeEnded] the ended ones too.
  Future<List<TomSessionRecord>> listFor(
    String username, {
    bool includeEnded = false,
  }) => store.list(_tenant, username: username, includeEnded: includeEnded);
}

/// The step-up demand: an operation that needs a fresher or stronger
/// authentication than the caller's token shows.
///
/// Answered `403` — not `401`, which a client reads as an expired token to
/// renew; a renewal does not make an authentication fresher — with the class
/// and age asked for in the error envelope's `details`, which the kernel's
/// `TomStepUpDemand.fromResponseBody` reads.
class TomStepUpRequiredException extends TomServerException {
  /// The demand for [acr] within [maxAge].
  TomStepUpRequiredException({String? acr, Duration? maxAge})
    : super(
        TomStepUp.requiredKey,
        'This operation needs a step-up authentication.',
        parameters: {
          'acr': ?acr,
          if (maxAge != null) 'maxAge': maxAge.inSeconds,
        },
      );

  @override
  Map<String, Object?> get clientDetails => {...?parameters};

  @override
  int get httpStatus => 403;
}

/// The step-up check an operation runs on the caller's token.
abstract final class TomStepUp {
  /// The error key of the demand, which a client answers with a step-up
  /// (`TomAuthenticationServer.beginStepUp`).
  static const String requiredKey = 'authentication.step_up.required';

  /// Throws [TomStepUpRequiredException] unless [token] (the request's, by
  /// default) shows an authentication of at least [acr] within [maxAge].
  static void require({
    TomClientJwtToken? token,
    String? acr,
    Duration? maxAge,
    DateTime? now,
  }) {
    final payload =
        (token ?? getFromCurrentZone<TomClientJwtToken>())?.payload ?? const {};
    final shown = payload[TomSessionClaims.acr];
    if (acr != null &&
        TomAcr.rank(shown is String ? shown : null) < TomAcr.rank(acr)) {
      throw TomStepUpRequiredException(acr: acr, maxAge: maxAge);
    }
    if (maxAge != null) {
      final authTime = payload[TomSessionClaims.authTime];
      final at = authTime is int
          ? DateTime.fromMillisecondsSinceEpoch(authTime * 1000, isUtc: true)
          : null;
      final current = now ?? tomNow();
      if (at == null || current.difference(at) > maxAge) {
        throw TomStepUpRequiredException(acr: acr, maxAge: maxAge);
      }
    }
  }
}

/// The operations each session kind other than interactive may call: an
/// allow-list per kind. An interactive session may call every operation; a
/// session of a kind with no allow-list none.
abstract final class TomSessionKinds {
  static final Map<TomSessionKind, Set<String>> _allowed = {};

  /// Allows sessions of [kind] the [operations]: `METHOD /route` (the
  /// endpoint's route pattern), `* /route` for every method, a route ending
  /// in `/*` for every route below it.
  static void allow(TomSessionKind kind, Iterable<String> operations) =>
      (_allowed[kind] ??= {}).addAll(operations);

  /// Forgets every allow-list. Test support.
  static void reset() => _allowed.clear();

  /// The kind of the session [token] belongs to.
  static TomSessionKind kindOf(TomClientJwtToken? token) {
    final kind = token?.payload?[TomSessionClaims.kind];
    return TomSessionKind.parse(kind is String ? kind : null);
  }

  /// Whether [token]'s session may call [method] on [route].
  static bool allows(TomClientJwtToken? token, String method, String route) {
    final kind = kindOf(token);
    if (kind == TomSessionKind.interactive) return true;
    final allowed = _allowed[kind];
    if (allowed == null) return false;
    final upper = method.toUpperCase();
    for (final operation in allowed) {
      final space = operation.indexOf(' ');
      if (space < 0) continue;
      final m = operation.substring(0, space).toUpperCase();
      final pattern = operation.substring(space + 1);
      if (m != '*' && m != upper) continue;
      if (pattern == route) return true;
      if (pattern.endsWith('/*') &&
          route.startsWith(pattern.substring(0, pattern.length - 1))) {
        return true;
      }
    }
    return false;
  }
}
