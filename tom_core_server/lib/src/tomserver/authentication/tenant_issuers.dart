/// Token issuers per tenant: each tenant's tokens carry its own issuer and
/// audience and are signed with its own key ([TomTenantKeys]); a verified
/// token's issuer names its tenant; each tenant publishes its keys under its
/// own issuer path; and a rotation is seen without a restart.
///
/// Also the session-only signing keys ([TomSessionSigningKeys]): a key made
/// for one session, which signs and verifies there and is published nowhere.
library;

import 'dart:convert';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../tenancy/tenancy.dart';
import 'jwt_keys.dart';
import 'tenant_keys.dart';

/// How one tenant signs: the issuer and audience its tokens carry and the
/// configuration ([TomServerJwtToken.signingConfiguration]) that signs them.
class TomTenantTokenSigning {
  /// The signing of [tenant].
  const TomTenantTokenSigning({
    required this.tenant,
    required this.issuer,
    required this.audience,
    required this.configuration,
  });

  /// The tenant whose tokens these are.
  final String tenant;

  /// The `iss` its tokens carry.
  final String issuer;

  /// The `aud` its tokens carry, or `null` for none.
  final String? audience;

  /// The tenant's active key, with the deployment's payload-encryption pair.
  final TomJwtConfiguration configuration;
}

/// The keys of one tenant as last read from its key store.
class _TenantKeySet {
  _TenantKeySet(this.signing, this.refused, this.verification, this.readAt);

  final TomJwtSigningKey? signing;

  /// Why the active key cannot sign (it is compromised), when it cannot.
  final TomTenantKeyException? refused;
  final List<TomJwtKey> verification;
  final DateTime readAt;

  TomJwtKey? keyFor(String keyId) {
    for (final key in verification) {
      if (key.keyId == keyId) return key;
    }
    return null;
  }
}

/// Token issuers per tenant, over the tenants' own keys.
///
/// Installed beside the deployment's signing (`installJwtSigning`), it takes
/// over for every tenant it names:
///
/// - **Minting.** A principal of a tenant is issued tokens under
///   [issuerFor] and [audienceFor], signed with the tenant's active key
///   ([signingFor]). A tenant without an active key is issued the
///   deployment's tokens while [fallbackToDeployment] holds, and refused
///   (`tenant_keys.no_active_key`) otherwise.
/// - **Verifying.** A token whose `iss` is a tenant's issuer ([tenantOf]) is
///   verified against that tenant's keys only, under its audience, and must
///   name that tenant in its `tenant` claim (`verifyBearerToken`).
/// - **Publishing.** Each tenant's JSON Web Key Set — its next, active and
///   retired keys within their window — is published at
///   `/t/<segment>/.well-known/jwks.json` ([jwksFor]).
/// - **Rotation.** The keys are read from the tenant key store and kept for
///   [refreshAfter]; a token naming a key the cache does not hold reads the
///   store again (at most once per [missRetryAfter]). A key rotated in the
///   store is therefore used and published on every node within
///   [refreshAfter], with no reconfiguration and no restart, and the retired
///   key still verifies until its window ends.
///
/// The compromised list is asked on every use and never cached: a key listed
/// is refused at once, on every node.
class TomTenantIssuers {
  /// Issuers of the tenants [issuerOf] names (`null`: the tenant uses the
  /// deployment's issuer), with their audiences [audienceOf], over [keys].
  /// [tenantOfIssuer] maps an issuer back to its tenant and
  /// [tenantOfSegment] a JWKS path segment.
  TomTenantIssuers({
    required this.keys,
    required String? Function(String tenant) issuerOf,
    required String? Function(String issuer) tenantOfIssuer,
    required String? Function(String segment) tenantOfSegment,
    String? Function(String tenant)? audienceOf,
    this.refreshAfter = const Duration(minutes: 1),
    this.missRetryAfter = const Duration(seconds: 5),
    this.fallbackToDeployment = true,
  }) : _issuerOf = issuerOf,
       _tenantOfIssuer = tenantOfIssuer,
       _tenantOfSegment = tenantOfSegment,
       _audienceOf = audienceOf;

  /// Issuers made from [issuerTemplate], in which `{tenant}` stands for the
  /// tenant's path segment — e.g. `https://id.example.com/t/{tenant}` — and
  /// audiences from [audienceTemplate] (none when not given).
  ///
  /// [segments] maps a tenant id to its path segment (a slug); a tenant it
  /// does not list is its own segment. The segment is the one the tenancy
  /// path resolver (`TomTenantPathResolver`) reads, so the issuer, the JWKS
  /// path and a request's tenant agree.
  factory TomTenantIssuers.template({
    required TomTenantKeys keys,
    required String issuerTemplate,
    String? audienceTemplate,
    Map<String, String> segments = const {},
    Duration refreshAfter = const Duration(minutes: 1),
    Duration missRetryAfter = const Duration(seconds: 5),
    bool fallbackToDeployment = true,
  }) {
    if (!issuerTemplate.contains(placeholder)) {
      // throws-outside-family: programmer error — a template the code that
      // installs the issuers wrote wrong.
      throw ArgumentError.value(
        issuerTemplate,
        'issuerTemplate',
        'must contain $placeholder',
      );
    }
    final tenantsOf = {for (final e in segments.entries) e.value: e.key};
    String segmentOf(String tenant) => segments[tenant] ?? tenant;
    String? tenantOfSegment(String segment) =>
        tenantsOf[segment] ?? (segments.containsKey(segment) ? null : segment);
    final at = issuerTemplate.indexOf(placeholder);
    final before = issuerTemplate.substring(0, at);
    final after = issuerTemplate.substring(at + placeholder.length);
    return TomTenantIssuers(
      keys: keys,
      issuerOf: (tenant) =>
          issuerTemplate.replaceAll(placeholder, segmentOf(tenant)),
      audienceOf: audienceTemplate == null
          ? null
          : (tenant) =>
                audienceTemplate.replaceAll(placeholder, segmentOf(tenant)),
      tenantOfIssuer: (issuer) {
        if (!issuer.startsWith(before) || !issuer.endsWith(after)) return null;
        final segment = issuer.substring(
          before.length,
          issuer.length - after.length,
        );
        if (segment.isEmpty || segment.contains('/')) return null;
        return tenantOfSegment(segment);
      },
      tenantOfSegment: tenantOfSegment,
      refreshAfter: refreshAfter,
      missRetryAfter: missRetryAfter,
      fallbackToDeployment: fallbackToDeployment,
    );
  }

  /// What stands for the tenant's segment in a template.
  static const String placeholder = '{tenant}';

  static TomTenantIssuers? _installed;

  /// The installed issuers, or `null`: every token is the deployment's.
  static TomTenantIssuers? get current => _installed;

  /// Installs [issuers] as [current].
  static void install(TomTenantIssuers issuers) => _installed = issuers;

  /// Forgets the installed issuers. Test support.
  static void reset() => _installed = null;

  /// The tenants' key store.
  final TomTenantKeys keys;

  /// How long a tenant's keys are used before they are read again.
  final Duration refreshAfter;

  /// How soon a token naming a key the cache lacks reads the store again.
  final Duration missRetryAfter;

  /// Whether a tenant without an active key is issued the deployment's
  /// tokens rather than refused.
  final bool fallbackToDeployment;

  final String? Function(String tenant) _issuerOf;
  final String? Function(String issuer) _tenantOfIssuer;
  final String? Function(String segment) _tenantOfSegment;
  final String? Function(String tenant)? _audienceOf;

  final Map<String, _TenantKeySet> _cache = {};
  final Map<String, DateTime> _lastMiss = {};

  /// The issuer [tenant]'s tokens carry, or `null` when it uses the
  /// deployment's.
  String? issuerFor(String tenant) => _issuerOf(tenant);

  /// The audience [tenant]'s tokens carry, or `null` for none.
  String? audienceFor(String tenant) => _audienceOf?.call(tenant);

  /// The tenant whose issuer [issuer] is, or `null` for none.
  String? tenantOf(String issuer) {
    final tenant = _tenantOfIssuer(issuer);
    if (tenant == null || issuerFor(tenant) != issuer) return null;
    return tenant;
  }

  /// The tenant a JWKS path [segment] names, or `null` for none.
  String? tenantOfSegment(String segment) {
    final tenant = _tenantOfSegment(segment);
    if (tenant == null ||
        TomTenancy.current?.tenants.containsKey(tenant) != true) {
      return null;
    }
    return tenant;
  }

  /// How [tenant] signs, or `null` when it is issued the deployment's tokens
  /// — no issuer of its own, or no active key under [fallbackToDeployment].
  ///
  /// Throws `tenant_keys.no_active_key` for a tenant without an active key
  /// when [fallbackToDeployment] is off, and `tenant_keys.compromised` when
  /// its active key is listed.
  Future<TomTenantTokenSigning?> signingFor(String tenant) async {
    final issuer = issuerFor(tenant);
    if (issuer == null) return null;
    final set = await _keySet(tenant);
    final refused = set.refused;
    if (refused != null) throw refused;
    final signing = set.signing;
    if (signing == null) {
      if (fallbackToDeployment) return null;
      throw TomTenantKeyException.noActiveKey(TomTenantKeyPurpose.tokenSigning);
    }
    if (await keys.compromised.isCompromised(signing.keyId)) {
      invalidate(tenant);
      throw TomTenantKeyException.compromised(signing.keyId);
    }
    final deployment = TomJwtConfiguration.defaultSignConfiguration;
    return TomTenantTokenSigning(
      tenant: tenant,
      issuer: issuer,
      audience: audienceFor(tenant),
      configuration: TomJwtConfiguration(
        signing.signingKey,
        signing.publicKey.algorithm.algorithm,
        deployment.rsaPrivateKey,
        deployment.rsaPublicKey,
      )..keyId = signing.keyId,
    );
  }

  /// Makes [token]'s tenant keys ready for the synchronous verification
  /// (`verifyBearerToken`): when its issuer is a tenant's, that tenant's keys
  /// are read if they are stale or lack the token's key, and its key is
  /// dropped from them when the compromised list names it. Anything it
  /// cannot read is left to the verification to refuse.
  Future<void> prepare(String token) async {
    final (tenant, keyId) = _tenantAndKeyOf(token);
    if (tenant == null) return;
    var set = await _keySet(tenant);
    if (keyId == null) return;
    if (set.keyFor(keyId) == null && _mayRetry(tenant)) {
      set = await _keySet(tenant, force: true);
    }
    if (set.keyFor(keyId) != null &&
        await keys.compromised.isCompromised(keyId)) {
      invalidate(tenant);
    }
  }

  /// The key of [tenant] named [keyId] as last read, to verify with; `null`
  /// when the tenant's keys were not read ([prepare]) or hold no such key.
  TomJwtKey? cachedKey(String tenant, String keyId) =>
      _cache[tenant]?.keyFor(keyId);

  /// [tenant]'s JSON Web Key Set: its next, active and retired keys within
  /// their window, none the compromised list names.
  Future<Map<String, Object?>> jwksFor(String tenant) async {
    final set = await _keySet(tenant);
    final listed = await keys.compromised.all();
    return {
      'keys': [
        for (final key in set.verification)
          if (!listed.contains(key.keyId)) key.jwk,
      ],
    };
  }

  /// Forgets the keys read for [tenant], or for every tenant: the next use
  /// reads the store again. Called on the node that rotates a key, so it is
  /// used there at once.
  void invalidate([String? tenant]) {
    if (tenant == null) {
      _cache.clear();
    } else {
      _cache.remove(tenant);
    }
  }

  bool _mayRetry(String tenant) {
    final now = TomClock.system.now();
    final last = _lastMiss[tenant];
    if (last != null && now.difference(last) < missRetryAfter) return false;
    _lastMiss[tenant] = now;
    return true;
  }

  Future<_TenantKeySet> _keySet(String tenant, {bool force = false}) async {
    final cached = _cache[tenant];
    final now = TomClock.system.now();
    if (!force &&
        cached != null &&
        now.difference(cached.readAt) < refreshAfter) {
      return cached;
    }
    final tenancy = TomTenancy.current;
    if (tenancy == null) {
      // throws-outside-family: programmer error — tenant issuers installed
      // without the tenancy whose tenants they serve.
      throw StateError('Tenant issuers need an installed TomTenancy.');
    }
    final set = await tenancy.runFor(tenant, () async {
      TomJwtSigningKey? signing;
      TomTenantKeyException? refused;
      try {
        signing = await keys.signingKey();
      } on TomTenantKeyException catch (e) {
        // No active key is a tenant issued the deployment's tokens; any
        // other refusal (a compromised key) is answered to whoever mints.
        if (!e.isNoActiveKey) refused = e;
      }
      return _TenantKeySet(
        signing,
        refused,
        await keys.verificationKeys(),
        now,
      );
    });
    _cache[tenant] = set;
    return set;
  }

  (String?, String?) _tenantAndKeyOf(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return (null, null);
      final header = _decodeSegment(parts[0]);
      final payload = _decodeSegment(parts[1]);
      final issuer = payload?['iss'];
      final kid = header?['kid'];
      return (
        issuer is String ? tenantOf(issuer) : null,
        kid is String ? kid : null,
      );
    } on Object {
      return (null, null);
    }
  }
}

/// The JSON object of one base64url segment of a token, or `null`.
Map<String, Object?>? _decodeSegment(String segment) {
  final decoded = jsonDecode(
    utf8.decode(base64Url.decode(base64Url.normalize(segment))),
  );
  return decoded is Map<String, Object?> ? decoded : null;
}

/// A signing key made for one session alone: it signs that session's tokens
/// and verifies them in this process, and no JSON Web Key Set publishes it.
class TomSessionSigningKey {
  TomSessionSigningKey._(this.session, this.key, this.expiresAt);

  /// The session it belongs to.
  final String session;

  /// The key; its public half verifies.
  final TomJwtSigningKey key;

  /// When it stops verifying.
  final DateTime expiresAt;

  /// The id its tokens carry.
  String get keyId => key.keyId;

  /// The configuration a [TomServerJwtToken] signs with, with the
  /// deployment's payload-encryption pair.
  TomJwtConfiguration get configuration {
    final deployment = TomJwtConfiguration.defaultSignConfiguration;
    return TomJwtConfiguration(
      key.signingKey,
      key.publicKey.algorithm.algorithm,
      deployment.rsaPrivateKey,
      deployment.rsaPublicKey,
    )..keyId = keyId;
  }
}

/// The session-only signing keys of this process.
///
/// A key is made for one session ([create]), held in memory, and ends with
/// the session ([end]) or its lifetime. A token it signs is verified like
/// any of the deployment's or its tenant's — the issuer and audience are
/// checked as for them — but the key is in no JSON Web Key Set, so no other
/// party can verify it, and a key that is gone verifies nothing. Process
/// memory: the session is served by the node that made its key.
class TomSessionSigningKeys {
  /// The process's keys.
  static final TomSessionSigningKeys current = TomSessionSigningKeys();

  final Map<String, TomSessionSigningKey> _byKeyId = {};

  /// Makes a key of [algorithm] (EdDSA unless chosen: fast to make) for
  /// [session], verifying for [lifetime]. A key the session held before ends.
  TomSessionSigningKey create(
    String session, {
    TomJwtAlgorithm algorithm = TomJwtAlgorithm.eddsa,
    Duration lifetime = const Duration(minutes: 15),
  }) {
    end(session);
    final key = TomSessionSigningKey._(
      session,
      TomTenantKeyMaterial.generate(algorithm).toSigningKey(),
      tomSystemNow().add(lifetime),
    );
    _byKeyId[key.keyId] = key;
    return key;
  }

  /// The public half of the live session key [keyId], or `null`.
  TomJwtKey? keyFor(String keyId) {
    final key = _byKeyId[keyId];
    if (key == null) return null;
    if (!tomSystemNow().isBefore(key.expiresAt)) {
      _byKeyId.remove(keyId);
      return null;
    }
    return key.key.publicKey;
  }

  /// Ends [session]'s key: its tokens verify no more.
  void end(String session) =>
      _byKeyId.removeWhere((_, key) => key.session == session);

  /// Ends every key. Test support.
  void clear() => _byKeyId.clear();
}
