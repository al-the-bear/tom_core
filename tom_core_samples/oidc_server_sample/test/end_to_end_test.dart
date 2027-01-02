/// The sample end to end, over HTTP against the running server: discovery and
/// keys of two tenants, the code flow with PKCE, the code exchange, userinfo,
/// refresh with rotation and reuse revoking the family, client credentials,
/// token exchange carrying `act`, introspection, revocation and RP-initiated
/// logout.
///
/// Needs a database: `testkit :test --profile live-mariadb` or
/// `--profile live-postgresql`; skips without one unless OIDC_REQUIRE_DB=1.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:http/http.dart' as http;
import 'package:oidc_server_sample/oidc_server_sample.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import '../bin/oidc_server_start.reflection.dart';

const _verifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
const _redirect = 'https://client.example.test/cb';
const _loggedOut = 'https://client.example.test/logged-out';

void main() async {
  final database = OidcSampleDatabase.fromEnvironment();
  final reachable = await database.isReachable();
  final required = Platform.environment['OIDC_REQUIRE_DB'] == '1';
  final String? skip = reachable || required
      ? null
      : 'No ${database.engine} at ${database.host}:${database.port} — '
            'run testkit :test --profile live-${database.engine}';

  group('the authorization server sample on ${database.engine}', () {
    late OidcServerSample sample;
    final client = http.Client();

    setUpAll(() async {
      if (skip != null) return;
      if (!reachable) fail('OIDC_REQUIRE_DB=1 but no database answers.');
      initializeReflection();
      // No grace for a reused refresh token, so the reuse test sees the
      // family end at once.
      sample = OidcServerSample(
        database,
        refreshReuseGrace: (_) => Duration.zero,
      );
      await sample.start();
    });

    tearDownAll(() async {
      client.close();
      if (skip == null && reachable) await sample.stop();
    });

    String issuer(String tenant) => sample.issuerOf(tenant);

    String basic(String id, String secret) =>
        'Basic ${base64.encode(utf8.encode('$id:$secret'))}';
    final webBasic = basic(
      OidcSampleSettings.confidentialClient,
      OidcSampleSettings.confidentialSecret,
    );

    Future<Map<String, Object?>> getJson(String url) async {
      final response = await client.get(Uri.parse(url));
      expect(response.statusCode, 200, reason: '$url: ${response.body}');
      return jsonDecode(response.body) as Map<String, Object?>;
    }

    /// The authorization endpoint's redirect, not followed.
    Future<Uri> authorize(
      String tenant, {
      String clientId = OidcSampleSettings.publicClient,
      String scope = 'openid profile email offline_access',
      bool pkce = true,
    }) async {
      final request = http.Request(
        'GET',
        Uri.parse('${issuer(tenant)}/authorize').replace(
          queryParameters: {
            'response_type': 'code',
            'client_id': clientId,
            'redirect_uri': _redirect,
            'scope': scope,
            'state': 'st-1',
            'nonce': 'n-1',
            if (pkce)
              'code_challenge': TomOidcTokenEndpoint.s256Challenge(_verifier),
            if (pkce) 'code_challenge_method': 'S256',
          },
        ),
      )..followRedirects = false;
      final response = await client.send(request);
      expect(response.statusCode, 302);
      return Uri.parse(response.headers['location']!);
    }

    Future<(int, Map<String, Object?>)> post(
      String url,
      Map<String, String> form, {
      String? authorization,
    }) async {
      final response = await client.post(
        Uri.parse(url),
        headers: {'authorization': ?authorization},
        body: form,
      );
      final body = response.body.isEmpty
          ? <String, Object?>{}
          : jsonDecode(response.body) as Map<String, Object?>;
      return (response.statusCode, body);
    }

    Future<(int, Map<String, Object?>)> token(
      String tenant,
      Map<String, String> form, {
      String? authorization,
    }) => post('${issuer(tenant)}/token', form, authorization: authorization);

    /// A code flow of the public client, exchanged: the token response.
    Future<Map<String, Object?>> signIn(String tenant) async {
      final code = (await authorize(tenant)).queryParameters['code']!;
      final (status, body) = await token(tenant, {
        'grant_type': 'authorization_code',
        'client_id': OidcSampleSettings.publicClient,
        'code': code,
        'code_verifier': _verifier,
        'redirect_uri': _redirect,
      });
      expect(status, 200, reason: '$body');
      return body;
    }

    /// [token]'s claims, its signature verified with [tenant]'s published key.
    Future<Map<String, Object?>> verified(String tenant, String token) async {
      final keys = await getJson(
        (await getJson(
              '${issuer(tenant)}/.well-known/openid-configuration',
            ))['jwks_uri']!
            as String,
      );
      final kid = jwt.JWT.decode(token).header!['kid'];
      final jwk = (keys['keys']! as List).cast<Map>().firstWhere(
        (k) => k['kid'] == kid,
      );
      return (jwt.JWT
                  .verify(
                    token,
                    jwt.JWTKey.fromJWK(jwk.cast<String, dynamic>()),
                  )
                  .payload
              as Map)
          .cast<String, Object?>();
    }

    Future<Map<String, Object?>> introspect(String tenant, String token) async {
      final (status, body) = await post('${issuer(tenant)}/introspect', {
        'token': token,
      }, authorization: webBasic);
      expect(status, 200, reason: '$body');
      return body;
    }

    test(
      'E2E-01: the two tenants publish different issuers and keys',
      () async {
        final acme = await getJson(
          '${issuer('acme')}/.well-known/openid-configuration',
        );
        final globex = await getJson(
          '${issuer('globex')}/.well-known/openid-configuration',
        );
        expect(acme['issuer'], '${sample.baseUrl}/t/acme-corp');
        expect(globex['issuer'], '${sample.baseUrl}/t/globex-inc');
        expect(acme['token_endpoint'], '${sample.baseUrl}/t/acme-corp/token');
        expect(acme['code_challenge_methods_supported'], ['S256']);
        final acmeKeys =
            (await getJson(acme['jwks_uri']! as String))['keys']! as List;
        final globexKeys =
            (await getJson(globex['jwks_uri']! as String))['keys']! as List;
        expect(acmeKeys, hasLength(1));
        expect(globexKeys, hasLength(1));
        expect((acmeKeys.single as Map)['kty'], 'RSA');
        expect((globexKeys.single as Map)['kty'], 'EC');
        expect(
          (acmeKeys.single as Map)['kid'],
          isNot((globexKeys.single as Map)['kid']),
        );
      },
      skip: skip,
    );

    test('E2E-02: the code flow with PKCE answers tokens signed with the '
        'tenant\'s key; PKCE is enforced', () async {
      final tokens = await signIn('acme');
      expect(tokens['token_type'], 'Bearer');
      final access = await verified('acme', tokens['access_token']! as String);
      expect(access['iss'], issuer('acme'));
      expect(access['sub'], OidcSampleSettings.user);
      expect(access['client_id'], OidcSampleSettings.publicClient);
      final id = await verified('acme', tokens['id_token']! as String);
      expect(id['nonce'], 'n-1');
      expect(id['aud'], OidcSampleSettings.publicClient);
      expect(id['amr'], ['pwd', 'otp']);
      expect(tokens['refresh_token'], isA<String>());

      // Without a code challenge the request is refused back to the client.
      final refused = await authorize('acme', pkce: false);
      expect(refused.queryParameters['error'], 'invalid_request');
      expect(refused.queryParameters.containsKey('code'), isFalse);

      // A code is exchanged only with its verifier, and only once.
      final code = (await authorize('acme')).queryParameters['code']!;
      final wrong = await token('acme', {
        'grant_type': 'authorization_code',
        'client_id': OidcSampleSettings.publicClient,
        'code': code,
        'code_verifier': 'x' * 43,
        'redirect_uri': _redirect,
      });
      expect(wrong.$1, 400);
      expect(wrong.$2['error'], 'invalid_grant');
    }, skip: skip);

    test('E2E-03: userinfo answers the claims of the granted scopes', () async {
      final tokens = await signIn('acme');
      final response = await client.get(
        Uri.parse('${issuer('acme')}/userinfo'),
        headers: {'authorization': 'Bearer ${tokens['access_token']}'},
      );
      expect(response.statusCode, 200, reason: response.body);
      final claims = jsonDecode(response.body) as Map<String, Object?>;
      expect(claims['sub'], OidcSampleSettings.user);
      expect(claims['name'], 'Alice Example');
      expect(claims['email'], 'alice@example.test');
      expect(claims.containsKey('phone_number'), isFalse, reason: 'no phone');

      // Another tenant's userinfo does not accept it.
      final foreign = await client.get(
        Uri.parse('${issuer('globex')}/userinfo'),
        headers: {'authorization': 'Bearer ${tokens['access_token']}'},
      );
      expect(foreign.statusCode, 401);
    }, skip: skip);

    test('E2E-04: a refresh rotates the token; a reused one revokes the '
        'family', () async {
      final first = (await signIn('acme'))['refresh_token']! as String;
      Map<String, String> refresh(String token) => {
        'grant_type': 'refresh_token',
        'client_id': OidcSampleSettings.publicClient,
        'refresh_token': token,
      };
      final rotated = await token('acme', refresh(first));
      expect(rotated.$1, 200, reason: '${rotated.$2}');
      final second = rotated.$2['refresh_token']! as String;
      expect(second, isNot(first));

      final reuse = await token('acme', refresh(first));
      expect(reuse.$1, 400);
      expect(reuse.$2['error'], 'invalid_grant');
      final after = await token('acme', refresh(second));
      expect(after.$2['error'], 'invalid_grant', reason: 'the family ended');
    }, skip: skip);

    test(
      'E2E-05: client credentials answer a token of the client itself',
      () async {
        final (status, body) = await token('globex', {
          'grant_type': 'client_credentials',
          'scope': 'api.read',
        }, authorization: webBasic);
        expect(status, 200, reason: '$body');
        expect(body.containsKey('refresh_token'), isFalse);
        final access = await verified(
          'globex',
          body['access_token']! as String,
        );
        expect(access['iss'], issuer('globex'));
        expect(access['sub'], OidcSampleSettings.confidentialClient);
        expect(access['scope'], 'api.read');
      },
      skip: skip,
    );

    test('E2E-06: token exchange carries the actor in act', () async {
      final subject = (await signIn('acme'))['access_token']! as String;
      final actor =
          (await token('acme', {
                'grant_type': 'client_credentials',
              }, authorization: webBasic)).$2['access_token']!
              as String;
      final (status, body) = await token('acme', {
        'grant_type': TomOidcGrantTypes.tokenExchange,
        'subject_token': subject,
        'subject_token_type': tomOidcAccessTokenType,
        'actor_token': actor,
        'actor_token_type': tomOidcAccessTokenType,
        'audience': 'https://api.example.test',
      }, authorization: webBasic);
      expect(status, 200, reason: '$body');
      expect(body['issued_token_type'], tomOidcAccessTokenType);
      final exchanged = await verified('acme', body['access_token']! as String);
      expect(exchanged['sub'], OidcSampleSettings.user);
      expect(exchanged['act'], {'sub': OidcSampleSettings.confidentialClient});
      expect(exchanged['aud'], 'https://api.example.test');
      expect(
        (await introspect('acme', body['access_token']! as String))['act'],
        {'sub': OidcSampleSettings.confidentialClient},
      );
    }, skip: skip);

    test(
      'E2E-07: introspection tells of a live token; revocation ends it',
      () async {
        final tokens = await signIn('acme');
        final access = tokens['access_token']! as String;
        final live = await introspect('acme', access);
        expect(live['active'], isTrue);
        expect(live['sub'], OidcSampleSettings.user);
        expect(live['client_id'], OidcSampleSettings.publicClient);
        expect(live['iss'], issuer('acme'));
        expect((await introspect('globex', access))['active'], isFalse);

        // Another client may not revoke the token (RFC 7009 §2.1) ...
        final foreign = await post('${issuer('acme')}/revoke', {
          'token': access,
          'token_type_hint': 'access_token',
        }, authorization: webBasic);
        expect(foreign.$1, 400, reason: '${foreign.$2}');
        expect(await introspect('acme', access), containsPair('active', true));
        // ... its own (public) client may.
        final revoked = await post('${issuer('acme')}/revoke', {
          'token': access,
          'token_type_hint': 'access_token',
          'client_id': OidcSampleSettings.publicClient,
        });
        expect(revoked.$1, 200, reason: '${revoked.$2}');
        expect(await introspect('acme', access), {'active': false});

        final refresh = tokens['refresh_token']! as String;
        expect(
          (await post('${issuer('acme')}/revoke', {
            'token': refresh,
            'client_id': OidcSampleSettings.publicClient,
          })).$1,
          200,
        );
        final refused = await token('acme', {
          'grant_type': 'refresh_token',
          'client_id': OidcSampleSettings.publicClient,
          'refresh_token': refresh,
        });
        expect(refused.$2['error'], 'invalid_grant');
      },
      skip: skip,
    );

    test('E2E-08: RP-initiated logout ends the session and goes back to the '
        'registered URI', () async {
      final tokens = await signIn('globex');
      final request = http.Request(
        'GET',
        Uri.parse('${issuer('globex')}/logout').replace(
          queryParameters: {
            'id_token_hint': tokens['id_token']! as String,
            'post_logout_redirect_uri': _loggedOut,
            'state': 'bye-1',
          },
        ),
      )..followRedirects = false;
      final response = await client.send(request);
      expect(response.statusCode, 302);
      final location = Uri.parse(response.headers['location']!);
      expect(location.origin + location.path, _loggedOut);
      expect(location.queryParameters['state'], 'bye-1');
      expect(
        (await token('globex', {
          'grant_type': 'refresh_token',
          'client_id': OidcSampleSettings.publicClient,
          'refresh_token': tokens['refresh_token']! as String,
        })).$2['error'],
        'invalid_grant',
      );
      expect(await introspect('globex', tokens['access_token']! as String), {
        'active': false,
      });
    }, skip: skip);

    test(
      'E2E-09: a confidential client\'s code flow authenticates the client',
      () async {
        final code = (await authorize(
          'globex',
          clientId: OidcSampleSettings.confidentialClient,
        )).queryParameters['code']!;
        final unauthenticated = await token('globex', {
          'grant_type': 'authorization_code',
          'client_id': OidcSampleSettings.confidentialClient,
          'code': code,
          'code_verifier': _verifier,
          'redirect_uri': _redirect,
        });
        expect(unauthenticated.$1, 401);
        final code2 = (await authorize(
          'globex',
          clientId: OidcSampleSettings.confidentialClient,
        )).queryParameters['code']!;
        final (status, body) = await token('globex', {
          'grant_type': 'authorization_code',
          'code': code2,
          'code_verifier': _verifier,
          'redirect_uri': _redirect,
        }, authorization: webBasic);
        expect(status, 200, reason: '$body');
        final id = await verified('globex', body['id_token']! as String);
        expect(id['iss'], issuer('globex'));
        expect(id['aud'], OidcSampleSettings.confidentialClient);
      },
      skip: skip,
    );
  });
}
