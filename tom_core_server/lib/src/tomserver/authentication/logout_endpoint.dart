/// The authorization server's end-session endpoint (`GET`/`POST
/// <issuer>/logout`, OpenID Connect RP-Initiated Logout 1.0): a client sends
/// the user there to sign out, and the server ends the user's session through
/// `TomSessions` — with it every application session under it, so every
/// client's refresh family, and every token naming the session.
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'authorization_endpoint.dart';
import 'authorization_server.dart';
import 'authorization_server_hooks.dart';
import 'sessions.dart';
import 'token_endpoint.dart';

/// One logout request, as the pages are asked about it.
class TomOidcLogoutRequest {
  /// A request.
  const TomOidcLogoutRequest({
    required this.issuer,
    required this.request,
    this.client,
    this.postLogoutRedirectUri,
    this.state,
  });

  /// The issuer asked.
  final TomOidcIssuer issuer;

  /// The HTTP request.
  final Request request;

  /// The client the request names (`client_id` or the hint's audience), or
  /// `null` for none.
  final TomOidcClient? client;

  /// The registered URI to go back to afterwards, or `null`.
  final String? postLogoutRedirectUri;

  /// The client's `state`, handed back with the redirect.
  final String? state;
}

/// The pages of the end-session endpoint: asking the user to confirm, and
/// telling them they are signed out.
abstract interface class TomOidcLogoutPages {
  /// The page asking the user to confirm signing out, for a request without
  /// an `id_token_hint`: it posts back to the endpoint with
  /// [TomOidcLogoutRequest.client], [TomOidcLogoutRequest.postLogoutRedirectUri]
  /// and [TomOidcLogoutRequest.state].
  Future<Response> confirm(TomOidcLogoutRequest request);

  /// The page shown once the user is signed out, when there is no
  /// registered URI to go back to.
  Future<Response> signedOut(TomOidcLogoutRequest request);
}

/// The reference [TomOidcLogoutPages]: two plain HTML pages.
class TomDefaultOidcLogoutPages implements TomOidcLogoutPages {
  /// The pages.
  const TomDefaultOidcLogoutPages();

  static const HtmlEscape _escape = HtmlEscape(HtmlEscapeMode.attribute);

  @override
  Future<Response> confirm(TomOidcLogoutRequest request) async {
    final fields = {
      'client_id': ?request.client?.clientId,
      'post_logout_redirect_uri': ?request.postLogoutRedirectUri,
      'state': ?request.state,
    };
    final inputs = [
      for (final entry in fields.entries)
        '<input type="hidden" name="${entry.key}" '
            'value="${_escape.convert(entry.value)}">',
    ].join();
    final action = _escape.convert(
      request.issuer.endpoint(TomAuthorizationServer.paths['logout']!),
    );
    return _page(
      '<p>Do you want to sign out?</p>'
      '<form method="post" action="$action">$inputs'
      '<button type="submit">Sign out</button></form>',
    );
  }

  @override
  Future<Response> signedOut(TomOidcLogoutRequest request) async =>
      _page('<p>You are signed out.</p>');

  static Response _page(String body) => Response.ok(
    '<!DOCTYPE html><html><head><meta charset="utf-8">'
    '<title>Sign out</title></head><body>$body</body></html>',
    headers: const {
      'content-type': 'text/html; charset=utf-8',
      'cache-control': 'no-store',
    },
  );
}

/// The end-session endpoint of a [TomAuthorizationServer], in this order:
///
/// 1. The parameters (`id_token_hint`, `client_id`,
///    `post_logout_redirect_uri`, `state`), each once.
/// 2. `id_token_hint`, when given: an ID token the issuer signed, expired or
///    not; its audience is the client, and `client_id`, when given too, must
///    be the same.
/// 3. `post_logout_redirect_uri`, when given, needs the client, and must be
///    one of its registered URIs, exactly.
/// 4. The session: the hint's `sid`; without a hint, a `POST` ends the
///    session of the request's own token (its `sid`: the bearer, or the
///    session cookie, whose POST the framework's CSRF check admits), and a
///    `GET` is answered with the confirmation page, which posts back.
/// 5. The session ends ([TomSessions.end], [TomSessionEndCause.signOut]),
///    with its application sessions; the audit event `oidc.logout`.
/// 6. Back to `post_logout_redirect_uri` with `state`, or the signed-out
///    page.
///
/// A request failing step 1 to 3 is answered with an error page, `400`,
/// never a redirect.
class TomOidcLogoutEndpoint {
  /// The endpoint of [server].
  const TomOidcLogoutEndpoint(this.server);

  /// The server whose hooks decide.
  final TomAuthorizationServer server;

  /// The answer to one logout request at the issuer [segment] names.
  Future<Response> handle(Request request, String segment) => server.atIssuer(
    segment,
    TomOidcOperations.logout,
    (issuer) => _handle(request, issuer),
    notFound: () => errorPage(404, 'No issuer at this path.'),
  );

  Future<Response> _handle(Request request, TomOidcIssuer issuer) async {
    final Map<String, String> params;
    try {
      params = await TomOidcAuthorizationEndpoint.parameters(request);
    } on TomOidcError catch (error) {
      return errorPage(400, error.description);
    }
    final hint = params['id_token_hint'];
    Map<String, Object?>? hinted;
    String? hintClient;
    if (hint != null) {
      hinted = await TomOidcTokenEndpoint(
        server,
      ).verify(issuer, hint, allowExpired: true);
      hintClient = hinted == null ? null : _audienceOf(hinted);
      if (hinted == null || hintClient == null) {
        return errorPage(400, 'The id_token_hint is not an ID token of here.');
      }
    }
    final clientId = params['client_id'];
    if (clientId != null && hintClient != null && clientId != hintClient) {
      return errorPage(
        400,
        'The client_id is not the audience of the id_token_hint.',
      );
    }
    final namedClient = clientId ?? hintClient;
    final client = namedClient == null
        ? null
        : await server.clients.client(issuer, namedClient);
    if (namedClient != null && client == null) {
      return errorPage(400, 'The client is not registered.');
    }
    final redirect = params['post_logout_redirect_uri'];
    if (redirect != null) {
      if (client == null) {
        return errorPage(
          400,
          'A post_logout_redirect_uri needs its client: send client_id or '
          'id_token_hint.',
        );
      }
      if (!client.allowsPostLogoutRedirectUri(redirect)) {
        return errorPage(
          400,
          'The post_logout_redirect_uri is not registered for the client.',
        );
      }
    }
    final logout = TomOidcLogoutRequest(
      issuer: issuer,
      request: request,
      client: client,
      postLogoutRedirectUri: redirect,
      state: params['state'],
    );
    final String? sessionId;
    if (hinted != null) {
      sessionId = hinted['sid'] as String?;
    } else if (request.method == 'POST') {
      final own = getFromCurrentZone<TomClientJwtToken>()?.payload?['sid'];
      sessionId = own is String ? own : null;
    } else {
      return server.logoutPages.confirm(logout);
    }
    final sessions = server.sessions;
    if (sessionId != null && sessions != null) {
      await sessions.end(sessionId, TomSessionEndCause.signOut);
    }
    await server.audit.record(
      TomOidcEvent(
        name: 'oidc.logout',
        issuer: issuer.issuer,
        clientId: client?.clientId,
        subject: hinted?['sub'] as String?,
        detail: sessionId == null ? 'no session' : 'session ended',
      ),
    );
    if (redirect != null) {
      return TomOidcAuthorizationEndpoint.redirectWith(redirect, {
        'state': ?params['state'],
      });
    }
    return server.logoutPages.signedOut(logout);
  }

  /// The client an ID token is for: its `aud`, a single string or a
  /// one-element list.
  static String? _audienceOf(Map<String, Object?> claims) {
    if (claims['client_id'] != null) return null;
    final aud = claims['aud'];
    if (aud is String) return aud;
    if (aud is List && aud.length == 1 && aud.single is String) {
      return aud.single as String;
    }
    return null;
  }

  /// The page answering a logout request that cannot go back to a client.
  static Response errorPage(int status, String description) => Response(
    status,
    body: 'The logout request cannot be answered: $description',
    headers: const {
      'content-type': 'text/plain; charset=utf-8',
      'cache-control': 'no-store',
    },
  );
}
