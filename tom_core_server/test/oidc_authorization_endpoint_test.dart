/// The authorization endpoint: codes with PKCE (S256 only), the redirect
/// URI matched exactly, errors back to the client with `state` and `iss`,
/// `prompt`, `max_age` and `acr_values` through the sign-in hook, consent
/// asked once per scope, the code kept once in the protocol state.
library;

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';

class _Issuers implements TomOidcIssuerResolver {
  @override
  Future<TomOidcIssuer?> resolve(String segment) async => segment == 'acme'
      ? const TomOidcIssuer(
          tenant: null,
          segment: 'acme',
          issuer: 'https://id.example.test/t/acme',
        )
      : null;

  @override
  Future<Map<String, Object?>> keySet(TomOidcIssuer issuer) async => const {
    'keys': [],
  };

  @override
  Future<TomJwtConfiguration> signingFor(TomOidcIssuer issuer) async =>
      throw TomOidcError.serverError('No keys in this suite.');

  @override
  Future<jwt.JWTKey?> verificationKeyFor(
    TomOidcIssuer issuer,
    String token,
  ) async => null;
}

/// A sign-in that answers the current [session] (or a page to sign in), and
/// a fresh sign-in when forced; it records what it was asked.
class _SignIn implements TomOidcUserAuthentication {
  TomOidcAuthenticatedUser? session;
  bool freshOnForce = true;
  TomOidcInteractionRefused? refuse;
  final List<TomOidcAuthenticationRequest> asked = [];

  @override
  Future<TomOidcInteraction> authenticate(
    TomOidcAuthenticationRequest request,
  ) async {
    asked.add(request);
    if (refuse case final refused?) return refused;
    if (request.forceSignIn && freshOnForce) {
      return TomOidcSignedIn(
        TomOidcAuthenticatedUser(
          subject: 'alice',
          authTime: DateTime.now().toUtc(),
          amr: const ['pwd', 'otp'],
          acr: 'urn:tom:acr:2fa',
          sessionId: 's-fresh',
        ),
      );
    }
    final current = session;
    return current == null
        ? TomOidcInteractionRequired(Response.found('/sign-in'))
        : TomOidcSignedIn(current);
  }
}

const _challenge = 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM';
const _redirect = 'https://app.example.test/cb?x=1';

void main() {
  setUpAll(initializeReflection);

  late _SignIn signIn;
  late List<TomOidcConsentRequest> consentsAsked;
  late bool consentDenies;
  late TomMemoryOidcAuditSink events;
  late TomMemoryProtocolStateStore state;
  late TomAuthorizationServer server;
  late TomMemoryOidcClientRegistry registry;
  var now = DateTime.now().toUtc();

  TomOidcAuthenticatedUser alice({Duration age = Duration.zero}) =>
      TomOidcAuthenticatedUser(
        subject: 'alice',
        authTime: DateTime.now().toUtc().subtract(age),
        amr: const ['pwd'],
        acr: 'urn:tom:acr:pwd',
        sessionId: 's-1',
      );

  TomAuthorizationServer build({
    TomOidcConsentPrompt? prompt,
    TomOidcConsentStore? consents,
  }) => TomAuthorizationServer(
    issuers: _Issuers(),
    clients: registry,
    userAuthentication: signIn,
    audit: events,
    protocolState: state,
    consentPrompt: prompt,
    consents: consents,
  );

  setUp(() {
    now = DateTime.now().toUtc();
    registry = TomMemoryOidcClientRegistry()
      ..register(
        TomOidcClient(
          clientId: 'app',
          authMethod: TomOidcClientAuthMethod.none,
          redirectUris: const [_redirect],
          scopes: const {'openid', 'profile', 'email'},
        ),
      )
      ..register(
        TomOidcClient(
          clientId: 'console',
          authMethod: TomOidcClientAuthMethod.none,
          redirectUris: const ['https://console.example.test/cb'],
          scopes: const {'openid', 'profile'},
          firstParty: true,
        ),
      )
      ..register(
        TomOidcClient(
          clientId: 'machine',
          secretHash: TomOidcClient.hashSecret('s'),
          redirectUris: const ['https://m.example.test/cb'],
          grantTypes: const {TomOidcGrantTypes.clientCredentials},
        ),
      );
    signIn = _SignIn()..session = alice();
    consentsAsked = [];
    consentDenies = false;
    events = TomMemoryOidcAuditSink();
    state = TomMemoryProtocolStateStore(clock: () => now);
    server = build(
      prompt: TomCallbackOidcConsentPrompt((request) async {
        consentsAsked.add(request);
        return consentDenies
            ? const TomOidcConsentDenied()
            : TomOidcConsentGiven(request.scopes);
      }),
    );
  });

  Map<String, String> valid([Map<String, String?> overrides = const {}]) {
    final params = <String, String?>{
      'response_type': 'code',
      'client_id': 'app',
      'redirect_uri': _redirect,
      'scope': 'openid profile',
      'state': 'st-1',
      'nonce': 'n-1',
      'code_challenge': _challenge,
      'code_challenge_method': 'S256',
      ...overrides,
    };
    return {
      for (final e in params.entries)
        if (e.value != null) e.key: e.value!,
    };
  }

  Future<Response> authorize(
    Map<String, String> params, {
    String segment = 'acme',
    bool post = false,
    TomAuthorizationServer? using,
  }) {
    final router = Router();
    (using ?? server).mountRoutes(router);
    final uri = Uri.parse('https://id.example.test/t/$segment/authorize');
    return router.call(
      post
          ? Request(
              'POST',
              uri,
              body: Uri(queryParameters: params).query,
              headers: {'content-type': 'application/x-www-form-urlencoded'},
            )
          : Request('GET', uri.replace(queryParameters: params)),
    );
  }

  Map<String, List<String>> back(Response response) {
    expect(response.statusCode, 302, reason: 'a redirect to the client');
    final location = Uri.parse(response.headers['location']!);
    expect(
      location.replace(queryParameters: {}).toString().replaceAll('?', ''),
      'https://app.example.test/cb',
    );
    return location.queryParametersAll;
  }

  void refusedWith(Response response, String error) {
    final query = back(response);
    expect(query['error'], [error]);
    expect(query['state'], ['st-1']);
    expect(query['iss'], ['https://id.example.test/t/acme']);
    expect(query['x'], ['1'], reason: 'the registered query is kept');
    expect(query.containsKey('code'), isFalse);
  }

  test('AZ-01: a valid request gets a code, kept once with what its exchange '
      'needs', () async {
    final query = back(await authorize(valid()));
    expect(query['state'], ['st-1']);
    expect(query['iss'], ['https://id.example.test/t/acme']);
    expect(query['x'], ['1']);
    final code = query['code']!.single;
    expect(code, hasLength(43));

    final payload = await state.take(
      TomProtocolStateKind.authorizationCode,
      code,
    );
    expect(payload, isNotNull);
    expect(payload!['client_id'], 'app');
    expect(payload['redirect_uri'], _redirect);
    expect(payload['code_challenge'], _challenge);
    expect(payload['code_challenge_method'], 'S256');
    expect(payload['nonce'], 'n-1');
    expect(payload['scope'], 'openid profile');
    expect(payload['subject'], 'alice');
    expect(payload['session'], 's-1');
    expect(payload['acr'], 'urn:tom:acr:pwd');
    expect(payload['amr'], ['pwd']);
    expect(payload['auth_time'], isA<String>());
    expect(payload['issuer'], 'https://id.example.test/t/acme');
    expect(
      await state.take(TomProtocolStateKind.authorizationCode, code),
      isNull,
      reason: 'a code is kept once',
    );
    expect(events.events.last.name, 'oidc.code.issued');
  });

  test('AZ-02: a POSTed form is a request like a GET', () async {
    expect(back(await authorize(valid(), post: true))['code'], hasLength(1));
  });

  test('AZ-03: PKCE is required, with S256 only', () async {
    refusedWith(
      await authorize(valid({'code_challenge': null})),
      'invalid_request',
    );
    refusedWith(
      await authorize(valid({'code_challenge_method': 'plain'})),
      'invalid_request',
    );
    refusedWith(
      await authorize(valid({'code_challenge_method': null})),
      'invalid_request',
    );
    refusedWith(
      await authorize(valid({'code_challenge': 'too-short'})),
      'invalid_request',
    );
  });

  test('AZ-04: no client, an unknown one, an unregistered redirect URI or a '
      'repeated parameter get an error page, never a redirect', () async {
    for (final params in [
      valid({'client_id': null}),
      valid({'client_id': 'nobody'}),
      valid({'redirect_uri': 'https://evil.example.test/cb'}),
      valid({'redirect_uri': 'https://app.example.test/cb'}),
      valid({'redirect_uri': null}),
    ]) {
      final response = await authorize(params);
      expect(response.statusCode, 400);
      expect(response.headers['location'], isNull);
    }
    final direct = await TomOidcAuthorizationEndpoint(server).handle(
      Request(
        'GET',
        Uri.parse(
          'https://id.example.test/t/acme/authorize?client_id=app&client_id=app',
        ),
      ),
      'acme',
    );
    expect(direct.statusCode, 400);
    expect((await authorize(valid(), segment: 'initech')).statusCode, 404);
    expect(events.events.last.name, 'oidc.authorize.refused');
  });

  test('AZ-05: an invalid scope, another response type or a grant the client '
      'may not use are refused on the redirect', () async {
    refusedWith(
      await authorize(valid({'scope': 'openid address'})),
      'invalid_scope',
    );
    refusedWith(await authorize(valid({'scope': null})), 'invalid_scope');
    refusedWith(
      await authorize(valid({'response_type': 'token'})),
      'unsupported_response_type',
    );
    refusedWith(
      await authorize(valid({'request': 'eyJ...'})),
      'invalid_request',
    );
    final machine = await authorize(
      valid({
        'client_id': 'machine',
        'redirect_uri': 'https://m.example.test/cb',
      }),
    );
    final location = Uri.parse(machine.headers['location']!);
    expect(location.host, 'm.example.test');
    expect(location.queryParameters['error'], 'unauthorized_client');
  });

  test('AZ-06: prompt=none answers login_required or consent_required '
      'without interaction', () async {
    signIn.session = null;
    refusedWith(await authorize(valid({'prompt': 'none'})), 'login_required');
    signIn.session = alice();
    refusedWith(await authorize(valid({'prompt': 'none'})), 'consent_required');
    expect(consentsAsked, isEmpty);
    back(await authorize(valid()));
    expect(
      back(await authorize(valid({'prompt': 'none'})))['code'],
      hasLength(1),
    );
    refusedWith(
      await authorize(valid({'prompt': 'none login'})),
      'invalid_request',
    );
  });

  test('AZ-07: without a session the sign-in page is answered; prompt=login '
      'forces a fresh sign-in', () async {
    signIn.session = null;
    final page = await authorize(valid());
    expect(page.statusCode, 302);
    expect(page.headers['location'], '/sign-in');
    signIn.session = alice();
    await authorize(valid({'prompt': 'login'}));
    expect(signIn.asked.last.forceSignIn, isTrue);
    await authorize(valid());
    expect(signIn.asked.last.forceSignIn, isFalse);
  });

  test(
    'AZ-08: max_age forces a new sign-in when the session is older',
    () async {
      signIn.session = alice(age: const Duration(hours: 2));
      final query = back(await authorize(valid({'max_age': '60'})));
      expect(signIn.asked.map((r) => r.forceSignIn), [false, true]);
      final payload = await state.take(
        TomProtocolStateKind.authorizationCode,
        query['code']!.single,
      );
      expect(payload!['session'], 's-fresh');

      signIn.asked.clear();
      signIn.freshOnForce = false;
      refusedWith(await authorize(valid({'max_age': '60'})), 'login_required');
      refusedWith(
        await authorize(valid({'max_age': '60', 'prompt': 'none'})),
        'login_required',
      );
      refusedWith(
        await authorize(valid({'max_age': 'soon'})),
        'invalid_request',
      );
      signIn.session = alice();
      expect(
        back(await authorize(valid({'max_age': '3600'})))['code'],
        hasLength(1),
      );
    },
  );

  test('AZ-09: consent is asked once per scope and remembered; prompt=consent '
      'asks again; a first-party client is never asked', () async {
    back(await authorize(valid()));
    expect(consentsAsked, hasLength(1));
    expect(consentsAsked.single.scopes, {'openid', 'profile'});
    back(await authorize(valid()));
    expect(consentsAsked, hasLength(1), reason: 'remembered');
    back(await authorize(valid({'scope': 'openid profile email'})));
    expect(consentsAsked, hasLength(2), reason: 'a new scope asks again');
    expect(consentsAsked.last.granted, {'openid', 'profile'});
    back(await authorize(valid({'prompt': 'consent'})));
    expect(consentsAsked, hasLength(3));

    consentDenies = true;
    refusedWith(await authorize(valid({'prompt': 'consent'})), 'access_denied');

    final console = await authorize(
      valid({
        'client_id': 'console',
        'redirect_uri': 'https://console.example.test/cb',
      }),
    );
    expect(
      Uri.parse(console.headers['location']!).queryParameters['code'],
      isNotNull,
    );
    expect(consentsAsked, hasLength(4), reason: 'first-party: not asked');

    final withoutPrompt = build();
    refusedWith(
      await authorize(valid({'scope': 'openid email'}), using: withoutPrompt),
      'consent_required',
    );
  });

  test('AZ-14: a consent past the tenant\'s consent period is asked again, '
      'one inside it is not, and consenting again renews it', () async {
    const acme = TomOidcIssuer(
      tenant: null,
      segment: 'acme',
      issuer: 'https://id.example.test/t/acme',
    );
    final consents = TomMemoryOidcConsentStore(
      periodOf: (issuer) => const Duration(days: 30),
    );
    final expiring = build(prompt: server.consentPrompt, consents: consents);
    expect(await consents.consentPeriod(acme), const Duration(days: 30));

    // Given 29 days ago: inside the period, not asked.
    await consents.grant(acme, 'alice', 'app', {
      'openid',
      'profile',
    }, at: DateTime.now().toUtc().subtract(const Duration(days: 29)));
    back(await authorize(valid(), using: expiring));
    expect(consentsAsked, isEmpty, reason: 'inside the consent period');

    // Given 31 days ago: past it, asked again, with nothing still granted.
    await consents.grant(acme, 'alice', 'app', {
      'openid',
      'profile',
    }, at: DateTime.now().toUtc().subtract(const Duration(days: 31)));
    expect(await consents.granted(acme, 'alice', 'app'), isEmpty);
    back(await authorize(valid(), using: expiring));
    expect(consentsAsked, hasLength(1), reason: 'past the consent period');
    expect(consentsAsked.single.granted, isEmpty);

    // The answer renewed the consent: the next authorization is not asked.
    back(await authorize(valid(), using: expiring));
    expect(consentsAsked, hasLength(1), reason: 'renewed');

    // One scope lapsed, the other not: only the lapsed one is missing.
    await consents.grant(acme, 'alice', 'app', {
      'profile',
    }, at: DateTime.now().toUtc().subtract(const Duration(days: 40)));
    back(await authorize(valid(), using: expiring));
    expect(consentsAsked, hasLength(2));
    expect(consentsAsked.last.granted, {'openid'});

    // Without a period, consents never lapse.
    final forever = TomMemoryOidcConsentStore();
    await forever.grant(acme, 'alice', 'app', {
      'openid',
    }, at: DateTime.utc(2000));
    expect(await forever.consentPeriod(acme), isNull);
    expect(await forever.granted(acme, 'alice', 'app'), {'openid'});
  });

  test('AZ-10: acr_values, the login hint and max_age reach the sign-in hook; '
      'its refusal goes back to the client', () async {
    back(
      await authorize(
        valid({
          'acr_values': 'urn:tom:acr:2fa urn:tom:acr:pwd',
          'login_hint': 'alice@example.test',
          'max_age': '3600',
        }),
      ),
    );
    final asked = signIn.asked.single;
    expect(asked.acrValues, ['urn:tom:acr:2fa', 'urn:tom:acr:pwd']);
    expect(asked.loginHint, 'alice@example.test');
    expect(asked.maxAge, const Duration(hours: 1));
    expect(asked.client.clientId, 'app');
    signIn.refuse = const TomOidcInteractionRefused('access_denied', 'no');
    refusedWith(await authorize(valid()), 'access_denied');
  });

  test(
    'AZ-11: without a sign-in hook the request is answered server_error',
    () async {
      final bare = TomAuthorizationServer(
        issuers: _Issuers(),
        clients: registry,
        protocolState: state,
      );
      refusedWith(await authorize(valid(), using: bare), 'server_error');
    },
  );

  test(
    'AZ-12: a code expires after its lifetime plus the store\'s skew',
    () async {
      final code = back(await authorize(valid()))['code']!.single;
      now = now.add(server.codeLifetime + state.skew);
      expect(
        await state.take(TomProtocolStateKind.authorizationCode, code),
        isNull,
      );
    },
  );

  test('AZ-13: the auto consent prompt consents to what is asked', () async {
    final auto = await const TomAutoOidcConsentPrompt().askConsent(
      TomOidcConsentRequest(
        issuer: const TomOidcIssuer(tenant: null, segment: 'x', issuer: 'i'),
        client: TomOidcClient(
          clientId: 'c',
          authMethod: TomOidcClientAuthMethod.none,
        ),
        user: alice(),
        scopes: const {'openid'},
        granted: const {},
        request: Request('GET', Uri.parse('https://x.test/')),
      ),
    );
    expect((auto as TomOidcConsentGiven).scopes, {'openid'});
    expect(
      TomOidcError.unsupportedResponseType('x').key,
      'oidc.unsupported_response_type',
    );
  });
}
