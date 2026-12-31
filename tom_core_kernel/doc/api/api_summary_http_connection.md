# Tom Core Kernel API Reference: HTTP Connection Module

The transport-agnostic HTTP layer shared by client and server: declarative API /
endpoint definitions (`TomApi`, `TomApiEndpoint`, `TomRemoteApis`), the value
types HTTP endpoints are described with (`TomHttpMethod`, `TomMimeType`,
`TomHeader`, `TomContentDisposition`), the client-side request/response
machinery (`TomServerCall`, `TomServerChannel`, `TomServerEndpoint`, the HTTP
client factories), client remote-server configuration
(`TomClientRemoteContext`), a pluggable expired-token refresh-and-retry policy
(`TomAuthRefresher`, `TomAuthRetryPolicy`, `tomRunWithAuthRetry`), the
streaming file-transfer client (`TomFileTransferClient`,
`TomHttpFileTransferClient`, `TomFileSource`, `TomFileMetadata`), and the
resilience policies of outgoing calls (`TomResilientClient`,
`TomHttpResilience`, `TomHttpResiliencePolicy`, `TomHttpDeadline`,
`TomOutboundHttp`), and, in `tom_core_kernel_io.dart`, the forward proxy and
address guard of a server's outgoing calls (`TomOutboundConnections`,
`TomOutboundProxy`, `TomAddressGuard`, `TomAddressRange`).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [Auth Refresh & Retry](#auth-refresh--retry)
    - [TomAuthRefresher](#tomauthrefresher)
    - [TomAuthRetryPolicy](#tomauthretrypolicy)
    - [TomAuthExpiredException](#tomauthexpiredexception)
  - [API & Endpoint Definitions](#api--endpoint-definitions)
    - [TomRemoteApis](#tomremoteapis)
    - [TomApi](#tomapi)
    - [TomApiEndpoint&lt;ReturnType, RequestType&gt;](#tomapiendpointreturntype-requesttype)
    - [TomApiBinding](#tomapibinding)
    - [TomContentDisposition](#tomcontentdisposition)
    - [TomEndpointException](#tomendpointexception)
  - [HTTP Methods](#http-methods)
    - [TomHttpMethod](#tomhttpmethod)
  - [MIME Types](#mime-types)
    - [TomMimeType](#tommimetype)
    - [StaticFileMimetypeMapping](#staticfilemimetypemapping)
    - [TomMimeTypeException](#tommimetypeexception)
  - [HTTP Headers](#http-headers)
    - [TomHeader](#tomheader)
  - [Remote Context](#remote-context)
    - [TomClientRemoteContext](#tomclientremotecontext)
    - [TomClientRemoteContextException](#tomclientremotecontextexception)
  - [Server Connection](#server-connection)
    - [TomServerCallSpecs](#tomservercallspecs)
    - [TomServerCallLoad](#tomservercallload)
    - [TomServerCallError](#tomservercallerror)
    - [TomServerCall](#tomservercall)
    - [TomServerChannel](#tomserverchannel)
    - [TomHttpClientFactory](#tomhttpclientfactory)
    - [TomHttpClientAbstractFactory](#tomhttpclientabstractfactory)
    - [TomDefaultHttpClientFactory](#tomdefaulthttpclientfactory)
    - [TomServerEndpoint&lt;T, R&gt;](#tomserverendpointt-r)
    - [TomServerConnectionException](#tomserverconnectionexception)
    - [TomRequestAbortedException](#tomrequestabortedexception)
    - [TomRequestTimeoutException](#tomrequesttimeoutexception)
  - [File Transfer](#file-transfer)
    - [TomFileSource](#tomfilesource)
    - [TomFileMetadata](#tomfilemetadata)
    - [TomTransferProgress](#tomtransferprogress)
    - [TomTransferCancellation](#tomtransfercancellation)
    - [TomFileTransferClient](#tomfiletransferclient)
    - [TomHttpFileTransferClient](#tomhttpfiletransferclient)
    - [TomMemoryFileTransferClient](#tommemoryfiletransferclient)
    - [TomFileTransferException](#tomfiletransferexception)
  - [Resilience](#resilience)
    - [TomHttpResilienceException](#tomhttpresilienceexception)
    - [TomHttpRetryPolicy](#tomhttpretrypolicy)
    - [TomCircuitBreakerPolicy](#tomcircuitbreakerpolicy)
    - [TomBulkheadPolicy](#tombulkheadpolicy)
    - [TomHttpResiliencePolicy](#tomhttpresiliencepolicy)
    - [TomCircuitBreaker](#tomcircuitbreaker)
    - [TomBulkhead](#tombulkhead)
    - [TomHttpResilience](#tomhttpresilience)
    - [TomResilientClient](#tomresilientclient)
    - [TomOutboundHttp](#tomoutboundhttp)
    - [TomHttpDeadline](#tomhttpdeadline)
  - [Outbound Connections (`tom_core_kernel_io.dart`)](#outbound-connections-tom_core_kernel_iodart)
    - [TomOutboundProxy](#tomoutboundproxy)
    - [TomAddressRange](#tomaddressrange)
    - [TomAddressGuard](#tomaddressguard)
    - [TomOutboundConnections](#tomoutboundconnections)
- [Enums](#enums)
  - [TomCircuitState](#tomcircuitstate)
- [Global Functions and Constants](#global-functions-and-constants)
  - [Constants](#constants)
  - [Functions](#functions)

## Overview

Source: `lib/src/tombase/http_connection/auth_retry.dart`,
`lib/src/tombase/http_connection/endpoints_apis.dart`,
`lib/src/tombase/http_connection/file_transfer.dart`,
`lib/src/tombase/http_connection/headers.dart`,
`lib/src/tombase/http_connection/http_file_transfer.dart`,
`lib/src/tombase/http_connection/httpmethods.dart`,
`lib/src/tombase/http_connection/mimetypes.dart`,
`lib/src/tombase/http_connection/outbound_io.dart`,
`lib/src/tombase/http_connection/remote_context.dart`,
`lib/src/tombase/http_connection/resilience.dart`,
`lib/src/tombase/http_connection/server_call_error.dart`,
`lib/src/tombase/http_connection/server_connection.dart`.

An API is described declaratively: a `TomApi` groups typed `TomApiEndpoint`s
under a base URI, and `TomRemoteApis` is the process-wide registry of those
APIs. Endpoints are configured with the module's HTTP value types —
`TomHttpMethod` (the verb plus whether it accepts a body), `TomMimeType` (media
type with charset/codecs, plus `StaticFileMimetypeMapping` for static-file
serving), `TomHeader` and `TomContentDisposition` (header-name / value
constants). The client side runs requests through `TomServerCall` (one
send/read cycle with abort support) obtained from a `TomServerChannel` (client
pooling per host), while `TomServerEndpoint` layers type-safe JSON
serialization on top and maps status codes to typed error responses. HTTP
clients come from a `TomHttpClientAbstractFactory` — the shipped one, or an
application's, resolved through the `TomHttpClientFactory` chain. The
client's target servers come from `TomClientRemoteContext`, and
`tomRunWithAuthRetry` wraps any transport in the transport-agnostic
expired-token refresh-and-retry policy (`TomAuthRefresher` /
`TomAuthRetryPolicy`).

Payloads too large to hold in memory take a second path: `TomFileTransferClient`
moves bytes to and from an application-owned *slot* without materializing the
file, reporting `TomTransferProgress` and honouring a `TomTransferCancellation`.
`TomHttpFileTransferClient` implements it over the module's own wire contract
(`POST`/`GET`/`HEAD`/`DELETE` against `<baseUri>/<slot>`, with a JSON descriptor
answering the first and the `x-tom-file` header answering the third), and
`TomMemoryFileTransferClient` implements the same contract over a map for tests
and offline modes.

Every outgoing call is bounded and, where safe, repeated: `TomResilientClient`
wraps a client and applies the `TomHttpResiliencePolicy` of each call's
destination — a timeout per attempt, a `TomHttpRetryPolicy`, a
`TomCircuitBreakerPolicy` and a `TomBulkheadPolicy`, the last two backed by a
`TomCircuitBreaker` and a `TomBulkhead` shared per destination.
`TomHttpResilience` holds the defaults, the per-destination policies and that
state, and applies a configuration map. `TomDefaultHttpClientFactory` returns
the platform client inside a `TomResilientClient`, so every `TomServerChannel`
call runs under these policies — a 30-second timeout among them — and carries
the caller's trace as a child span (`TomResilientClient.propagateTrace`).

## Class Hierarchy

```text
Object
    ├── TomAuthRefresher  (abstract)
    ├── TomAuthRetryPolicy
    ├── TomRemoteApis
    ├── TomApi
    ├── TomApiEndpoint<ReturnType, RequestType>
    ├── TomApiBinding
    ├── TomContentDisposition
    ├── TomHttpMethod
    ├── TomMimeType
    ├── StaticFileMimetypeMapping
    ├── TomHeader
    ├── TomClientRemoteContext
    ├── TomServerCallSpecs
    ├── TomServerCallLoad
    ├── TomServerCallError
    ├── TomServerCall
    ├── TomServerChannel
    ├── TomHttpClientAbstractFactory  (abstract interface)
    ├── TomHttpClientFactory  (implements TomHttpClientAbstractFactory)
    ├── TomDefaultHttpClientFactory  (implements TomHttpClientAbstractFactory)
    ├── TomServerEndpoint<T, R>
    ├── TomFileSource
    ├── TomFileMetadata
    ├── TomTransferProgress
    ├── TomTransferCancellation
    ├── TomFileTransferClient  (abstract)
    │       ├── TomHttpFileTransferClient
    │       └── TomMemoryFileTransferClient
    ├── TomHttpRetryPolicy
    ├── TomCircuitBreakerPolicy
    ├── TomBulkheadPolicy
    ├── TomHttpResiliencePolicy
    ├── TomCircuitBreaker
    ├── TomBulkhead
    └── TomHttpResilience  (abstract final)

BaseClient  (package:http)
    └── TomResilientClient

TomException  (kernel)
    ├── TomAuthExpiredException
    ├── TomEndpointException
    ├── TomMimeTypeException
    ├── TomClientRemoteContextException
    ├── TomServerConnectionException
    ├── TomRequestAbortedException
    ├── TomRequestTimeoutException
    ├── TomFileTransferException
    └── TomHttpResilienceException
```

## Classes

### Auth Refresh & Retry

#### TomAuthRefresher

How to re-mint the authentication token pair when the current one expired. A
client implements this over whatever auth mechanism it uses (typically a call to
its auth server's `/refresh` endpoint that stores a fresh token pair);
`tomRunWithAuthRetry` invokes it at most once per request.

- **Extends:** none (abstract base)

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `refresh` | `Future<bool> refresh()` | Attempts to obtain a fresh token; returns `true` when a new token was stored and the request is worth retrying, `false` when no refresh was possible. May throw its own typed error, which propagates unchanged. |

#### TomAuthRetryPolicy

The decision knobs for `tomRunWithAuthRetry`: which HTTP statuses mean "token
expired" and how many refresh-and-retry attempts to make. Register a different
instance as a `TomAuthRetryPolicy` bean to tune it per environment.

##### Constructors

```dart
const TomAuthRetryPolicy({
  Set<int> expiryStatusCodes = const {401},
  int maxRefreshRetries = 1,
})
```

##### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `active` | `TomAuthRetryPolicy` | The policy in force: a registered `TomAuthRetryPolicy` bean if present, else `tomDefaultAuthRetryPolicy`. Resolved fresh on each access. |

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `expiryStatusCodes` | `Set<int>` | The HTTP status codes that mean "the bearer token has expired" and should trigger a refresh (defaults to `{401}`). |
| `maxRefreshRetries` | `int` | How many times to refresh-and-retry before surfacing the failure (defaults to `1`). |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `isAuthExpiry` | `bool isAuthExpiry(int statusCode)` | Whether `statusCode` should trigger a token refresh under this policy. |

#### TomAuthExpiredException

Raised when an authenticated request cannot be recovered: the server still
answered an expiry status *after* a successful refresh and retry, so the session
is genuinely dead and the user must re-authenticate.

- **Extends:** `TomException`

##### Constructors

```dart
TomAuthExpiredException(
  String key,
  String defaultUserMessage, {
  required int statusCode,
})
```

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `statusCode` | `int` | The HTTP status that persisted after the refresh+retry (an expiry status). |

### API & Endpoint Definitions

#### TomRemoteApis

A singleton registry for managing remote API definitions, providing centralized
storage and retrieval of `TomApi` instances throughout the application.

##### Constructors

```dart
TomRemoteApis()
```

##### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `current` | `TomRemoteApis` | The singleton instance of the API registry. |

##### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `registerApi` | `static void registerApi(TomApi api)` | Registers `api` with the global registry, keyed by its `TomApi.id`. |
| `getApiById` | `static TomApi getApiById(String id)` | Retrieves an API by its unique identifier; throws if not found. |

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `apis` | `Map<String, TomApi>` | Map of registered APIs, keyed by their unique ID. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `register` | `void register(TomApi api)` | Registers `api` with this registry (keyed by `api.id`). |

##### Operators

| Operator | Signature | Description |
| --- | --- | --- |
| `operator []` | `TomApi operator [](String apiId)` | Gets an API by ID; throws `TomEndpointException` if not found. |
| `operator []=` | `void operator []=(String apiId, TomApi api)` | Registers an API under `apiId` using bracket notation. |

#### TomApi

Represents a remote API with a collection of endpoints, grouping related
endpoints under a common base URI and shared settings like encoding and status
code response types.

##### Constructors

```dart
TomApi({
  required String id,
  String? name,
  String? description,
  String? uri,
  int? version,
  required List<TomApiEndpoint> endpoints,
  Encoding? requestEncoding,
  Encoding? responseEncoding,
  Map<int, Type>? statusCodeResponseTypes,
})
```

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | Unique identifier for this API. |
| `name` | `String?` | Human-readable name for this API. |
| `description` | `String?` | Description of what this API does. |
| `uri` | `String?` | Base URI path for all endpoints in this API. |
| `version` | `int?` | The major version of this API, or `null` for an unversioned one. A versioned API is served under a `/v<version>` path segment ahead of `uri`, so two versions of one API are two APIs mounted side by side. 1 or higher; a lower value throws `TomEndpointException` with `apis.version.invalid` at construction. |
| `path` | `String` | *(getter)* The path every endpoint of this API is served under: `/v<version>` when the API is versioned, then `uri`. |
| `requestEncoding` | `Encoding?` | Default encoding for request bodies. |
| `responseEncoding` | `Encoding?` | Default encoding for response bodies. |
| `statusCodeResponseTypes` | `Map<int, Type>?` | Maps HTTP status codes to response types for error handling. |
| `endpoints` | `Map<String, TomApiEndpoint>` | Map of endpoints, keyed by their unique ID. |

##### Operators

| Operator | Signature | Description |
| --- | --- | --- |
| `operator []` | `TomApiEndpoint operator [](String endpointId)` | Gets an endpoint by ID; throws `TomEndpointException` if not found. |
| `operator []=` | `void operator []=(String endpointId, TomApiEndpoint endpoint)` | Registers an endpoint under `endpointId`, linking it to this API. |

#### TomApiEndpoint&lt;ReturnType, RequestType&gt;

Represents a single API endpoint with type-safe request/response handling. The
type parameters describe the expected server response and the request body type.

- **Type Parameters:** `ReturnType` — the expected response type; `RequestType` — the request body type.

Both are reflection-first DTOs: `@tomReflectable` with plain non-`final` fields
and no hand-written codec. Serialization is delegated to `tomReflectionInfo`,
so the same type crosses the wire identically on the server side. A `final`
member cannot be restored by a reflective deserializer, and an all-`final`
class is refused outbound with `reflector.type.all_final`.

##### Constructors

```dart
TomApiEndpoint({
  required String id,
  String? uri,
  String? description,
  List<TomHttpMethod>? methods,
  required TomHttpMethod method,
  TomMimeType consumes = TomMimeType.json,
  TomMimeType produces = TomMimeType.json,
  String? contentDisposition,
  List<String> formFields = const [],
  Map<String, String> responseHeaders = const {},
  Map<String, String> requestHeaders = const {},
  List<Type>? requestTypes,
  bool followRedirects = false,
  bool? persistentConnection,
  bool includeBearerAuthentication = true,
  int? maxRedirects,
  Duration? timeout,
  Encoding? requestEncoding,
  Encoding? responseEncoding,
  Map<int, Type>? statusCodeResponseTypes,
  Map<String, String> urlParameterMapping = const {},
  TomAccessControl? access,
  List<TomApiBinding> bindings = const [],
})
```

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | Unique identifier for this endpoint within its parent API. |
| `uri` | `String?` | Relative URI path for this endpoint (appended to the API's base URI). |
| `description` | `String?` | Human-readable description of what this endpoint does. |
| `methods` | `List<TomHttpMethod>?` | List of allowed HTTP methods (for multi-method endpoints). |
| `method` | `TomHttpMethod` | Primary HTTP method for this endpoint. |
| `consumes` | `TomMimeType` | MIME type this endpoint accepts for request bodies (defaults to JSON). |
| `produces` | `TomMimeType` | MIME type this endpoint produces in responses (defaults to JSON). |
| `contentDisposition` | `String?` | `Content-Disposition` header value (e.g. for file downloads). |
| `requestTypes` | `List<Type>` | Types that can be used as request bodies. |
| `responseType` | `Type` | The response type for successful requests (defaults to `ReturnType`). |
| `formFields` | `List<String>` | Field names for form-encoded requests. |
| `responseHeaders` | `Map<String, String>` | Headers to include in responses (server-side). |
| `requestHeaders` | `Map<String, String>` | Headers to include in requests (client-side). |
| `followRedirects` | `bool` | Whether to automatically follow HTTP redirects. |
| `maxRedirects` | `int?` | Maximum number of redirects to follow. |
| `persistentConnection` | `bool?` | Whether to use persistent HTTP connections. |
| `timeout` | `Duration?` | How long a client call to this endpoint may take before it gives up, or `null` to wait indefinitely. Declared per endpoint because the right deadline follows the work behind the URL, not the service as a whole. |
| `includeBearerAuthentication` | `bool` | Whether to include a Bearer token in the `Authorization` header. |
| `requestEncoding` | `Encoding?` | Encoding for request bodies (overrides the API-level setting). |
| `responseEncoding` | `Encoding?` | Encoding for response bodies (overrides the API-level setting). |
| `statusCodeResponseTypes` | `Map<int, Type>?` | Maps HTTP status codes to response types for error handling. |
| `urlParameterMapping` | `Map<String, String>` | Binds URL parameters — path captures *and* query-string parameters — to request-DTO field names. Keys are the name as it appears on the URL, values the field it is injected under. **The key decides which kind an entry is:** a key that appears as a `{capture}` in the endpoint's `uri` substitutes into the path; every other key is emitted as a query parameter, unless the path already carried its field — a path capture wins over a query parameter mapped to the same field, so two keys pointing at one field put the value in the path only. The two bind asymmetrically on purpose — a path capture that is *not* listed still binds under its own name, so an empty map suffices for an endpoint whose captures already match its field names, whereas a query parameter binds *only* when named here. There is no identity fallback for query parameters: a query string is whatever a caller chose to append, so an identity fallback would let any caller write any field of the request DTO. |
| `access` | `TomAccessControl?` | The contract-side access policy the endpoint is served under (`null` = fall back to the server default or a handler annotation). |
| `bindings` | `List<TomApiBinding>` | The operation's protocol bindings: the same operation served again under another method and path, with a protocol's response conventions. Each is given to this endpoint on construction; a binding already given to another endpoint throws `apis.binding.already_bound`. |
| `api` | `TomApi` | The parent API; throws `TomEndpointException` if the endpoint has not been added to an API. |
| `path` | `String` | *(getter)* The route this endpoint is served at: its API's `path`, then `uri`. Throws like `api` when the endpoint has no parent API. |

##### Methods

| Method | Returns | Description |
| --- | --- | --- |
| `resolveUri(Uri baseUri, {Map<String, Object?> parameters = const {}})` | `Uri` | The address this endpoint is called at, built from its own declaration. |

`resolveUri` is the **client-side inverse** of the binding the server pipeline
performs: the same `uri` template and the same `urlParameterMapping` that tell
the server how to read a request tell a client how to write one. A framework
client therefore names no URI of its own, and the address called and the route
served cannot drift apart.

```dart
read.resolveUri(
  Uri.parse('https://api.example.com'),
  parameters: {'key': TomUserPreferenceKeys.theme},
); // https://api.example.com/preferences/tom.theme
```

The template is `path` — the API's `path` (its `/v<version>` segment when it is
versioned, then its `uri`) followed by the endpoint's `uri`. `parameters` are
keyed by **request-DTO field name**, the right-hand side of
`urlParameterMapping` — so one map answers both halves of the address:

- a `{name}` path capture binds to `urlParameterMapping[name] ?? name`, and a
  capture with no answering parameter throws
  `apis.endpoint.missing_url_parameter` rather than producing a URL with a hole
  in it;
- every *other* `urlParameterMapping` entry becomes a query parameter, omitted
  when its value is `null` — and omitted too when the path already carried its
  field, since a capture wins over a query parameter for the same field.

Path segments already carried by `baseUri` are kept, so a base pointing at an
API-gateway prefix still resolves correctly.

A capture wins over a **body** field of the same name too — the server folds
the JSON body in first and lets the URL overwrite it — but that precedence is
not something to design against. Declare a capture only for a field the request
DTO does not otherwise carry; when the DTO must carry it, declare no capture
and let the body state it once. `tomUserPreferencesApi` shows both: read and
delete bind `/{key}` onto a request whose only field is the key, while the
write, whose request also carries a type and a value, is a `PUT` at the bare
collection.

#### TomApiBinding

One more way to reach an operation: the operation of a `TomApiEndpoint` served
again under `method` and `uri`, with the response conventions of a resource
protocol — `201` with a `Location` when it created what it names, `204` without
a body, a strong `ETag` with the version, `If-Match` compared by the
operation's optimistic locking (`412` when stale), `406` on an unacceptable
`Accept`, RFC 9457 problem documents for every error. The server mounts each
binding as a second route to the operation's handler, under the operation's
access, transaction, audit and rate limits; the OpenAPI document lists it as
one more operation (tom_core_server's `doc/endpoints.md`, *Protocol Bindings*).

##### Constructors

```dart
TomApiBinding({
  required TomHttpMethod method,
  required String uri,
  String? id,
  String? description,
  Map<String, String> urlParameterMapping = const {},
  int status = 200,
  bool Function(Object? result)? created,
  String? location,
  String? etagField,
  String? ifMatchField,
  TomMimeType produces = TomMimeType.json,
  bool problemJson = true,
  Map<String, int> statusByErrorKey = const {},
})
```

Throws `TomEndpointException` (`apis.binding.invalid`) for a `uri` that is not
absolute, `OPTIONS` / `CONNECT` / `ALL`, a `status` outside `successStatuses`,
or a `201` (by `status` or `created`) without a `location`.

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `method` | `TomHttpMethod` | The HTTP method the binding answers. |
| `uri` | `String` | The route, absolute: the API's path is not prepended. Captures are written `{name}`. |
| `id` | `String?` | The binding's OpenAPI operation id; `null` for the operation's id followed by the method. |
| `description` | `String?` | A description for the OpenAPI document; `null` for the operation's. |
| `urlParameterMapping` | `Map<String, String>` | URL parameters to request-DTO fields, under the rules of `TomApiEndpoint.urlParameterMapping`. |
| `status` | `int` | The status of a success: `200` (default), `202`, `204` (no body) or `201` (with `location`). |
| `created` | `bool Function(Object? result)?` | When it answers `true` for the operation's result, the binding answers `201` with the result and a `Location`; `status` otherwise. |
| `location` | `String?` | The `Location` of a `201`: a template filled from the result's fields, then the request's path parameters. |
| `etagField` | `String?` | The result field holding the version, sent as a strong `ETag`. |
| `ifMatchField` | `String?` | The request-DTO field an `If-Match` version is written into, for the operation's optimistic locking to compare. |
| `produces` | `TomMimeType` | The media type of the success body; an `Accept` admitting nothing matching it answers `406`. |
| `problemJson` | `bool` | Whether every error is an RFC 9457 problem document, whatever the request accepts (default `true`). |
| `statusByErrorKey` | `Map<String, int>` | Statuses of error keys on this binding, asked before the operation's error handler. |
| `endpoint` | `TomApiEndpoint` | *(getter)* The operation this binding serves; throws `apis.binding.endpoint_not_set` when it was given to no endpoint. |
| `operationId` | `String` | *(getter)* `id`, or the operation's id followed by the method (`saveThingPut`). |
| `answersWithBody` | `bool` | *(getter)* Whether a success carries the result as a body (every status but `204`, unless `created`). |
| `successStatuses` | `static const Set<int>` | `{200, 201, 202, 204}`. |

#### TomContentDisposition

Constants for HTTP `Content-Disposition` header values, used to specify how
content should be handled by the client (particularly for file downloads).

##### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `attachment` | `String` | Indicates the content should be downloaded as an attachment (`"attachment"`). |

#### TomEndpointException

Exception thrown when an endpoint-related error occurs (API not found, endpoint
not found within an API, or API not set for an endpoint).

- **Extends:** `TomException`

##### Constructors

```dart
TomEndpointException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
  String? uuid,
  TomServerCallError? serverCallError,
})
```

### HTTP Methods

#### TomHttpMethod

Represents an HTTP method with its characteristics: a name and whether it
typically accepts a request body. Provides predefined constants for every
standard method plus a wildcard.

##### Constructors

```dart
const TomHttpMethod(String name, [bool acceptsBody = true])
```

##### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `methods` | `Map<String, TomHttpMethod>` | Map of all HTTP methods keyed by their uppercase name. |
| `head` | `TomHttpMethod` | HTTP `HEAD` method — retrieves headers only. |
| `get` | `TomHttpMethod` | HTTP `GET` method — retrieves a resource. |
| `post` | `TomHttpMethod` | HTTP `POST` method — creates a new resource. |
| `put` | `TomHttpMethod` | HTTP `PUT` method — replaces a resource entirely. |
| `patch` | `TomHttpMethod` | HTTP `PATCH` method — partially updates a resource. |
| `delete` | `TomHttpMethod` | HTTP `DELETE` method — removes a resource. |
| `connect` | `TomHttpMethod` | HTTP `CONNECT` method — establishes a tunnel. |
| `trace` | `TomHttpMethod` | HTTP `TRACE` method — echoes the request for debugging (does not accept a body). |
| `options` | `TomHttpMethod` | HTTP `OPTIONS` method — describes communication options. |
| `all` | `TomHttpMethod` | Wildcard method matching all HTTP methods. |

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `name` | `String` | The uppercase name of the HTTP method (e.g. `"GET"`, `"POST"`). |
| `acceptsBody` | `bool` | Whether this HTTP method typically accepts a request body. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* Renders `"<name>/<acceptsBody>"`. |

### MIME Types

#### TomMimeType

Represents a MIME type (media type) with primary type, subtype, and optional
charset and codecs. Provides predefined constants for common media types plus
parsing and header-value generation.

##### Constructors

```dart
const TomMimeType(
  String primaryType,
  String subType, {
  String? charset = "UTF-8",
  List<String> codecs = const [],
})
```

##### Factory Constructors

```dart
factory TomMimeType.parse(String type)
```

Parses a `Content-Type` value: a media type optionally followed by parameters,
with optional whitespace after each `;`, quoted values allowed, and parameter
names matched case-insensitively. `charset` and `codecs` are read; **any other
parameter is ignored** rather than rejected, because a real request carries
parameters this class has no field for — a multipart boundary always does. A
charset the header does not state stays `null` rather than defaulting to
`UTF-8`, which makes the factory the exact inverse of `toHeaderValue`:
`TomMimeType.parse(x.toHeaderValue()) == x` for every value. The media type
keeps the case the header used — matching folds case, the fields do not, so
echoing them back reproduces what arrived. Throws `TomMimeTypeException` when the
media type is not `primary/sub` with both parts present.

##### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `none` | `TomMimeType` | Placeholder for endpoints that don't consume a request body (`none/none`). |
| `plainText` | `TomMimeType` | Plain text (`text/plain`). |
| `ics` | `TomMimeType` | iCalendar (`text/calendar`). |
| `html` | `TomMimeType` | HTML (`text/html`). |
| `css` | `TomMimeType` | CSS (`text/css`). |
| `csv` | `TomMimeType` | CSV (`text/csv`). |
| `javascript` | `TomMimeType` | JavaScript (`text/javascript`). |
| `json` | `TomMimeType` | JSON (`application/json`). |
| `xml` | `TomMimeType` | XML (`application/xml`). |
| `octetStream` | `TomMimeType` | Binary / octet-stream (`application/octet-stream`). |
| `pdf` | `TomMimeType` | PDF (`application/pdf`). |
| `rtf` | `TomMimeType` | RTF (`application/rtf`). |
| `pkcs8` | `TomMimeType` | PKCS8 (`application/pkcs8`). |
| `zip` | `TomMimeType` | ZIP archive (`application/zip`). |
| `multipartFormData` | `TomMimeType` | Multipart form data (`multipart/form-data`). |
| `multipartByteranges` | `TomMimeType` | Multipart byteranges (`multipart/byteranges`). |
| `urlEncoded` | `TomMimeType` | URL-encoded form (`application/x-www-form-urlencoded`). |

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `primaryType` | `String` | The primary type (e.g. `"application"`, `"text"`, `"image"`). |
| `subType` | `String` | The subtype (e.g. `"json"`, `"html"`, `"png"`). |
| `charset` | `String?` | Optional charset for text-based types (e.g. `"UTF-8"`). |
| `codecs` | `List<String>` | Optional codecs for media types (e.g. for video). |
| `isText` | `bool` | Whether this MIME type represents text-based content (all `text/*`, `application/json` / `xml` / `javascript`, and `+json` / `+xml` suffixes). Case-insensitive. |
| `hashCode` | `int` | *(override)* Hash over primary type, subtype, charset and codec *contents* — exactly the fields `operator ==` compares, under the same case rule (media type and charset folded to lower case, codecs verbatim), so equal values share a hash bucket. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toHeaderValue` | `String toHeaderValue()` | The value to use for the `Content-Type` header (including charset and codecs when set). |
| `isEqualType` | `bool isEqualType(TomMimeType other)` | Whether this MIME type has the same primary and sub type as `other` (ignores charset/codecs; case-insensitive, per RFC 2045 §5.1). |
| `toString` | `String toString()` | *(override)* Human-readable rendering including charset and codecs. |

##### Operators

| Operator | Signature | Description |
| --- | --- | --- |
| `operator ==` | `bool operator ==(Object other)` | *(override)* Whole-value equality: equal when primary type, subtype, charset **and** codecs all match. Parameters are part of identity because they change how the bytes are read. Media type and charset match case-insensitively (RFC 2045 §5.1); codecs do not, since an RFC 6381 codec string encodes profile and level as hex. Use `isEqualType` to match a declared constant against a real `content-type`, which carries parameters the declaration never named. |

#### StaticFileMimetypeMapping

Maps file extensions to their corresponding MIME types, for serving static files
with correct `Content-Type` headers.

Every entry is the media type the IANA registry assigns to that extension; `.avi`
is the sole exception, because IANA registers no type for AVI at all. The table
is curated rather than a registry mirror — it covers what a Tom application
serves over HTTP, and `getMimeType` returns `null` for anything else so the
caller decides. For a total function, use `TomFileSource.guessMediaType`, which
falls back to `application/octet-stream`.

##### Recognized Extensions

| Extension | Media type | Extension | Media type |
| --- | --- | --- | --- |
| `.txt` | `text/plain` | `.apng` | `image/apng` |
| `.html`, `.htm` | `text/html` | `.avif` | `image/avif` |
| `.css` | `text/css` | `.gif` | `image/gif` |
| `.csv` | `text/csv` | `.webp` | `image/webp` |
| `.ics` | `text/calendar` | `.ico` | `image/vnd.microsoft.icon` |
| `.js` | `text/javascript` | `.ttf` | `font/ttf` |
| `.json` | `application/json` | `.otf` | `font/otf` |
| `.xml` | `application/xml` | `.woff` | `font/woff` |
| `.pdf` | `application/pdf` | `.woff2` | `font/woff2` |
| `.zip` | `application/zip` | `.mp3` | `audio/mpeg` |
| `.rar` | `application/vnd.rar` | `.ogg` | `audio/ogg` |
| `.wasm` | `application/wasm` | `.mp4` | `video/mp4` |
| `.png` | `image/png` | `.mpeg` | `video/mpeg` |
| `.jpg`, `.jpeg` | `image/jpeg` | `.webm` | `video/webm` |
| `.svg` | `image/svg+xml` | `.ogv` | `video/ogg` |
| `.ogx` | `application/ogg` | `.qt`, `.mov` | `video/quicktime` |
| | | `.avi` | `video/x-msvideo` (unregistered) |

Per RFC 5334 the Ogg container splits by content: `.ogg` is audio, `.ogv` is
video and `.ogx` is the generic multiplex — implementations predating the split
read a `.ogg` file as Vorbis audio. The `font/*` types are RFC 8081; the older
`application/x-font-*` spellings were never registered, and neither was the
widely-seen `image/x-icon`.

##### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `getMimeType` | `static TomMimeType? getMimeType(String extension)` | Gets the MIME type for a file `extension` (including the dot), or `null` if unrecognized. Matching is case-insensitive. |

#### TomMimeTypeException

Exception thrown when MIME type parsing or validation fails.

- **Extends:** `TomException`

##### Constructors

```dart
TomMimeTypeException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
})
```

### HTTP Headers

#### TomHeader

Constants for commonly used HTTP header names, providing standardized access to
header field names to avoid typos and ensure consistency.

##### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `contentType` | `String` | The `Content-Type` header field name. |
| `contentDisposition` | `String` | The `Content-Disposition` header field name. |
| `location` | `String` | The `Location` header field name — the target of a redirect (3xx) response. |

### Remote Context

#### TomClientRemoteContext

Configures the remote server connection for client applications: the base URI
for the primary API server and optionally a separate authentication server.
Exactly one context is current at any moment — a process-wide one installed
once by `setCurrent`, which `runWithContext` may shadow for the duration of a
body.

##### Constructors

```dart
TomClientRemoteContext(Uri baseUri, [Uri? authenticationUri])
```

##### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `current` | `TomClientRemoteContext?` | The context installed by the nearest enclosing `runWithContext`, falling back to the one set by `setCurrent`, or `null` if neither has run. Read-only — it decides which remote every subsequent call addresses, so it is written only through those two entry points. |

##### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `setCurrent` | `static void setCurrent(TomClientRemoteContext context)` | Installs the process-wide context; may be called only once — a second call throws `TomClientRemoteContextException`. |
| `runWithContext` | `static T runWithContext<T>(TomClientRemoteContext context, T Function() body)` | Runs `body` with `context` as `current`, restoring the previous one afterwards. The context rides on the `Zone`, so it follows `body` across `await` boundaries and the caller's continuation never sees it — but anything `body` schedules inherits the zone and still targets `context` whenever it later runs. The supported way to address a second remote — a tool talking to two servers, or a test exercising one. |
| `resetCurrent` | `@visibleForTesting static void resetCurrent()` | Clears the context installed by `setCurrent`, so it may be called again. Test-only — tests need a clean process context per case; application code sets it once at startup and uses `runWithContext` for anything narrower. |

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `baseUri` | `Uri` | The base URI for all API requests. |
| `authenticationUri` | `Uri` | The URI for authentication requests (defaults to `baseUri`). |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* Renders `"TomClientRemoteContext <baseUri>"`. |

#### TomClientRemoteContextException

Exception thrown when remote context initialization fails (typically when
attempting to initialize the context twice).

- **Extends:** `TomException`

##### Constructors

```dart
TomClientRemoteContextException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
  String? uuid,
  TomServerCallError? serverCallError,
})
```

### Server Connection

#### TomServerCallSpecs

Specification for an HTTP server call: the method, URL, headers, and connection
settings needed to make a request.

##### Constructors

```dart
TomServerCallSpecs(
  String method,
  Uri url, {
  bool? followRedirects,
  Map<String, String>? headers,
  int? maxRedirects,
  bool? persistentConnection,
  bool includeBearerAuthentication = true,
  Encoding? requestEncoding,
  Encoding? fallbackResponseEncoding,
  Duration? timeout,
})
```

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `method` | `String` | The HTTP method (`GET`, `POST`, `PUT`, `DELETE`, etc.). |
| `url` | `Uri` | The full URL for the request. |
| `followRedirects` | `bool?` | Whether to automatically follow HTTP redirects. |
| `headers` | `Map<String, String>` | HTTP headers to include in the request; empty when none were named. Copied on construction, so it is never null and always writable. |
| `maxRedirects` | `int?` | Maximum number of redirects to follow. |
| `persistentConnection` | `bool?` | Whether to keep the connection alive for reuse. |
| `includeBearerAuthentication` | `bool` | Whether to include a Bearer authentication token. |
| `requestEncoding` | `Encoding?` | Encoding for the request body. |
| `fallbackResponseEncoding` | `Encoding?` | Fallback encoding for parsing the response body. |
| `timeout` | `Duration?` | How long `read` may wait before throwing `TomRequestTimeoutException`, or `null` (the default) for no deadline. Covers the whole exchange — awaiting the response *and* draining its body — rather than restarting per stage. |

#### TomServerCallLoad

Payload data for an HTTP request. Supports three mutually exclusive body kinds:
`stringBody` (text), `byteBody` (binary), or `bodyFields` (URL-encoded form).
Supplying more than one throws `TomServerConnectionException`, as does labelling
a `bodyFields` body with a `contentType` that is not
`application/x-www-form-urlencoded` — the request could not carry that
combination, and the load is the only place that holds both values before
anything has been written.

Every field is final, so those checks describe the object for its whole life: a
load that exists carries exactly one body, and consumers such as
`TomServerCall.applyLoadValues` need not re-check it.

There is no `contentLength`. A non-streaming request derives its length from its
body and refuses to be told one, so the field could hold no value that did not
crash the send. Streaming uploads, where a length must be declared, go through
`TomHttpFileTransferClient`.

##### Constructors

```dart
TomServerCallLoad({
  String? stringBody,
  Uint8List? byteBody,
  Map<String, String>? bodyFields,
  String? contentType,
  Encoding? encoding,
})
```

##### Properties

All properties are final.

| Property | Type | Description |
| --- | --- | --- |
| `contentType` | `String?` | The `Content-Type` header value, applied to the request ahead of the body so the body is labelled with it. `null` lets the body choose: `text/plain` for `stringBody`, `application/x-www-form-urlencoded` for `bodyFields`, both carrying the `encoding`'s charset. |
| `encoding` | `Encoding?` | Character encoding for the body. |
| `stringBody` | `String?` | String body content (mutually exclusive with `byteBody` / `bodyFields`). |
| `byteBody` | `Uint8List?` | Binary body content (mutually exclusive with `stringBody` / `bodyFields`). |
| `bodyFields` | `Map<String, String>?` | Form-field body (mutually exclusive with `stringBody` / `byteBody`). A copy of the map the constructor was given; `null` stays `null` rather than becoming an empty form. |

#### TomServerCallError

Represents an error or response status from a server call: the HTTP status code,
response body, headers, and error details extracted from Tom server errors.

##### Constructors

```dart
TomServerCallError({
  int statusCode = 200,
  String? response,
  int internalError = 0,
  Map<String, Object>? headers,
  bool isRedirect = false,
  String? reasonPhrase,
  Object? exception,
  StackTrace? stackTrace,
  Object? statusCodeResponse,
})
```

##### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `jsonDecodingError` | `int` | Internal error code for JSON decoding failures (`1`). |
| `noResponseError` | `int` | Internal error code when no response was received (`2`). Raised by `TomServerEndpoint.send` when the request never produced a response — a refused connection, an expired deadline, an aborted request. Such an error carries `statusCode` `0` and no body; the underlying failure is in `exception`. |
| `serverError` | `int` | Internal error code for general server errors (`3`). Distinct from `noResponseError` because the two answer the same question differently — the server replied and the reply was a failure, versus there was no reply to read. They call for different handling and different retries. |

##### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `isSuccessStatusCode` | `static bool isSuccessStatusCode(int statusCode)` | Whether the status is in the 2xx range. The module's single definition of "the server accepted this" — `hasError` and `TomServerEndpoint.send` both read it rather than spelling the range again. |
| `isNoContentStatusCode` | `static bool isNoContentStatusCode(int statusCode)` | Whether the status is defined to carry no body (`204`, `205`), so an empty response is the expected shape and there is nothing to deserialize. |

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `statusCode` | `int` | The HTTP status code from the server. |
| `response` | `String?` | The raw response body as a string. |
| `statusCodeResponse` | `Object?` | The deserialized body. On a success, the same object `send` returns as its result; on a failure whose status has a `statusCodeResponseTypes` entry, an instance of that type; on a failure with no entry, `null`. |
| `internalError` | `int` | Internal error code (`0` = no internal error). |
| `headers` | `Map<String, Object>` | Response headers from the server, empty when there were none. Copied on construction, so it is always writable and never aliases the response's own header map. |
| `isRedirect` | `bool` | Whether the response was a redirect. |
| `reasonPhrase` | `String?` | The reason phrase from the HTTP response (e.g. `"OK"`, `"Not Found"`). |
| `autoLog` | `bool?` | Whether to automatically log this error. |
| `clientRethrow` | `bool?` | Whether the client should rethrow this as an exception. |
| `errorKey` | `String?` | Error key from a Tom server error response. |
| `uuid` | `String?` | Unique identifier for this error. |
| `exception` | `Object?` | The exception that caused this error (if any). |
| `requestUuid` | `String?` | Request UUID for tracing. |
| `stackTrace` | `StackTrace?` | Stack trace from the error. |
| `hasError` | `bool` | Whether this represents an error condition (status outside 2xx, or a non-zero internal error). |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* Debug description of the error/response. |

#### TomServerCall

Handles a single HTTP request/response cycle with send, read, and abort support.
Each instance can be used once; call `reset` to reuse.

##### Constructors

```dart
TomServerCall(Client client, TomServerCallSpecs specs)
```

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `client` | `Client` | The HTTP client used for the request. |
| `specs` | `TomServerCallSpecs` | The specification for this call. |
| `abortTrigger` | `Completer<void>` | Completer used to trigger request abort. |
| `abortableRequest` | `AbortableRequest` | The underlying abortable HTTP request. |
| `response` | `Future<StreamedResponse>?` | The pending response future. |
| `serverResponse` | `StreamedResponse?` | The received server response. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `applySpecValues` | `void applySpecValues()` | Applies the specification values to the request. |
| `applyLoadValues` | `void applyLoadValues(TomServerCallLoad load)` | Applies the payload values to the request. Writes whichever body `load` carries; because a load is immutable and validated on construction, it carries at most one and nothing is re-checked here. |
| `reset` | `void reset({String? stringBody, Uint8List? byteBody, Map<String, String>? bodyFields})` | Resets the call for reuse, optionally with new body content. |
| `send` | `TomServerCall send(TomServerCallLoad load)` | Sends the request with `load`; may be called once. Throws `TomServerConnectionException` if called more than once. The rejection happens before anything is applied, so a refused `send` leaves the request describing what was actually sent. |
| `read` | `Future<Uint8List> read()` | Reads the response body as bytes (once, after `send`). Throws `TomRequestAbortedException` if aborted — whether the abort lands while awaiting the response or mid-body — and `TomRequestTimeoutException` if `specs.timeout` elapses first. |
| `readAsString` | `Future<String> readAsString(Encoding ec)` | Reads the response body as a string with encoding `ec`. Delegates to `read`, so it is the same single read and refuses a second one identically. |
| `getResponseHeaders` | `Future<Map<String, String>> getResponseHeaders()` | Gets the response headers after sending. |
| `getResponseStatusCode` | `Future<int> getResponseStatusCode()` | Gets the HTTP status code after sending. |
| `getResponseContentLength` | `Future<int?> getResponseContentLength()` | Gets the response content length after sending. |
| `getResponseIsRedirect` | `Future<bool> getResponseIsRedirect()` | Checks whether the response is a redirect after sending. |
| `getResponseReasonPhrase` | `Future<String?> getResponseReasonPhrase()` | Gets the reason phrase after sending. |
| `getResponseRequest` | `Future<BaseRequest?> getResponseRequest()` | Gets the original request from the response after sending. |
| `abort` | `void abort()` | Aborts the pending request, causing `read` to throw `TomRequestAbortedException`. |

#### TomServerChannel

Manages HTTP client connections to a server, providing client pooling and call
preparation for a specific host.

##### Constructors

```dart
TomServerChannel(
  String host,
  int port, {
  TomHttpClientAbstractFactory? clientFactory,
})

factory TomServerChannel.forUri(
  Uri uri, {
  TomHttpClientAbstractFactory? clientFactory,
})
```

`forUri` is the derivation every caller that builds a channel from a URI shares:
the port is the URI's own when it names one, and otherwise its scheme's — `443`
for `https`, `80` for anything else. A URI writes its port only when it differs
from the scheme's default, so any other derivation dials an ordinary
`https://host/path` on port 80.

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `client` | `Client?` | The cached HTTP client. |
| `host` | `String` | The server hostname. |
| `port` | `int` | The server port. |
| `clientFactory` | `TomHttpClientAbstractFactory` | Factory for creating HTTP clients. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `prepareCall` | `TomServerCall prepareCall(TomServerCallSpecs spec)` | Prepares a new server call with the given specification. |
| `getClient` | `Client getClient()` | Gets or creates the HTTP client. |
| `close` | `void close()` | Closes the HTTP client connection. |

#### TomHttpClientFactory

Resolves an HTTP client through a per-instance override or the global factory,
falling back to `TomDefaultHttpClientFactory` when nothing has been registered.

This class creates no clients of its own — it only forwards, to
`instanceClientFactory` or, failing that, to the global factory. A
`TomHttpClientAbstractFactory` implementation is what eventually produces one,
so that is what the global registration has to be. A chain that leads back to a
factory already in it is refused with
`server.connect.client_factory_delegation_cycle`.

- **Implements:** `TomHttpClientAbstractFactory`

##### Constructors

```dart
TomHttpClientFactory()
```

##### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `setGlobalHttpClientFactory` | `static void setGlobalHttpClientFactory(TomHttpClientAbstractFactory factory)` | Sets the global HTTP client factory used by instances without their own factory. The factory must produce a client; a plain `TomHttpClientFactory` only forwards, and forwards to itself. |
| `initialize` | `static void initialize([TomHttpClientAbstractFactory? defaultFactory])` | Initializes the factory system, setting the global factory to `defaultFactory` or the default. One-shot: `defaultFactory` is ignored once anything has initialized, until `resetGlobalHttpClientFactory`. |
| `resetGlobalHttpClientFactory` | `static void resetGlobalHttpClientFactory()` | Returns the factory system to its unconfigured state so a later `initialize` or `setGlobalHttpClientFactory` takes effect again. Restores the statics only — instances that already resolved keep their cached `instanceClientFactory`. |

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `instanceClientFactory` | `TomHttpClientAbstractFactory?` | Instance-specific client factory override. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `getClient` | `Client getClient()` | *(override)* Resolves an HTTP client by delegating to the instance factory, or to the global one when none is set. Throws `TomServerConnectionException` (`server.connect.client_factory_delegation_cycle`) if the delegation leads back to a factory already resolving. |

#### TomHttpClientAbstractFactory

The contract for producing an HTTP client. Implement it to supply a client of
your own — one carrying an interceptor, a proxy, a pinned certificate, or a
scripted response in a test — and register it with
`TomHttpClientFactory.setGlobalHttpClientFactory`, or hand it to a single
`TomServerChannel`.

Implementing this rather than extending `TomHttpClientFactory` is what a
producing factory wants: `TomHttpClientFactory` is the resolver, and a subclass
of it that forgets to override `getClient` forwards forever.

```dart
abstract interface class TomHttpClientAbstractFactory
```

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `getClient` | `Client getClient()` | *(abstract)* Creates and returns an HTTP client. |

#### TomDefaultHttpClientFactory

Default HTTP client factory: the platform's client inside a
`TomResilientClient`, so every framework call gets the resilience policies of
its destination (`TomHttpResilience`) — a 30-second timeout per attempt above
all. It *produces*, so it implements the contract rather than extending the
resolver: there is nothing for it to delegate to.

- **Implements:** `TomHttpClientAbstractFactory`

##### Constructors

```dart
TomDefaultHttpClientFactory()
```

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `getClient` | `Client getClient()` | *(override)* Returns `TomPlatformUtils.current.httpClient()` wrapped in a `TomResilientClient` that applies each destination's policy. |

#### TomServerEndpoint&lt;T, R&gt;

Type-safe API endpoint executor with automatic serialization: serializes request
objects to JSON, sends the HTTP request, deserializes response objects, and
handles error responses.

- **Type Parameters:** `T extends Object` — the request object type; `R extends Object` — the response object type.

##### Constructors

```dart
TomServerEndpoint(
  TomServerChannel channel,
  TomServerCallSpecs specs, {
  Map<int, Type>? statusCodeResponseTypes,
})
```

##### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `createApiServerEndpoint` | `static TomServerEndpoint<requestType, responseType> createApiServerEndpoint<requestType extends Object, responseType extends Object>(TomApiEndpoint apiEndpoint, {Map<String, Object?> parameters = const {}, TomServerCallSpecs? specs, TomServerChannel? channel, Uri? baseUri})` | Creates a server endpoint from a `TomApiEndpoint` definition, configuring channel, specs, and error handling; throws `TomEndpointException` on a type-parameter mismatch. `baseUri` defaults to `TomClientRemoteContext.baseUri` — the API server. An authentication endpoint passes `TomClientRemoteContext.authenticationUri` explicitly. |

The address comes from `TomApiEndpoint.resolveUri`, so the endpoint addresses
the route its declaration describes: `parameters` — keyed by request-DTO field
name — fill the path captures and the mapped query parameters, and a capture
with no value throws rather than travelling as literal `{name}` text. The
template it resolves, `TomApiEndpoint.path`, is the same value the server
pipeline mounts the route from, so both ends of a call are derived
from one declaration. Supplying `specs` bypasses resolution entirely — the
caller has then named the address outright, and `parameters` is unused.

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `channel` | `TomServerChannel` | The server channel for HTTP communication. |
| `specs` | `TomServerCallSpecs` | The call specification. |
| `statusCodeResponseTypes` | `Map<int, Type>?` | Maps *failing* status codes to the types their bodies carry. Consulted only when the response is not a 2xx, so declaring entries never diverts a success away from the endpoint's own response type. An entry is honoured whatever type it names, the endpoint's own response type included — a failing status never fills the result object, so such a body still arrives as `TomServerCallError.statusCodeResponse`. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `send` | `Future<(R result, TomServerCallError? ts)> send(T load, [R? responseObject])` | Sends `load` and returns a `(response, error)` tuple; check `TomServerCallError.hasError` to determine success. Any 2xx is a success and its body is deserialized into `R` — except `204`/`205`, which have no body, so `R` keeps its defaults. A request that never yields a response (refused connection, expired deadline, abort) comes back through the same tuple as `internalError == noResponseError` with the underlying failure in `exception`, not as a throw past it. May throw `TomServerConnectionException` when the server requests a client rethrow. |

#### TomServerConnectionException

Exception thrown when a server connection error occurs (invalid request state,
reading before sending, network errors).

- **Extends:** `TomException`

##### Constructors

```dart
TomServerConnectionException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
  String? requestUuid,
  String? uuid,
  TomServerCallError? serverCallError,
})
```

#### TomRequestAbortedException

Exception thrown when a request is aborted, e.g. when `TomServerCall.abort` is
called during a pending request.

- **Extends:** `TomException`

##### Constructors

```dart
TomRequestAbortedException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
  String? requestUuid,
})
```

#### TomRequestTimeoutException

Exception thrown when a request outlives its `TomServerCallSpecs.timeout`.
Raised with the key `server.send.request_timeout`, carrying `url` and
`timeoutMs` in `parameters`; the request is aborted on the way out so its
connection is released.

Deliberately **not** a subtype of `TomRequestAbortedException`, though a timeout
aborts the request: an abort is the application's own decision and repeating it
is pointless, whereas a timeout is the server failing to answer in time — the
case worth retrying. Code that wants to treat both alike can catch
`TomException`; code that wants to retry only timeouts could not tell them apart
again if this were a subclass.

- **Extends:** `TomException`

##### Constructors

```dart
TomRequestTimeoutException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
  String? requestUuid,
})
```

### File Transfer

#### TomFileSource

The bytes to upload together with what the server needs to know about them.
`open` is a *factory* rather than a stream because a Dart stream can be listened
to once, and retry-after-failure needs the same bytes a second time. A factory
that returns the *same* single-subscription stream every call satisfies the type
but breaks that contract; the second transfer fails with Dart's own
`StateError: Stream has already been listened to`, which is left untranslated
because it reports a defect in the calling code rather than a transfer
condition.

##### Constructors

```dart
TomFileSource.stream({
  required String fileName,
  required Stream<List<int>> Function() open,
  int? byteCount,
  String? mediaType,
})
```

##### Factory Constructors

```dart
factory TomFileSource.bytes(String fileName, List<int> bytes, {String? mediaType})
```

The buffer is copied into a `Uint8List`, so a caller mutating its own list
afterwards cannot change what a retry uploads.

##### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `guessMediaType` | `static String guessMediaType(String fileName)` | The media type for `fileName` via `StaticFileMimetypeMapping`, falling back to `application/octet-stream` — deliberately conservative, so an unknown extension becomes a binary blob rather than something a browser might render. |

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `fileName` | `String` | The *display* name; the server derives the storage key itself and keeps this only for `Content-Disposition` when serving the file back. |
| `byteCount` | `int?` | Total size, or `null` when not known in advance — the upload is then sent chunked and progress is indeterminate. |
| `mediaType` | `String` | The media type sent as `Content-Type` (defaults to `guessMediaType(fileName)`). |
| `hasKnownSize` | `bool` | Whether `byteCount` is known, which decides whether a transfer over this source can report a determinate fraction. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `open` | `Stream<List<int>> open()` | Starts a fresh read of the file's bytes; every call returns an independent stream. |
| `toString` | `String toString()` | *(override)* Renders name, media type and byte count. |

#### TomFileMetadata

What the server knows about a stored file, returned by
`TomFileTransferClient.upload` and `TomFileTransferClient.describe`. The `key` is
the server-generated storage key — opaque to the client, but worth carrying
because it identifies this exact stored revision.

##### Constructors

```dart
const TomFileMetadata({
  required String key,
  required String mediaType,
  required int byteCount,
  String? fileName,
  DateTime? storedAt,
  String? digest,
})
```

##### Factory Constructors

```dart
factory TomFileMetadata.fromJson(Map<String, dynamic> json)
```

Tolerant of missing optional members so a server can grow the descriptor without
breaking older clients; a missing or mistyped `key`, `mediaType` or `byteCount`
is a protocol error and throws `TomFileTransferException` keyed
`file_transfer.invalid_descriptor`.

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `key` | `String` | The server-generated storage key. |
| `mediaType` | `String` | The media type the file was stored with. |
| `byteCount` | `int` | The stored size in bytes. |
| `fileName` | `String?` | The original file name, when the server kept one. |
| `storedAt` | `DateTime?` | When the file was stored, when the server reports it. |
| `digest` | `String?` | The SHA-256 of the stored bytes as lowercase hex, when the server has one — for verifying a finished download, skipping an upload whose bytes are already stored, or recognising two keys as one file. Nullable here and not on the server's own `TomStoredBlob`, for two reasons that are both about this being the wire: a server may be older than this field, and a blob the server did not write itself has no recorded hash. Absent means "not told", never "empty file" — the digest of zero bytes is a real and well-known value. |
| `hashCode` | `int` | *(override)* Hash over key, media type, byte count, file name, `storedAt` and `digest`. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toJson` | `Map<String, dynamic> toJson()` | The JSON descriptor; optional members are omitted rather than written as `null`, so a round trip through `fromJson` produces an equal object. |
| `toString` | `String toString()` | *(override)* Renders key, media type, byte count and file name. |

##### Operators

| Operator | Signature | Description |
| --- | --- | --- |
| `operator ==` | `bool operator ==(Object other)` | *(override)* Equal when every field matches. |

#### TomTransferProgress

How far a transfer has got. `total` is `null` whenever the size is not known
ahead of time — an upload from an unmeasurable source, or a download whose
response carries no `Content-Length`.

##### Constructors

```dart
const TomTransferProgress(int transferred, int? total)
```

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `transferred` | `int` | Bytes moved so far. |
| `total` | `int?` | Total bytes, or `null` when unknown. |
| `isDeterminate` | `bool` | Whether a meaningful percentage can be shown; a UI should read this rather than guess, and fall back to a spinner when it is `false`. |
| `fraction` | `double?` | The completed fraction in `0.0 .. 1.0`, or `null` when indeterminate. Clamped, because a server may report a `Content-Length` that a chunked re-encoding then exceeds. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* Renders `"TomTransferProgress(<transferred>/<total>)"`. |

#### TomTransferCancellation

A cancel signal shared with an in-flight transfer, wrapping the `Future`-based
abort trigger `package:http` expects. One instance covers one transfer, and
`cancel` is idempotent so a UI can wire it to a button without tracking whether
it already fired.

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `trigger` | `Future<void>` | The future that completes when `cancel` is called. |
| `isCancelled` | `bool` | Whether cancellation has been requested. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `cancel` | `void cancel()` | Requests cancellation; does nothing if already cancelled. |
| `throwIfCancelled` | `void throwIfCancelled()` | Throws `file_transfer.cancelled` when cancellation was already requested — used at the start of a transfer so a cancellation that arrived early produces the same error as one arriving mid-flight. |

#### TomFileTransferClient

Moves file bytes between an application and a file store. Four operations,
matching the server-side blob-store contract one for one, addressed by
application-owned **slot** (`invoices/4711/scan`) rather than by storage key:
keys are server-generated, and a client that could name its own would turn any
upload endpoint into an open write surface. Implementations must stream —
neither `upload` nor `download` may buffer a whole file.

- **Extends:** none (abstract base)

##### Constructors

```dart
const TomFileTransferClient()
```

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `upload` | `Future<TomFileMetadata> upload({required String slot, required TomFileSource source, void Function(TomTransferProgress progress)? onProgress, TomTransferCancellation? cancellation})` | Uploads `source` into `slot` and returns what the server stored. `onProgress` is called as bytes leave the client; `cancellation` aborts the request, completing the future with `file_transfer.cancelled`. |
| `download` | `Stream<List<int>> download(String slot, {void Function(TomTransferProgress progress)? onProgress, TomTransferCancellation? cancellation})` | Streams the file stored in `slot`. Lazy — nothing is requested until the stream is listened to — and errors with `file_transfer.not_found` when the slot is empty. |
| `describe` | `Future<TomFileMetadata?> describe(String slot)` | Describes the file in `slot`, or `null` when the slot is empty. Must not transfer the file's bytes, so a UI can show name, type and size without downloading anything. |
| `remove` | `Future<bool> remove(String slot)` | Deletes the file in `slot`, returning whether anything was deleted. An empty slot returns `false` rather than throwing — the caller's intent is already satisfied. |
| `close` | `void close()` | Releases any connections held by this client. |

#### TomHttpFileTransferClient

The HTTP implementation. Uploads use `AbortableStreamedRequest`, so bytes reach
the socket as the source produces them; downloads read the streamed response
directly. Connections are pooled by a `TomServerChannel`.

- **Extends:** `TomFileTransferClient`

The wire contract — every operation addresses `<baseUri>/<slot>`:

| Method | Request | Response |
| --- | --- | --- |
| `POST` | the file's bytes, `Content-Type`, optional `Content-Length`, `Content-Disposition` | `200`/`201` + JSON descriptor |
| `GET` | — | `200` + the file's bytes, `404` when empty |
| `HEAD` | — | `200` + descriptor headers, `404` when empty |
| `DELETE` | — | `200`/`204` when deleted, `404` when empty |

`HEAD` answers `describe` from headers alone, because a describe that
transferred the file would defeat its purpose.

##### Constructors

```dart
TomHttpFileTransferClient({
  required Uri baseUri,
  TomServerChannel? channel,
  bool includeBearerAuthentication = true,
  Map<String, String> headers = const {},
  Map<String, String> Function()? headerProvider,
})
```

`channel` is optional; when omitted one is created for `baseUri`'s host and port.
Pass an existing channel to share a connection pool — only a channel this client
created is closed by `close`. `headerProvider` supplies headers that must be
computed *per request*, which `headers` cannot: a credential rotates, and a
client built once at startup would otherwise keep presenting the value it
captured. Returning an `Authorization` header from it suppresses the built-in
bearer, so there is one credential on the request rather than two spellings of
one.

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `baseUri` | `Uri` | The root slot paths are resolved against (trailing slash removed). |
| `channel` | `TomServerChannel` | The channel providing the pooled HTTP client. |
| `includeBearerAuthentication` | `bool` | Whether to send the bearer token from `TomBearerAuthentication`. Leave it on unless the endpoints are genuinely public — a file store is exactly the kind of endpoint that should not be. |
| `headers` | `Map<String, String>` | Extra headers sent with every request (unmodifiable). |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `uriForSlot` | `Uri uriForSlot(String slot)` | The URL for `slot`, with each path segment escaped individually so a slot cannot smuggle a `..` or a query string past the base URI. Throws `file_transfer.invalid_slot` for an empty slot or one containing `.` / `..` segments. |
| `upload` | `Future<TomFileMetadata> upload({required String slot, required TomFileSource source, void Function(TomTransferProgress progress)? onProgress, TomTransferCancellation? cancellation})` | *(override)* `POST`s the streamed body and decodes the JSON descriptor from the response. |
| `download` | `Stream<List<int>> download(String slot, {void Function(TomTransferProgress progress)? onProgress, TomTransferCancellation? cancellation})` | *(override)* `GET`s the slot and yields the response stream, translating an abort into `file_transfer.cancelled`. |
| `describe` | `Future<TomFileMetadata?> describe(String slot)` | *(override)* `HEAD`s the slot and builds metadata from the `x-tom-file` descriptor header, or from `content-length` / `content-type` / `content-disposition` when it is absent. |
| `remove` | `Future<bool> remove(String slot)` | *(override)* `DELETE`s the slot; `404` returns `false`. |
| `close` | `void close()` | *(override)* Closes the channel only when this client created it — a shared one belongs to whoever passed it in. |

#### TomMemoryFileTransferClient

A `TomFileTransferClient` that keeps everything in a map. For tests, previews and
offline modes: it honours the same progress and cancellation contract as the HTTP
client (cancellation is checked per chunk in both directions), so a widget wired
to it exercises the real code paths without a server.

- **Extends:** `TomFileTransferClient`

##### Constructors

```dart
TomMemoryFileTransferClient({int chunkSize = 64 * 1024})
```

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `chunkSize` | `int` | How large the pieces handed to `onProgress` are; the default is small enough that a test observes several progress events for a modest payload. |
| `slots` | `Iterable<String>` | The slots currently holding a file. |

##### Methods

The five `TomFileTransferClient` operations, all overridden. Storage keys are
minted as `memory/<counter>/<fileName>`; `close` clears the stored bytes and
metadata.

#### TomFileTransferException

Exception thrown when a file transfer fails.

- **Extends:** `TomException`

##### Constructors

```dart
TomFileTransferException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
  String? requestUuid,
  String? uuid,
})
```

##### Error keys

Each key names a condition a running system can meet, so a mistake in the
calling code is deliberately not among them. The list is the whole contract:
`file_transfer_test.dart` fails if it drifts from the keys actually thrown.

| Key | Meaning |
| --- | --- |
| `file_transfer.not_found` | No file is stored in the requested slot. |
| `file_transfer.cancelled` | The caller cancelled the transfer. |
| `file_transfer.rejected` | The server refused the transfer (status code in `parameters['statusCode']`). |
| `file_transfer.invalid_descriptor` | The server's description of a stored file was unreadable: not valid JSON, not a JSON object, missing `key` / `mediaType` / `byteCount`, or a `HEAD` that described nothing at all. |
| `file_transfer.invalid_slot` | A slot was empty or contained `.` / `..` segments. |

### Resilience

Source: `lib/src/tombase/http_connection/resilience.dart`. Timeout, total
deadline, retries, circuit breaker and bulkhead for outgoing HTTP calls,
applied per destination (`scheme://host:port`) by `TomResilientClient`. The
framework's default client factory wraps the installed outbound client
(`TomOutboundHttp`), else the platform client, in one. Configuration, defaults and behaviour
are described in [HTTP Connection → Resilience](../http_connection/http_connection.md#resilience).

#### TomHttpResilienceException

A call refused or abandoned by a resilience policy.

- **Extends:** `TomException`

##### Constructors

```dart
TomHttpResilienceException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  Object? rootException,
  StackTrace? stack,
})
```

##### Error keys

| Key | Meaning |
| --- | --- |
| `http.client.timeout` | An attempt did not receive a response within the policy's timeout. `parameters`: `destination`, `timeoutMs`. |
| `http.client.deadline_exceeded` | The call's total deadline passed — across its attempts, backoffs and the bulkhead wait. `parameters`: `destination`. |
| `http.client.address_refused` | The address guard refused the host's address; nothing was sent. `parameters`: `host`, `address`, `reason` (`loopback`, `private`, `link-local`, `unique-local`, `metadata`, `unspecified`, `multicast`). |
| `http.client.circuit_open` | The destination's circuit is open; the call was not sent. `parameters`: `destination`. |
| `http.client.bulkhead_full` | The destination already has the most concurrent and queued calls the policy allows; the call was not sent. `parameters`: `destination`. |
| `http.client.config.invalid` | A resilience configuration value has the wrong shape. `parameters`: `key` and `value`, or `destination`. |

#### TomHttpRetryPolicy

When and how often a failed attempt is repeated.

##### Constructors

```dart
const TomHttpRetryPolicy({
  int maxAttempts = 3,
  Duration initialBackoff = const Duration(milliseconds: 200),
  Duration maxBackoff = const Duration(seconds: 5),
  Set<int> retryStatuses = const {429, 502, 503, 504},
  Set<String> idempotentMethods = const {'GET', 'HEAD', 'OPTIONS', 'PUT', 'DELETE', 'TRACE'},
})
```

##### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `none` | `static const TomHttpRetryPolicy` | A policy that never retries (`maxAttempts: 1`). |

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `maxAttempts` | `int` | The most attempts a call gets, the first included; `1` never retries. |
| `initialBackoff` | `Duration` | The wait before the first retry; each further retry doubles it. |
| `maxBackoff` | `Duration` | The longest wait between attempts, and the longest `Retry-After` honoured. |
| `retryStatuses` | `Set<int>` | The response statuses that are retried. |
| `idempotentMethods` | `Set<String>` | The methods safe to repeat; any other method needs an `Idempotency-Key` header. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `mayRetry` | `bool mayRetry(BaseRequest request)` | Whether `request` may be sent more than once: `maxAttempts > 1`, a buffered `Request`, and an idempotent method or an `Idempotency-Key` header. |
| `backoffBefore` | `Duration backoffBefore(int nextAttempt, Random random, {Duration? retryAfter})` | The wait before attempt `nextAttempt` (2 for the first retry): half fixed, half random below `initialBackoff × 2^(nextAttempt−2)` capped at `maxBackoff` — or `retryAfter` when it is no longer than `maxBackoff`. |

#### TomCircuitBreakerPolicy

When a destination's circuit opens and how long it stays open.

##### Constructors

```dart
const TomCircuitBreakerPolicy({
  int failureThreshold = 5,
  Duration openDuration = const Duration(seconds: 30),
  Duration? window,
})
```

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `failureThreshold` | `int` | Failed attempts — an error, a timeout or a `5xx` — that open the circuit: consecutive ones, or with `window` any within it. |
| `openDuration` | `Duration` | How long an open circuit refuses calls before letting one trial through. |
| `window` | `Duration?` | With a window, `failureThreshold` failures within it open the circuit, successes in between notwithstanding; `null`, the default, counts consecutive failures. |

#### TomBulkheadPolicy

How many calls one destination may have at once.

##### Constructors

```dart
const TomBulkheadPolicy({int maxConcurrent = 32, int maxQueued = 64})
```

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `maxConcurrent` | `int` | Calls in flight at once; the next one waits in the queue. |
| `maxQueued` | `int` | Calls waiting at once; beyond it a call is refused at once. |

#### TomHttpResiliencePolicy

The policies applied to calls to one destination. A `null` breaker or bulkhead
switches that policy off; a `null` timeout waits forever.

##### Constructors

```dart
const TomHttpResiliencePolicy({
  Duration? timeout = const Duration(seconds: 30),
  Duration? streamedTimeout,
  Duration? deadline,
  TomHttpRetryPolicy retry = const TomHttpRetryPolicy(),
  TomCircuitBreakerPolicy? circuitBreaker = const TomCircuitBreakerPolicy(),
  TomBulkheadPolicy? bulkhead = const TomBulkheadPolicy(),
})
```

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `timeout` | `Duration?` | How long one attempt may wait for its response's status and headers, for a request whose body is buffered (a `Request`). |
| `streamedTimeout` | `Duration?` | The same for a request whose body is streamed (`StreamedRequest`, `MultipartRequest`) — an upload, answered only once the body has arrived; `null`, the default, waits forever. |
| `deadline` | `Duration?` | How long a whole call may take — every attempt, backoff and bulkhead wait together; `null`, the default, sets none. A caller's `TomHttpDeadline.within` may set an earlier one. |
| `retry` | `TomHttpRetryPolicy` | When failed attempts are repeated. |
| `circuitBreaker` | `TomCircuitBreakerPolicy?` | When the destination's circuit opens, or `null` for no breaker. |
| `bulkhead` | `TomBulkheadPolicy?` | How many concurrent calls the destination takes, or `null` for no limit. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `merge` | `TomHttpResiliencePolicy merge(Map<Object?, Object?> map)` | This policy with the parts a configuration `map` names replaced (the keys of `TomHttpResilience.configure`, without `destinations`). Throws `http.client.config.invalid` for a value of the wrong shape. |

#### TomCircuitBreaker

The circuit breaker of one destination. `TomHttpResilience.breakerFor` keeps one
per destination; the client drives it.

##### Constructors

```dart
TomCircuitBreaker(TomCircuitBreakerPolicy policy, {DateTime Function()? clock})
```

A closed breaker; `clock` defaults to `DateTime.now`.

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `policy` | `TomCircuitBreakerPolicy` | The thresholds this breaker applies; replaced when a call brings another policy. |
| `state` | `TomCircuitState` | The current state; an open circuit whose open duration has passed reads as half-open. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `tryAcquire` | `bool tryAcquire()` | Whether a call may be sent now. Half-open, one call is let through as the trial and every other call is refused until it ends. |
| `recordSuccess` | `void recordSuccess()` | Records a successful attempt: the consecutive count resets and the circuit closes; in window mode the failures within the window still count, unless this was the half-open trial. |
| `recordFailure` | `void recordFailure()` | Records a failed attempt: a failed trial reopens the circuit, and the `failureThreshold`th failure opens it — consecutive, or within the policy's `window`. |

#### TomBulkhead

The bulkhead of one destination: at most `maxConcurrent` calls at once, at most
`maxQueued` waiting. `TomHttpResilience.bulkheadFor` keeps one per destination.

##### Constructors

```dart
TomBulkhead(TomBulkheadPolicy policy)
```

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `policy` | `TomBulkheadPolicy` | The limits this bulkhead applies; replaced when a call brings another policy. |
| `active` | `int` | Calls holding a permit now. |
| `queued` | `int` | Calls waiting for one. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `acquire` | `Future<void Function()?> acquire({Duration? within})` | Takes a permit, waiting in the queue when every permit is taken, and answers the function that returns it — call it exactly once (further calls do nothing). Answers `null`, without waiting, when the queue is full too. With `within`, a longer wait leaves the queue and throws `TimeoutException`. A returned permit passes straight to the next waiting caller. |

#### TomHttpResilience

The isolate's resilience configuration and per-destination state. Static only.

```dart
abstract final class TomHttpResilience
```

##### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `clock` | `static DateTime Function()` | The clock circuit breakers read; replaceable for tests. Default `DateTime.now`. |
| `defaults` | `static TomHttpResiliencePolicy` | The policy of every destination without one of its own (getter and setter). Default `const TomHttpResiliencePolicy()`. |

##### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `destinationOf` | `static String destinationOf(Uri uri)` | The destination `uri` belongs to: `scheme://host:port`, with `443` for `https` and `80` for `http` when the URL names no port. |
| `setDestinationPolicy` | `static void setDestinationPolicy(String destination, TomHttpResiliencePolicy policy)` | Gives `destination` (`scheme://host[:port]`, or a URL on it) its own policy. |
| `policyFor` | `static TomHttpResiliencePolicy policyFor(Uri uri)` | The policy calls to `uri` are made under: the destination's own, else `defaults`. |
| `breakerFor` | `static TomCircuitBreaker? breakerFor(String destination, TomHttpResiliencePolicy policy)` | The destination's circuit breaker with `policy`'s thresholds, created on first use, or `null` when `policy` has none. Registers the `tom_http_client_circuit_open` gauge. |
| `bulkheadFor` | `static TomBulkhead? bulkheadFor(String destination, TomHttpResiliencePolicy policy)` | The destination's bulkhead with `policy`'s limits, created on first use, or `null` when `policy` has none. |
| `configure` | `static void configure(Object? config)` | Applies a configuration map — `timeoutMs`, `streamedTimeoutMs`, `deadlineMs`, `retry`, `circuitBreaker` (with `windowMs`), `bulkhead`, `destinations`; `proxy` and `addressGuard` are `TomOutboundConnections.configure`'s. The top level replaces parts of `defaults`, each destination's map parts of the new defaults, and the destination policies are replaced as a whole. Throws `http.client.config.invalid` for a `config` that is not a map or holds a value of the wrong shape, before anything is applied. |
| `reset` | `static void reset()` | Forgets every policy and every destination's breaker and bulkhead, unregisters the circuit gauge and restores `clock`, as a fresh isolate starts. For tests. |

#### TomResilientClient

A `package:http` client applying the resilience policies to every call: the
timeout per attempt, retries for calls that may be repeated, the destination's
circuit breaker and bulkhead. Records the `tom_http_client_*` series into
`TomMetrics.registry`, and adds the current trace to every call it sends
(`propagateTrace`). With a tracer installed (`TomTracing`, context module) every
call is a `client` span named after its method, carrying `http.request.method`,
`url.full` (no query or user info), `server.address`, `server.port` and
`http.response.status_code`; a `5xx` or a call with no answer marks it failed.

- **Extends:** `BaseClient` (`package:http`) — `get`, `post`, `put`, `delete`, `read` and the other convenience methods all go through `send`.

##### Constructors

```dart
TomResilientClient([Client? inner, TomHttpResiliencePolicy? policy, Random? random])
```

Sends through `inner` — when omitted, the client `TomOutboundHttp.newClient`
answers at the first request, so a proxy or guard installed after construction
still applies. With `policy` every call uses it; without,
`TomHttpResilience.policyFor` decides per destination. `random` drives the
backoff jitter.

##### Properties

| Property | Type | Description |
| --- | --- | --- |
| `policy` | `TomHttpResiliencePolicy?` | The policy of every call, or `null` to use the destination's. |

##### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `propagateTrace` | `static void propagateTrace(BaseRequest request, {TomTraceContext? span})` | Adds the current trace to `request` as a new child span — `traceparent`, and `tracestate` when the trace carries one — so the callee continues it; a Tom server then takes the trace id as its request id. With `span`, the position of the client span the call is recorded in, that position is sent as it is, so the callee's span is a child of the call's. Adds nothing outside a trace, or when the request already names a `traceparent`. The request id itself is not sent: a callee believes a request-id header only from its own trusted proxies. |

##### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `send` | `Future<StreamedResponse> send(BaseRequest request)` | *(override)* With a tracer installed, opens the call's `client` span. Adds the trace (`propagateTrace`, the client span's position when there is one), then sends `request` under its policy, by the earlier of the caller's `TomHttpDeadline` and the policy's `deadline`. Records each attempt's latency (`tom_http_client_attempt_duration_seconds`). Throws `TomHttpResilienceException` (`http.client.circuit_open`, `http.client.bulkhead_full`, `http.client.deadline_exceeded`, or `http.client.timeout` once the attempts run out), or the inner client's error (`http.client.address_refused` from a guarded inner client); returns the last response when a retryable status outlasts the attempts. The bulkhead permit is held until the response body has been read, has failed or was cancelled. |
| `close` | `void close()` | *(override)* Closes the inner client (when one was made). |

#### TomOutboundHttp

Where the framework's outbound calls get their inner client. Static only.

```dart
abstract final class TomOutboundHttp
```

| Member | Signature | Description |
| --- | --- | --- |
| `clientFactory` | `static Client Function()? clientFactory` | The factory `newClient` uses (getter and setter); `null`, the default, is `package:http`'s `Client`. A server installs one through `TomOutboundConnections`. |
| `newClient` | `static Client newClient()` | A new inner client from `clientFactory`, else `package:http`'s. |
| `reset` | `static void reset()` | Forgets an installed factory. For tests. |

#### TomHttpDeadline

A total deadline for the outgoing calls made inside a callback. Static only.

```dart
abstract final class TomHttpDeadline
```

| Member | Signature | Description |
| --- | --- | --- |
| `within` | `static Future<T> within<T>(Duration budget, Future<T> Function() body)` | Runs `body` with every call a `TomResilientClient` sends inside it bounded by `budget` from now — or by an enclosing deadline, when that is earlier. A call past it fails with `http.client.deadline_exceeded`. |
| `current` | `static DateTime? get current` | The deadline of the calls made now, or `null`. |

### Outbound Connections (`tom_core_kernel_io.dart`)

Source: `lib/src/tombase/http_connection/outbound_io.dart`, exported by
`tom_core_kernel_io.dart` (needs `dart:io`). The forward proxy and the address
guard of outgoing calls; see
[HTTP Connection → Proxy and Address Guard](../http_connection/http_connection.md#proxy-and-address-guard).

#### TomOutboundProxy

A forward proxy for outgoing calls.

```dart
TomOutboundProxy({required Uri url, List<String> noProxy = const [], String? username, String? password})
```

Throws `http.client.config.invalid` for a URL that is not `http://host:port`,
or a username without a password (or the other way round).

| Member | Signature | Description |
| --- | --- | --- |
| `url` | `Uri` | The proxy's URL. |
| `noProxy` | `List<String>` | The hosts reached directly: a name, a domain with its subdomains (`.example.com` or `example.com`), an address, a CIDR range, or `*`. |
| `username`, `password` | `String?` | The proxy's credentials, sent as `Proxy-Authorization: Basic`. |
| `fromConfiguration` | `static TomOutboundProxy? fromConfiguration(Object? map)` | The proxy of the `httpClient.proxy` map (`url`, `noProxy`, `username`, `password`); `null` without one. |
| `bypasses` | `bool bypasses(Uri uri)` | Whether `uri`'s host is reached directly. |
| `findProxy` | `String findProxy(Uri uri)` | The `HttpClient.findProxy` answer: `DIRECT`, or `PROXY [user:pass@]host:port`. |

#### TomAddressRange

An address range: an address and a prefix length.

| Member | Signature | Description |
| --- | --- | --- |
| `tryParse` | `static TomAddressRange? tryParse(String text)` | `10.0.0.0/8`, `fd00::/8`, or one address; `null` for anything else. |
| `prefixLength` | `int` | The prefix length in bits. |
| `text` | `String` | The range as written. |
| `contains` | `bool contains(InternetAddress address)` | Whether `address` lies in the range (an IPv4-mapped IPv6 address as its IPv4 address). |

#### TomAddressGuard

Refuses outgoing connections to loopback, private, link-local, unique-local,
unspecified, multicast and cloud-metadata addresses unless an allow entry
covers them; a metadata service only when its address is named exactly.

```dart
TomAddressGuard({List<String> allow = const [], Future<List<InternetAddress>> Function(String host)? lookup})
```

| Member | Signature | Description |
| --- | --- | --- |
| `allow` | `List<TomAddressRange>` | The addresses and ranges let through. |
| `metadataHosts` | `static const Set<String>` | `metadata.google.internal`, `metadata.goog`, `metadata`. |
| `fromConfiguration` | `static TomAddressGuard? fromConfiguration(Object? map)` | The guard of the `httpClient.addressGuard` map (`enabled`, `allow`), `true` or `false`; `null` when off. |
| `refusalOf` | `String? refusalOf(InternetAddress address)` | Why `address` is refused (`loopback`, `private`, `link-local`, `unique-local`, `metadata`, `unspecified`, `multicast`), or `null`. |
| `resolve` | `Future<List<InternetAddress>> resolve(String host)` | The addresses `host` resolves to, every one checked; throws `http.client.address_refused` for a refused one or a metadata host name. |
| `connectionFactory` | `Future<ConnectionTask<Socket>> Function(Uri, String?, int?) connectionFactory({SecurityContext? context})` | An `HttpClient.connectionFactory`: checks the target, then connects to the checked address (TLS with `context`, verified against the host name) or, through a proxy, to the proxy. |

#### TomOutboundConnections

The proxy and address guard of the isolate's outgoing calls. Static only.

```dart
abstract final class TomOutboundConnections
```

| Member | Signature | Description |
| --- | --- | --- |
| `proxy` | `static TomOutboundProxy? get proxy` | The installed proxy, or `null`. |
| `addressGuard` | `static TomAddressGuard? get addressGuard` | The installed guard, or `null`. |
| `install` | `static void install({TomOutboundProxy? proxy, TomAddressGuard? addressGuard})` | Sets both and installs `TomOutboundHttp.clientFactory` building `client`s with them (or none when both are `null`). |
| `configure` | `static void configure(Object? map)` | Applies the `proxy` and `addressGuard` keys of an `httpClient` map with `install`; throws `http.client.config.invalid` before anything is applied. |
| `httpClient` | `static HttpClient httpClient({SecurityContext? context, TomAddressGuard? guard, bool useInstalledGuard = true})` | A `dart:io` client through the proxy, checked by `guard` or the installed guard (none with `useInstalledGuard: false`). |
| `client` | `static Client client({SecurityContext? context, TomAddressGuard? guard, bool useInstalledGuard = true})` | A `package:http` client over `httpClient`. |
| `reset` | `static void reset()` | Forgets both and the installed factory. For tests. |

## Enums

### TomCircuitState

Source: `lib/src/tombase/http_connection/resilience.dart`. Where a
destination's circuit stands.

| Value | Meaning |
| --- | --- |
| `closed` | Calls go through; failures are counted. |
| `open` | Calls are refused until the open duration has passed. |
| `halfOpen` | One trial call goes through; its outcome closes or reopens the circuit. |

## Global Functions and Constants

### Constants

| Constant | Type | Description |
| --- | --- | --- |
| `tomDefaultAuthRetryPolicy` | `TomAuthRetryPolicy` | The zero-config default policy: a single `401` refreshes once and retries once. |

### Functions

| Function | Signature | Description |
| --- | --- | --- |
| `tomRemoteApis` | `TomRemoteApis get tomRemoteApis` | Global accessor (getter) for the `TomRemoteApis` singleton. |
| `tomRunWithAuthRetry` | `Future<R> tomRunWithAuthRetry<R>({required Future<R> Function() send, required int Function(R response) statusOf, required TomAuthRefresher refresher, TomAuthRetryPolicy? policy, String? Function(R response)? errorKeyOf})` | Runs `send` under the active refresh/retry policy: replays the request after refreshing the token on an expiry status, and throws `TomAuthExpiredException` when the status persists after the retries. |
| `decodeFileDescriptor` | `TomFileMetadata decodeFileDescriptor(String body)` | Decodes the JSON descriptor body shared by the upload and describe responses; throws `file_transfer.invalid_descriptor` when the body is not valid JSON or not a JSON object. Extracted so both the HTTP client and any server implementing the wire contract read the same shape. |
| `tomFileDescriptorHeaders` | `Map<String, String> tomFileDescriptorHeaders(TomFileMetadata metadata)` | Writes the `x-tom-file` descriptor header (plus `Content-Type` / `Content-Length` / `Content-Disposition`, and `ETag` when the descriptor carries a digest) that a `HEAD` response needs so `describe` can answer without a body. The `ETag` is *strong* — quoted, no `W/` prefix — because the digest identifies the bytes exactly, which is what makes a conditional range request legal against it. Lives beside the client because it is the *contract*, not an implementation. |
| `tomEscapeFileNameForDisposition` | `String tomEscapeFileNameForDisposition(String fileName)` | Escapes a file name for a quoted `Content-Disposition` parameter. Only the two characters that can terminate or escape the quoted string are touched; anything more aggressive would mangle legitimate names. |
| `tomFileNameFromDisposition` | `String? tomFileNameFromDisposition(String? disposition)` | Extracts `filename="…"` (including the RFC 5987 `filename*=` form) from a `Content-Disposition` header, or `null` when the header is absent or names no file. Public, beside its writing counterpart, so the two halves cannot drift. |
