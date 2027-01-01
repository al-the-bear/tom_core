/// The authorization server's userinfo, introspection and revocation
/// endpoints and RP-initiated logout: the scoped claims of a live access
/// token, what a resource server learns of active and inactive tokens,
/// revoking a refresh token (its family) and an access token (by its `jti`),
/// and ending the session with a redirect only to a registered URI.
library;

import 'dart:async';
import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/oidc_fixture.dart';
import 'fixtures/reflection_fixture.reflection.dart';

const _issuer = 'https://id.example.test/t/acme';

void main() {
  setUpAll(initializeReflection);

  final f = OidcFixture();
  setUp(() async {
    TomAuthorizationCache.instance.dispose();
    await TomCacheInvalidator.reset();
    await f.setUp();
  });
  tearDown(() => TomAuthorizationCache.instance.dispose());

  /// The tokens of a code flow of [client] for alice.
  Future<Map<String, Object?>> signIn({
    String client = 'app',
    String scope = 'openid profile offline_access',
  }) async {
    final (status, body, _) = await f.token(
      f.codeForm(
        await f.code(client: client, scope: scope),
        client: client,
      ),
      basic: client == 'web' ? f.webBasic() : null,
    );
    expect(status, 200, reason: '$body');
    return body;
  }

  Future<Response> send(
    String method,
    String path, {
    Map<String, String>? form,
    Map<String, String>? query,
    Map<String, String> headers = const {},
  }) => f.routes().call(
    Request(
      method,
      Uri.parse('$_issuer/$path').replace(queryParameters: query),
      body: form == null ? null : Uri(queryParameters: form).query,
      headers: {
        if (form != null) 'content-type': 'application/x-www-form-urlencoded',
        ...headers,
      },
    ),
  );

  Future<(int, Map<String, Object?>)> postJson(
    String path,
    Map<String, String> form, {
    String? basic,
  }) async {
    final response = await send(
      'POST',
      path,
      form: form,
      headers: {'authorization': ?basic},
    );
    expect(response.headers['cache-control'], 'no-store');
    final text = await response.readAsString();
    return (
      response.statusCode,
      text.isEmpty
          ? <String, Object?>{}
          : jsonDecode(text) as Map<String, Object?>,
    );
  }

  Future<Map<String, Object?>> introspect(String token, {String? hint}) async {
    final (status, body) = await postJson('introspect', {
      'token': token,
      'token_type_hint': ?hint,
    }, basic: f.svcBasic());
    expect(status, 200, reason: '$body');
    return body;
  }

  Future<(int, Map<String, Object?>)> revoke(
    String token, {
    String client = 'app',
    String? basic,
    String? hint,
  }) => postJson('revoke', {
    'token': token,
    if (basic == null) 'client_id': client,
    'token_type_hint': ?hint,
  }, basic: basic);

  Future<(int, Map<String, Object?>)> refresh(String token) => f
      .token({
        'grant_type': 'refresh_token',
        'client_id': 'app',
        'refresh_token': token,
      })
      .then((answer) => (answer.$1, answer.$2));

  /// A token of acme's key with [claims], signed as the server signs.
  String signed(Map<String, Object?> claims) => jwt
      .JWT({'iss': _issuer, ...claims}, header: {'kid': 'acme-1'})
      .sign(
        jwt.RSAPrivateKey(oidcPem('rsa_a_private')),
        algorithm: jwt.JWTAlgorithm.RS256,
        noIssueAt: true,
      );

  TomOidcEvent lastEvent(String name) =>
      f.events.events.lastWhere((event) => event.name == name);

  int seconds(DateTime at) => at.millisecondsSinceEpoch ~/ 1000;

  group('userinfo', () {
    test('UI-01: a bearer access token answers the claims its scopes '
        'release', () async {
      final access = (await signIn())['access_token']! as String;
      final response = await send(
        'GET',
        'userinfo',
        headers: {'authorization': 'Bearer $access'},
      );
      expect(response.statusCode, 200);
      expect(response.headers['cache-control'], 'no-store');
      final claims = jsonDecode(await response.readAsString()) as Map;
      expect(claims['sub'], 'alice');
      expect(claims['name'], 'Alice Example');
      expect(claims.containsKey('email'), isFalse, reason: 'no email scope');
      expect(claims.containsKey('phone_number'), isFalse);

      // The form's access_token of a POST is read too.
      final posted = await send(
        'POST',
        'userinfo',
        form: {'access_token': access},
      );
      expect(posted.statusCode, 200);
      expect((jsonDecode(await posted.readAsString()) as Map)['sub'], 'alice');
    });

    test('UI-02: no token, a bad token, an ID token, a foreign tenant\'s or a '
        'token without openid is refused with a bearer challenge', () async {
      final tokens = await signIn();
      Future<(int, String?)> ask(String? bearer) async {
        final response = await send(
          'GET',
          'userinfo',
          headers: {'authorization': ?bearer},
        );
        return (response.statusCode, response.headers['www-authenticate']);
      }

      expect(await ask(null), (401, 'Bearer realm="$_issuer"'));
      for (final bad in [
        'Bearer not-a-token',
        'Bearer ${tokens['id_token']}',
        'Bearer ${signed({'sub': 'alice', 'client_id': 'app', 'scope': 'openid', 'exp': seconds(DateTime.now()) - 10})}',
      ]) {
        final (status, challenge) = await ask(bad);
        expect(status, 401, reason: bad);
        expect(challenge, contains('error="invalid_token"'));
      }
      final globex = (await f.token(
        {'grant_type': 'client_credentials'},
        basic: f.svcBasic(),
        tenant: 'globex',
      )).$2['access_token'];
      expect((await ask('Bearer $globex')).$1, 401);

      final machine = (await f.token({
        'grant_type': 'client_credentials',
      }, basic: f.svcBasic())).$2['access_token'];
      final (status, challenge) = await ask('Bearer $machine');
      expect(status, 403);
      expect(challenge, contains('error="insufficient_scope"'));
      expect(challenge, contains('scope="openid"'));

      final both = await send(
        'POST',
        'userinfo',
        form: {'access_token': tokens['access_token']! as String},
        headers: {'authorization': 'Bearer ${tokens['access_token']}'},
      );
      expect(both.statusCode, 400);
      expect(both.headers['www-authenticate'], contains('invalid_request'));
    });
  });

  group('introspection', () {
    test('IN-01: a live access token is active with its claims', () async {
      final tokens = await signIn();
      final answer = await introspect(tokens['access_token']! as String);
      expect(answer['active'], isTrue);
      expect(answer['client_id'], 'app');
      expect(answer['sub'], 'alice');
      expect(answer['scope'], 'offline_access openid profile');
      expect(answer['iss'], _issuer);
      expect(answer['aud'], 'app');
      expect(answer['token_type'], 'Bearer');
      expect(answer['sid'], f.parentSession);
      expect(answer['exp'], isA<int>());
      expect(answer['iat'], isA<int>());
      expect(answer['jti'], isA<String>());
    });

    test('IN-02: an exchanged token is active with its act', () async {
      final subject = (await signIn())['access_token']! as String;
      final exchanged =
          (await f.token({
                'grant_type': TomOidcGrantTypes.tokenExchange,
                'subject_token': subject,
                'subject_token_type': tomOidcAccessTokenType,
              }, basic: f.svcBasic())).$2['access_token']!
              as String;
      final answer = await introspect(exchanged);
      expect(answer['active'], isTrue);
      expect(answer['sub'], 'alice');
      expect(answer['client_id'], 'svc');
      expect(answer['act'], {'sub': 'svc'});
    });

    test('IN-03: an expired, unknown, foreign-tenant or ID token is '
        'inactive', () async {
      final live = {
        'sub': 'alice',
        'client_id': 'app',
        'scope': 'openid',
        'jti': 'j-live',
      };
      final now = seconds(DateTime.now());
      expect(
        (await introspect(signed({...live, 'exp': now + 60})))['active'],
        isTrue,
        reason: 'the same token, unexpired, is active',
      );
      final globex =
          (await f.token(
                {'grant_type': 'client_credentials'},
                basic: f.svcBasic(),
                tenant: 'globex',
              )).$2['access_token']!
              as String;
      for (final token in [
        signed({...live, 'exp': now - 1}),
        'unknown',
        globex,
        (await signIn())['id_token']! as String,
      ]) {
        expect(await introspect(token), {'active': false}, reason: token);
      }
    });

    test('IN-04: a refresh token is active only to its own client, and only '
        'while it is the current one', () async {
      final tokens = await signIn(client: 'web');
      final first = tokens['refresh_token']! as String;
      final (status, own) = await postJson('introspect', {
        'token': first,
        'token_type_hint': 'refresh_token',
      }, basic: f.webBasic());
      expect(status, 200);
      expect(own['active'], isTrue);
      expect(own['token_type'], 'refresh_token');
      expect(own['client_id'], 'web');
      expect(own['sub'], 'alice');
      expect(own['sid'], f.parentSession);
      expect(own['iss'], _issuer);
      expect(own['scope'], 'offline_access openid profile');
      expect(own['exp'], isA<int>());

      expect(await introspect(first), {'active': false}, reason: 'svc');

      final rotated = await f.token({
        'grant_type': 'refresh_token',
        'refresh_token': first,
      }, basic: f.webBasic());
      expect(rotated.$1, 200);
      final (_, spent) = await postJson('introspect', {
        'token': first,
      }, basic: f.webBasic());
      expect(spent, {'active': false});
    });

    test('IN-05: a public client may not introspect', () async {
      final tokens = await signIn();
      final (status, body) = await postJson('introspect', {
        'client_id': 'app',
        'token': tokens['access_token']! as String,
      });
      expect(status, 400);
      expect(body['error'], 'unauthorized_client');
    });
  });

  group('revocation', () {
    test('RV-01: revoking a refresh token ends its family', () async {
      final tokens = await signIn();
      final refreshToken = tokens['refresh_token']! as String;
      final (status, body) = await revoke(refreshToken, hint: 'refresh_token');
      expect(status, 200);
      expect(body, isEmpty);
      expect((await refresh(refreshToken)).$2['error'], 'invalid_grant');
      expect(lastEvent('oidc.token.revoked').detail, 'refresh_token');
      // The user's own session goes on: only the client's family ended.
      final parent = await TomTenantContext.run(
        'acme',
        () => f.sessions.store.read('acme', f.parentSession),
      );
      expect(parent!.isEnded, isFalse);
    });

    test('RV-02: a revoked access token introspects inactive and is refused '
        'by userinfo and by the framework', () async {
      final tokens = await signIn();
      final access = tokens['access_token']! as String;
      final other = (await signIn())['access_token']! as String;
      expect((await revoke(access)).$1, 200);
      expect(await introspect(access), {'active': false});
      final userinfo = await send(
        'GET',
        'userinfo',
        headers: {'authorization': 'Bearer $access'},
      );
      expect(userinfo.statusCode, 401);
      expect(
        TomAuthorizationCache.isRevoked(
          TomClientJwtToken(access, decrypt: false),
        ),
        isTrue,
      );
      expect((await introspect(other))['active'], isTrue);
      expect(lastEvent('oidc.token.revoked').detail, 'access_token');
    });

    test("RV-03: a client may not revoke another client's token", () async {
      final tokens = await signIn();
      for (final token in [tokens['access_token'], tokens['refresh_token']]) {
        final (status, body) = await revoke(
          token! as String,
          basic: f.svcBasic(),
        );
        expect(status, 400);
        expect(body['error'], 'unauthorized_client');
      }
      expect(
        (await introspect(tokens['access_token']! as String))['active'],
        isTrue,
      );
    });

    test('RV-04: an unknown token is 200; no token, or a wrong secret, is '
        'refused', () async {
      expect((await revoke('unknown')).$1, 200);
      final (status, body) = await postJson('revoke', {'client_id': 'app'});
      expect(status, 400);
      expect(body['error'], 'invalid_request');
      final wrong = await postJson('revoke', {
        'token': 'x',
      }, basic: 'Basic ${base64.encode(utf8.encode('svc:nope'))}');
      expect(wrong.$1, 401);
    });
  });

  group('logout', () {
    Future<Response> logout(
      Map<String, String> query, {
      String method = 'GET',
    }) => method == 'GET'
        ? send('GET', 'logout', query: query)
        : send('POST', 'logout', form: query);

    Future<TomSessionRecord?> parent() => TomTenantContext.run(
      'acme',
      () => f.sessions.store.read('acme', f.parentSession),
    );

    test('LO-01: an id_token_hint ends the session and its families, and the '
        'browser goes back to the registered URI with state', () async {
      final tokens = await signIn();
      final response = await logout({
        'id_token_hint': tokens['id_token']! as String,
        'post_logout_redirect_uri': oidcLoggedOut,
        'state': 's-9',
      });
      expect(response.statusCode, 302);
      final location = Uri.parse(response.headers['location']!);
      expect(location.origin + location.path, 'https://app.example.test/bye');
      expect(location.queryParameters, {'from': 'idp', 'state': 's-9'});
      expect((await parent())!.endCause, TomSessionEndCause.signOut);
      expect(
        (await refresh(tokens['refresh_token']! as String)).$2['error'],
        'invalid_grant',
      );
      expect(await introspect(tokens['access_token']! as String), {
        'active': false,
      });
      expect(lastEvent('oidc.logout').subject, 'alice');
      expect(lastEvent('oidc.logout').clientId, 'app');
    });

    test('LO-02: an unregistered URI, a redirect without its client, a '
        'client_id other than the hint\'s or a foreign hint is an error page, '
        'and nothing ends', () async {
      final idToken = (await signIn())['id_token']! as String;
      final globexMachine =
          (await f.token(
                {'grant_type': 'client_credentials'},
                basic: f.svcBasic(),
                tenant: 'globex',
              )).$2['access_token']!
              as String;
      for (final query in [
        {
          'id_token_hint': idToken,
          'post_logout_redirect_uri': 'https://evil.example.test/',
        },
        {
          'id_token_hint': idToken,
          'post_logout_redirect_uri': 'https://app.example.test/bye',
        },
        {'post_logout_redirect_uri': oidcLoggedOut},
        {'id_token_hint': idToken, 'client_id': 'svc'},
        {'id_token_hint': globexMachine},
        {'id_token_hint': 'garbage'},
        {'client_id': 'nobody'},
      ]) {
        final response = await logout(query);
        expect(response.statusCode, 400, reason: '$query');
        expect(response.headers.containsKey('location'), isFalse);
      }
      expect((await parent())!.isEnded, isFalse);
    });

    test('LO-03: an expired hint still names the session; without a '
        'redirect the signed-out page is shown', () async {
      final expired = signed({
        'sub': 'alice',
        'aud': 'app',
        'sid': f.parentSession,
        'exp': seconds(DateTime.now()) - 3600,
      });
      final response = await logout({'id_token_hint': expired});
      expect(response.statusCode, 200);
      expect(response.headers['content-type'], startsWith('text/html'));
      expect(await response.readAsString(), contains('signed out'));
      expect((await parent())!.endCause, TomSessionEndCause.signOut);
    });

    test('LO-04: without a hint a GET asks to confirm, and the POST ends the '
        'session of the request\'s own token', () async {
      final confirm = await logout({
        'client_id': 'app',
        'post_logout_redirect_uri': oidcLoggedOut,
        'state': '"><x>',
      });
      expect(confirm.statusCode, 200);
      final page = await confirm.readAsString();
      expect(page, contains('method="post" action="$_issuer/logout"'));
      expect(page, contains('name="client_id" value="app"'));
      expect(page, contains('value="&quot;&gt;&lt;x&gt;"'));
      expect(page, isNot(contains('"><x>')));
      expect((await parent())!.isEnded, isFalse);

      final own = TomClientJwtToken(
        signed({'sub': 'alice', 'sid': f.parentSession}),
        decrypt: false,
      );
      final posted = await runZoned(
        () => logout({
          'client_id': 'app',
          'post_logout_redirect_uri': oidcLoggedOut,
        }, method: 'POST'),
        zoneValues: {TomClientJwtToken: own},
      );
      expect(posted.statusCode, 302);
      expect((await parent())!.endCause, TomSessionEndCause.signOut);
    });
  });
}
