/// HTTP endpoint and API definition module.
///
/// This library provides classes for defining and managing remote API endpoints
/// in a structured, type-safe manner. It supports:
///
/// - API registration and lookup via [TomRemoteApis]
/// - API definition with endpoints via [TomApi]
/// - Endpoint configuration including HTTP methods, MIME types, and headers via [TomApiEndpoint]
///
/// ## Example
///
/// ```dart
/// final api = TomApi(
///   id: 'userApi',
///   name: 'User API',
///   uri: '/api/v1/users',
///   endpoints: [
///     TomApiEndpoint<UserResponse, UserRequest>(
///       id: 'createUser',
///       uri: '/create',
///       method: TomHttpMethod.post,
///     ),
///   ],
/// );
/// TomRemoteApis.registerApi(api);
/// ```
library;

import 'dart:convert';

import '../little_things/exception_base.dart';
import '../security/access_controls.dart';
import 'httpmethods.dart';
import 'mimetypes.dart';

// =============================================================================
// EXCEPTIONS
// =============================================================================

/// Exception thrown when an endpoint-related error occurs.
///
/// This includes errors such as:
/// - API not found
/// - Endpoint not found within an API
/// - API not set for an endpoint
class TomEndpointException extends TomException {
  TomEndpointException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.stack,
    super.rootException,
    super.autoLog,
    super.uuid,
    super.serverCallError,
  });
}

// =============================================================================
// CONTENT DISPOSITION
// =============================================================================

/// Constants for HTTP Content-Disposition header values.
///
/// Used to specify how content should be handled by the client,
/// particularly for file downloads.
class TomContentDisposition {
  /// Indicates that the content should be downloaded as an attachment.
  static const String attachment = "attachment";
}

// =============================================================================
// REMOTE APIS REGISTRY
// =============================================================================

/// A singleton registry for managing remote API definitions.
///
/// Provides centralized storage and retrieval of [TomApi] instances
/// throughout the application.
///
/// ## Usage
///
/// ```dart
/// // Register an API
/// TomRemoteApis.registerApi(myApi);
///
/// // Retrieve by ID
/// final api = TomRemoteApis.getApiById('myApi');
///
/// // Or use the global accessor
/// final api = tomRemoteApis['myApi'];
/// ```
class TomRemoteApis {
  /// The singleton instance of the API registry.
  static final TomRemoteApis current = TomRemoteApis();

  /// Map of registered APIs, keyed by their unique ID.
  final Map<String, TomApi> apis = {};

  /// Creates a new empty API registry.
  TomRemoteApis();

  /// Registers an API with the global registry.
  ///
  /// The API will be stored using its [TomApi.id] as the key.
  static void registerApi(TomApi api) {
    current.apis[api.id] = api;
  }

  /// Retrieves an API by its unique identifier.
  ///
  /// Throws if the API is not found.
  static TomApi getApiById(String id) {
    return current.apis[id]!;
  }

  /// Gets an API by ID using bracket notation.
  ///
  /// Throws [TomEndpointException] if the API is not found.
  TomApi operator [](String apiId) {
    if (!apis.containsKey(apiId)) {
      throw TomEndpointException(
        "apis.api.not_found",
        "API with id '$apiId' not found.",
      );
    }
    return apis[apiId]!;
  }

  /// Registers an API using bracket notation.
  void operator []=(String apiId, TomApi api) {
    apis[apiId] = api;
  }

  /// Registers an API with this registry.
  void register(TomApi api) {
    apis[api.id] = api;
  }
}

/// Global accessor for the [TomRemoteApis] singleton.
TomRemoteApis get tomRemoteApis => TomRemoteApis.current;

// =============================================================================
// API DEFINITION
// =============================================================================

/// Represents a remote API with a collection of endpoints.
///
/// An API groups related endpoints under a common base URI and can define
/// shared settings like encoding and status code response types.
///
/// ## Example
///
/// ```dart
/// final userApi = TomApi(
///   id: 'users',
///   name: 'User Management API',
///   description: 'Handles user CRUD operations',
///   uri: '/api/v1/users',
///   endpoints: [
///     TomApiEndpoint<User, CreateUserRequest>(
///       id: 'create',
///       uri: '/create',
///       method: TomHttpMethod.post,
///     ),
///   ],
/// );
/// ```
class TomApi {
  /// Unique identifier for this API.
  final String id;

  /// Human-readable name for this API.
  final String? name;

  /// Description of what this API does.
  final String? description;

  /// Base URI path for all endpoints in this API.
  final String? uri;

  /// The major version of this API, or `null` for an unversioned one.
  ///
  /// A versioned API is served under a `/v<version>` path segment ahead of
  /// [uri] — see [path] — so two versions of one API are two APIs, mounted side
  /// by side, each with its own endpoints. A path segment rather than a header
  /// or a media type, because it is what a log line, a cache key and an
  /// OpenAPI document all show.
  final int? version;

  /// The path every endpoint of this API is served under: `/v<version>` when
  /// the API is versioned, then [uri].
  String get path => '${version == null ? '' : '/v$version'}${uri ?? ''}';

  /// Default encoding for request bodies.
  final Encoding? requestEncoding;

  /// Default encoding for response bodies.
  final Encoding? responseEncoding;

  /// Maps HTTP status codes to response types for error handling.
  final Map<int, Type>? statusCodeResponseTypes;

  /// Map of endpoints, keyed by their unique ID.
  final Map<String, TomApiEndpoint> endpoints = {};

  /// Creates a new API with the given endpoints.
  ///
  /// All endpoints are automatically linked to this API.
  TomApi({
    required this.id,
    this.name,
    this.description,
    this.uri,
    this.version,
    required List<TomApiEndpoint> endpoints,
    this.requestEncoding,
    this.responseEncoding,
    this.statusCodeResponseTypes,
  }) {
    if (version != null && version! < 1) {
      throw TomEndpointException(
        'apis.version.invalid',
        "API '$id' declares version $version; a version is 1 or higher.",
      );
    }
    for (var endpoint in endpoints) {
      this.endpoints[endpoint.id] = endpoint;
      endpoint._api = this;
    }
  }

  /// Gets an endpoint by ID using bracket notation.
  ///
  /// Throws [TomEndpointException] if the endpoint is not found.
  TomApiEndpoint operator [](String endpointId) {
    TomApiEndpoint? endpoint = endpoints[endpointId];
    if (endpoint == null) {
      throw TomEndpointException(
        "apis.endpoint.not_found",
        "Endpoint with id '$endpointId' not found in API '$id'.",
      );
    }
    return endpoints[endpointId]!;
  }

  /// Registers an endpoint using bracket notation.
  void operator []=(String endpointId, TomApiEndpoint endpoint) {
    endpoints[endpointId] = endpoint;
    endpoint._api = this;
  }
}

// =============================================================================
// ENDPOINT DEFINITION
// =============================================================================

/// Represents a single API endpoint with type-safe request/response handling.
///
/// Generic parameters:
/// - [ReturnType]: The expected response type from the server
/// - [RequestType]: The request body type to send to the server
///
/// ## Example
///
/// ```dart
/// final createUserEndpoint = TomApiEndpoint<UserResponse, CreateUserRequest>(
///   id: 'createUser',
///   uri: '/create',
///   method: TomHttpMethod.post,
///   consumes: TomMimeType.json,
///   produces: TomMimeType.json,
///   description: 'Creates a new user account',
/// );
/// ```
class TomApiEndpoint<ReturnType, RequestType> {
  /// Reference to the parent API (set when endpoint is added to an API).
  TomApi? _api;

  /// Unique identifier for this endpoint within its parent API.
  final String id;

  /// Relative URI path for this endpoint (appended to API's base URI).
  final String? uri;

  /// Human-readable description of what this endpoint does.
  final String? description;

  /// List of allowed HTTP methods (for multi-method endpoints).
  final List<TomHttpMethod>? methods;

  /// Primary HTTP method for this endpoint.
  final TomHttpMethod method;

  /// MIME type that this endpoint accepts for request bodies.
  final TomMimeType consumes;

  /// MIME type that this endpoint produces in responses.
  final TomMimeType produces;

  /// Content-Disposition header value (e.g., for file downloads).
  final String? contentDisposition;

  /// Types that can be used as request bodies.
  late final List<Type> requestTypes;

  /// The response type for successful requests.
  late Type responseType = ReturnType;

  /// Field names for form-encoded requests.
  final List<String> formFields;

  /// Headers to include in responses (server-side).
  final Map<String, String> responseHeaders;

  /// Headers to include in requests (client-side).
  final Map<String, String> requestHeaders;

  /// Whether to automatically follow HTTP redirects.
  final bool followRedirects;

  /// Maximum number of redirects to follow.
  final int? maxRedirects;

  /// Whether to use persistent HTTP connections.
  final bool? persistentConnection;

  /// How long a client call to this endpoint may take before it gives up, or
  /// `null` to wait indefinitely.
  ///
  /// Declared per endpoint rather than per API because the right deadline is a
  /// property of the work behind the URL, not of the service as a whole: a
  /// report that legitimately takes a minute sits in the same API as a lookup
  /// that should answer in under a second, and one shared value would have to
  /// be the larger of the two — which is the same as having none.
  final Duration? timeout;

  /// Whether to include Bearer token in Authorization header.
  final bool includeBearerAuthentication;

  /// Encoding for request bodies (overrides API-level setting).
  final Encoding? requestEncoding;

  /// Encoding for response bodies (overrides API-level setting).
  final Encoding? responseEncoding;

  /// Maps HTTP status codes to response types for error handling.
  final Map<int, Type>? statusCodeResponseTypes;

  /// Binds URL parameters — path captures *and* query-string parameters — to
  /// typed request-DTO fields.
  ///
  /// Keys are the parameter names as they appear on the URL: a route-capture
  /// name from [uri] (e.g. `id` in `/items/{id}`), or a query-string parameter
  /// name (e.g. `error_description` in `?error_description=…`). Values are the
  /// request-DTO field names the value is injected under before the DTO is
  /// instantiated. When the URL name and the field name are identical, the entry
  /// is `{'id': 'id'}`; a differently named field is `{'id': 'itemId'}`, which is
  /// also how a provider's snake_cased spelling is translated into a Dart name.
  ///
  /// The two kinds bind under different rules, deliberately:
  ///
  /// * **Path captures** not listed are still injected under their own capture
  ///   name (identity), so an empty map means every path parameter binds by its
  ///   own name. A capture is part of the route, and the route is part of this
  ///   endpoint's own declaration.
  /// * **Query parameters** bind *only* when named here — there is no identity
  ///   fallback. A query string is whatever a caller chose to append, so an
  ///   identity fallback would let any caller write any field of the request DTO.
  ///   Naming them makes query binding opt-in per endpoint and per parameter.
  ///
  /// A path capture wins over a query parameter mapped to the same field — the
  /// route is the stronger statement. The rule is about the **field**, not the
  /// URL name that spells it: when two keys map to one field and the first is a
  /// capture, the second is not also emitted as a query parameter. The server
  /// gets this structurally (it folds query values into the request DTO first
  /// and lets the path overwrite them under the same field name);
  /// [TomApiEndpoint.resolveUri] applies the same rule when building the URL.
  ///
  /// A path capture wins over a **body** field of the same name too, by the
  /// same mechanism — the server folds the JSON body in first and lets the URL
  /// overwrite it. Do not rely on that. Precedence is the answer to a question
  /// a contract should not be asking: a request that states its subject twice
  /// can state it two different ways, and a caller that reads the body as
  /// authoritative is wrong without ever being told. Declare a capture for a
  /// field the request DTO *does not otherwise carry* — or, when the DTO must
  /// carry it, declare no capture and let the body be the single statement.
  /// The `tomUserPreferencesApi` write endpoint is the worked example: it takes
  /// a key, its request has a `key` field, so its URI is the bare collection.
  final Map<String, String> urlParameterMapping;

  /// The access policy this endpoint is served under, **declared here on the
  /// contract** (G-API-3). The server pipeline extracts it when the endpoint's
  /// implementation handler carries no local `TomAccessControl` annotation of
  /// its own; a handler annotation, when present, overrides this declaration.
  ///
  /// `null` means the endpoint declares no contract-side policy, so the server
  /// falls back to its global protection default (or a handler annotation). Any
  /// `TomAccessControl` (`TomPublicAccess`, `TomAuthenticatedAccess`,
  /// `TomRoleAccess`, …) is a valid value; the constants are usually `const`, so
  /// one shared policy can be referenced by many endpoints without re-stating it.
  final TomAccessControl? access;

  /// The operation's other bindings: the same operation served again under
  /// another method and path, with a protocol's response conventions
  /// ([TomApiBinding]). Empty for an operation served by its contract alone.
  ///
  /// A binding is a second route to the **same** handler, never a second
  /// handler: what the operation checks and does — its access policy, its
  /// transaction, its audit, its rate limits — is the operation's, whichever
  /// route reached it. A client of the contract never uses a binding; it is
  /// for callers that speak the protocol's shape.
  final List<TomApiBinding> bindings;

  /// Creates a new API endpoint with the specified configuration.
  TomApiEndpoint({
    required this.id,
    this.uri,
    this.description,
    this.methods,
    required this.method,
    this.consumes = TomMimeType.json,
    this.produces = TomMimeType.json,
    this.contentDisposition,
    this.formFields = const [],
    this.responseHeaders = const {},
    this.requestHeaders = const {},
    List<Type>? requestTypes,
    this.followRedirects = false,
    this.persistentConnection,
    this.includeBearerAuthentication = true,
    this.maxRedirects,
    this.timeout,
    this.requestEncoding,
    this.responseEncoding,
    this.statusCodeResponseTypes,
    this.urlParameterMapping = const {},
    this.access,
    this.bindings = const [],
  }) {
    this.requestTypes = requestTypes ?? [RequestType];
    for (final binding in bindings) {
      if (binding._endpoint != null) {
        throw TomEndpointException(
          'apis.binding.already_bound',
          'Binding ${binding.method.name} ${binding.uri} is already a '
              'binding of endpoint ${binding._endpoint!.id}; endpoint $id '
              'needs one of its own.',
          parameters: {'binding': binding.uri, 'endpoint': id},
        );
      }
      binding._endpoint = this;
    }
    if (ReturnType == dynamic) {
      responseType = Map<String, Object?>;
    }
  }

  /// Builds the URL that addresses this endpoint on the server rooted at
  /// [baseUri], substituting [parameters] into the declaration.
  ///
  /// This is the **client-side inverse** of the server pipeline's URL-parameter
  /// binding. The server folds a request's path captures and its named query
  /// parameters *into* a typed request DTO; this builds the URL those values
  /// travelled on, from the same [uri] template and the same
  /// [urlParameterMapping]. Keeping both directions derived from one declaration
  /// is the whole point: a client that spelled the path itself would agree with
  /// the route only by inspection, and would keep agreeing only by luck.
  ///
  /// [parameters] is keyed by **request-DTO field name** — the *values* of
  /// [urlParameterMapping] — because a client holds a DTO, not a URL. The two
  /// kinds of parameter then bind under the rules the mapping documents:
  ///
  /// * **Path captures** (`{name}` in [uri], one per path segment) take
  ///   `parameters[urlParameterMapping[name] ?? name]`, so an unmapped capture
  ///   binds by its own name. A capture with no value is an error, not an empty
  ///   segment: the URL would address a different route.
  /// * **Query parameters** are the mapping entries whose field the path did
  ///   *not* already carry. Each is appended when [parameters] holds a
  ///   non-`null` value for its field, and omitted otherwise — an optional query
  ///   parameter is ordinary, whereas a missing path capture is a broken
  ///   address. Skipping by field rather than by URL name is what keeps
  ///   capture-wins true when two keys map to one field: the value goes in the
  ///   path once instead of the path and the query both.
  ///
  /// Values are converted with `toString()` and escaped per path segment, so a
  /// key containing `/` or `?` addresses one segment rather than smuggling a
  /// path or a query string past the route.
  ///
  /// ```dart
  /// final read = tomUserPreferencesApi[tomUserPreferencesReadEndpointId];
  /// read.resolveUri(
  ///   Uri.parse('https://api.example.com'),
  ///   parameters: {'key': TomUserPreferenceKeys.theme},
  /// ); // https://api.example.com/preferences/tom.theme
  /// ```
  ///
  /// Throws [TomEndpointException] when the endpoint has no parent API, or when
  /// a path capture has no answering parameter.
  Uri resolveUri(Uri baseUri, {Map<String, Object?> parameters = const {}}) {
    final template = path;
    // The *fields* the path already carries, not the URL names that spelled
    // them: capture-wins is a rule about the value, so a second URL name for an
    // already-captured field must not re-emit it as a query parameter.
    final capturedFields = <String>{};
    final segments = <String>[
      ...baseUri.pathSegments.where((segment) => segment.isNotEmpty),
    ];
    for (final segment in template.split('/')) {
      if (segment.isEmpty) continue;
      final capture = _captureName(segment);
      if (capture == null) {
        segments.add(segment);
        continue;
      }
      final field = urlParameterMapping[capture] ?? capture;
      capturedFields.add(field);
      final value = parameters[field];
      if (value == null) {
        throw TomEndpointException(
          'apis.endpoint.missing_url_parameter',
          "Endpoint $id declares the path parameter '{$capture}' but no "
              "'$field' was supplied.",
          parameters: {'endpoint': id, 'capture': capture, 'field': field},
        );
      }
      segments.add('$value');
    }

    final query = <String, String>{};
    urlParameterMapping.forEach((urlName, field) {
      if (capturedFields.contains(field)) return;
      final value = parameters[field];
      if (value != null) query[urlName] = '$value';
    });

    return baseUri.replace(
      pathSegments: segments,
      // `replace` with an empty map still writes a bare `?`, so an endpoint with
      // nothing to append must not pass one at all.
      queryParameters: query.isEmpty ? null : query,
    );
  }

  /// The capture name of a `{name}` path segment, or `null` for a literal one.
  static String? _captureName(String segment) {
    if (segment.length < 3) return null;
    if (!segment.startsWith('{') || !segment.endsWith('}')) return null;
    final name = segment.substring(1, segment.length - 1);
    return name.contains('{') || name.contains('}') ? null : name;
  }

  /// Gets the parent API for this endpoint.
  ///
  /// Throws [TomEndpointException] if the endpoint hasn't been added to an API.
  TomApi get api {
    if (_api == null) {
      throw TomEndpointException(
        "apis.endpoint.api_not_set",
        "API not set for endpoint $id",
      );
    }
    return _api!;
  }

  /// The route this endpoint is served at: its API's [TomApi.path], then
  /// [uri]. Throws like [api] when the endpoint has no parent API.
  String get path => '${api.path}${uri ?? ''}';
}

// =============================================================================
// PROTOCOL BINDINGS
// =============================================================================

/// One more way to reach an operation: the operation of a [TomApiEndpoint]
/// served again under [method] and [uri], with the response conventions of a
/// resource protocol.
///
/// An operation contract has one shape — the operation's own route, the
/// result in a `200`, the error envelope. A protocol often wants another for
/// the **same** operation: `PUT /v1/things/{id}` answering `201` with a
/// `Location` when it created the thing and `204` when it replaced it, an
/// `ETag` with the version and `If-Match` turned into a `412` when the version
/// moved, `406` when the caller accepts nothing the binding produces, and
/// RFC 9457 problem documents for every error. A binding declares that shape
/// beside the contract, in [TomApiEndpoint.bindings]; the server mounts it as a
/// second route to the operation's handler, and the OpenAPI document lists it
/// as one more operation.
///
/// ```dart
/// TomApiEndpoint<ThingResult, SaveThingRequest>(
///   id: 'saveThing',
///   uri: '/saveThing',
///   method: TomHttpMethod.post,
///   bindings: [
///     TomApiBinding(
///       method: TomHttpMethod.put,
///       uri: '/v1/things/{id}',
///       status: 204,
///       created: (result) => (result as ThingResult).created,
///       location: '/v1/things/{id}',
///       etagField: 'version',
///       ifMatchField: 'expectedVersion',
///     ),
///   ],
/// );
/// ```
///
/// The binding adds a route and changes the response; it changes nothing the
/// operation checks or does. Its access policy, transaction, audit, quorum and
/// rate limits are the operation's, and a caller the operation refuses gets
/// the same bare `404` on both routes.
class TomApiBinding {
  /// The statuses a binding may answer a success with: `200` with the result,
  /// `201` with the result and a `Location`, `202` with the result, `204`
  /// without a body.
  static const Set<int> successStatuses = {200, 201, 202, 204};

  /// A binding of [method] at [uri]; see the fields for the rest.
  ///
  /// Throws [TomEndpointException] for a declaration the server could not
  /// serve: a [uri] that is not absolute, a method that is no request method
  /// (`OPTIONS`, `CONNECT`, `ALL`), a [status] outside [successStatuses], or
  /// a `201` (by [status] or [created]) without a [location].
  TomApiBinding({
    required this.method,
    required this.uri,
    this.id,
    this.description,
    this.urlParameterMapping = const {},
    this.status = 200,
    this.created,
    this.location,
    this.etagField,
    this.ifMatchField,
    this.produces = TomMimeType.json,
    this.problemJson = true,
    this.statusByErrorKey = const {},
  }) {
    if (!uri.startsWith('/')) {
      _refuse('uri', "a binding's uri is an absolute path, not '$uri'");
    }
    if (method == TomHttpMethod.options ||
        method == TomHttpMethod.connect ||
        method == TomHttpMethod.all) {
      _refuse('method', 'a binding answers one request method');
    }
    if (!successStatuses.contains(status)) {
      _refuse('status', 'a success status is one of $successStatuses');
    }
    if ((status == 201 || created != null) && location == null) {
      _refuse('location', 'a binding that answers 201 names its location');
    }
  }

  Never _refuse(String field, String why) => throw TomEndpointException(
    'apis.binding.invalid',
    'Binding ${method.name} $uri: $why.',
    parameters: {'binding': uri, 'field': field},
  );

  /// The operation this binding serves, set when the binding is given to a
  /// [TomApiEndpoint].
  TomApiEndpoint? _endpoint;

  /// The HTTP method the binding answers.
  final TomHttpMethod method;

  /// The route the binding is served at, absolute: the operation's API path
  /// is **not** prepended, because a protocol's paths are the protocol's
  /// (`/v1/things/{id}`, `/scim/v2/Users/{id}`). Captures are written `{name}`.
  final String uri;

  /// The binding's operation id in an OpenAPI document; `null` for the
  /// operation's id followed by the method (`saveThingPut`).
  final String? id;

  /// A description for the OpenAPI document; `null` for the operation's.
  final String? description;

  /// Binds the binding's URL parameters to request-DTO fields, under the rules
  /// of [TomApiEndpoint.urlParameterMapping]: a path capture binds by its own
  /// name unless mapped, a query parameter only when named here.
  final Map<String, String> urlParameterMapping;

  /// The status of a success: `200` (the default) or `202` with the result as
  /// the body, `204` without a body, `201` with the result and a [location].
  final int status;

  /// Whether the operation's result says it created what it names: then the
  /// binding answers `201` with the result and a `Location` header, and
  /// [status] otherwise. `null` for a binding whose answer is always
  /// [status] — how one `PUT` answers `201` for a new resource and `204` for
  /// a replaced one.
  final bool Function(Object? result)? created;

  /// The `Location` of a `201`, a path template whose `{name}` captures are
  /// filled from the result's fields, then from the request's path parameters
  /// (`/v1/things/{id}`).
  final String? location;

  /// The result field holding the entity's version (its `@TomVersion`): each
  /// success carries it as a strong `ETag` (`"3"`). `null` for none.
  final String? etagField;

  /// The request-DTO field an `If-Match` version is written into, for the
  /// operation's optimistic locking to compare: a version the entity no
  /// longer has then answers `412 Precondition Failed`. An `If-Match` the
  /// binding cannot read as one version (a weak or several tags) answers
  /// `412` without calling the operation; `*` imposes no version. `null`: the
  /// binding reads no `If-Match`.
  final String? ifMatchField;

  /// The media type of the binding's success body; a request whose `Accept`
  /// admits neither it nor anything matching it answers `406`.
  final TomMimeType produces;

  /// Whether the binding answers every error as an RFC 9457 problem document
  /// (`application/problem+json`), whatever the request accepts. Default
  /// `true`: a protocol binding speaks HTTP's error format.
  final bool problemJson;

  /// The status of an error key on this binding, before the operation's own
  /// error handler is asked (`{'things.not_found': 404}`).
  final Map<String, int> statusByErrorKey;

  /// The operation this binding serves.
  ///
  /// Throws [TomEndpointException] when the binding was given to no endpoint.
  TomApiEndpoint get endpoint {
    final endpoint = _endpoint;
    if (endpoint == null) {
      throw TomEndpointException(
        'apis.binding.endpoint_not_set',
        'Binding ${method.name} $uri belongs to no endpoint.',
        parameters: {'binding': uri},
      );
    }
    return endpoint;
  }

  /// The binding's operation id: [id], or the operation's id followed by the
  /// method (`saveThingPut`).
  String get operationId {
    if (id != null) return id!;
    final name = method.name.toLowerCase();
    return '${endpoint.id}${name[0].toUpperCase()}${name.substring(1)}';
  }

  /// Whether a binding answering a success with [status] carries the result as
  /// a body (every status but `204`).
  bool get answersWithBody => status != 204 || created != null;

  @override
  String toString() => 'TomApiBinding(${method.name} $uri)';
}
