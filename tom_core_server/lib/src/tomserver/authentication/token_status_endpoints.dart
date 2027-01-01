/// The authorization server's endpoints that read or end the tokens it
/// issued: userinfo (OpenID Connect Core 1.0, section 5.3), introspection
/// (RFC 7662) and revocation (RFC 7009), each at its issuer and answering
/// `Cache-Control: no-store`.
///
/// An access token is live while it is one the issuer signed, unexpired, and
/// neither it (by its `jti`), its session (`sid`) nor its tenant's tokens were
/// revoked (`TomAuthorizationCache.isRevoked`, raised on every node by
/// `TomCacheInvalidator`); a refresh token while it is the current token of a
/// live session's family (`TomSessions.liveByRefreshToken`).
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../cache/cache_invalidation.dart';
import 'authorization_server.dart';
import 'authorization_server_hooks.dart';
import 'protocol_state.dart';
import 'sessions.dart';
import 'token_endpoint.dart';

const Map<String, String> _json = {
  'content-type': 'application/json; charset=utf-8',
  'cache-control': 'no-store',
  'pragma': 'no-cache',
};

/// The userinfo endpoint (`GET`/`POST <issuer>/userinfo`): the claims the
/// claims provider gives the token's client for its granted scopes, for an
/// access token presented as a bearer (the `Authorization` header, or the
/// form's `access_token` of a `POST`).
///
/// No token is `401` with `WWW-Authenticate: Bearer realm="<issuer>"`; a token
/// that is not a live access token of the issuer `401` with
/// `error="invalid_token"`; one without the `openid` scope `403` with
/// `error="insufficient_scope"`; two tokens `400` with
/// `error="invalid_request"` (RFC 6750, section 3).
class TomOidcUserinfoEndpoint {
  /// The endpoint of [server].
  const TomOidcUserinfoEndpoint(this.server);

  /// The server whose hooks decide.
  final TomAuthorizationServer server;

  /// The answer to one userinfo request at the issuer [segment] names.
  Future<Response> handle(Request request, String segment) => server.atIssuer(
    segment,
    TomOidcOperations.userinfo,
    (issuer) => _handle(request, issuer),
  );

  Future<Response> _handle(Request request, TomOidcIssuer issuer) async {
    final String? token;
    try {
      token = await bearerOf(request);
    } on TomOidcError catch (error) {
      return challenge(issuer, 400, 'invalid_request', error.description);
    }
    if (token == null) return challenge(issuer, 401, null, null);
    final claims = await TomOidcTokenEndpoint(
      server,
    ).activeAccessToken(issuer, token);
    final client = claims == null
        ? null
        : await server.clients.client(issuer, claims['client_id']! as String);
    if (claims == null || client == null) {
      return challenge(
        issuer,
        401,
        'invalid_token',
        'The access token is invalid, expired or revoked.',
      );
    }
    final scopes = TomOidcTokenEndpoint.scopesOf(claims['scope']);
    if (!scopes.contains('openid')) {
      return challenge(
        issuer,
        403,
        'insufficient_scope',
        'The access token was not granted the openid scope.',
        scope: 'openid',
      );
    }
    final subject = claims['sub']! as String;
    final user = await server.claims.userinfoClaims(
      TomOidcClaimsRequest(
        issuer: issuer,
        client: client,
        subject: subject,
        scopes: scopes,
      ),
    );
    return Response.ok(jsonEncode({...user, 'sub': subject}), headers: _json);
  }

  /// The bearer token of [request]: its `Authorization: Bearer` header, or
  /// the `access_token` of a form-encoded `POST` body; `null` for none.
  /// Throws [TomOidcError] `invalid_request` for both, or a malformed form.
  static Future<String?> bearerOf(Request request) async {
    final header = request.headers['authorization'];
    String? fromHeader;
    if (header != null && header.length > 7) {
      if (header.substring(0, 7).toLowerCase() == 'bearer ') {
        fromHeader = header.substring(7).trim();
      }
    }
    String? fromForm;
    final type = request.headers['content-type'] ?? '';
    if (request.method == 'POST' &&
        type.toLowerCase().startsWith('application/x-www-form-urlencoded')) {
      fromForm = (await TomAuthorizationServer.readForm(
        request,
      ))['access_token'];
    }
    if (fromHeader != null && fromForm != null) {
      throw TomOidcError.invalidRequest('The request presents two tokens.');
    }
    final token = fromHeader ?? fromForm;
    return token == null || token.isEmpty ? null : token;
  }

  /// A bearer challenge (RFC 6750, section 3): [status] with
  /// `WWW-Authenticate: Bearer realm="<issuer>"` and, when given, [error],
  /// [description] and the [scope] needed; an error also as the JSON body.
  static Response challenge(
    TomOidcIssuer issuer,
    int status,
    String? error,
    String? description, {
    String? scope,
  }) {
    String quoted(String value) => value.replaceAll(RegExp(r'["\\]'), "'");
    final parts = [
      'realm="${quoted(issuer.issuer)}"',
      if (error != null) 'error="$error"',
      if (description != null) 'error_description="${quoted(description)}"',
      if (scope != null) 'scope="$scope"',
    ];
    return Response(
      status,
      body: error == null
          ? null
          : jsonEncode({'error': error, 'error_description': ?description}),
      headers: {..._json, 'www-authenticate': 'Bearer ${parts.join(', ')}'},
    );
  }
}

/// The introspection endpoint (`POST <issuer>/introspect`, RFC 7662): what a
/// confidential client — a resource server — learns of a token.
///
/// A live access token answers `active: true` with `scope`, `client_id`,
/// `sub`, `exp`, `iat`, `iss`, `aud`, `token_type` (`Bearer`), `jti`, `sid`
/// and, for an exchanged token, `act`. A live refresh token is answered only
/// to the client holding it: `active: true`, `scope`, `client_id`, `sub`,
/// `exp` (when the session ends unless used), `iat` (its last rotation),
/// `iss`, `sid` and `token_type` `refresh_token`. Anything else — revoked,
/// expired, another tenant's, unknown — is `{"active": false}`. A public
/// client is `unauthorized_client`.
class TomOidcIntrospectionEndpoint {
  /// The endpoint of [server].
  const TomOidcIntrospectionEndpoint(this.server);

  /// The server whose hooks decide.
  final TomAuthorizationServer server;

  /// The answer to one introspection request at the issuer [segment] names.
  Future<Response> handle(Request request, String segment) => server.atIssuer(
    segment,
    TomOidcOperations.introspect,
    (issuer) => _handle(request, issuer),
  );

  Future<Response> _handle(Request request, TomOidcIssuer issuer) async {
    try {
      final form = await TomAuthorizationServer.readForm(request);
      final client = await server.authenticateClient(issuer, request, form);
      if (client.isPublic) {
        throw TomOidcError.unauthorizedClient(
          'A public client cannot introspect tokens.',
        );
      }
      final token = form['token'];
      if (token == null || token.isEmpty) {
        throw TomOidcError.invalidRequest('The request names no token.');
      }
      final answer = await introspect(
        issuer,
        client,
        token,
        hint: form['token_type_hint'],
      );
      return Response.ok(jsonEncode(answer), headers: _json);
    } on TomOidcError catch (error) {
      return error.toResponse();
    }
  }

  /// What [client] learns of [token] at [issuer]; see the class
  /// documentation. [hint] (`access_token`, `refresh_token`) says which kind
  /// to try first; both are tried.
  Future<Map<String, Object?>> introspect(
    TomOidcIssuer issuer,
    TomOidcClient client,
    String token, {
    String? hint,
  }) async {
    final lookups = [
      () => _accessToken(issuer, token),
      () => _refreshToken(issuer, client, token),
    ];
    for (final lookup in hint == 'refresh_token' ? lookups.reversed : lookups) {
      final answer = await lookup();
      if (answer != null) return answer;
    }
    return const {'active': false};
  }

  Future<Map<String, Object?>?> _accessToken(
    TomOidcIssuer issuer,
    String token,
  ) async {
    final claims = await TomOidcTokenEndpoint(
      server,
    ).activeAccessToken(issuer, token);
    if (claims == null) return null;
    return {
      'active': true,
      'scope': claims['scope'],
      'client_id': claims['client_id'],
      'sub': claims['sub'],
      'exp': claims['exp'],
      'iat': claims['iat'],
      'iss': claims['iss'],
      'aud': claims['aud'],
      'token_type': 'Bearer',
      'jti': ?claims['jti'],
      'sid': ?claims['sid'],
      'act': ?claims['act'],
    };
  }

  Future<Map<String, Object?>?> _refreshToken(
    TomOidcIssuer issuer,
    TomOidcClient client,
    String token,
  ) async {
    final sessions = server.sessions;
    if (sessions == null) return null;
    final grant = await server.protocolState.read(
      TomProtocolStateKind.refreshGrant,
      token.split('.').first,
    );
    if (grant == null || grant['client_id'] != client.clientId) return null;
    final session = await sessions.liveByRefreshToken(token);
    if (session == null) return null;
    final ends = session.idleExpiresAt.isBefore(session.absoluteExpiresAt)
        ? session.idleExpiresAt
        : session.absoluteExpiresAt;
    return {
      'active': true,
      'scope': grant['scope'],
      'client_id': client.clientId,
      'sub': grant['subject'],
      'exp': _seconds(ends),
      'iat': _seconds(session.lastSeenAt),
      'iss': issuer.issuer,
      'sid': session.parent ?? session.id,
      'token_type': 'refresh_token',
    };
  }

  static int _seconds(DateTime time) =>
      time.toUtc().millisecondsSinceEpoch ~/ 1000;
}

/// The revocation endpoint (`POST <issuer>/revoke`, RFC 7009): a client
/// revokes a token it holds.
///
/// A refresh token ends the application session holding its family
/// ([TomSessions.endByRefreshToken], [TomSessionEndCause.revoked]): no token
/// of the family refreshes any more, while the access tokens already issued
/// — which name the user's session — live until they expire unless revoked
/// themselves. An access token is revoked by its `jti` on every node
/// ([TomCacheInvalidator.revokeToken]). A token of another client is
/// `unauthorized_client`; an unknown, expired or already revoked one is
/// answered `200` all the same. Each revocation is the audit event
/// `oidc.token.revoked`.
class TomOidcRevocationEndpoint {
  /// The endpoint of [server].
  const TomOidcRevocationEndpoint(this.server);

  /// The server whose hooks decide.
  final TomAuthorizationServer server;

  /// The answer to one revocation request at the issuer [segment] names.
  Future<Response> handle(Request request, String segment) => server.atIssuer(
    segment,
    TomOidcOperations.revoke,
    (issuer) => _handle(request, issuer),
  );

  Future<Response> _handle(Request request, TomOidcIssuer issuer) async {
    try {
      final form = await TomAuthorizationServer.readForm(request);
      final client = await server.authenticateClient(issuer, request, form);
      final token = form['token'];
      if (token == null || token.isEmpty) {
        throw TomOidcError.invalidRequest('The request names no token.');
      }
      await revoke(issuer, client, token, hint: form['token_type_hint']);
      return Response.ok('', headers: _json);
    } on TomOidcError catch (error) {
      return error.toResponse();
    }
  }

  /// Revokes [token] for [client] at [issuer]; see the class documentation.
  /// [hint] says which kind to try first; both are tried. Throws
  /// [TomOidcError] `unauthorized_client` for another client's token.
  Future<void> revoke(
    TomOidcIssuer issuer,
    TomOidcClient client,
    String token, {
    String? hint,
  }) async {
    final attempts = [
      () => _accessToken(issuer, client, token),
      () => _refreshToken(issuer, client, token),
    ];
    for (final attempt
        in hint == 'refresh_token' ? attempts.reversed : attempts) {
      if (await attempt()) return;
    }
  }

  /// Whether [token] is an access token of [issuer] (revoked now, or
  /// expired and nothing to revoke).
  Future<bool> _accessToken(
    TomOidcIssuer issuer,
    TomOidcClient client,
    String token,
  ) async {
    final claims = await TomOidcTokenEndpoint(
      server,
    ).verify(issuer, token, allowExpired: true);
    if (claims == null || claims['client_id'] is! String) return false;
    if (claims['client_id'] != client.clientId) {
      throw TomOidcError.unauthorizedClient(
        'The token was issued to another client.',
      );
    }
    final expires = claims['exp'];
    final expired =
        expires is int &&
        expires * 1000 <= tomNow().toUtc().millisecondsSinceEpoch;
    final jti = claims['jti'];
    if (!expired && jti is String) {
      await TomCacheInvalidator.revokeToken(jti);
      await _event(issuer, client, claims['sub'] as String?, 'access_token');
    }
    return true;
  }

  /// Whether [token] is a refresh token of a family [issuer] granted.
  Future<bool> _refreshToken(
    TomOidcIssuer issuer,
    TomOidcClient client,
    String token,
  ) async {
    final sessions = server.sessions;
    if (sessions == null) return false;
    final grant = await server.protocolState.read(
      TomProtocolStateKind.refreshGrant,
      token.split('.').first,
    );
    if (grant == null) return false;
    if (grant['client_id'] != client.clientId) {
      throw TomOidcError.unauthorizedClient(
        'The token was issued to another client.',
      );
    }
    if (await sessions.endByRefreshToken(token, TomSessionEndCause.revoked)) {
      await _event(
        issuer,
        client,
        grant['subject'] as String?,
        'refresh_token',
      );
    }
    return true;
  }

  Future<void> _event(
    TomOidcIssuer issuer,
    TomOidcClient client,
    String? subject,
    String kind,
  ) => server.audit.record(
    TomOidcEvent(
      name: 'oidc.token.revoked',
      issuer: issuer.issuer,
      clientId: client.clientId,
      subject: subject,
      detail: kind,
    ),
  );
}
