/// The OpenID Connect authorization server sample: `TomAuthorizationServer`
/// with the reference implementation of every hook, serving two tenants with
/// their own issuers (`/t/<slug>`) and keys.
library;

import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';
import 'package:tom_core_server/tom_core_server.dart';

/// The database the sample keeps its tenants' keys and sessions in, from the
/// environment: `OIDC_DB_ENGINE` (`mariadb`, the default, or `postgresql`),
/// `OIDC_DB_HOST`, `OIDC_DB_PORT`, `OIDC_DB_USER`, `OIDC_DB_PASSWORD`,
/// `OIDC_DB_NAME`, defaulting to the services of `docker-compose.yaml`.
class OidcSampleDatabase {
  /// A database at [host]:[port].
  const OidcSampleDatabase({
    required this.engine,
    required this.host,
    required this.port,
    required this.user,
    required this.password,
    required this.name,
  });

  /// The database the environment names.
  factory OidcSampleDatabase.fromEnvironment([
    Map<String, String>? environment,
  ]) {
    final env = environment ?? Platform.environment;
    final engine = env['OIDC_DB_ENGINE'] ?? 'mariadb';
    final postgres = engine == 'postgresql';
    return OidcSampleDatabase(
      engine: engine,
      host: env['OIDC_DB_HOST'] ?? '127.0.0.1',
      port: int.parse(env['OIDC_DB_PORT'] ?? (postgres ? '5442' : '3342')),
      user: env['OIDC_DB_USER'] ?? (postgres ? 'postgres' : 'root'),
      password: env['OIDC_DB_PASSWORD'] ?? 'password',
      name: env['OIDC_DB_NAME'] ?? 'oidcapp',
    );
  }

  /// `mariadb` or `postgresql`.
  final String engine;

  /// The host.
  final String host;

  /// The port.
  final int port;

  /// The user.
  final String user;

  /// The password.
  final String password;

  /// The database name.
  final String name;

  /// The data source settings of `main`.
  Map<String, Object> get settings => {
    'type': engine,
    'host': host,
    'port': port,
    'username': user,
    'password': password,
    'databaseName': name,
    if (engine == 'postgresql') 'sslMode': 'disable',
  };

  /// The migration tree of the engine: `database_migrations/<engine>`, the
  /// framework's reference migrations in the engine's form.
  String get migrations => 'database_migrations/$engine';

  /// Whether something answers at [host]:[port].
  Future<bool> isReachable() async {
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 2),
      );
      socket.destroy();
      return true;
    } on SocketException {
      return false;
    }
  }
}

/// One tenant of the sample: its id, the slug its issuer path carries and the
/// algorithm of its signing key.
class OidcSampleTenant {
  /// A tenant.
  const OidcSampleTenant(this.id, this.slug, this.algorithm);

  /// The tenant id.
  final String id;

  /// The issuer's path segment: `/t/<slug>`.
  final String slug;

  /// The algorithm of its signing key.
  final TomJwtAlgorithm algorithm;
}

/// The sample's client secrets, users and redirect URIs.
abstract final class OidcSampleSettings {
  /// The two tenants: keys of different algorithms, so their key sets differ
  /// in kind as well as in value.
  static const tenants = [
    OidcSampleTenant('acme', 'acme-corp', TomJwtAlgorithm.rs256),
    OidcSampleTenant('globex', 'globex-inc', TomJwtAlgorithm.es256),
  ];

  /// The confidential client of every tenant (`client_secret_basic` or
  /// `client_secret_post`): the code flow, refresh, client credentials and
  /// token exchange.
  static const confidentialClient = 'web';

  /// Its secret.
  static const confidentialSecret = 'web-secret';

  /// The public client of every tenant (no secret, PKCE): the code flow and
  /// refresh.
  static const publicClient = 'spa';

  /// The test user every authorization request signs in as.
  static const user = 'alice';

  /// The claims the test user's scopes release.
  static const userClaims = <String, Object?>{
    'name': 'Alice Example',
    'given_name': 'Alice',
    'family_name': 'Example',
    'email': 'alice@example.test',
    'email_verified': true,
    'phone_number': '+49 30 1234567',
  };

  /// The sample's own callback (the end-to-end test reads the code from its
  /// redirect) and the OpenID conformance suite's callbacks.
  static const redirectUris = [
    'https://client.example.test/cb',
    'https://localhost.emobix.co.uk:8443/test/a/tom-core/callback',
    'https://www.certification.openid.net/test/a/tom-core/callback',
  ];

  /// Where an RP-initiated logout may go back to.
  static const postLogoutRedirectUris = [
    'https://client.example.test/logged-out',
    'https://localhost.emobix.co.uk:8443/test/a/tom-core/post_logout_redirect',
    'https://www.certification.openid.net/test/a/tom-core/post_logout_redirect',
  ];

  /// The sample's key-encryption key, which wraps the data key the tenants'
  /// private keys are encrypted under: 32 bytes of `OIDC_SAMPLE_KEK`
  /// (base64), else a fixed development key. A deployment uses a key of a
  /// key-management service (`tom_core_secrets_providers`).
  static List<int> keyEncryptionKey([Map<String, String>? environment]) {
    final configured = (environment ?? Platform.environment)['OIDC_SAMPLE_KEK'];
    return configured == null
        ? List<int>.generate(32, (i) => (i * 7 + 3) & 0xff)
        : base64.decode(configured);
  }
}

/// The sample's server configuration: nothing configured, so the deployment's
/// signing falls back to the machine's development key (`installJwtSigning`).
class OidcSampleConfiguration extends TomBaseServerConfiguration {
  /// The configuration.
  OidcSampleConfiguration() : super(const []);

  @override
  void setValues(Map<String, Object?> values) {}
}

/// The running sample.
class OidcServerSample {
  /// The sample over [database].
  OidcServerSample(
    this.database, {
    this.refreshReuseGrace = TomAuthorizationServer.defaultRefreshReuseGrace,
  });

  /// The database.
  final OidcSampleDatabase database;

  /// How long a reused refresh token is forgiven.
  final Duration Function(TomOidcIssuer issuer) refreshReuseGrace;

  HttpServer? _http;
  late TomAuthorizationServer _server;
  late TomTenancy _tenancy;
  late TomSessions _sessions;

  /// The base URL the server answers on.
  late String baseUrl;

  /// The authorization server.
  TomAuthorizationServer get server => _server;

  /// The sessions the test user's sign-ins open.
  TomSessions get sessions => _sessions;

  /// The issuer of [tenant] (an id of [OidcSampleSettings.tenants]).
  String issuerOf(String tenant) =>
      TomTenantIssuers.current!.issuerFor(tenant)!;

  /// Starts the sample on [host]:[port] (0: a free port), its issuers under
  /// [publicUrl] — the URL clients reach it at (default
  /// `http://<host>:<port>`, `localhost` for a wildcard host): the data source,
  /// the deployment's signing, field encryption, the tenancy with its tenants
  /// migrated, a signing key per tenant (generated once), the tenant
  /// issuers, and the authorization server with its hooks.
  Future<void> start({
    String host = '127.0.0.1',
    int port = 0,
    String? publicUrl,
  }) async {
    // A sample: the deployment's signing may fall back to the machine's
    // development key. A deployment configures its keys instead.
    TomDevMode.enabled = true;
    await TomDataSourceInfo.initializeDatasourceInfo({
      'main': database.settings,
    });
    installJwtSigning(OidcSampleConfiguration());
    await TomFieldEncryption.install(
      TomFieldKeyring(
        store: TomSqlDataKeyStore('main'),
        keys: [
          TomAesKeyEncryptionKey(
            'oidc-sample-kek',
            OidcSampleSettings.keyEncryptionKey(),
          ),
        ],
      ),
    );

    _tenancy = TomTenancy(
      types: [
        TomTenantType(
          'default',
          migrations: '${database.migrations}/tenant/default',
        ),
      ],
      tenants: [
        for (final tenant in OidcSampleSettings.tenants) TomTenant(tenant.id),
      ],
      datasources: {'main'},
      registry: TomMemoryTenantRegistry(),
    );
    await TomTenancy.install(_tenancy);
    for (final tenant in OidcSampleSettings.tenants) {
      await _tenancy.migrateTenant(tenant.id);
    }

    final keys = TomTenantKeys(
      TomTenantSigningKeyRepository(),
      compromised: TomMemoryCompromisedKeys(),
    );
    for (final tenant in OidcSampleSettings.tenants) {
      await _tenancy.runFor(tenant.id, () async {
        if ((await keys.checkTenantKey()).active == null) {
          await keys.generateTenantKey(
            algorithm: tenant.algorithm,
            activate: true,
          );
        }
      });
    }

    _http = await shelf_io.serve((request) => _delegate(request), host, port);
    final reachable = host == '0.0.0.0' || host == '::' ? 'localhost' : host;
    baseUrl = publicUrl ?? 'http://$reachable:${_http!.port}';
    TomTenantIssuers.install(
      TomTenantIssuers.template(
        keys: keys,
        issuerTemplate: '$baseUrl/t/{tenant}',
        segments: {
          for (final tenant in OidcSampleSettings.tenants)
            tenant.id: tenant.slug,
        },
        fallbackToDeployment: false,
      ),
    );
    _sessions = TomSessions(store: TomSqlSessionStore());
    _server = _authorizationServer();
    TomProtocolFeatures.install([_server]);
    final router = Router();
    TomProtocolFeatures.mountAll(router);
    _handler = router.call;
  }

  Handler? _handler;

  Future<Response> _delegate(Request request) async {
    final handler = _handler;
    if (handler == null) return Response(503);
    return handler(request);
  }

  TomAuthorizationServer _authorizationServer() {
    final clients = TomMemoryOidcClientRegistry();
    for (final tenant in OidcSampleSettings.tenants) {
      clients
        ..register(
          TomOidcClient(
            clientId: OidcSampleSettings.confidentialClient,
            secretHash: TomOidcClient.hashSecret(
              OidcSampleSettings.confidentialSecret,
            ),
            name: 'Sample web application',
            redirectUris: OidcSampleSettings.redirectUris,
            postLogoutRedirectUris: OidcSampleSettings.postLogoutRedirectUris,
            scopes: const {
              'openid',
              'profile',
              'email',
              'phone',
              'offline_access',
              'api.read',
            },
            grantTypes: const {
              TomOidcGrantTypes.authorizationCode,
              TomOidcGrantTypes.refreshToken,
              TomOidcGrantTypes.clientCredentials,
              TomOidcGrantTypes.tokenExchange,
            },
          ),
          tenant: tenant.id,
        )
        ..register(
          TomOidcClient(
            clientId: OidcSampleSettings.publicClient,
            authMethod: TomOidcClientAuthMethod.none,
            name: 'Sample single-page application',
            redirectUris: OidcSampleSettings.redirectUris,
            postLogoutRedirectUris: OidcSampleSettings.postLogoutRedirectUris,
            scopes: const {'openid', 'profile', 'email', 'offline_access'},
            grantTypes: const {
              TomOidcGrantTypes.authorizationCode,
              TomOidcGrantTypes.refreshToken,
            },
          ),
          tenant: tenant.id,
        );
    }
    return TomAuthorizationServer(
      clients: clients,
      userAuthentication: TomCallbackOidcUserAuthentication(_signIn),
      claims: TomMapOidcClaimsProvider(const {
        OidcSampleSettings.user: OidcSampleSettings.userClaims,
      }),
      scopes: const TomDefaultOidcScopePolicy(extraScopes: {'api.read'}),
      grants: TomDefaultOidcGrantPolicy(
        exchangeAllowed: (issuer, client, exchange) async =>
            exchange.actor == OidcSampleSettings.confidentialClient,
      ),
      consentPrompt: const TomAutoOidcConsentPrompt(),
      protocolState: TomSqlProtocolStateStore('main'),
      sessions: _sessions,
      refreshReuseGrace: refreshReuseGrace,
    );
  }

  /// The test user signs in at every authorization request: a session of
  /// its own in the request's tenant, password and one-time password.
  Future<TomOidcInteraction> _signIn(
    TomOidcAuthenticationRequest request,
  ) async {
    final tenant = request.issuer.tenant!;
    final opened = await _tenancy.runFor(
      tenant,
      () => _sessions.open(
        username: OidcSampleSettings.user,
        methods: const [TomAmr.password, TomAmr.oneTimePassword],
      ),
    );
    return TomOidcSignedIn(
      TomOidcAuthenticatedUser(
        subject: OidcSampleSettings.user,
        authTime: opened.session.authTime,
        amr: const [TomAmr.password, TomAmr.oneTimePassword],
        acr: opened.session.acr,
        sessionId: opened.session.id,
      ),
    );
  }

  /// Stops the server and forgets what the start installed.
  Future<void> stop() async {
    await _http?.close(force: true);
    _http = null;
    _handler = null;
    TomProtocolFeatures.reset();
    TomTenantIssuers.reset();
    TomFieldEncryption.reset();
    await TomTenancy.reset();
  }
}
