/// The SCIM 2.0 HTTP endpoints under `/scim/v2/`, and the configuration that
/// enables them.
///
/// ## Enabling SCIM
///
/// Nothing is served until a deployment installs a [TomScimProvisioning] at
/// start-up — before that every SCIM path answers `404`:
///
/// ```dart
/// TomScimProvisioning.install(
///   TomScimProvisioning.fromConfiguration(
///     TomScimService(TomSqlScimStore.named('main')),
///   ),
/// );
/// ```
///
/// ```yaml
/// scim:
///   bearerTokens:
///     - ${SCIM_TOKEN_ENTRA}     # one per identity provider; several during a rotation
///   baseUrl: https://app.example.com/scim/v2   # behind a proxy; optional
/// ```
///
/// ## One tenant's identity provider per tenant
///
/// In a multi-tenant deployment each tenant's identity provider gets secrets
/// of its own, and a request is admitted only by a secret of the tenant it
/// resolves to (host, path or header; see the tenancy guide). A deployment's
/// own `bearerTokens` admit only requests outside every tenant, so no single
/// secret writes into every tenant:
///
/// ```yaml
/// scim:
///   tenants:
///     acme:
///       bearerTokens: [${SCIM_TOKEN_ACME}]
///     globex:
///       bearerTokens: [${SCIM_TOKEN_GLOBEX}]
/// ```
///
/// The resources follow the tenant too: a [TomSqlScimStore.named] store is
/// routed per tenant, a [TomMemoryScimStore] partitioned by it.
///
/// ## How the identity provider authenticates
///
/// With a bearer secret: the identity provider is configured with the tenant
/// URL (`https://<host>/scim/v2`) and a secret token, and sends
/// `Authorization: Bearer <secret>` on every request. The secret is compared
/// in constant time against the configured ones, which are held only as
/// SHA-256 digests. Installing claims the `/scim/v2/` paths in
/// `TomEndpointCredentials`, so the framework's bearer middleware leaves the
/// header to these endpoints instead of refusing it as a token of its own.
///
/// With a service account's OAuth access token: a service account of the
/// tenant obtains a token with the client-credentials grant and sends it as
/// the bearer. A [TomScimServiceAccountAuthenticator] verifies it as every
/// token of this server and admits the service account when it holds the
/// provisioning right; the secrets keep working beside it:
///
/// ```yaml
/// scim:
///   serviceAccountRole: uam.provisioning   # the role a service account needs
/// ```
///
/// The admitted caller is the request's [TomScimActor]; a service account's
/// principal is the zone's `TomPrincipal` for the rest of the request, so
/// rights checks and the audit trail see the service account. A service
/// account without the right is answered `403` (`scim.forbidden`).
///
/// ## Versions
///
/// A resource is answered with an `ETag` header (`W/"<version>"`, its
/// `meta.version`); a PUT, PATCH or DELETE carrying `If-Match` is refused
/// `412` when the resource moved on (see `TomScimService`).
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../configuration/base_server_configuration.dart';
import '../endpoints/endpoint_annotation.dart';
import '../server/server.dart';
import 'scim_auth.dart';
import 'scim_resource.dart';
import 'scim_service.dart';

/// The installed SCIM service and the secrets that may call it.
class TomScimProvisioning {
  /// Creates the configuration: [service] answers, and a caller presenting
  /// one of [bearerTokens] is admitted outside every tenant, one presenting a
  /// tenant's [tenantBearerTokens] inside that tenant. [authenticators] are
  /// tried after the secrets — a [TomScimServiceAccountAuthenticator] admits a
  /// service account's OAuth token.
  ///
  /// [baseUrl] is the address resources are published under
  /// (`meta.location`); by default, the address the request arrived at.
  TomScimProvisioning({
    required this.service,
    List<String> bearerTokens = const [],
    Map<String, List<String>> tenantBearerTokens = const {},
    List<TomScimAuthenticator> authenticators = const [],
    this.baseUrl,
  }) : _secrets = TomScimSecretAuthenticator(
         bearerTokens: bearerTokens,
         tenantBearerTokens: tenantBearerTokens,
       ),
       _authenticators = List.unmodifiable(authenticators) {
    if (_secrets.isEmpty && _authenticators.isEmpty) {
      throw TomScimException(
        'scim.not_enabled',
        'SCIM provisioning needs at least one bearer token or authenticator.',
        status: 404,
      );
    }
  }

  /// The configuration path of the SCIM settings.
  static const String configurationKey = 'scim';

  /// The path every SCIM endpoint lives under.
  static const String pathPrefix = '/scim/v2/';

  /// The SCIM service.
  final TomScimService service;

  /// The published base address, or `null` for the request's own.
  final String? baseUrl;

  final TomScimSecretAuthenticator _secrets;

  final List<TomScimAuthenticator> _authenticators;

  /// Every authenticator, the secrets first.
  List<TomScimAuthenticator> get authenticators => [
    if (!_secrets.isEmpty) _secrets,
    ..._authenticators,
  ];

  /// The tenants that have secrets of their own.
  Set<String> get tenants => _secrets.tenants;

  static TomScimProvisioning? _installed;

  /// The installed configuration, or `null` when SCIM is not enabled.
  static TomScimProvisioning? get current => _installed;

  /// Enables SCIM with [provisioning].
  static void install(TomScimProvisioning provisioning) {
    _installed = provisioning;
    TomEndpointCredentials.claim(pathPrefix);
  }

  /// Disables SCIM.
  static void reset() {
    _installed = null;
    TomEndpointCredentials.release(pathPrefix);
  }

  /// Reads `scim.bearerTokens` (a list, or one string), each tenant's
  /// `scim.tenants.<id>.bearerTokens`, `scim.serviceAccountRole` (a service
  /// account holding that role is admitted by its OAuth token) and
  /// `scim.baseUrl` from the configuration tree.
  ///
  /// Throws `scim.not_enabled` when nobody is admitted: an endpoint that
  /// admits nobody is a configuration mistake worth stopping the start for.
  factory TomScimProvisioning.fromConfiguration(
    TomScimService service, [
    TomServerConfigResourceProvider? config,
  ]) {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    List<String> tokensOf(Object? raw) => raw is List
        ? [for (final token in raw) '$token']
        : raw == null
        ? const <String>[]
        : ['$raw'];
    final tokens = tokensOf(
      provider.exists('$configurationKey.bearerTokens')
          ? provider.get('$configurationKey.bearerTokens')
          : null,
    );
    final tenantsRaw = provider.exists('$configurationKey.tenants')
        ? provider.get('$configurationKey.tenants')
        : null;
    final tenantTokens = <String, List<String>>{
      if (tenantsRaw is Map)
        for (final entry in tenantsRaw.entries)
          '${entry.key}': tokensOf(
            entry.value is Map ? (entry.value as Map)['bearerTokens'] : null,
          ),
    };
    final baseUrl = provider.exists('$configurationKey.baseUrl')
        ? '${provider.get('$configurationKey.baseUrl')}'
        : null;
    final role = provider.exists('$configurationKey.serviceAccountRole')
        ? '${provider.get('$configurationKey.serviceAccountRole')}'
        : null;
    return TomScimProvisioning(
      service: service,
      bearerTokens: tokens,
      tenantBearerTokens: tenantTokens,
      authenticators: [
        if (role != null && role.isNotEmpty)
          TomScimServiceAccountAuthenticator.withRole(role),
      ],
      baseUrl: baseUrl,
    );
  }

  /// Throws `scim.unauthorized` unless the `Authorization` header [header]
  /// carries a configured secret.
  void requireAuthorized(String? header) {
    if (authorizes(header)) return;
    throw _unauthorized();
  }

  /// Whether the `Authorization` header [header] carries a secret of the
  /// tenant in context — or, outside every tenant, of the deployment.
  bool authorizes(String? header) => _secrets.admits(header);

  /// The actor [header] admits: the first authenticator that admits it, the
  /// secrets first. Throws `scim.unauthorized` when none does, and
  /// `scim.forbidden` for a service account without the right.
  Future<TomScimActor> authenticate(String? header) async {
    for (final authenticator in authenticators) {
      final actor = await authenticator.authenticate(header);
      if (actor != null) return actor;
    }
    throw _unauthorized();
  }

  static TomScimException _unauthorized() => TomScimException(
    'scim.unauthorized',
    'The request does not carry a SCIM bearer token of this server.',
    status: 401,
  );
}

/// The SCIM 2.0 endpoints (RFC 7644).
///
/// Public to the framework — the identity provider holds no token of this
/// deployment — and authenticated by [TomScimServer] against the installed
/// [TomScimProvisioning].
@tomReflector
@tomService
abstract class TomScimApi {
  /// `GET /scim/v2/ServiceProviderConfig`.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: "/scim/v2/ServiceProviderConfig",
  )
  Future<Response> serviceProviderConfig(Request request);

  /// `GET /scim/v2/ResourceTypes`.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/scim/v2/ResourceTypes")
  Future<Response> resourceTypes(Request request);

  /// `GET /scim/v2/ResourceTypes/<name>`.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: "/scim/v2/ResourceTypes/<name>",
  )
  Future<Response> resourceType(Request request, String name);

  /// `GET /scim/v2/Schemas`.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/scim/v2/Schemas")
  Future<Response> schemas(Request request);

  /// `GET /scim/v2/Schemas/<schemaId>`.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/scim/v2/Schemas/<schemaId>")
  Future<Response> schema(Request request, String schemaId);

  /// `GET /scim/v2/Users` — query.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/scim/v2/Users")
  Future<Response> listUsers(Request request);

  /// `POST /scim/v2/Users` — create.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.post], uri: "/scim/v2/Users")
  Future<Response> createUser(Request request);

  /// `GET /scim/v2/Users/<id>`.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/scim/v2/Users/<id>")
  Future<Response> getUser(Request request, String id);

  /// `PUT /scim/v2/Users/<id>` — replace.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.put], uri: "/scim/v2/Users/<id>")
  Future<Response> replaceUser(Request request, String id);

  /// `PATCH /scim/v2/Users/<id>`.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.patch], uri: "/scim/v2/Users/<id>")
  Future<Response> patchUser(Request request, String id);

  /// `DELETE /scim/v2/Users/<id>`.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.delete], uri: "/scim/v2/Users/<id>")
  Future<Response> deleteUser(Request request, String id);

  /// `GET /scim/v2/Groups` — query.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/scim/v2/Groups")
  Future<Response> listGroups(Request request);

  /// `POST /scim/v2/Groups` — create.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.post], uri: "/scim/v2/Groups")
  Future<Response> createGroup(Request request);

  /// `GET /scim/v2/Groups/<id>`.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.get], uri: "/scim/v2/Groups/<id>")
  Future<Response> getGroup(Request request, String id);

  /// `PUT /scim/v2/Groups/<id>` — replace.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.put], uri: "/scim/v2/Groups/<id>")
  Future<Response> replaceGroup(Request request, String id);

  /// `PATCH /scim/v2/Groups/<id>`.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.patch], uri: "/scim/v2/Groups/<id>")
  Future<Response> patchGroup(Request request, String id);

  /// `DELETE /scim/v2/Groups/<id>`.
  @TomPublicAccess()
  @TomEndpoint(methods: [TomHttpMethod.delete], uri: "/scim/v2/Groups/<id>")
  Future<Response> deleteGroup(Request request, String id);
}

/// The default [TomScimApi]: authenticates the caller and answers from the
/// installed [TomScimService], in `application/scim+json`.
@tomReflector
@tomComponent
class TomScimServer implements TomScimApi {
  /// Creates the endpoint implementation.
  const TomScimServer();

  /// The SCIM media type.
  static const String mediaType = 'application/scim+json';

  @override
  Future<Response> serviceProviderConfig(Request request) =>
      _serve(request, (s, base) async => s.serviceProviderConfig(base));

  @override
  Future<Response> resourceTypes(Request request) =>
      _serve(request, (s, base) async => _listOf(s.resourceTypes(base)));

  @override
  Future<Response> resourceType(Request request, String name) =>
      _serve(request, (s, base) async {
        for (final type in TomScimResourceType.values) {
          if (type.resourceName == name) return s.resourceType(type, base);
        }
        throw _notFound('resource type', name);
      });

  @override
  Future<Response> schemas(Request request) =>
      _serve(request, (s, base) async => _listOf(s.schemas(base)));

  @override
  Future<Response> schema(Request request, String schemaId) =>
      _serve(request, (s, base) async {
        for (final schema in s.schemas(base)) {
          if (schema['id'] == schemaId) return schema;
        }
        throw _notFound('schema', schemaId);
      });

  @override
  Future<Response> listUsers(Request request) =>
      _list(request, TomScimResourceType.user);

  @override
  Future<Response> createUser(Request request) =>
      _create(request, TomScimResourceType.user);

  @override
  Future<Response> getUser(Request request, String id) =>
      _get(request, TomScimResourceType.user, id);

  @override
  Future<Response> replaceUser(Request request, String id) =>
      _replace(request, TomScimResourceType.user, id);

  @override
  Future<Response> patchUser(Request request, String id) =>
      _patch(request, TomScimResourceType.user, id);

  @override
  Future<Response> deleteUser(Request request, String id) =>
      _delete(request, TomScimResourceType.user, id);

  @override
  Future<Response> listGroups(Request request) =>
      _list(request, TomScimResourceType.group);

  @override
  Future<Response> createGroup(Request request) =>
      _create(request, TomScimResourceType.group);

  @override
  Future<Response> getGroup(Request request, String id) =>
      _get(request, TomScimResourceType.group, id);

  @override
  Future<Response> replaceGroup(Request request, String id) =>
      _replace(request, TomScimResourceType.group, id);

  @override
  Future<Response> patchGroup(Request request, String id) =>
      _patch(request, TomScimResourceType.group, id);

  @override
  Future<Response> deleteGroup(Request request, String id) =>
      _delete(request, TomScimResourceType.group, id);

  Future<Response> _list(Request request, TomScimResourceType type) =>
      _serve(request, (s, base) {
        final query = request.requestedUri.queryParameters;
        return s.list(
          type,
          base,
          filter: query['filter'],
          startIndex: int.tryParse(query['startIndex'] ?? ''),
          count: int.tryParse(query['count'] ?? ''),
          attributes: query['attributes'],
          excludedAttributes: query['excludedAttributes'],
        );
      });

  Future<Response> _get(Request request, TomScimResourceType type, String id) =>
      _serve(request, (s, base) {
        final query = request.requestedUri.queryParameters;
        return s.get(
          type,
          id,
          base,
          attributes: query['attributes'],
          excludedAttributes: query['excludedAttributes'],
        );
      });

  Future<Response> _create(Request request, TomScimResourceType type) => _serve(
    request,
    (s, base) async => s.create(type, await _body(request), base),
    status: 201,
  );

  Future<Response> _replace(
    Request request,
    TomScimResourceType type,
    String id,
  ) => _serve(
    request,
    (s, base) async => s.replace(
      type,
      id,
      await _body(request),
      base,
      ifMatch: request.headers['if-match'],
    ),
  );

  Future<Response> _patch(
    Request request,
    TomScimResourceType type,
    String id,
  ) => _serve(
    request,
    (s, base) async => s.patch(
      type,
      id,
      await _body(request),
      base,
      ifMatch: request.headers['if-match'],
    ),
  );

  Future<Response> _delete(
    Request request,
    TomScimResourceType type,
    String id,
  ) => _serve(request, (s, base) async {
    await s.delete(type, id, ifMatch: request.headers['if-match']);
    return null;
  }, status: 204);

  /// Authenticates [request], runs [action], and renders its result — or the
  /// SCIM error it raised.
  static Future<Response> _serve(
    Request request,
    Future<Object?> Function(TomScimService service, String base) action, {
    int status = 200,
  }) async {
    final provisioning = TomScimProvisioning.current;
    if (provisioning == null) {
      return _error(
        TomScimException(
          'scim.not_enabled',
          'SCIM provisioning is not enabled on this server.',
          status: 404,
        ),
      );
    }
    final TomScimActor actor;
    try {
      actor = await provisioning.authenticate(request.headers['authorization']);
    } on TomScimException catch (refused) {
      return _error(
        refused,
        headers: refused.status == 401
            ? const {'WWW-Authenticate': 'Bearer realm="scim"'}
            : const {},
      );
    }
    final base =
        provisioning.baseUrl ?? '${request.requestedUri.origin}/scim/v2';
    try {
      final result = await actor.run(() => action(provisioning.service, base));
      if (result == null) return Response(status);
      final meta = result is Map ? result['meta'] : null;
      return Response(
        status,
        body: jsonEncode(result),
        headers: {
          TomHeader.contentType: mediaType,
          if (status == 201 && meta is Map && meta['location'] != null)
            TomHeader.location: '${meta['location']}',
          if (meta is Map && meta['version'] != null)
            'ETag': '${meta['version']}',
        },
      );
    } on TomScimException catch (error) {
      return _error(error);
    }
  }

  static Future<Object?> _body(Request request) async {
    final text = await request.readAsString();
    try {
      return jsonDecode(text);
    } on FormatException {
      throw TomScimException(
        'scim.invalid_syntax',
        'The request body is not JSON.',
        status: 400,
        scimType: 'invalidSyntax',
      );
    }
  }

  static Map<String, Object?> _listOf(List<Map<String, Object?>> resources) => {
    'schemas': [TomScimSchemas.listResponse],
    'totalResults': resources.length,
    'startIndex': 1,
    'itemsPerPage': resources.length,
    'Resources': resources,
  };

  static TomScimException _notFound(String what, String name) =>
      TomScimException(
        'scim.not_found',
        'No $what is named "$name".',
        status: 404,
      );

  static Response _error(
    TomScimException error, {
    Map<String, String> headers = const {},
  }) => Response(
    error.status,
    body: jsonEncode(error.toJson()),
    headers: {TomHeader.contentType: mediaType, ...headers},
  );
}
