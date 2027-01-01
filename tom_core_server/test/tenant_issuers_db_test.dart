/// Token issuers per tenant over the tenants' own keys: each tenant mints
/// under its own issuer and key, publishes its own JSON Web Key Set, rotates
/// without a restart, and a session-only key signs without being published —
/// against MariaDB or PostgreSQL.
@Tags(['db'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';
import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

/// A user service answering `alice` of the tenant in context.
class _Alice implements TomAuthenticationService {
  @override
  Future<TomAuthenticationInfo> authenticateUser(
    TomAuthenticationData a,
  ) async => TomAuthenticationInfo(
    TomPrincipal(
      authenticated: true,
      user: TomUser(id: 'u1', username: a.username),
      aci: TomAccessControlInformation(roles: const ['user']),
    ),
    TomAccessControlDefinition(),
  );
}

TomAuthenticationMessage _login() => TomAuthenticationMessage()
  ..client = 'web'
  ..userName = 'alice'
  ..password = 's3cret'
  ..application = 'console'
  ..process = 'login'
  ..clientLanguage = 'en'
  ..clientCountry = 'US'
  ..clientTimezone = 'UTC';

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db or --profile db-postgres';

  group('TomTenantIssuers (DB-backed)', () {
    late TomDataSourceInfo base;
    late TomTenancy tenancy;
    late Directory root;
    late TomTenantKeys keys;
    late TomTenantIssuers issuers;
    late TomSqlCompromisedKeys compromised;
    final database = TestDatabase.databaseName;
    final schemas = ['${database}_tiglobex', '${database}_tiacme'];

    TomTenantIssuers newIssuers({
      Duration refreshAfter = const Duration(minutes: 1),
      bool fallback = true,
      TomTenantKeys? over,
    }) => TomTenantIssuers.template(
      keys: over ?? keys,
      issuerTemplate: 'https://id.example.test/t/{tenant}',
      audienceTemplate: 'api:{tenant}',
      segments: const {'tiacme': 'acme-gmbh'},
      refreshAfter: refreshAfter,
      fallbackToDeployment: fallback,
    );

    Future<T> inTenant<T>(String tenant, Future<T> Function() body) =>
        tenancy.runFor(tenant, body);

    /// A token of [tenant] minted as the authentication server mints one.
    Future<String> minted(String tenant, {String? claimTenant}) async {
      final signing = (await issuers.signingFor(tenant))!;
      return TomServerJwtToken(
        {'username': 'alice', 'tenant': claimTenant ?? tenant},
        audience: signing.audience,
        signingConfiguration: signing.configuration,
      ).getJWT(signing.issuer);
    }

    /// [token] as the request pipeline verifies it.
    Future<TomClientJwtToken?> verified(String token) async {
      await TomTenantIssuers.current!.prepare(token);
      return verifyBearerToken(token, decrypt: false);
    }

    Future<Map<String, Object?>> jwksAt(String segment) async {
      final response = await TomTenantJwksServer.responseFor(
        TomTenantIssuers.current,
        segment,
      );
      expect(response.statusCode, 200);
      expect(response.headers['content-type'], 'application/jwk-set+json');
      return jsonDecode(await response.readAsString()) as Map<String, Object?>;
    }

    List<String> kidsOf(Map<String, Object?> set) => [
      for (final key in set['keys'] as List) (key as Map)['kid'] as String,
    ];

    /// Verifies [token] with the key its `kid` names in [set], as any JWT
    /// library holding only the published set would.
    void verifiesWith(Map<String, Object?> set, String token) {
      final kid = jwt.JWT.decode(token).header!['kid'];
      final jwk = (set['keys'] as List).cast<Map>().firstWhere(
        (k) => k['kid'] == kid,
      );
      jwt.JWT.verify(
        token,
        jwt.JWTKey.fromJWK(jwk.cast<String, dynamic>()),
        checkExpiresIn: false,
      );
    }

    setUpAll(() async {
      if (!reachable) return;
      initializeReflection();
      installTestJwtConfiguration();
      base = await TestDatabase.register();
      for (final schema in schemas) {
        await TestDatabase.dropSchema(base.datasource, schema);
      }
      await TomDataSourceInfo.initializeDatasourceInfo(<String, dynamic>{
        'main': TestDatabase.datasourceConfig[TestDatabase.datasourceName],
      });
      final dialect = (base.datasource as TomSqlDatasource).sqlDialect;
      root = Directory.systemTemp.createTempSync('tom_tenant_issuers_');
      File(p.join(root.path, 'tenant', 'default', 'main', '[1]-keys.sql'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '-- tom:expand\n'
          '${dialect.translateCanonicalScript(TomTenantSigningKey.createTableSql)};\n'
          '${dialect.translateCanonicalScript(TomUserPreference.createTableSql)};',
        );
      await TomFieldEncryption.install(
        TomFieldKeyring(
          store: TomMemoryDataKeyStore(),
          keys: [TomAesKeyEncryptionKey('kek-1', List.filled(32, 1))],
        ),
      );
      compromised = TomSqlCompromisedKeys(base.datasource);
      await base.datasource.executeCommand(
        'DROP TABLE IF EXISTS $defaultCompromisedKeyTable',
      );
      tenancy = TomTenancy(
        types: [
          TomTenantType(
            'default',
            migrations: p.join(root.path, 'tenant', 'default'),
          ),
        ],
        tenants: [
          TomTenant('tiacme'),
          TomTenant('tiglobex', isolation: TomTenantIsolation.schema),
          TomTenant('tiumbrella'),
          TomTenant('tinokey'),
        ],
        datasources: {'main'},
        createSchemas: true,
        registry: TomMemoryTenantRegistry(),
      );
      await TomTenancy.install(tenancy);
      for (final tenant in ['tiacme', 'tiglobex', 'tiumbrella', 'tinokey']) {
        await tenancy.migrateTenant(tenant);
      }
      keys = TomTenantKeys(
        TomTenantSigningKeyRepository(),
        compromised: compromised,
      );
      await inTenant('tiacme', () => keys.generateTenantKey(activate: true));
      await inTenant(
        'tiglobex',
        () => keys.generateTenantKey(
          algorithm: TomJwtAlgorithm.es256,
          activate: true,
        ),
      );
      issuers = newIssuers();
      TomTenantIssuers.install(issuers);
      addTearDown(() async {
        TomTenantIssuers.reset();
        TomSessionSigningKeys.current.clear();
        TomFieldEncryption.reset();
        await TomTenancy.reset();
        for (final schema in schemas) {
          await TestDatabase.dropSchema(base.datasource, schema);
        }
        root.deleteSync(recursive: true);
      });
    });

    tearDownAll(() async {
      if (reachable) await TestDatabase.reset();
    });

    test('TI-1: two tenants mint under their own issuers, audiences and keys, '
        'and the login does so', () async {
      final acme = await minted('tiacme');
      final globex = await minted('tiglobex');
      final a = jwt.JWT.decode(acme);
      final g = jwt.JWT.decode(globex);
      expect(a.issuer, 'https://id.example.test/t/acme-gmbh');
      expect(g.issuer, 'https://id.example.test/t/tiglobex');
      expect(a.audience!.first, 'api:acme-gmbh');
      expect(a.header!['alg'], 'RS256');
      expect(g.header!['alg'], 'ES256');
      expect(a.header!['kid'], isNot(g.header!['kid']));
      expect((await verified(acme))!.payload?['tenant'], 'tiacme');
      expect((await verified(globex))!.payload?['tenant'], 'tiglobex');

      final saved =
          TomAuthenticationServer.globalSettingUserAuthenticationService;
      TomAuthenticationServer.globalSettingUserAuthenticationService = _Alice();
      addTearDown(
        () => TomAuthenticationServer.globalSettingUserAuthenticationService =
            saved,
      );
      final result = await inTenant(
        'tiglobex',
        () => TomAuthenticationServer().authenticatePass1(_login()),
      );
      expect(result.error, isEmpty);
      final token = jwt.JWT.decode(result.authorizationToken);
      expect(token.issuer, 'https://id.example.test/t/tiglobex');
      expect(token.header!['kid'], g.header!['kid']);
      final principal = TomBearerAuthentication.convertTokenPayloadToPrincipal(
        (await verified(result.authorizationToken))!,
      );
      expect(principal.tenant, 'tiglobex');
    });

    test('TI-AS: the authorization server\'s discovery names each tenant\'s '
        'issuer and its own key set', () async {
      final server = TomAuthorizationServer(audit: TomMemoryOidcAuditSink());
      Future<Map<String, Object?>> discover(String segment) async {
        final response = await server.discoveryResponse(segment);
        expect(response.statusCode, 200);
        return jsonDecode(await response.readAsString())
            as Map<String, Object?>;
      }

      final acme = await discover('acme-gmbh');
      final globex = await discover('tiglobex');
      expect(acme['issuer'], 'https://id.example.test/t/acme-gmbh');
      expect(globex['issuer'], 'https://id.example.test/t/tiglobex');
      expect(
        acme['jwks_uri'],
        'https://id.example.test/t/acme-gmbh/.well-known/jwks.json',
      );
      expect(acme['id_token_signing_alg_values_supported'], ['RS256']);
      expect(globex['id_token_signing_alg_values_supported'], ['ES256']);

      // The key sets the two jwks_uri name are the tenants' own.
      final acmeKids = kidsOf(await jwksAt('acme-gmbh'));
      final globexKids = kidsOf(await jwksAt('tiglobex'));
      expect(acmeKids, isNotEmpty);
      expect(globexKids, isNotEmpty);
      expect(acmeKids.toSet().intersection(globexKids.toSet()), isEmpty);

      // A tenant's id is no segment when it has a slug; an unknown tenant
      // has no issuer.
      expect((await server.discoveryResponse('tiacme')).statusCode, 404);
      expect((await server.discoveryResponse('initech')).statusCode, 404);
    });

    test('TI-AS2: the token endpoint signs with each tenant\'s own key and '
        'verifies a token only under the issuer that signed it', () async {
      final clients = TomMemoryOidcClientRegistry();
      for (final tenant in ['tiacme', 'tiglobex']) {
        clients.register(
          TomOidcClient(
            clientId: 'svc',
            secretHash: TomOidcClient.hashSecret('svc-secret'),
            scopes: const {'api.read'},
            grantTypes: const {TomOidcGrantTypes.clientCredentials},
          ),
          tenant: tenant,
        );
      }
      final server = TomAuthorizationServer(
        clients: clients,
        scopes: const TomDefaultOidcScopePolicy(extraScopes: {'api.read'}),
        audit: TomMemoryOidcAuditSink(),
        protocolState: TomMemoryProtocolStateStore(),
      );
      final router = Router();
      server.mountRoutes(router);
      Future<String> issue(String segment) async {
        final response = await router.call(
          Request(
            'POST',
            Uri.parse('https://id.example.test/t/$segment/token'),
            body: 'grant_type=client_credentials',
            headers: {
              'content-type': 'application/x-www-form-urlencoded',
              'authorization':
                  'Basic ${base64.encode(utf8.encode('svc:svc-secret'))}',
            },
          ),
        );
        final body =
            jsonDecode(await response.readAsString()) as Map<String, Object?>;
        expect(response.statusCode, 200, reason: '$body');
        return body['access_token']! as String;
      }

      final acme = await issue('acme-gmbh');
      final globex = await issue('tiglobex');
      expect(jwt.JWT.decode(acme).header!['alg'], 'RS256');
      expect(jwt.JWT.decode(globex).header!['alg'], 'ES256');
      verifiesWith(await jwksAt('acme-gmbh'), acme);
      verifiesWith(await jwksAt('tiglobex'), globex);

      final endpoint = TomOidcTokenEndpoint(server);
      final acmeIssuer = (await server.issuers.resolve('acme-gmbh'))!;
      final globexIssuer = (await server.issuers.resolve('tiglobex'))!;
      expect((await endpoint.verify(acmeIssuer, acme))?['sub'], 'svc');
      expect(
        (await endpoint.verify(globexIssuer, globex))?['iss'],
        'https://id.example.test/t/tiglobex',
      );
      expect(await endpoint.verify(acmeIssuer, globex), isNull);
      expect(await endpoint.verify(globexIssuer, acme), isNull);
    });

    test('TI-2: each tenant\'s token verifies through its own JWKS and not '
        'through the other\'s', () async {
      final acme = await minted('tiacme');
      final globex = await minted('tiglobex');
      final acmeSet = await jwksAt('acme-gmbh');
      final globexSet = await jwksAt('tiglobex');
      verifiesWith(acmeSet, acme);
      verifiesWith(globexSet, globex);
      expect(
        kidsOf(acmeSet),
        isNot(contains(jwt.JWT.decode(globex).header!['kid'])),
      );
      expect(
        kidsOf(globexSet),
        isNot(contains(jwt.JWT.decode(acme).header!['kid'])),
      );
      for (final segment in ['tiacme', 'initech']) {
        final response = await TomTenantJwksServer.responseFor(
          issuers,
          segment,
        );
        expect(response.statusCode, 404, reason: segment);
      }
    });

    test(
      'TI-3: a token is refused under another tenant\'s issuer, with a '
      'tenant claim its issuer does not vouch for, and when tampered',
      () async {
        // globex's key, acme's issuer.
        final globexSigning = (await issuers.signingFor('tiglobex'))!;
        final forged = TomServerJwtToken(
          {'username': 'alice', 'tenant': 'tiacme'},
          audience: 'api:acme-gmbh',
          signingConfiguration: globexSigning.configuration,
        ).getJWT('https://id.example.test/t/acme-gmbh');
        expect(await verified(forged), isNull);
        // acme's issuer and key, globex in the claim.
        expect(
          await verified(await minted('tiacme', claimTenant: 'tiglobex')),
          isNull,
        );
        // acme's token presented under globex's issuer.
        final acmeSigning = (await issuers.signingFor('tiacme'))!;
        final moved = TomServerJwtToken(
          {'username': 'alice', 'tenant': 'tiglobex'},
          audience: 'api:tiglobex',
          signingConfiguration: acmeSigning.configuration,
        ).getJWT('https://id.example.test/t/tiglobex');
        expect(await verified(moved), isNull);
        // The deployment's own tokens still verify beside the tenants'.
        final deployment = TomServerJwtToken({
          'username': 'root',
        }).getJWT(TomJwtSigning.current.issuer);
        expect(await verified(deployment), isNotNull);
      },
    );

    test('TI-4: a rotation is seen without a restart; the previous key still '
        'verifies its tokens', () async {
      // Node B: a long refresh, its cache primed before the rotation.
      final nodeB = newIssuers(refreshAfter: const Duration(hours: 1));
      final before = await minted('tiacme');
      final oldKid = jwt.JWT.decode(before).header!['kid'];
      await nodeB.prepare(before);

      // The next key is published ahead of the rotation.
      final next = await inTenant('tiacme', () => keys.generateTenantKey());
      issuers.invalidate('tiacme');
      expect(kidsOf(await jwksAt('acme-gmbh')), contains(next.keyId));

      // Rotated in the store, as on another node: no invalidate here.
      await inTenant('tiacme', () => keys.rotateTenantKey());
      final nodeA = newIssuers(refreshAfter: Duration.zero);
      TomTenantIssuers.install(nodeA);
      addTearDown(() => TomTenantIssuers.install(issuers));
      final signing = (await nodeA.signingFor('tiacme'))!;
      expect(signing.configuration.keyId, next.keyId);
      final after = TomServerJwtToken(
        {'username': 'alice', 'tenant': 'tiacme'},
        audience: signing.audience,
        signingConfiguration: signing.configuration,
      ).getJWT(signing.issuer);

      // Node B does not know the new key yet; the token's kid makes it read
      // the store again.
      expect(nodeB.cachedKey('tiacme', next.keyId), isNull);
      TomTenantIssuers.install(nodeB);
      expect(await verified(after), isNotNull);
      // The retired key verifies the tokens it signed, and is published.
      expect(await verified(before), isNotNull);
      final set = await jwksAt('acme-gmbh');
      expect(kidsOf(set), containsAll([oldKid, next.keyId]));
      verifiesWith(set, before);
      verifiesWith(set, after);
    });

    test('TI-5: a retired key past its window verifies no more', () async {
      final shortWindow = TomTenantKeys(
        TomTenantSigningKeyRepository(),
        compromised: compromised,
        retiredVerificationWindow: Duration.zero,
      );
      final node = newIssuers(refreshAfter: Duration.zero, over: shortWindow);
      TomTenantIssuers.install(node);
      addTearDown(() => TomTenantIssuers.install(issuers));
      await inTenant(
        'tiumbrella',
        () => shortWindow.generateTenantKey(
          algorithm: TomJwtAlgorithm.eddsa,
          activate: true,
        ),
      );
      final signing = (await node.signingFor('tiumbrella'))!;
      final old = TomServerJwtToken(
        {'username': 'alice', 'tenant': 'tiumbrella'},
        audience: signing.audience,
        signingConfiguration: signing.configuration,
      ).getJWT(signing.issuer);
      expect(jwt.JWT.decode(old).header!['alg'], 'EdDSA');
      expect(await verified(old), isNotNull);
      await inTenant('tiumbrella', () => shortWindow.rotateTenantKey());
      expect(await verified(old), isNull);
    });

    test('TI-6: a session-only key signs and verifies, and no JWKS publishes '
        'it', () async {
      final session = TomSessionSigningKeys.current.create('recovery-1');
      final token = TomServerJwtToken(
        {'username': 'alice', 'tenant': 'tiacme'},
        audience: issuers.audienceFor('tiacme'),
        signingConfiguration: session.configuration,
      ).getJWT(issuers.issuerFor('tiacme')!);
      expect(jwt.JWT.decode(token).header!['kid'], session.keyId);
      expect(await verified(token), isNotNull);
      expect(kidsOf(await jwksAt('acme-gmbh')), isNot(contains(session.keyId)));
      expect(kidsOf(await jwksAt('tiglobex')), isNot(contains(session.keyId)));
      expect(
        kidsOf(TomJwtSigning.current.jwks ?? const {'keys': []}),
        isNot(contains(session.keyId)),
      );
      TomSessionSigningKeys.current.end('recovery-1');
      expect(await verified(token), isNull);
    });

    test(
      'TI-7: the request pipeline authenticates a tenant\'s token',
      () async {
        final token = await minted('tiglobex');
        String? seen;
        TomPrincipal? principal;
        final handler = tomDefaultAuthenticationMiddleware('issuers-test')((
          request,
        ) {
          seen = TomTenantContext.currentId;
          principal = getFromCurrentZone<TomPrincipal>();
          return Response.ok('');
        });
        final response = await handler(
          Request(
            'GET',
            Uri.parse('http://localhost/whoami'),
            headers: {'authorization': 'Bearer $token'},
          ),
        );
        expect(response.statusCode, 200);
        expect(seen, 'tiglobex');
        expect(principal?.authenticated, isTrue);
        expect(principal?.tenant, 'tiglobex');
      },
    );

    test('TI-8: a tenant without a key is issued the deployment\'s tokens, '
        'or refused', () async {
      expect(await issuers.signingFor('tinokey'), isNull);
      final strict = newIssuers(fallback: false);
      await expectLater(
        strict.signingFor('tinokey'),
        _throwsKey('tenant_keys.no_active_key'),
      );
    });

    test(
      'TI-9: a compromised key is refused for signing and verifying',
      () async {
        final token = await minted('tiglobex');
        final kid = jwt.JWT.decode(token).header!['kid'] as String;
        await compromised.mark(kid, reason: 'leaked');
        expect(await verified(token), isNull);
        await expectLater(
          issuers.signingFor('tiglobex'),
          _throwsKey('tenant_keys.compromised'),
        );
        expect(kidsOf(await jwksAt('tiglobex')), isNot(contains(kid)));
      },
    );
  }, skip: skipReason);
}
