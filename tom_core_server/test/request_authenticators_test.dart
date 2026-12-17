/// Request authenticators through `tomDefaultAuthenticationMiddleware`: an
/// application's own `Authorization` scheme, a bearer that is not this
/// deployment's JWT, a signature over the body (the body still the
/// handler's), the order with JWTs and API keys, a refusal answered with the
/// authenticator's status and body, the tenant set in `TomTenantContext`,
/// and a `@TomRoleAccess` endpoint admitting and refusing.
library;

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';
import 'fixtures/reflection_fixture.dart';
import 'fixtures/reflection_fixture.reflection.dart';

TomPrincipal _principal(String id, List<String> roles, String tenant) =>
    TomPrincipal(
      authenticated: true,
      user: TomUser(id: id, username: id),
      aci: TomAccessControlInformation(roles: roles),
    )..tenant = tenant;

/// `Authorization: Demo <token>`: the application's own session tokens.
final class _DemoTokens extends TomRequestAuthenticator {
  const _DemoTokens();

  static const tokens = {'good-token': ('dev-1', 'acme')};

  @override
  bool readsAuthorizationScheme(String scheme) => scheme == 'demo';

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    final header = request.headers['authorization'];
    if (header == null || !header.startsWith('Demo ')) return null;
    final known = tokens[header.substring(5)];
    if (known == null) {
      return const TomRequestAuthenticationRefused(
        errorKey: 'demo.session_unknown',
        message: 'The session token is not known.',
        body: {'op': 'error', 'kind': 'auth', 'reason': 'session_unknown'},
        headers: {'www-authenticate': 'Demo'},
      );
    }
    return TomRequestAuthenticated(
      _principal(known.$1, const ['device'], known.$2),
    );
  }
}

/// `Authorization: Bearer <instance token>`, a token that is no JWT.
final class _InstanceTokens extends TomRequestAuthenticator {
  const _InstanceTokens();

  @override
  bool readsAuthorizationScheme(String scheme) => scheme == 'bearer';

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    final header = request.headers['authorization'];
    if (header == null || !header.startsWith('Bearer inst-')) return null;
    return header == 'Bearer inst-42'
        ? TomRequestAuthenticated(
            _principal('instance-42', const ['instance'], 'globex'),
          )
        : const TomRequestAuthenticationRefused(
            status: 403,
            errorKey: 'demo.instance_unknown',
            message: 'No such instance.',
            details: {'instance': 'unknown'},
          );
  }
}

/// A JSON body `{signer, mac, ...}` whose `mac` is the HMAC of the rest
/// under the signer's key.
final class _SignedBodies extends TomRequestAuthenticator {
  const _SignedBodies();

  static final key = utf8.encode('owner-key');

  static String macOf(Map<String, Object?> unsigned) => base64.encode(
    Hmac(sha256, key).convert(utf8.encode(jsonEncode(unsigned))).bytes,
  );

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    if (request.method != 'POST') return null;
    final Object? json;
    try {
      json = jsonDecode(await body.text());
    } on FormatException {
      return null;
    }
    if (json is! Map || json['signer'] is! String || json['mac'] is! String) {
      return null;
    }
    final unsigned = Map<String, Object?>.of(json.cast())..remove('mac');
    if (json['mac'] != macOf(unsigned)) {
      return const TomRequestAuthenticationRefused(
        errorKey: 'demo.signature',
        message: 'The body\'s signature does not verify.',
      );
    }
    return TomRequestAuthenticated(
      _principal(json['signer']! as String, const ['owner'], 'acme'),
    );
  }
}

String _jwt(Map<String, dynamic> claims) =>
    TomServerJwtToken(claims).getJWT(TomJwtSigning.current.issuer);

void main() {
  setUpAll(() {
    initializeReflection();
    installTestJwtConfiguration();
  });

  late Handler handler;

  setUp(() {
    TomBean.resetBeanContext();
    TomRequestAuthenticators.install(const [
      _DemoTokens(),
      _InstanceTokens(),
      _SignedBodies(),
    ]);
    handler = const Pipeline()
        .addMiddleware(tomDefaultAuthenticationMiddleware('auth'))
        .addHandler((request) async {
          final principal = getFromCurrentZone<TomPrincipal>();
          return Response.ok(
            jsonEncode({
              'user': principal?.username,
              'roles': principal?.aci.roles,
              'tenant': principal?.tenant,
              'tenantContext': TomTenantContext.currentId,
              'body': await request.readAsString(),
            }),
          );
        });
  });

  tearDown(() {
    TomRequestAuthenticators.reset();
    TomApiKeys.reset();
    TomBean.resetBeanContext();
  });

  Future<(int, Map<String, Object?>, Response)> send(
    String method, {
    Map<String, String> headers = const {},
    String body = '',
  }) async {
    final response = await handler(
      Request(
        method,
        Uri.parse('http://localhost/api/items'),
        headers: headers,
        body: body,
      ),
    );
    return (
      response.statusCode,
      jsonDecode(await response.readAsString()) as Map<String, Object?>,
      response,
    );
  }

  test('RA-01: an authenticator over its own Authorization scheme', () async {
    final (status, answer, _) = await send(
      'GET',
      headers: {'authorization': 'Demo good-token'},
    );
    expect(status, 200);
    expect(answer['user'], 'dev-1');
    expect(answer['roles'], ['device']);
    expect(answer['tenant'], 'acme');
  });

  test('RA-02: a refusal is answered with the authenticator\'s status, body '
      'and headers, before the handler', () async {
    final (status, answer, response) = await send(
      'GET',
      headers: {'authorization': 'Demo bad-token'},
    );
    expect(status, 401);
    expect(answer, {
      'op': 'error',
      'kind': 'auth',
      'reason': 'session_unknown',
    });
    expect(response.headers['www-authenticate'], 'Demo');
    expect(answer.containsKey('user'), isFalse, reason: 'no handler ran');

    final (status2, answer2, _) = await send(
      'GET',
      headers: {'authorization': 'Bearer inst-7'},
    );
    expect(status2, 403);
    expect(answer2, {
      'error': 'demo.instance_unknown',
      'message': 'No such instance.',
      'details': {'instance': 'unknown'},
    });
  });

  test('RA-03: a bearer that is not this deployment\'s JWT reaches the '
      'authenticators; a JWT of this deployment does not', () async {
    final (_, answer, _) = await send(
      'GET',
      headers: {'authorization': 'Bearer inst-42'},
    );
    expect(answer['user'], 'instance-42');
    expect(answer['tenant'], 'globex');

    final (_, jwt, _) = await send(
      'GET',
      headers: {
        'authorization': 'Bearer ${_jwt({'userId': 'ada', 'username': 'ada'})}',
      },
    );
    expect(jwt['user'], 'ada', reason: 'the JWT authenticates first');
  });

  test('RA-04: a signed body authenticates and the handler still reads it '
      'whole', () async {
    final unsigned = {'signer': 'olga', 'op': 'owner.request', 'n': 1};
    final body = jsonEncode({
      ...unsigned,
      'mac': _SignedBodies.macOf(unsigned),
    });
    final (status, answer, _) = await send('POST', body: body);
    expect(status, 200);
    expect(answer['user'], 'olga');
    expect(answer['roles'], ['owner']);
    expect(answer['body'], body);

    final forged = jsonEncode({
      ...unsigned,
      'n': 2,
      'mac': _SignedBodies.macOf(unsigned),
    });
    final (refused, error, _) = await send('POST', body: forged);
    expect(refused, 401);
    expect(error['error'], 'demo.signature');

    // A body that is none of its credentials: the request goes on
    // unauthenticated, its body intact.
    final (plainStatus, plain, _) = await send('POST', body: 'plain text');
    expect(plainStatus, 200);
    expect(plain['user'], isNull);
    expect(plain['body'], 'plain text');
  });

  test('RA-05: order: a JWT and an API key authenticate before any '
      'authenticator; without any, the request is anonymous', () async {
    final keys = TomApiKeys(store: TomMemoryApiKeyStore());
    TomApiKeys.install(keys);
    await keys.saveAccount(
      const TomServiceAccount(
        id: 'importer',
        name: 'Import',
        roles: ['import'],
        tenant: 'acme',
      ),
    );
    final issued = await keys.issue('importer');
    // An API key and a signed body: the API key wins, the authenticator is
    // not asked (its refusal would otherwise answer).
    final unsigned = {'signer': 'olga'};
    final forged = jsonEncode({...unsigned, 'mac': 'wrong'});
    final (status, answer, _) = await send(
      'POST',
      headers: {TomApiKeys.header: issued.value},
      body: forged,
    );
    expect(status, 200);
    expect(answer['roles'], ['import']);
    expect(answer['body'], forged);

    final (_, anonymous, _) = await send('GET');
    expect(anonymous['user'], isNull);

    TomRequestAuthenticators.reset();
    final (_, none, _) = await send(
      'GET',
      headers: {'authorization': 'Demo good-token'},
    );
    expect(none['user'], isNull, reason: 'not installed: not read');
  });

  test('RA-06: the authenticated principal\'s tenant is the request\'s '
      'TomTenantContext', () async {
    final registry = TomMemoryTenantRegistry();
    for (final name in ['main', 'acme_db', 'globex_db']) {
      TomDataSourceInfo.datasources[name] = TomDataSourceInfo(name, const {});
    }
    await TomTenancy.install(
      TomTenancy(
        tenants: [
          for (final id in ['acme', 'globex'])
            TomTenant(
              id,
              isolation: TomTenantIsolation.database,
              datasources: {'main': '${id}_db'},
            ),
        ],
        registry: registry,
      ),
    );
    try {
      final (_, acme, _) = await send(
        'GET',
        headers: {'authorization': 'Demo good-token'},
      );
      expect(acme['tenantContext'], 'acme');
      final (_, globex, _) = await send(
        'GET',
        headers: {'authorization': 'Bearer inst-42'},
      );
      expect(globex['tenantContext'], 'globex');
    } finally {
      await TomTenancy.reset();
      TomDataSourceInfo.datasources.clear();
    }
  });

  group('a @TomRoleAccess endpoint', () {
    late Handler routed;

    setUp(() {
      TomBean.withType<FixtureApiServer>(FixtureApiServer());
      TomBean.withType<TomHealthServer>(TomHealthServer());
      TomBean.withType<FixtureAccessApiService>(FixtureAccessApiService());
      registerFixtureAccessApi();
      TomAuditTrail.install(
        TomMerkleAuditSink(
          TomMemoryAuditSink(),
          TomMerkleLog(logId: 'audit'),
          signer: TomKeyAuditAnchorSigner(
            TomEd25519Signer.generate(),
            keyId: 'ed-1',
          ),
        ),
      );
      TomRequestAuthenticators.install(const [_RoleTokens()]);
      final router = TomEndpointRouting().initializeRouter();
      routed = const Pipeline()
          .addMiddleware(tomDefaultAuthenticationMiddleware('auth'))
          .addHandler(router.call);
    });

    tearDown(TomAuditTrail.uninstall);

    Future<int> get(String? token) async {
      await TomAuditTrail.record(
        TomAuditRecord(
          id: 'r0',
          timestamp: DateTime.utc(2030),
          actor: TomAuditActor(username: 'ada', userId: 'ada'),
          action: TomAuditAction.update,
          target: 'Order',
          outcome: TomAuditOutcome.succeeded,
        ),
      );
      final response = await routed(
        Request(
          'GET',
          Uri.parse('http://localhost/audit/log/entries/0'),
          headers: {'authorization': ?token},
          context: {TomRequestLogInfo.contextName: TomRequestLogInfo()},
        ),
      );
      return response.statusCode;
    }

    test('RA-07: admits the authenticator\'s principal holding the role, '
        'refuses one without it and an unauthenticated request', () async {
      expect(await get('Role auditor'), 200);
      expect(await get('Role clerk'), 404, reason: 'the access check');
      expect(await get(null), 404);
      expect(await get('Role nope!'), 401, reason: 'refused before');
    });
  });
}

/// `Authorization: Role <role>`: a principal holding that one role.
final class _RoleTokens extends TomRequestAuthenticator {
  const _RoleTokens();

  @override
  bool readsAuthorizationScheme(String scheme) => scheme == 'role';

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    final header = request.headers['authorization'];
    if (header == null || !header.startsWith('Role ')) return null;
    final role = header.substring(5);
    if (!RegExp(r'^[a-z]+$').hasMatch(role)) {
      return const TomRequestAuthenticationRefused(
        errorKey: 'demo.role',
        message: 'Not a role.',
      );
    }
    return TomRequestAuthenticated(
      _principal('r-$role', [
        if (role == 'auditor') tomAuditorRole else role,
      ], 'acme'),
    );
  }
}
