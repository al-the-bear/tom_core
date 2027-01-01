/// The sign-in decision point and the callouts at the authorization server:
/// a single sign-on from another address decided again, a refresh decided
/// again, the token-issuance callouts before a code's or an exchange's
/// tokens (never for client credentials), and a refresh carrying the
/// application session's callout claims with no callout.
library;

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/oidc_fixture.dart';
import 'fixtures/reflection_fixture.reflection.dart';

const _issuer = 'https://id.example.test/t/acme';
const _tier = 'https://callout.example.test/tier';

class _Policy implements TomSignInPolicy {
  TomSignInDecision Function(TomSignInAttempt attempt) answer = (_) =>
      const TomSignInAllowed();
  final List<TomSignInAttempt> attempts = [];

  @override
  Future<TomSignInDecision> decide(TomSignInAttempt attempt) async {
    attempts.add(attempt);
    return answer(attempt);
  }
}

class _Callouts implements TomSignInCallouts {
  TomCalloutAnswer Function(TomCalloutRequest request) answer = (_) =>
      const TomCalloutAllowed({_tier: 'gold', 'sub': 'mallory'});
  final List<TomCalloutRequest> requests = [];

  @override
  Future<TomCalloutAnswer> ask(TomCalloutRequest request) async {
    requests.add(request);
    return answer(request);
  }
}

void main() {
  setUpAll(initializeReflection);

  final f = OidcFixture();
  late _Policy policy;
  late _Callouts callouts;

  setUp(() async {
    TomBean.resetBeanContext();
    TomAuthorizationCache.instance.dispose();
    await TomCacheInvalidator.reset();
    await f.setUp();
    policy = _Policy();
    callouts = _Callouts();
    TomBean.withType<TomSignInPolicy>(policy);
    TomBean.withType<TomSignInCallouts>(callouts);
  });
  tearDown(() {
    TomBean.resetBeanContext();
    TomAuthorizationCache.instance.dispose();
  });

  Map<String, Object?> claims(String token) =>
      (jwt.JWT.decode(token).payload as Map).cast<String, Object?>();

  Future<TomSessionRecord> parent() async =>
      (await f.sessions.store.read('acme', f.parentSession))!;

  /// The query an authorization request from [address] is redirected with.
  Future<Map<String, String>> authorize({
    String? address,
    String? prompt,
  }) async {
    final response = await f.routes().call(
      Request(
        'GET',
        Uri.parse('$_issuer/authorize').replace(
          queryParameters: {
            'response_type': 'code',
            'client_id': 'app',
            'redirect_uri': oidcRedirect,
            'scope': 'openid profile offline_access',
            'state': 's',
            'nonce': 'n-1',
            'code_challenge': TomOidcTokenEndpoint.s256Challenge(oidcVerifier),
            'code_challenge_method': 'S256',
            'prompt': ?prompt,
          },
        ),
        context: {
          if (address != null)
            TomClientAddress.connectionInfoKey: OidcTestConnection(address),
        },
      ),
    );
    expect(response.statusCode, 302);
    return Uri.parse(response.headers['location']!).queryParameters;
  }

  Map<String, String> refreshForm(String token) => {
    'grant_type': 'refresh_token',
    'client_id': 'app',
    'refresh_token': token,
  };

  group('single sign-on', () {
    test(
      'OD-01: from another address than the session\'s the policy is '
      'asked; allowed, the address is recorded and not asked again',
      () async {
        final answer = await authorize(address: '203.0.113.9');
        expect(answer['code'], isNotNull);
        final asked = policy.attempts.single;
        expect(asked.stage, TomSignInStage.singleSignOn);
        expect(asked.session?.id, f.parentSession);
        expect(asked.username, 'alice');
        expect(asked.address, '203.0.113.9');
        expect((await parent()).address, '203.0.113.9');

        expect((await authorize(address: '203.0.113.9'))['code'], isNotNull);
        expect(policy.attempts, hasLength(1), reason: 'the same address');
      },
    );

    test('OD-02: a block is access_denied back to the client', () async {
      policy.answer = (_) => const TomSignInBlocked('country-rule');
      final answer = await authorize(address: '198.51.100.7');
      expect(answer['error'], 'access_denied');
      expect(answer.containsKey('code'), isFalse);
      expect((await parent()).address, isNull, reason: 'nothing recorded');
    });

    test('OD-03: a factor the session did not prove asks the sign-in again, '
        'then is login_required; with prompt=none at once; a multi-factor '
        'session meets it', () async {
      policy.answer = (_) => const TomSignInSecondFactorRequired();
      expect(
        (await authorize(address: '198.51.100.7'))['error'],
        'login_required',
      );
      expect(policy.attempts, hasLength(2), reason: 'asked again once');
      expect(
        (await authorize(address: '198.51.100.7', prompt: 'none'))['error'],
        'login_required',
      );

      f.parentSession = (await TomTenantContext.run(
        'acme',
        () => f.sessions.open(
          username: 'alice',
          methods: const [TomAmr.password, TomAmr.oneTimePassword],
          secondFactor: true,
        ),
      )).session.id;
      expect((await authorize(address: '198.51.100.7'))['code'], isNotNull);
    });
  });

  group('refresh', () {
    test('OD-04: the policy is asked again; a block or a factor the session '
        'lacks is invalid_grant, and the token stays unspent', () async {
      final tokens = (await f.token(f.codeForm(await f.code()))).$2;
      final refreshToken = tokens['refresh_token']! as String;
      policy.answer = (_) => const TomSignInBlocked('impossible-travel');
      var refused = await f.token(refreshForm(refreshToken));
      expect(refused.$2['error'], 'invalid_grant');
      expect(policy.attempts.last.stage, TomSignInStage.refresh);
      expect(
        f.events.events
            .lastWhere((e) => e.name == 'oidc.refresh.refused')
            .outcome,
        TomAuditOutcome.denied,
      );

      policy.answer = (_) => const TomSignInSecondFactorRequired();
      refused = await f.token(refreshForm(refreshToken));
      expect(refused.$2['error'], 'invalid_grant');

      policy.answer = (_) => const TomSignInAllowed();
      expect((await f.token(refreshForm(refreshToken))).$1, 200);
    });
  });

  group('token-issuance callouts', () {
    test('OD-05: asked before a code\'s tokens; their claims are in the '
        'access and ID token and kept on the application session; a refresh '
        'carries them with no callout', () async {
      final (status, body, _) = await f.token(f.codeForm(await f.code()));
      expect(status, 200);
      final request = callouts.requests.single;
      expect(request.stage, TomCalloutStage.tokenIssuance);
      expect(request.username, 'alice');
      expect(request.client, 'app');
      expect(request.scopes, {'openid', 'profile', 'offline_access'});
      expect(request.session?.id, f.parentSession);
      final access = claims(body['access_token']! as String);
      expect(access[_tier], 'gold');
      expect(access['sub'], 'alice', reason: 'the server\'s claim stands');
      expect(claims(body['id_token']! as String)[_tier], 'gold');

      final renewed = await f.token(
        refreshForm(body['refresh_token']! as String),
      );
      expect(renewed.$1, 200);
      expect(callouts.requests, hasLength(1), reason: 'no new callout');
      expect(claims(renewed.$2['access_token']! as String)[_tier], 'gold');
      expect(claims(renewed.$2['id_token']! as String)[_tier], 'gold');
    });

    test('OD-06: a denial is access_denied; client credentials ask none; a '
        'token exchange asks them', () async {
      callouts.answer = (_) => const TomCalloutDenied('risk-engine');
      final denied = await f.token(f.codeForm(await f.code()));
      expect(denied.$1, 403);
      expect(denied.$2['error'], 'access_denied');

      callouts.answer = (_) => const TomCalloutAllowed({_tier: 'silver'});
      callouts.requests.clear();
      final machine = await f.token({
        'grant_type': 'client_credentials',
      }, basic: f.svcBasic());
      expect(machine.$1, 200);
      expect(callouts.requests, isEmpty);
      expect(
        claims(machine.$2['access_token']! as String).containsKey(_tier),
        isFalse,
      );

      final subject =
          (await f.token(f.codeForm(await f.code()))).$2['access_token']!
              as String;
      callouts.requests.clear();
      final exchanged = await f.token({
        'grant_type': TomOidcGrantTypes.tokenExchange,
        'subject_token': subject,
        'subject_token_type': tomOidcAccessTokenType,
      }, basic: f.svcBasic());
      expect(exchanged.$1, 200);
      expect(callouts.requests.single.stage, TomCalloutStage.tokenIssuance);
      expect(callouts.requests.single.client, 'svc');
      expect(claims(exchanged.$2['access_token']! as String)[_tier], 'silver');

      callouts.answer = (_) => const TomCalloutDenied('no');
      final refused = await f.token({
        'grant_type': TomOidcGrantTypes.tokenExchange,
        'subject_token': subject,
        'subject_token_type': tomOidcAccessTokenType,
      }, basic: f.svcBasic());
      expect(refused.$2['error'], 'access_denied');
    });
  });
}
