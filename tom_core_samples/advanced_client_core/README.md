# advanced_client_core

Flutter-free client core for the **advanced Tom Core full-stack
sample** (see [`../README_advanced_sample.md`](../README_advanced_sample.md)).

The authenticated HTTP layer shared by `advanced_app_client` and
`advanced_authadmin_client`. Nothing here imports Flutter, so the JSON↔DTO
parsers are unit-testable headless (no sockets in tests).

> **Part of the [Tom Core user guide](../README_advanced_sample.md#user-guide).**
> This package is documented in context by
> **[06 · Authentication (JWT)](../README_advanced_06_authentication.md)**, with
> its client-side usage in
> [11 · The two Flutter clients](../README_advanced_11_clients_app_admin.md).

**Start with the example.**
[`example/authenticated_call_example.dart`](example/authenticated_call_example.dart)
is the path every screen of both clients takes, reduced to its three steps:
resolve the `AdvancedClientConfig` bean, log in through `AuthClient`, and list
the caller's workspaces through `AppApiClient`, whose `AuthorizedHttp` attaches
the bearer. It needs the running stack —
[`tool/run_cross_tier_integration.sh`](tool/run_cross_tier_integration.sh) boots
both servers and their databases — and with none running it says so and exits
with status 2:

```sh
dart run example/authenticated_call_example.dart
```

Its work is in `listWorkspacesAs`, which takes the transport as a parameter, so
`test/examples_test.dart` runs the same sequence over a fake transport, and also
runs the file under the command above.
[The family's index](../README_advanced_sample.md#the-ten-packages) says which
of the ten carry an `example/`, and why.

## The HTTP seam

Every client talks to the servers through one seam, `JsonTransport`
(`lib/src/http/json_transport.dart`) — a request reduced to *method, URI,
headers, JSON body* → `HttpJsonResponse(statusCode, body)`. The live
`HttpJsonTransport` backs it with `package:http`, whose client is the platform's
own — `dart:io` natively, `fetch` in a browser — so the same core serves the
Flutter clients on every target, the web included; tests pass a fake, so the
whole client core unit-tests with no sockets.

## Addressing a call: by registry endpoint

No client spells a route or a method. Every endpoint's route, method and URL
parameters are declared once, in `advanced_todo_contracts`' `authApi` /
`adminApi` / `appApi`, and the servers bind to that declaration by API id. Each
client names the endpoint instead — `_call('appListItems', parameters:
{'listId': listId})` — and `registryRoute` (`lib/src/http/registry_route.dart`)
resolves it with the kernel's `TomApiEndpoint.resolveUri`: path captures bind
through the endpoint's `urlParameterMapping` (or their own name), mapped query
parameters are appended, and the method is the declared one.

That is what keeps the three tiers in agreement by construction rather than by
inspection. Renaming a route in the registry moves both servers and all three
clients; had the clients spelled their paths, they would have kept addressing
the old route, and a fake transport asserting the same literals would have
stayed green. `test/registry_routes_test.dart` is the proof: it moves each
route and requires the client to follow.

## `AuthClient`

`AuthClient` (`lib/src/auth/auth_client.dart`) sequences the auth server's
`/auth/*` calls and stores the token pair:

- `login(LoginRequest)` — POSTs `/auth/login`, maps a non-success status to a
  typed `AuthClientException` (carrying the server's stable error `key` when
  present), and on success stores the returned pair via
  `TomBearerAuthentication.setTokens` so every later request can attach the
  bearer. For an account enrolled in a second factor the result carries
  `requires2FA` and the stored pair is *interim* — it authorizes nothing until
  the challenge is answered.
- `pendingChallenge` — the `Tom2FAChallenge` the stored interim token is waiting
  on (mechanism, hint, attempts remaining, expiry, the mechanism's `clientData`),
  or `null` when there is no half-finished login. Read straight out of the
  token's claims, so the client never mirrors challenge state that could drift
  from the server's.
- `submitSecondFactor(code)` — POSTs `/auth/second-factor` with the code and the
  interim token **in the body** (the endpoint is public: the interim principal is
  not authenticated, so a bearer gate would reject the very request it exists to
  serve). On success stores and returns the completed pair. A refused code throws
  with `AuthClientException.canRetrySecondFactor` set, having already stored the
  server's re-issued token — the attempt counter lives *inside* the token, so
  retrying against a stale copy would never spend an attempt.
- `pendingEnrolment` — the `Tom2FAPendingEnrolment` the stored interim token is
  offering (which mechanisms, whether declining is allowed, and — after
  `beginEnrolment` — the mechanism's `clientData` with the secret to show), read
  out of the token's claims like `pendingChallenge`.
- `beginEnrolment(type)` / `confirmEnrolment(code)` / `skipEnrolment()` — the
  three enrolment passes. Each stores whatever token comes back, which is what
  makes them chainable: `confirm` needs the token `begin` produced, not the one
  `login` did. A confirmed enrolment issues the *final* pair outright — deriving
  a code from the just-issued secret has already proved possession — and `skip`
  only works when the offer was skippable.
- `loginResources()` — GETs the public `/auth/resources/login` bundle (no bearer,
  no prior login) for the sign-in screen's texts.
- `refresh()` — renews the server-side session without signing in again:
  POSTs `/auth/refresh` with the stored refresh token in the body (the bearer,
  possibly expired, names the session) and stores the new pair with the next
  refresh token. Each refresh token is good for one use; a refusal that ends
  the session (`login.error.session.*`, e.g. a token presented twice) clears
  the stored session. Throws `auth.no_refresh_token` without one.
  `AuthorizedHttp` calls it once on a `401` and retries.
- `logout()` — `/auth/logout`, which ends the session on the auth server, then
  **always** discards the local tokens (even if the server call fails),
  including a half-finished 2FA challenge.
- A step-up demand (`403`, `authentication.step_up.required`) from either
  server surfaces as the kernel's typed `TomStepUpRequiredError`.

```dart
final auth = AuthClient(Uri.parse('http://localhost:8081'));
final result = await auth.login(
    LoginRequest(username: 'alice', password: 'alice-pass'));
// result.user is the principal; the bearer is now stored for app/admin calls.

// A 2FA account (`dave`) stops half-way and needs the second pass:
if (result.requires2FA) {
  final digits = auth.pendingChallenge?.clientData['digits']; // 6, for TOTP
  await auth.submitSecondFactor(codeFromUser);
}
```

The client treats the authorization token as an **opaque bearer**
(`decryptTokens: false` by default): it reads identity from `LoginResult.user`
and field grades from the app API, so no RSA key is configured client-side.

## `AuthorizedHttp`

`AuthorizedHttp` (`lib/src/http/authorized_http.dart`) is the decorator the app
and admin API clients send every authenticated call through. It
supplies the two client-specific seams to the framework's pluggable refresh/retry
policy (`tom_core_kernel`'s `tomRunWithAuthRetry`, G-AUTH-3) — the `JsonTransport`
for the call and a `TomAuthRefresher` backed by `AuthClient.refresh` for recovery
— rather than hand-coding the sequence:

- Injects `Authorization: Bearer <authzToken>` from the stored session, merged
  with any caller-supplied headers, read **fresh on every attempt**.
- On a `401` the kernel policy refreshes the token pair **once** and retries the
  request **exactly once** — so a single token expiry is invisible to the caller.
- A `2xx` (or any non-401 status such as `403`/`404` the API client maps itself)
  is returned as-is. A `401` that persists *after* the refresh+retry throws the
  kernel's `TomAuthExpiredException` (the session is dead — re-authenticate); a
  refresh that itself fails surfaces its own `AuthClientException`.

```dart
final transport = HttpJsonTransport();
final auth = AuthClient(Uri.parse('http://localhost:8081'), transport: transport);
final http = AuthorizedHttp(transport, auth);
// After login, every send carries the bearer and self-heals one expiry:
final response = await http.send(
    method: 'GET', uri: Uri.parse('http://localhost:8080/items'));
```

## `AppApiClient`

`AppApiClient` (`lib/src/api/app_api_client.dart`) is the typed client over
`advanced_app_server`'s todo-board endpoints (the `appApi` registry). It
implements the shared `AppApiService` interface — so it is the live seam the app
client's backend plugs in, with an in-memory fake implementing the
same interface for widget tests — and routes every call through
`AuthorizedHttp`, so the bearer is attached and a single token expiry self-heals.

The JSON↔entity mapping lives in **pure** top-level `parse*` functions
(`parseWorkspace(s)`, `parseProject(s)`, `parseList(s)`, `parseItem(s)`,
`parseComment(s)`, `parseSubtask(s)`),
unit-tested against captured server-shaped responses with no socket — mirroring
`core_client_sample`'s `LiveTodoReadClient` discipline. The principal's
authorization arrives as a flat `resourceKey → roleName` map from
`GET /resource-roles` (`AppApiClient.resourceRoles`, decoded inline), which the
app client installs in the framework registry to grade fields locally.

- **Wire shape.** The app server emits the framework serialization of each
  service result: a single entity as `entity.toJson()`, a list as a *bare* JSON
  array of those maps (no `{items:[…]}` envelope), dates as the `@!@`-prefixed
  ISO string, and the resource-role map as a plain `Map<String, String>`.
- **Errors.** A `403`/`404` (`{"error": key}` body) surfaces as a typed
  `AppApiException` carrying the server's stable key; a persistent `401` was
  already turned into an `TomAuthExpiredException` by the wrapper.
- **Reflection.** The parsers build reflected entities and contracts DTOs, so
  a seed registering both must run first: a Flutter app's own seed (it registers
  the domain, contracts and this package's segments), or in this package's tests
  `initializeReflection()` from `package:advanced_client_core/reflection_seed.dart`.
  The domain's seed alone does not cover the DTOs. The app bootstrap does it once
  at startup; tests do it in `setUpAll`.

```dart
final transport = HttpJsonTransport();
final auth = AuthClient(Uri.parse('http://localhost:8081'), transport: transport);
final api = AppApiClient(
    Uri.parse('http://localhost:8080'), AuthorizedHttp(transport, auth));
await auth.login(const LoginRequest(username: 'alice', password: 'alice-pass'));
final items = await api.listItems('3'); // bearer attached, parsed to TodoItems
```

The parsers map entities field-by-field, each a pure function of one decoded
value, so every accepted wire shape is pinned by a socket-free test. The write
path (`createItem`/`updateItem`) sends the entity's own `toJson()`; a tagged
`TodoItem` survives it, the server's rebuild of the body and `parseItem`
unchanged (TC-24-21).

## `AdminApiClient`

`AdminApiClient` (`lib/src/api/admin_api_client.dart`) is the typed client over
`advanced_auth_server`'s `/admin/*` endpoints (the `adminApi` registry — users,
roles, groups, the grant matrix and role assignments). It implements the shared
`AdminApiService` interface — so it is the live seam the authadmin client's
backend plugs in, with an in-memory fake implementing the same
interface for widget tests — and routes every call through `AuthorizedHttp`,
carrying the `admin` principal's bearer.

The JSON↔DTO mapping lives in **pure** top-level `parse*` functions
(`parseUser(s)`, `parseRole(s)`, `parseGroup(s)`, `parseGrantMatrix`), unit-tested
against captured server-shaped responses with no socket. The admin DTOs are
reflection-first, so each parser is a thin, total wrapper over `dtoFromJson<T>` —
and, exactly like the app API's reflected entities, the combined reflection seed
must be installed first (`initializeReflection` from
`package:advanced_client_core/reflection_seed.dart` in this package's tests, or
each Flutter client's own combined seed at runtime).

- **Wire shape.** A *list* result (`listUsers`/`listRoles`/`listGroups`) matches
  the pipeline's `result is List<Object>` branch and arrives as a *bare* JSON
  array of reflected DTO maps; a *single* DTO result (`createUser`/`updateUser`/
  …/`getGrants`) is serialized by the pipeline's reflection encoder into a
  correctly shaped object; a *void* result (the deletes, `putGrants`, `assign`)
  is an empty `200` body. The grant matrix is the
  `{matrix: {role: {resourceKey: accessToken}}}` object (unknown tokens degrade
  closed-safe to `none`).
- **Errors.** A denial a *service* raises and the server maps to a non-success
  status (e.g. `{"error": "app.access.forbidden"}` as a `403`) surfaces as a
  typed `AdminApiException` carrying that stable key and the status; a persistent
  `401` was already turned into an `TomAuthExpiredException` by the wrapper. A
  caller denied by the pipeline *before* the method runs is not one of these:
  the framework answers it with a bare `404` and no key, deliberately, so a
  non-admin reaching `/admin/users` sees exactly what a caller of a route that
  does not exist sees.

```dart
final transport = HttpJsonTransport();
final authBase = Uri.parse('http://localhost:8081');
final auth = AuthClient(authBase, transport: transport);
final admin = AdminApiClient(authBase, AuthorizedHttp(transport, auth));
await auth.login(const LoginRequest(username: 'admin', password: 'admin-pass'));
final users = await admin.listUsers(); // bearer attached, parsed to UserDtos
```

## `AuditReportsClient`

`AuditReportsClient` (`lib/src/api/audit_reports_client.dart`) is the typed
client over the framework's audit-report API (`tomAuditReportsApi`), which
`advanced_app_server` serves under `/audit-reports` to callers holding the
`auditor` role: `writers`, `query`, `questions`, `save`, `delete`, `answer` and
`deliver`. The routes come from the kernel's declaration through
`registryRoute`, and each answer is read by its DTO's `fromJson` — the
contract's DTOs carry their own JSON forms, so no reflection seed is needed for
them. A failed call throws `AuditReportsException` with the server's error key
(the framework error envelope's `errorKey`) and the status; a caller without
the role is answered `404`, like a route that does not exist.
`advanced_audit_client` is its application, and
`test/audit_reports_client_integration_test.dart` runs it live as `audrey`.

## Files

Bytes travel over the kernel's `TomFileTransferClient`, not the JSON seam — a
payload worth storing is a payload not worth holding in memory as a string.
`lib/src/http/file_transfer.dart` supplies the two halves and their one correct
composition:

- `httpFileTransferClient(serverBaseUri)` — the transport: the platform's
  `package:http` client pointed at the server's `/files` endpoint whose
  `headerProvider` is `AuthorizedHttp.authorizationHeader`, the *same* function
  the JSON clients send. (It supplies its own client rather than resolving the
  kernel's platform seam, which this deliberately Flutter-free package never
  registers.)
- `AuthorizedFileTransferClient(delegate, refresher)` — the policy: it runs
  `upload`/`download`/`describe`/`remove` under the same
  `tomRunWithAuthRetry` recovery the JSON half uses, translating the transfer
  client's `TomFileTransferException` (which reports by *throwing*) into a status
  the kernel policy can rule on. A refusal that names no status is rethrown
  untouched; a download refused *after* the first chunk is not retried.
- `authenticatedFileTransferClient(serverBaseUri, http)` — the composition an
  application installs, passing `http.refresher` so bytes and JSON share **one**
  token path rather than two that can drift apart.

```dart
final files = authenticatedFileTransferClient(
    Uri.parse('http://localhost:8080'), authorizedHttp);
try {
  await files.upload(
    slot: AppFileSlots.itemAttachment('1'),
    source: TomFileSource.bytes('spec.pdf', bytes),
  );
} finally {
  files.close();
}
```

## `AdvancedClientConfig`

`AdvancedClientConfig` (`lib/src/config/client_config.dart`) is the config bean
holding the three server URLs both Flutter clients target — `authServerUrl`
(`:8081`), `appServerUrl` (`:8080`) and `adminServerUrl` (the auth server's
`/admin/*`, also `:8081`). URLs live in a bean resolved through the kernel
locator, not in `String.fromEnvironment` reads scattered through a client's
`main()` (G-ENV-3). Each client calls `AdvancedClientConfig.registerDefault()`
once at startup (idempotent — an already-registered config is returned
unchanged) and `AdvancedClientConfig.resolve()` wherever it needs a URL.

## API

Every public declaration the barrel (`lib/advanced_client_core.dart`) exports,
library by library, with its signature as the source declares it. The sections
above are the narrative; this is the index. Initializer lists and bodies are
left out, and the two API clients' service methods are the `AppApiService` /
`AdminApiService` contracts from `advanced_todo_contracts`, implemented here.

`test/readme_api_reference_test.dart` holds this section to the source in both
directions: every line below must occur in its library, and every public
declaration in an exported library must be listed.

### `lib/src/http/json_transport.dart`

The one HTTP seam: a request reduced to method, URI, headers and a JSON body.

```dart
class HttpJsonResponse
  final int statusCode
  final String body
  const HttpJsonResponse(this.statusCode, this.body)
  bool get isSuccess
  Map<String, Object?> get jsonObject
  List<Object?> get jsonArray
abstract class JsonTransport
  Future<HttpJsonResponse> send({required String method, required Uri uri, Map<String, String> headers, String? body})
class HttpJsonTransport implements JsonTransport
  HttpJsonTransport({http.Client? client})
  Future<HttpJsonResponse> send({required String method, required Uri uri, Map<String, String> headers = const {}, String? body})
  void close()
```

### `lib/src/auth/auth_client.dart`

The session: login (with the second-factor and enrolment passes), refresh, logout, and the public sign-in bundle.

```dart
class AuthClientException extends TomException
  final int statusCode
  final bool canRetrySecondFactor
  AuthClientException(super.key, super.defaultUserMessage, {required this.statusCode, this.canRetrySecondFactor = false})
class AuthClient
  final Uri baseUri
  AuthClient(this.baseUri, {JsonTransport? transport, bool decryptTokens = false})
  Future<LoginResult> login(LoginRequest request)
  Tom2FAChallenge? get pendingChallenge
  Future<LoginResult> submitSecondFactor(String code)
  Tom2FAPendingEnrolment? get pendingEnrolment
  Future<LoginResult> beginEnrolment(String type)
  Future<LoginResult> confirmEnrolment(String code)
  Future<LoginResult> skipEnrolment()
  Future<ResourceBundleDto> loginResources()
  Future<LoginResult> refresh()
  Future<void> logout()
```

### `lib/src/http/authorized_http.dart`

The decorator every authenticated JSON call goes through: attaches the bearer, recovers one expiry.

```dart
class AuthClientRefresher implements TomAuthRefresher
  AuthClientRefresher(this._authClient)
  Future<bool> refresh()
class AuthorizedHttp
  final TomAuthRefresher refresher
  AuthorizedHttp(this._transport, AuthClient authClient)
  static Map<String, String> authorizationHeader()
  Future<HttpJsonResponse> send({required String method, required Uri uri, Map<String, String> headers = const {}, String? body})
```

### `lib/src/http/file_transfer.dart`

The byte half: the kernel's streaming file client, with the same bearer and the same one-shot recovery.

```dart
const String fileEndpointBasePath
TomFileTransferClient httpFileTransferClient(Uri serverBaseUri)
TomFileTransferClient authenticatedFileTransferClient(Uri serverBaseUri, AuthorizedHttp http)
class AuthorizedFileTransferClient extends TomFileTransferClient
  AuthorizedFileTransferClient(this.delegate, this.refresher)
  final TomFileTransferClient delegate
  final TomAuthRefresher refresher
  Future<TomFileMetadata> upload({required String slot, required TomFileSource source, void Function(TomTransferProgress progress)? onProgress, TomTransferCancellation? cancellation})
  Stream<List<int>> download(String slot, {void Function(TomTransferProgress progress)? onProgress, TomTransferCancellation? cancellation})
  Future<TomFileMetadata?> describe(String slot)
  Future<bool> remove(String slot)
  void close()
```

### `lib/src/api/app_api_client.dart`

The typed client over `advanced_app_server`; implements `AppApiService`. The `parse*` functions are pure.

```dart
class AppApiException extends TomException
  final int statusCode
  AppApiException(super.key, super.defaultUserMessage, {required this.statusCode})
Workspace parseWorkspace(Map<String, dynamic> json)
List<Workspace> parseWorkspaces(List<Object?> body)
Project parseProject(Map<String, dynamic> json)
List<Project> parseProjects(List<Object?> body)
TodoList parseList(Map<String, dynamic> json)
List<TodoList> parseLists(List<Object?> body)
TodoItem parseItem(Map<String, dynamic> json)
List<TodoItem> parseItems(List<Object?> body)
TodoComment parseComment(Map<String, dynamic> json)
List<TodoComment> parseComments(List<Object?> body)
Subtask parseSubtask(Map<String, dynamic> json)
List<Subtask> parseSubtasks(List<Object?> body)
class AppApiClient implements AppApiService
  final Uri baseUri
  AppApiClient(this.baseUri, AuthorizedHttp http)
  Future<Map<String, Object>> health()
  Future<List<Workspace>> listWorkspaces()
  Future<Workspace> createWorkspace(Workspace workspace)
  Future<Workspace> updateWorkspace(Workspace workspace)
  Future<void> deleteWorkspace(EntityIdRequest request)
  Future<List<Project>> listProjects(String workspaceId)
  Future<Project> createProject(Project project)
  Future<List<TodoList>> listLists(String projectId)
  Future<List<TodoItem>> listItems(String listId)
  Future<List<FileDescriptorDto>> listAttachments(String listId)
  Future<TodoItem> createItem(TodoItem item)
  Future<TodoItem> updateItem(TodoItem item)
  Future<void> deleteItem(EntityIdRequest request)
  Future<TodoComment> addComment(AddCommentRequest request)
  Future<List<TodoComment>> listComments(EntityIdRequest request)
  Future<List<Subtask>> listSubtasks(EntityIdRequest request)
  Future<Subtask> addSubtask(AddSubtaskRequest request)
  Future<Subtask> updateSubtask(Subtask subtask)
  Future<void> share(ShareRequest request)
  Future<void> revokeShare(String id)
  Future<ResourceBundleDto> resources()
  Future<Map<String, String>> resourceRoles()
```

### `lib/src/api/admin_api_client.dart`

The typed client over the auth server's `/admin/*` API; implements `AdminApiService`.

```dart
class AdminApiException extends TomException
  final int statusCode
  AdminApiException(super.key, super.defaultUserMessage, {required this.statusCode})
UserDto parseUser(Map<String, Object?> json)
List<UserDto> parseUsers(List<Object?> body)
RoleDto parseRole(Map<String, Object?> json)
List<RoleDto> parseRoles(List<Object?> body)
GroupDto parseGroup(Map<String, Object?> json)
List<GroupDto> parseGroups(List<Object?> body)
GrantMatrixDto parseGrantMatrix(Map<String, Object?> json)
class AdminApiClient implements AdminApiService
  final Uri baseUri
  AdminApiClient(this.baseUri, AuthorizedHttp http)
  Future<List<UserDto>> listUsers()
  Future<UserDto> createUser(CreateUserRequest request)
  Future<UserDto> updateUser(UserDto user)
  Future<void> deleteUser(EntityIdRequest request)
  Future<List<RoleDto>> listRoles()
  Future<RoleDto> createRole(RoleDto role)
  Future<RoleDto> updateRole(RoleDto role)
  Future<void> deleteRole(EntityIdRequest request)
  Future<List<GroupDto>> listGroups()
  Future<GroupDto> createGroup(GroupDto group)
  Future<GroupDto> updateGroup(GroupDto group)
  Future<void> deleteGroup(EntityIdRequest request)
  Future<GrantMatrixDto> getGrants()
  Future<void> putGrants(GrantMatrixDto matrix)
  Future<void> assign(AssignmentRequest request)
  Future<ResourceBundleDto> resources()
```

### `lib/src/api/audit_reports_client.dart`

The framework's audit-report API, for the `auditor` role.

```dart
class AuditReportsException extends TomException
  final int statusCode
  AuditReportsException(super.key, super.defaultUserMessage, {required this.statusCode})
class AuditReportsClient
  final Uri baseUri
  AuditReportsClient(this.baseUri, AuthorizedHttp http)
  Future<List<String>> writers()
  Future<TomAuditReportResultDto> query(Map<String, Object?> filter)
  Future<List<TomAuditQuestionDto>> questions()
  Future<TomAuditQuestionDto> save(TomAuditQuestionDto question)
  Future<void> delete(String id)
  Future<TomAuditReportResultDto> answer(String id)
  Future<TomAuditQuestionDto> deliver(String id)
```

### `lib/src/config/client_config.dart`

The URL bean both clients resolve.

```dart
class AdvancedClientConfig
  const AdvancedClientConfig({this.authServerUrl = 'http://localhost:8081', this.appServerUrl = 'http://localhost:8080', this.adminServerUrl = 'http://localhost:8081'})
  static const String beanName
  final String authServerUrl
  final String appServerUrl
  final String adminServerUrl
  static AdvancedClientConfig registerDefault([AdvancedClientConfig config = const AdvancedClientConfig()])
  static AdvancedClientConfig resolve()
```

## Tests

Nine suites need no server and always run; six live suites **skip
themselves** when a server is unreachable, so `dart test` stays green without a
stack. All of them
install the combined domain+contracts reflection seed
(`package:advanced_client_core/reflection_seed.dart`) in `setUpAll`.

No server needed:

- `test/auth_client_test.dart` — login/refresh/logout sequencing and token
  storage against a fake `JsonTransport`, plus `LoginResult` parsed from a
  captured `/auth/login` body.
- `test/auth_client_two_factor_test.dart` — the two-pass login: the interim
  token stored on pass 1, the challenge detail read from the *token* rather than
  the DTO, the code posted in the body (no bearer), a refused code storing the
  re-issued token and reporting itself retryable, and `logout` dropping a
  half-finished login.
- `test/authorized_http_test.dart` — against a path-routing fake transport:
  bearer injection/merging, and the refresh-once-on-401 recovery (exactly one
  refresh + one retry, the retry carrying the fresh token, a persistent 401
  surfacing a typed error).
- `test/authorized_file_transfer_test.dart` — all four transfer operations
  recovering from an expired token through the *same* credential and the *same*
  refresher the JSON half uses; the replayed upload re-reading its source; a
  non-expiry refusal rethrown unchanged.
- `test/app_api_client_test.dart` — the pure `parse*` functions against captured
  server-shaped responses (enum tokens, the `@!@` date prefix, tags, partial
  rows, preserved thread/checklist order) and the typed methods over a
  path-routing fake transport (query/path/bearer assertions, a `403`/`404`
  raising a typed `AppApiException`).
- `test/admin_api_client_test.dart` — the pure `parse*` functions against
  captured server-shaped responses (bare user/role/group arrays, partial rows
  keeping DTO defaults, the role×field grant matrix with unknown/unset cells
  degrading closed-safe) and the typed methods over a path-routing fake
  transport (method/path/bearer assertions, a `403` raising a typed
  `AdminApiException` carrying the server key).
- `test/examples_test.dart` — the example's `listWorkspacesAs` over a scripted
  fake transport (login first against the auth server, then the call against the
  app server carrying the stored bearer), and the example run under its
  documented `dart run` command: output with a stack up, otherwise exit 2 and a
  one-line hint.
- `test/readme_api_reference_test.dart` — the `## API` section above against
  the source, both ways: every listed signature occurs in its library, and every
  public declaration of an exported library is listed.
- `test/registry_routes_test.dart` — for every registry endpoint, the
  declaration is swapped for one at a moved route and the client method that
  uses it is called: the request must arrive at the moved route with the
  declared method. A second test requires every endpoint of the three APIs to be
  either exercised or excused by name (`authMe`, which no client calls).

Live (all guarded by a reachability check):

- `test/auth_client_integration_test.dart` — a live login against
  `advanced_auth_server` on `localhost:8081`, `dave`'s two-pass TOTP login, and
  `erin`'s enrolment (offered a factor, declining it, setting one up, then being
  challenged on the factor she just created). Codes are derived from the
  enrolment's own `clientData` with the kernel's `TomTotp`, so no authenticator
  app is needed.
- `test/app_api_client_integration_test.dart` — a live `GET /status` then an
  authenticated `listWorkspaces()` against `advanced_app_server` on
  `localhost:8080`, and a deleted item and workspace leaving no resource role
  behind for their owner or a grantee.
- `test/admin_api_client_integration_test.dart` — an authenticated `listUsers()`
  as the seeded `admin` against `advanced_auth_server`, a malformed member id
  answered 400, and a role renamed by its key while a user or role delete takes
  its memberships and grant rows with it.
- `test/audit_reports_client_integration_test.dart` — the framework's
  `/audit-reports` API as the auditor `audrey`: the trail's writers, a question
  asked, saved, answered, marked for delivery and removed, a filter refused, and
  `alice`, without the role, answered 404.
- `test/cross_tier_integration_test.dart` — the scripted cross-tier scenario
  (see below).
- `test/file_transfer_integration_test.dart` — bytes moving across both servers:
  an upload landing in each server's own blob store and being served back, the
  non-exposed file column staying unaddressable, and a principal graded `read`
  on the column getting the download while the upload and the delete are
  refused.

The same runner also drives one live suite outside this package:
`advanced_openapi_client/test/generated_client_integration_test.dart`, which
calls both servers through the clients **generated** from their OpenAPI
documents — code that shares nothing with this package — and requires each
server to serve the document its client was generated from. See
[`advanced_openapi_client`](../advanced_openapi_client/README.md).

## The cross-tier scenario

`tool/run_cross_tier_integration.sh` boots the whole stack — both MariaDB
databases from each server's `docker-compose`, then both Dart servers — runs all
six live suites against it, then the generated-client suite of
`advanced_openapi_client`, and tears everything down. It refuses to start if
a leftover server holds `8080`/`8081`, starts the databases from *fresh* volumes
so the seed re-applies, dumps the server logs and the ops migration's log on any
non-zero exit, and treats a
whole-suite skip as a failure (under this runner the servers are guaranteed up,
so a skip means something died after the health check).

`test/cross_tier_integration_test.dart` is what it exists for: the loop that
crosses every tier at once — an **admin grant edit** through `/admin/grants`
changing what an end-user may write, a **share** revealing a project to a second
user, the same grant edit reaching the **file endpoint** (one cell deciding
whether bytes may be written), the item's **child collections** gated one step
apart (`commenter` for a comment, `editor` for a subtask) as three principals
touch one item, and the **server-side session** renewed by its refresh token,
ended by a reused one and ended by logout.

### Tracing the run

```sh
tool/run_cross_tier_integration.sh --trace
```

also starts the local OpenTelemetry Collector of
[`advanced_deploy/otel/`](../advanced_deploy/otel/) on host port `4318`
(`OTEL_COLLECTOR_PORT`) and runs both servers with `TRACING=true` and
`OTLP_ENDPOINT` naming it. After the suites it reads what the collector wrote
and fails the run unless each service — `auth` and `app`, the servers'
`service.name` — exported server spans named after their routes (carrying
`http.route`), and the app server SQL statement spans (carrying
`db.system.name`) inside the traces of those requests. For each service it
prints what it counted — spans, routed requests, SQL statements executed (the
`PREPARE` spans counted apart), and requests with SQL — then the SQL statements
per route and the statements one request executes more than once (at most
fifteen):

```text
<service>: <n> spans, <n> routed requests, <n> SQL statements (and <n> prepares), <n> requests with SQL
<service>: SQL statements per route (requests, mean, max)
  <METHOD> <route>: <requests>, <mean>, <max>
<service>: statements repeated within one request (extra executions)
  <extra executions>: <statement>
```

It cannot be combined with `--external-stack`, whose servers the run does not
configure.
