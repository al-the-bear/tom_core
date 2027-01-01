/// The authorization endpoint of the authorization server
/// (`<issuer>/authorize`, RFC 6749 § 4.1, OpenID Connect Core 1.0, section
/// 3.1.2): the authorization code flow with PKCE, the user's sign-in through
/// the user-authentication hook, consent per scope, and the code kept once in
/// the one-time protocol state.
///
/// Until the client and its redirect URI are known to match, every refusal is
/// an error page ([TomOidcAuthorizationEndpoint.errorPage]) — a request can
/// never make the server redirect to an address the client did not register.
/// After that every refusal goes back to the client on its redirect URI with
/// `error`, `error_description`, `state` and `iss` (RFC 9207).
library;

import 'dart:convert';
import 'dart:math';

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../audit/audit_record.dart';
import 'authorization_server.dart';
import 'authorization_server_hooks.dart';
import 'protocol_state.dart';
import 'sign_in_decisions.dart';

/// Answers one authorization request of a [TomAuthorizationServer]; see the
/// library documentation.
class TomOidcAuthorizationEndpoint {
  /// The endpoint of [server].
  const TomOidcAuthorizationEndpoint(this.server);

  /// The server whose hooks decide.
  final TomAuthorizationServer server;

  static final RegExp _s256Challenge = RegExp(r'^[A-Za-z0-9_-]{43}$');

  /// The answer to the authorization request [request] at the issuer
  /// [segment] names: a redirect to the client with a code or an error, the
  /// sign-in or consent page a hook answers, or an error page.
  Future<Response> handle(Request request, String segment) => server.atIssuer(
    segment,
    TomOidcOperations.authorize,
    (issuer) => _handle(request, issuer),
    notFound: () => errorPage(404, 'No issuer at this path.'),
  );

  Future<Response> _handle(Request request, TomOidcIssuer issuer) async {
    final Map<String, String> params;
    try {
      params = await parameters(request);
    } on TomOidcError catch (error) {
      return errorPage(400, error.description);
    }
    final clientId = params['client_id'];
    if (clientId == null || clientId.isEmpty) {
      return errorPage(400, 'The request names no client.');
    }
    final client = await server.clients.client(issuer, clientId);
    if (client == null) {
      await _refused(issuer, clientId, 'unknown client');
      return errorPage(400, 'The client is not registered.');
    }
    final redirectUri = params['redirect_uri'];
    if (redirectUri == null || !client.allowsRedirectUri(redirectUri)) {
      await _refused(issuer, clientId, 'unregistered redirect URI');
      return errorPage(
        400,
        'The redirect URI is not one the client registered.',
      );
    }
    final state = params['state'];
    Future<Response> fail(String error, String description) async {
      await _refused(issuer, clientId, error);
      return redirectWith(redirectUri, {
        'error': error,
        'error_description': description,
        'state': ?state,
        'iss': issuer.issuer,
      });
    }

    final _Checked checked;
    try {
      checked = await _check(issuer, client, params);
    } on TomOidcError catch (error) {
      return fail(error.error, error.description);
    }

    final signedIn = await _signIn(request, issuer, client, checked, fail);
    if (signedIn is Response) return signedIn;
    final user = signedIn as TomOidcAuthenticatedUser;

    final consented = await _consent(
      request,
      issuer,
      client,
      user,
      checked,
      fail,
    );
    if (consented is Response) return consented;
    final scopes = consented as Set<String>;

    final code = newCode();
    await server.protocolState
        .put(TomProtocolStateKind.authorizationCode, code, {
          'issuer': issuer.issuer,
          'client_id': client.clientId,
          'redirect_uri': redirectUri,
          'code_challenge': checked.codeChallenge,
          'code_challenge_method': 'S256',
          'nonce': ?params['nonce'],
          'scope': (scopes.toList()..sort()).join(' '),
          'subject': user.subject,
          'session': ?user.sessionId,
          'auth_time': user.authTime.toUtc().toIso8601String(),
          'acr': ?user.acr,
          'amr': user.amr,
        }, lifetime: server.codeLifetime);
    await server.audit.record(
      TomOidcEvent(
        name: 'oidc.code.issued',
        issuer: issuer.issuer,
        clientId: client.clientId,
        subject: user.subject,
        detail: 'scope ${(scopes.toList()..sort()).join(' ')}',
      ),
    );
    return redirectWith(redirectUri, {
      'code': code,
      'state': ?state,
      'iss': issuer.issuer,
    });
  }

  /// The request's parameters, from the query of a `GET` or the form of a
  /// `POST`, each once.
  ///
  /// Throws [TomOidcError] `invalid_request` for a parameter sent twice or a
  /// body that is no form.
  static Future<Map<String, String>> parameters(Request request) async {
    if (request.method == 'POST') {
      return TomAuthorizationServer.readForm(request);
    }
    final all = request.url.queryParametersAll;
    for (final entry in all.entries) {
      if (entry.value.length > 1) {
        throw TomOidcError.invalidRequest(
          'The parameter ${entry.key} is repeated.',
        );
      }
    }
    return {for (final entry in all.entries) entry.key: entry.value.single};
  }

  /// Checks the request's own parameters; throws [TomOidcError] for the
  /// first it refuses.
  Future<_Checked> _check(
    TomOidcIssuer issuer,
    TomOidcClient client,
    Map<String, String> params,
  ) async {
    if (params['response_type'] != 'code') {
      throw TomOidcError.unsupportedResponseType(
        'Only the response type code is supported.',
      );
    }
    if (params.containsKey('request') || params.containsKey('request_uri')) {
      throw TomOidcError.invalidRequest('Request objects are not supported.');
    }
    final challenge = params['code_challenge'];
    if (challenge == null) {
      throw TomOidcError.invalidRequest(
        'PKCE is required: the request has no code_challenge.',
      );
    }
    if ((params['code_challenge_method'] ?? 'plain') != 'S256') {
      throw TomOidcError.invalidRequest(
        'PKCE requires code_challenge_method S256.',
      );
    }
    if (!_s256Challenge.hasMatch(challenge)) {
      throw TomOidcError.invalidRequest(
        'The code_challenge is not an S256 challenge.',
      );
    }
    if (!await server.grants.mayUseGrant(
      issuer,
      client,
      TomOidcGrantTypes.authorizationCode,
    )) {
      throw TomOidcError.unauthorizedClient(
        'The client may not use the authorization code grant.',
      );
    }
    final requested = _split(params['scope']).toSet();
    if (requested.isEmpty) {
      throw TomOidcError.invalidScope('The request names no scope.');
    }
    final granted = await server.scopes.grantedScopes(
      issuer,
      client,
      requested,
    );
    final prompt = _split(params['prompt']).toSet();
    if (prompt.contains('none') && prompt.length > 1) {
      throw TomOidcError.invalidRequest(
        'prompt=none cannot be combined with other values.',
      );
    }
    Duration? maxAge;
    final rawMaxAge = params['max_age'];
    if (rawMaxAge != null) {
      final seconds = int.tryParse(rawMaxAge);
      if (seconds == null || seconds < 0) {
        throw TomOidcError.invalidRequest(
          'max_age is not a number of seconds.',
        );
      }
      maxAge = Duration(seconds: seconds);
    }
    return _Checked(
      codeChallenge: challenge,
      scopes: granted,
      prompt: prompt,
      maxAge: maxAge,
      acrValues: _split(params['acr_values']),
      loginHint: params['login_hint'],
    );
  }

  /// The signed-in user, or the response that ends the request: the hook's
  /// page, or an error to the client. A sign-in older than `max_age` is asked
  /// again with `forceSignIn`; still too old, it is `login_required`. A
  /// single sign-on from another address than the session's is decided by
  /// the sign-in policies ([TomSignInPolicies.checkSingleSignOn]): a block is
  /// `access_denied`; a second factor the session did not prove asks again
  /// with `forceSignIn` once, then is `login_required` (at once with
  /// `prompt=none`).
  Future<Object> _signIn(
    Request request,
    TomOidcIssuer issuer,
    TomOidcClient client,
    _Checked checked,
    Future<Response> Function(String error, String description) fail,
  ) async {
    final signIn = server.userAuthentication;
    if (signIn == null) {
      return fail('server_error', 'No sign-in is configured.');
    }
    final none = checked.prompt.contains('none');
    final startedAt = tomNow();
    Future<Object> ask(bool force) async {
      final interaction = await signIn.authenticate(
        TomOidcAuthenticationRequest(
          issuer: issuer,
          client: client,
          request: request,
          prompt: checked.prompt,
          maxAge: checked.maxAge,
          acrValues: checked.acrValues,
          loginHint: checked.loginHint,
          forceSignIn: force,
        ),
      );
      return switch (interaction) {
        TomOidcSignedIn(:final user) => user,
        TomOidcInteractionRequired(:final response) =>
          none
              ? await fail('login_required', 'The user is not signed in.')
              : response,
        TomOidcInteractionRefused(:final error, :final description) =>
          await fail(error, description ?? 'The sign-in was refused.'),
      };
    }

    bool tooOld(TomOidcAuthenticatedUser user) {
      final maxAge = checked.maxAge;
      return maxAge != null && startedAt.difference(user.authTime) > maxAge;
    }

    // A single sign-on from another address than the session's is decided
    // by the sign-in policies again: a block is access_denied; a second
    // factor the session did not prove asks for a new sign-in once.
    Future<Object> decided(Object answer, {required bool mayAskAgain}) async {
      if (answer is! TomOidcAuthenticatedUser) return answer;
      final verdict = await TomSignInPolicies.checkSingleSignOn(
        answer.sessionId,
        request: request,
        sessions: server.sessions,
      );
      switch (verdict) {
        case TomSignInBlocked():
          return fail('access_denied', 'A sign-in policy refused the sign-in.');
        case TomSignInSecondFactorRequired():
          if (none || !mayAskAgain) {
            return fail(
              'login_required',
              'A sign-in policy requires a second factor the session did not '
                  'prove.',
            );
          }
          return decided(await ask(true), mayAskAgain: false);
        case TomSignInAllowed():
          return answer;
      }
    }

    final first = await ask(checked.prompt.contains('login'));
    if (first is! TomOidcAuthenticatedUser || !tooOld(first)) {
      return decided(first, mayAskAgain: true);
    }
    if (none) {
      return fail('login_required', 'The sign-in is older than max_age.');
    }
    final again = await ask(true);
    if (again is TomOidcAuthenticatedUser && tooOld(again)) {
      return fail('login_required', 'The sign-in is older than max_age.');
    }
    return decided(again, mayAskAgain: false);
  }

  /// The scopes the code grants, or the response that ends the request. A
  /// first-party client is granted them without consent; otherwise what the
  /// consent store lacks (or everything, with `prompt=consent`) is asked of
  /// the consent prompt, and what the user consents to is recorded.
  Future<Object> _consent(
    Request request,
    TomOidcIssuer issuer,
    TomOidcClient client,
    TomOidcAuthenticatedUser user,
    _Checked checked,
    Future<Response> Function(String error, String description) fail,
  ) async {
    if (client.firstParty) return checked.scopes;
    final already = await server.consents.granted(
      issuer,
      user.subject,
      client.clientId,
    );
    final missing = checked.scopes.difference(already);
    if (missing.isEmpty && !checked.prompt.contains('consent')) {
      return checked.scopes;
    }
    if (checked.prompt.contains('none')) {
      return fail('consent_required', 'The user has not consented.');
    }
    final prompt = server.consentPrompt;
    if (prompt == null) {
      return fail('consent_required', 'No consent prompt is configured.');
    }
    final answer = await prompt.askConsent(
      TomOidcConsentRequest(
        issuer: issuer,
        client: client,
        user: user,
        scopes: checked.scopes,
        granted: already,
        request: request,
      ),
    );
    switch (answer) {
      case TomOidcConsentInteraction(:final response):
        return response;
      case TomOidcConsentDenied():
        return fail('access_denied', 'The user did not consent.');
      case TomOidcConsentGiven(:final scopes):
        final given = scopes.intersection(checked.scopes);
        if (given.isNotEmpty) {
          await server.consents.grant(
            issuer,
            user.subject,
            client.clientId,
            given,
          );
        }
        final effective = checked.scopes.intersection({...already, ...given});
        if (effective.isEmpty ||
            (checked.scopes.contains('openid') &&
                !effective.contains('openid'))) {
          return fail('access_denied', 'The user did not consent.');
        }
        return effective;
    }
  }

  Future<void> _refused(TomOidcIssuer issuer, String clientId, String why) =>
      server.audit.record(
        TomOidcEvent(
          name: 'oidc.authorize.refused',
          issuer: issuer.issuer,
          clientId: clientId,
          outcome: TomAuditOutcome.denied,
          detail: why,
        ),
      );

  /// A redirect to [redirectUri] with [parameters] added to its query,
  /// which it keeps; `Cache-Control: no-store`.
  static Response redirectWith(
    String redirectUri,
    Map<String, String> parameters,
  ) {
    final target = Uri.parse(redirectUri);
    final query = <String, List<String>>{
      ...target.queryParametersAll,
      for (final entry in parameters.entries) entry.key: [entry.value],
    };
    return Response.found(
      target.replace(queryParameters: query),
      headers: const {'cache-control': 'no-store'},
    );
  }

  /// The page answering a request that cannot go back to the client: it names
  /// no client, an unknown one, or a redirect URI the client did not register.
  static Response errorPage(int status, String description) => Response(
    status,
    body: 'The authorization request cannot be answered: $description',
    headers: const {
      'content-type': 'text/plain; charset=utf-8',
      'cache-control': 'no-store',
    },
  );

  /// A new authorization code: 32 random bytes, base64url.
  static String newCode() {
    final random = Random.secure();
    return base64Url
        .encode(List<int>.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  static List<String> _split(String? value) => [
    for (final part in (value ?? '').split(' '))
      if (part.isNotEmpty) part,
  ];
}

class _Checked {
  _Checked({
    required this.codeChallenge,
    required this.scopes,
    required this.prompt,
    required this.maxAge,
    required this.acrValues,
    required this.loginHint,
  });

  final String codeChallenge;
  final Set<String> scopes;
  final Set<String> prompt;
  final Duration? maxAge;
  final List<String> acrValues;
  final String? loginHint;
}
