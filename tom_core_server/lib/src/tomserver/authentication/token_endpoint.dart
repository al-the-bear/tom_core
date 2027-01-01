/// The token endpoint of the authorization server (`POST <issuer>/token`,
/// RFC 6749 § 3.2): the authorization code, refresh token, client credentials
/// and token exchange (RFC 8693) grants, each for a client authenticated as
/// it is registered, every answer `Cache-Control: no-store`.
///
/// Tokens are JWTs signed with the issuer's own key
/// ([TomOidcIssuerResolver.signingFor]) under its issuer: an access token
/// (`sub`, `aud`, `client_id`, `scope`, `jti`, `sid`, `act` for an exchange),
/// for the `openid` scope an ID token (`sub`, `aud` the client, `nonce`,
/// `auth_time`, `acr`, `amr`, `sid`, `at_hash`), and for a client the grant
/// policy allows one, a refresh token of the user's application session for
/// the client ([TomSessions.openApplicationSession]), rotated on every use.
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../audit/audit_record.dart';
import '../authorization/authorization_cache.dart';
import 'authorization_server.dart';
import 'authorization_server_hooks.dart';
import 'protocol_state.dart';
import 'sessions.dart';
import 'sign_in_decisions.dart';

/// The token type of an access token in a token exchange (RFC 8693 § 3).
const String tomOidcAccessTokenType =
    'urn:ietf:params:oauth:token-type:access_token';

/// The token type of a JWT in a token exchange (RFC 8693 § 3).
const String tomOidcJwtTokenType = 'urn:ietf:params:oauth:token-type:jwt';

/// Answers one token request of a [TomAuthorizationServer]; see the library
/// documentation.
class TomOidcTokenEndpoint {
  /// The endpoint of [server].
  const TomOidcTokenEndpoint(this.server);

  /// The server whose hooks decide.
  final TomAuthorizationServer server;

  static final RegExp _verifier = RegExp(r'^[A-Za-z0-9\-._~]{43,128}$');

  /// The answer to the token request [request] at the issuer [segment]
  /// names: the tokens, or an RFC 6749 § 5.2 error.
  Future<Response> handle(Request request, String segment) => server.atIssuer(
    segment,
    TomOidcOperations.token,
    (issuer) => _handle(request, issuer),
  );

  Future<Response> _handle(Request request, TomOidcIssuer issuer) async {
    try {
      final form = await TomAuthorizationServer.readForm(request);
      final client = await server.authenticateClient(issuer, request, form);
      final grantType = form['grant_type'];
      if (grantType == null) {
        throw TomOidcError.invalidRequest('The request names no grant_type.');
      }
      if (!TomOidcGrantTypes.all.contains(grantType)) {
        throw TomOidcError.unsupportedGrantType(
          'The grant type $grantType is not supported.',
        );
      }
      if (!await server.grants.mayUseGrant(issuer, client, grantType)) {
        throw TomOidcError.unauthorizedClient(
          'The client may not use the grant type $grantType.',
        );
      }
      final answer = switch (grantType) {
        TomOidcGrantTypes.authorizationCode => await _code(
          issuer,
          client,
          form,
        ),
        TomOidcGrantTypes.refreshToken => await _refresh(issuer, client, form),
        TomOidcGrantTypes.clientCredentials => await _clientCredentials(
          issuer,
          client,
          form,
        ),
        _ => await _exchange(issuer, client, form),
      };
      return Response.ok(
        jsonEncode(answer),
        headers: const {
          'content-type': 'application/json; charset=utf-8',
          'cache-control': 'no-store',
          'pragma': 'no-cache',
        },
      );
    } on TomOidcError catch (error) {
      return error.toResponse();
    }
  }

  // -------------------------------------------------------------------------
  // authorization_code
  // -------------------------------------------------------------------------

  Future<Map<String, Object?>> _code(
    TomOidcIssuer issuer,
    TomOidcClient client,
    Map<String, String> form,
  ) async {
    final code = _required(form, 'code');
    final verifier = _required(form, 'code_verifier');
    // Taken before it is checked: a code is spent by its first presentation,
    // right or wrong.
    final grant = await server.protocolState.take(
      TomProtocolStateKind.authorizationCode,
      code,
    );
    if (grant == null ||
        grant['issuer'] != issuer.issuer ||
        grant['client_id'] != client.clientId) {
      throw TomOidcError.invalidGrant('The code is invalid or was used.');
    }
    if (grant['redirect_uri'] != form['redirect_uri']) {
      throw TomOidcError.invalidGrant(
        'The redirect_uri is not the one of the authorization request.',
      );
    }
    if (!_verifier.hasMatch(verifier) ||
        s256Challenge(verifier) != grant['code_challenge']) {
      throw TomOidcError.invalidGrant('The code_verifier does not match.');
    }
    final scopes = scopesOf(grant['scope']);
    final subject = grant['subject']! as String;
    final parentSession = grant['session'] as String?;
    final user = _UserGrant(
      subject: subject,
      sessionId: parentSession,
      authTime: DateTime.parse(grant['auth_time']! as String),
      acr: grant['acr'] as String?,
      amr: [for (final m in (grant['amr'] as List?) ?? const []) '$m'],
    );

    final sessions = server.sessions;
    final parent = sessions == null || parentSession == null
        ? null
        : await sessions.store.read(TomTenantContext.currentId, parentSession);
    // The token-issuance callouts, before any token is issued.
    final calloutClaims = await _callout(
      issuer,
      client,
      subject,
      scopes,
      session: parent,
    );

    String? refreshToken;
    if (sessions != null &&
        parentSession != null &&
        await server.grants.mayIssueRefreshToken(issuer, client, scopes)) {
      final opened = await sessions.openApplicationSession(
        parent: parentSession,
        application: client.clientId,
        calloutClaims: calloutClaims,
      );
      refreshToken = opened.refreshToken;
      final family = opened.session.refreshFamily;
      if (refreshToken != null && family != null) {
        await server.protocolState
            .put(TomProtocolStateKind.refreshGrant, family, {
              'client_id': client.clientId,
              'subject': subject,
              'scope': (scopes.toList()..sort()).join(' '),
            }, lifetime: opened.session.absoluteLimit);
      }
    }
    final answer = await _userTokens(
      issuer,
      client,
      user,
      scopes,
      nonce: grant['nonce'] as String?,
      refreshToken: refreshToken,
      calloutClaims: calloutClaims,
    );
    await _event(
      issuer,
      'oidc.signin.completed',
      client,
      subject: subject,
      detail: 'authorization_code; scope ${answer['scope']}',
    );
    return answer;
  }

  // -------------------------------------------------------------------------
  // refresh_token
  // -------------------------------------------------------------------------

  Future<Map<String, Object?>> _refresh(
    TomOidcIssuer issuer,
    TomOidcClient client,
    Map<String, String> form,
  ) async {
    final presented = _required(form, 'refresh_token');
    final sessions = server.sessions;
    final family = presented.split('.').first;
    final grant = sessions == null
        ? null
        : await server.protocolState.read(
            TomProtocolStateKind.refreshGrant,
            family,
          );
    if (sessions == null ||
        grant == null ||
        grant['client_id'] != client.clientId) {
      throw TomOidcError.invalidGrant('The refresh token is invalid.');
    }
    final granted = scopesOf(grant['scope']);
    final asked = form.containsKey('scope') ? scopesOf(form['scope']) : granted;
    if (!granted.containsAll(asked)) {
      throw TomOidcError.invalidScope(
        'A refresh cannot widen the scope the grant was given.',
      );
    }
    // The sign-in decision point, asked again before the family rotates; a
    // spent or unknown token is the rotation's to refuse.
    final live = await sessions.liveByRefreshToken(presented);
    if (live != null) {
      final verdict = await TomSignInPolicies.checkSession(
        live,
        TomSignInStage.refresh,
        sessions: sessions,
      );
      if (verdict is! TomSignInAllowed) {
        await _event(
          issuer,
          'oidc.refresh.refused',
          client,
          subject: grant['subject'] as String?,
          outcome: TomAuditOutcome.denied,
          detail: verdict is TomSignInBlocked
              ? 'blocked by a sign-in policy'
              : 'a second factor the session did not prove is required',
        );
        throw TomOidcError.invalidGrant(
          'A sign-in policy refuses the renewal; sign in again.',
        );
      }
    }
    final grace = _clampedGrace(issuer);
    final TomRefreshedSession refreshed;
    var rotated = true;
    try {
      refreshed = await sessions.refresh(
        presented,
        reuseGrace: grace == Duration.zero
            ? null
            : (record, token) async {
                final successor = await _graceSuccessor(token);
                if (successor != null) rotated = false;
                return successor;
              },
      );
    } on TomSessionException catch (error) {
      if (error.key == 'session.refresh.reused') {
        await _event(
          issuer,
          'oidc.refresh.reused',
          client,
          subject: grant['subject'] as String?,
          outcome: TomAuditOutcome.denied,
          detail: 'the refresh family ended',
        );
      }
      throw TomOidcError.invalidGrant('The refresh token is invalid.');
    }
    if (rotated && grace > Duration.zero) {
      await server.protocolState
          .put(TomProtocolStateKind.refreshGrace, presented, {
            'next': refreshed.refreshToken,
            'until': tomNow().add(grace).toUtc().toIso8601String(),
          }, lifetime: grace);
    }
    final session = refreshed.session;
    final answer = await _userTokens(
      issuer,
      client,
      _UserGrant(
        subject: grant['subject']! as String,
        sessionId: session.parent ?? session.id,
        authTime: session.authTime,
        acr: session.acr,
        amr: session.methods,
      ),
      asked,
      refreshToken: refreshed.refreshToken,
      // The last callout's answer, kept on the session: no callout now.
      calloutClaims: session.calloutClaims,
    );
    await _event(
      issuer,
      'oidc.token.issued',
      client,
      subject: grant['subject'] as String?,
      detail: rotated ? 'refresh_token' : 'refresh_token within reuse grace',
    );
    return answer;
  }

  /// The claims of the token-issuance callouts for tokens of [client] for
  /// [subject], or `null` with none installed; a denial is `access_denied`.
  Future<Map<String, Object?>?> _callout(
    TomOidcIssuer issuer,
    TomOidcClient client,
    String subject,
    Set<String> scopes, {
    TomSessionRecord? session,
  }) => TomSignInCallouts.consult(
    TomCalloutRequest(
      stage: TomCalloutStage.tokenIssuance,
      username: subject,
      client: client.clientId,
      application: client.clientId,
      scopes: scopes,
      address: TomSignInPolicies.addressOf(),
      session: session,
      kind: session?.kind ?? TomSessionKind.interactive,
    ),
    onDenied: (_) => throw TomOidcError.accessDenied(
      'A sign-in callout refused the tokens.',
    ),
  );

  Duration _clampedGrace(TomOidcIssuer issuer) {
    final grace = server.refreshReuseGrace(issuer);
    if (grace.isNegative) return Duration.zero;
    const most = Duration(seconds: 60);
    return grace > most ? most : grace;
  }

  /// The token [presented] was rotated to, when its reuse grace is open and
  /// unused. The node that rotated it writes the grace right after the
  /// rotation, so a concurrent presentation waits for it briefly.
  Future<String?> _graceSuccessor(String presented) async {
    for (var attempt = 0; attempt < 20; attempt++) {
      final entry = await server.protocolState.take(
        TomProtocolStateKind.refreshGrace,
        presented,
      );
      if (entry != null) {
        final until = DateTime.tryParse('${entry['until']}');
        if (until == null || tomNow().isAfter(until)) return null;
        return entry['next'] as String?;
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    return null;
  }

  // -------------------------------------------------------------------------
  // client_credentials
  // -------------------------------------------------------------------------

  Future<Map<String, Object?>> _clientCredentials(
    TomOidcIssuer issuer,
    TomOidcClient client,
    Map<String, String> form,
  ) async {
    if (client.isPublic) {
      throw TomOidcError.unauthorizedClient(
        'A public client has no credentials of its own.',
      );
    }
    final asked = form.containsKey('scope')
        ? scopesOf(form['scope'])
        : client.scopes.difference(const {'openid', 'offline_access'});
    if (asked.contains('openid') || asked.contains('offline_access')) {
      throw TomOidcError.invalidScope(
        'openid and offline_access are scopes of a user.',
      );
    }
    final scopes = await server.scopes.grantedScopes(issuer, client, asked);
    final audience = await server.scopes.audienceFor(issuer, client, scopes);
    final accessToken = await _sign(
      issuer,
      {
        'sub': client.clientId,
        'client_id': client.clientId,
        'scope': (scopes.toList()..sort()).join(' '),
        'jti': _random(16),
      },
      audience: audience.first,
      lifetime: server.accessTokenLifetime,
    );
    await _event(
      issuer,
      'oidc.token.issued',
      client,
      detail: 'client_credentials',
    );
    return _tokenAnswer(accessToken, scopes);
  }

  // -------------------------------------------------------------------------
  // token exchange
  // -------------------------------------------------------------------------

  Future<Map<String, Object?>> _exchange(
    TomOidcIssuer issuer,
    TomOidcClient client,
    Map<String, String> form,
  ) async {
    final subjectToken = _required(form, 'subject_token');
    _tokenTypeOf(form, 'subject_token_type', required: true);
    final subjectClaims = await verify(issuer, subjectToken);
    if (subjectClaims == null) {
      throw TomOidcError.invalidGrant('The subject_token is not valid here.');
    }
    final actorToken = form['actor_token'];
    Map<String, Object?>? actorClaims;
    if (actorToken != null) {
      _tokenTypeOf(form, 'actor_token_type', required: true);
      actorClaims = await verify(issuer, actorToken);
      if (actorClaims == null) {
        throw TomOidcError.invalidGrant('The actor_token is not valid here.');
      }
    } else if (form.containsKey('actor_token_type')) {
      throw TomOidcError.invalidRequest(
        'actor_token_type names no actor_token.',
      );
    }
    final requested = form['requested_token_type'];
    if (requested != null && requested != tomOidcAccessTokenType) {
      throw TomOidcError.invalidRequest(
        'Only an access token can be requested.',
      );
    }
    final subject = subjectClaims['sub'] as String?;
    if (subject == null) {
      throw TomOidcError.invalidGrant('The subject_token names no subject.');
    }
    final actor = actorClaims?['sub'] as String? ?? client.clientId;
    final held = scopesOf(subjectClaims['scope']);
    final asked = form.containsKey('scope') ? scopesOf(form['scope']) : held;
    if (!held.containsAll(asked)) {
      throw TomOidcError.invalidScope(
        'An exchange cannot widen the subject token\'s scope.',
      );
    }
    final exchange = TomOidcTokenExchange(
      subject: subject,
      actor: actor,
      audience: form['audience'],
      scopes: asked,
    );
    if (!await server.grants.mayExchange(issuer, client, exchange)) {
      await _event(
        issuer,
        'oidc.token.exchange_refused',
        client,
        subject: subject,
        outcome: TomAuditOutcome.denied,
        detail: 'actor $actor',
      );
      throw TomOidcError.invalidGrant('The token exchange is not allowed.');
    }
    final audience =
        form['audience'] ??
        (await server.scopes.audienceFor(issuer, client, asked)).first;
    final previousAct = subjectClaims['act'];
    // The token-issuance callouts, as for a sign-in's tokens.
    final calloutClaims = await _callout(issuer, client, subject, asked);
    final accessToken = await _sign(
      issuer,
      TomSignInCallouts.merge({
        'sub': subject,
        'client_id': client.clientId,
        'scope': (asked.toList()..sort()).join(' '),
        'jti': _random(16),
        'act': {'sub': actor, 'act': ?previousAct},
        'sid': ?subjectClaims['sid'],
      }, calloutClaims),
      audience: audience,
      lifetime: server.accessTokenLifetime,
    );
    await _event(
      issuer,
      'oidc.token.exchanged',
      client,
      subject: subject,
      detail: 'actor $actor; audience $audience',
    );
    return {
      ..._tokenAnswer(accessToken, asked),
      'issued_token_type': tomOidcAccessTokenType,
    };
  }

  static void _tokenTypeOf(
    Map<String, String> form,
    String name, {
    required bool required,
  }) {
    final type = form[name];
    if (type == null && required) {
      throw TomOidcError.invalidRequest('The request names no $name.');
    }
    if (type != null &&
        type != tomOidcAccessTokenType &&
        type != tomOidcJwtTokenType) {
      throw TomOidcError.invalidRequest('The $name $type is not supported.');
    }
  }

  /// The claims of [token] when it is a token [issuer] signed, under its
  /// issuer and unexpired (or expired, with [allowExpired]); `null`
  /// otherwise. Revocation is not checked here.
  Future<Map<String, Object?>?> verify(
    TomOidcIssuer issuer,
    String token, {
    bool allowExpired = false,
  }) async {
    // Why: a resolver reads the token's header to pick the key; a token that
    // is no JWT at all is refused here, before any resolver sees it.
    try {
      jwt.JWT.decode(token);
    } on jwt.JWTException {
      return null;
    }
    final key = await server.issuers.verificationKeyFor(issuer, token);
    if (key == null) return null;
    try {
      final verified = jwt.JWT.verify(
        token,
        key,
        issuer: issuer.issuer,
        checkExpiresIn: !allowExpired,
      );
      final payload = verified.payload;
      return payload is Map ? payload.cast<String, Object?>() : null;
    } on jwt.JWTException {
      return null;
    }
  }

  /// The claims of [token] when it is a live access token of [issuer]: one
  /// it signed (a token naming a `client_id`, which an ID token does not),
  /// unexpired and not revoked — neither its `jti`
  /// (`TomCacheInvalidator.revokeToken`) nor its session (`sid`) nor its
  /// tenant's tokens. `null` otherwise.
  Future<Map<String, Object?>?> activeAccessToken(
    TomOidcIssuer issuer,
    String token,
  ) async {
    final claims = await verify(issuer, token);
    if (claims == null || claims['client_id'] is! String) return null;
    if (claims['sub'] is! String) return null;
    if (TomAuthorizationCache.isRevoked(
      TomClientJwtToken(token, decrypt: false),
    )) {
      return null;
    }
    return claims;
  }

  // -------------------------------------------------------------------------
  // minting
  // -------------------------------------------------------------------------

  Future<Map<String, Object?>> _userTokens(
    TomOidcIssuer issuer,
    TomOidcClient client,
    _UserGrant user,
    Set<String> scopes, {
    String? nonce,
    String? refreshToken,
    Map<String, Object?>? calloutClaims,
  }) async {
    final request = TomOidcClaimsRequest(
      issuer: issuer,
      client: client,
      subject: user.subject,
      scopes: scopes,
    );
    final audience = await server.scopes.audienceFor(issuer, client, scopes);
    final accessToken = await _sign(
      issuer,
      TomSignInCallouts.merge({
        ...await server.claims.accessTokenClaims(request),
        'sub': user.subject,
        'client_id': client.clientId,
        'scope': (scopes.toList()..sort()).join(' '),
        'jti': _random(16),
        'auth_time': _seconds(user.authTime),
        'sid': ?user.sessionId,
      }, calloutClaims),
      audience: audience.first,
      lifetime: server.accessTokenLifetime,
    );
    final answer = _tokenAnswer(accessToken, scopes);
    if (scopes.contains('openid')) {
      final configuration = await server.issuers.signingFor(issuer);
      answer['id_token'] = await _sign(
        issuer,
        TomSignInCallouts.merge({
          ...await server.claims.idTokenClaims(request),
          'sub': user.subject,
          'auth_time': _seconds(user.authTime),
          'nonce': ?nonce,
          'acr': ?user.acr,
          if (user.amr.isNotEmpty) 'amr': user.amr,
          'sid': ?user.sessionId,
          'at_hash': accessTokenHash(accessToken, configuration.algorithm),
        }, calloutClaims),
        audience: client.clientId,
        lifetime: server.idTokenLifetime,
        configuration: configuration,
      );
    }
    if (refreshToken != null) answer['refresh_token'] = refreshToken;
    return answer;
  }

  Map<String, Object?> _tokenAnswer(String accessToken, Set<String> scopes) => {
    'access_token': accessToken,
    'token_type': 'Bearer',
    'expires_in': server.accessTokenLifetime.inSeconds,
    'scope': (scopes.toList()..sort()).join(' '),
  };

  Future<String> _sign(
    TomOidcIssuer issuer,
    Map<String, Object?> claims, {
    required String audience,
    required Duration lifetime,
    TomJwtConfiguration? configuration,
  }) async => TomServerJwtToken(
    claims,
    audience: audience,
    expiresIn: lifetime,
    signingConfiguration:
        configuration ?? await server.issuers.signingFor(issuer),
  ).getJWT(issuer.issuer);

  Future<void> _event(
    TomOidcIssuer issuer,
    String name,
    TomOidcClient client, {
    String? subject,
    TomAuditOutcome outcome = TomAuditOutcome.succeeded,
    String? detail,
  }) => server.audit.record(
    TomOidcEvent(
      name: name,
      issuer: issuer.issuer,
      clientId: client.clientId,
      subject: subject,
      outcome: outcome,
      detail: detail,
    ),
  );

  /// The S256 code challenge of [verifier] (RFC 7636 § 4.2).
  static String s256Challenge(String verifier) => base64Url
      .encode(crypto.sha256.convert(ascii.encode(verifier)).bytes)
      .replaceAll('=', '');

  /// The `at_hash` of [accessToken] for a token signed with [algorithm]: the
  /// left half of its hash — SHA-512 for EdDSA, SHA-256 otherwise —
  /// base64url (OpenID Connect Core 1.0, section 3.1.3.6).
  static String accessTokenHash(
    String accessToken,
    jwt.JWTAlgorithm algorithm,
  ) {
    final digest = algorithm == jwt.JWTAlgorithm.EdDSA
        ? crypto.sha512.convert(ascii.encode(accessToken)).bytes
        : crypto.sha256.convert(ascii.encode(accessToken)).bytes;
    return base64Url
        .encode(digest.sublist(0, digest.length ~/ 2))
        .replaceAll('=', '');
  }

  static String _required(Map<String, String> form, String name) {
    final value = form[name];
    if (value == null || value.isEmpty) {
      throw TomOidcError.invalidRequest('The request names no $name.');
    }
    return value;
  }

  /// The scopes of a space-separated `scope` value (empty for `null`).
  static Set<String> scopesOf(Object? scope) => {
    for (final part in '${scope ?? ''}'.split(' '))
      if (part.isNotEmpty) part,
  };

  static int _seconds(DateTime time) =>
      time.toUtc().millisecondsSinceEpoch ~/ 1000;

  static final Random _secure = Random.secure();

  static String _random(int bytes) => base64Url
      .encode([for (var i = 0; i < bytes; i++) _secure.nextInt(256)])
      .replaceAll('=', '');
}

class _UserGrant {
  _UserGrant({
    required this.subject,
    required this.sessionId,
    required this.authTime,
    required this.acr,
    required this.amr,
  });

  final String subject;
  final String? sessionId;
  final DateTime authTime;
  final String? acr;
  final List<String> amr;
}
