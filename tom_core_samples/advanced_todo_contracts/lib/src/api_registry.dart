/// The wire registry — the single source of each endpoint's URI, HTTP method,
/// request/response type, and four-state access level.
///
/// Built on the kernel's `TomApi`/`TomApiEndpoint` model (the same mechanism the
/// migrated `tom_uam` codespec uses), so it resolves entirely from the
/// `tom_core_kernel` barrel and stays consumable by the Flutter-free client
/// core. The server-side `@tomService`/`@TomEndpoint` annotations live in
/// `tom_core_server` and therefore cannot appear here — the servers re-declare
/// their endpoint classes against this registry when they are built.
///
/// Access is declared **directly on each endpoint** via `TomApiEndpoint.access`
/// (G-API-3, full form / C-12): the kernel `TomAccessControl` values
/// (`TomPublicAccess`/`TomAuthenticatedAccess`/`TomRoleAccess`) are the
/// authoritative per-endpoint policy, and the server pipeline extracts them on
/// first call unless an implementation handler overrides them locally. There is
/// no companion access map — the endpoint declaration is the single source.
///
/// **An endpoint that answers with an empty body declares `void`.** A handler
/// returning nothing makes the pipeline answer `200` with no payload, so there
/// is no value for a caller to read and no type to give it; `Object?` would
/// promise a JSON value that never arrives. The two spellings behave
/// identically — nothing in the framework reads `TomApiEndpoint.responseType` —
/// which is exactly why the declaration has to be the honest one: it is the
/// only statement of the wire's shape a reader, a generated client or a
/// documentation mirror can consult. The kernel's `tomUserPreferencesApi`
/// delete endpoint is the same call.
///
/// `Object?` on the *request* side is a different thing and is not that
/// inaccuracy: paired with `requestTypes: const []` it is how this registry
/// spells "this endpoint takes no request DTO" — `authLogout`, `authMe` and
/// `appRevokeShare`, the last of which takes its `{id}` through
/// the framework's primitive path-parameter coercion instead.
library;

import 'package:advanced_todo_domain/advanced_todo_domain.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'add_child_requests.dart';
import 'admin_dtos.dart';
import 'entity_id_request.dart';
import 'file_descriptor_dto.dart';
import 'grant_matrix_dto.dart';
import 'login_dtos.dart';
import 'resource_bundle_dto.dart';
import 'share_request.dart';

/// The `admin` role key — defined **once** here in the contracts package and
/// reused everywhere the admin gate is expressed (G-API-4), so the literal
/// `'admin'` is never restated across the registry or the server handlers.
const String adminRole = 'admin';

/// Access policy shared by every `/admin/*` endpoint: the `admin` role only.
///
/// Declared once on the contract side and referenced directly as the `access:`
/// of each `/admin/*` endpoint below (G-API-3 / G-API-4) — so neither the
/// registry nor a handler restates `TomRoleAccess(['admin'])` inline. Being a
/// single `const` value, every `/admin/*` endpoint shares the same instance.
const TomRoleAccess adminAccess = TomRoleAccess([adminRole]);

/// Authentication API (`/auth/*`) — credential exchange and session lifecycle.
///
/// Everything a caller reaches *before* it holds a session token is public:
/// `authLogin`, `authSecondFactor`, the three enrolment passes
/// (`authBeginEnrolment`, `authConfirmEnrolment`, `authSkipEnrolment`) and
/// `authLoginResources`, and `authRefresh`, whose access token may have
/// expired — it presents the session's refresh token instead. The other
/// session endpoints, `authLogout` and `authMe`, require an authenticated
/// principal.
///
/// The mid-login four are the non-obvious ones: their caller *does* hold a
/// token, just not one that authenticates anybody. Why that makes a bearer gate
/// the wrong instrument is stated beside the endpoints themselves below.
final TomApi authApi = TomApi(
  id: 'auth',
  name: 'Authentication API',
  description: 'Credential login and token lifecycle.',
  uri: '/auth',
  endpoints: [
    TomApiEndpoint<LoginResult, LoginRequest>(
      id: 'authLogin',
      uri: '/login',
      method: TomHttpMethod.post,
      includeBearerAuthentication: false,
      access: TomPublicAccess(),
    ),
    // Public, and *not* bearer-authenticated, on purpose: the interim token it
    // consumes encodes an unauthenticated principal (that is what stops a
    // half-finished login from opening anything), so a bearer gate would reject
    // exactly the caller this endpoint exists for. The token travels in the
    // body instead — see [SecondFactorRequest.challengeToken].
    TomApiEndpoint<LoginResult, SecondFactorRequest>(
      id: 'authSecondFactor',
      uri: '/second-factor',
      method: TomHttpMethod.post,
      includeBearerAuthentication: false,
      access: TomPublicAccess(),
    ),
    // The three enrolment passes. Public and bearer-free for exactly the reason
    // `authSecondFactor` is: they are reached *during* a half-finished login,
    // holding a token that by construction authenticates nobody. Three
    // endpoints rather than one with a mode flag because the server treats them
    // as three distinct events — only the skip spends a grace login, and an
    // audit trail that depended on a request field's default would be no trail.
    TomApiEndpoint<LoginResult, TwoFactorEnrolmentRequest>(
      id: 'authBeginEnrolment',
      uri: '/enrol/begin',
      method: TomHttpMethod.post,
      includeBearerAuthentication: false,
      access: TomPublicAccess(),
    ),
    TomApiEndpoint<LoginResult, TwoFactorEnrolmentRequest>(
      id: 'authConfirmEnrolment',
      uri: '/enrol/confirm',
      method: TomHttpMethod.post,
      includeBearerAuthentication: false,
      access: TomPublicAccess(),
    ),
    TomApiEndpoint<LoginResult, TwoFactorEnrolmentRequest>(
      id: 'authSkipEnrolment',
      uri: '/enrol/skip',
      method: TomHttpMethod.post,
      includeBearerAuthentication: false,
      access: TomPublicAccess(),
    ),
    TomApiEndpoint<ResourceBundleDto, Object?>(
      id: 'authLoginResources',
      uri: '/resources/login',
      method: TomHttpMethod.get,
      includeBearerAuthentication: false,
      requestTypes: const [],
      access: TomPublicAccess(),
    ),
    // Public, but the bearer is sent: the access token it renews may have
    // expired (the request is then served as anonymous, which a session
    // endpoint must allow), and the server still reads the token to know the
    // session it names.
    TomApiEndpoint<LoginResult, RefreshRequest>(
      id: 'authRefresh',
      uri: '/refresh',
      method: TomHttpMethod.post,
      access: TomPublicAccess(),
    ),
    TomApiEndpoint<void, Object?>(
      id: 'authLogout',
      uri: '/logout',
      method: TomHttpMethod.post,
      requestTypes: const [],
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<UserDto, Object?>(
      id: 'authMe',
      uri: '/me',
      method: TomHttpMethod.get,
      requestTypes: const [],
      access: TomAuthenticatedAccess(),
    ),
  ],
);

/// Administration API (`/admin/*`) — accounts, roles, groups, the grant matrix,
/// and assignments. Every endpoint is `admin`-gated via [adminAccess].
final TomApi adminApi = TomApi(
  id: 'admin',
  name: 'Administration API',
  description: 'Account, role, group, grant and assignment management.',
  uri: '/admin',
  endpoints: [
    TomApiEndpoint<List<UserDto>, Object?>(
      id: 'adminListUsers',
      uri: '/users',
      method: TomHttpMethod.get,
      requestTypes: const [],
      access: adminAccess,
    ),
    TomApiEndpoint<UserDto, CreateUserRequest>(
      id: 'adminCreateUser',
      uri: '/users',
      method: TomHttpMethod.post,
      access: adminAccess,
    ),
    // The updates below address the collection, not the item: `PUT /users`
    // rather than `PUT /users/{id}`. The request DTO already carries the
    // subject — `UserDto.id` here, `RoleDto.key`, `GroupDto.id`,
    // `Workspace.id`, `TodoItem.id`, `Subtask.id` below — and a request that
    // states its subject twice can state it two different ways. The pipeline
    // does resolve that (the path overwrites the folded body), but precedence
    // is the answer to a question a contract should not be asking: a caller
    // reading the body as authoritative would be wrong without ever being
    // told. See `TomApiEndpoint.urlParameterMapping`, whose worked example is
    // the kernel's `tomUserPreferencesApi` write endpoint.
    //
    // The by-id DELETEs keep `/{id}`, and for the same reason: they take
    // `EntityIdRequest`, a DTO that exists solely to receive the addressed id,
    // and a DELETE carries no body — so there the path is the only statement.
    TomApiEndpoint<UserDto, UserDto>(
      id: 'adminUpdateUser',
      uri: '/users',
      method: TomHttpMethod.put,
      access: adminAccess,
    ),
    TomApiEndpoint<void, EntityIdRequest>(
      id: 'adminDeleteUser',
      uri: '/users/{id}',
      method: TomHttpMethod.delete,
      // `{id}` → `EntityIdRequest.id` (identity).
      urlParameterMapping: const {'id': 'id'},
      access: adminAccess,
    ),
    TomApiEndpoint<List<RoleDto>, Object?>(
      id: 'adminListRoles',
      uri: '/roles',
      method: TomHttpMethod.get,
      requestTypes: const [],
      access: adminAccess,
    ),
    TomApiEndpoint<RoleDto, RoleDto>(
      id: 'adminCreateRole',
      uri: '/roles',
      method: TomHttpMethod.post,
      access: adminAccess,
    ),
    TomApiEndpoint<RoleDto, RoleDto>(
      id: 'adminUpdateRole',
      uri: '/roles',
      method: TomHttpMethod.put,
      access: adminAccess,
    ),
    TomApiEndpoint<void, EntityIdRequest>(
      id: 'adminDeleteRole',
      uri: '/roles/{key}',
      method: TomHttpMethod.delete,
      // `{key}` → `EntityIdRequest.id` (non-identity rename).
      urlParameterMapping: const {'key': 'id'},
      access: adminAccess,
    ),
    TomApiEndpoint<List<GroupDto>, Object?>(
      id: 'adminListGroups',
      uri: '/groups',
      method: TomHttpMethod.get,
      requestTypes: const [],
      access: adminAccess,
    ),
    TomApiEndpoint<GroupDto, GroupDto>(
      id: 'adminCreateGroup',
      uri: '/groups',
      method: TomHttpMethod.post,
      access: adminAccess,
    ),
    TomApiEndpoint<GroupDto, GroupDto>(
      id: 'adminUpdateGroup',
      uri: '/groups',
      method: TomHttpMethod.put,
      access: adminAccess,
    ),
    TomApiEndpoint<void, EntityIdRequest>(
      id: 'adminDeleteGroup',
      uri: '/groups/{id}',
      method: TomHttpMethod.delete,
      // `{id}` → `EntityIdRequest.id` (identity).
      urlParameterMapping: const {'id': 'id'},
      access: adminAccess,
    ),
    TomApiEndpoint<GrantMatrixDto, Object?>(
      id: 'adminGetGrants',
      uri: '/grants',
      method: TomHttpMethod.get,
      requestTypes: const [],
      access: adminAccess,
    ),
    TomApiEndpoint<void, GrantMatrixDto>(
      id: 'adminPutGrants',
      uri: '/grants',
      method: TomHttpMethod.put,
      access: adminAccess,
    ),
    TomApiEndpoint<void, AssignmentRequest>(
      id: 'adminAssign',
      uri: '/assignments',
      method: TomHttpMethod.post,
      access: adminAccess,
    ),
    TomApiEndpoint<ResourceBundleDto, Object?>(
      id: 'adminResources',
      uri: '/resources',
      method: TomHttpMethod.get,
      requestTypes: const [],
      access: adminAccess,
    ),
  ],
);

/// Application API (the todo board) — authenticated except `appHealth`.
///
/// Everything but `appHealth` is authenticated; resource- and field-level
/// authorization is enforced inside the handlers (shares + the four-state
/// grade), not by these blanket per-endpoint levels.
final TomApi appApi = TomApi(
  id: 'app',
  name: 'Todo Application API',
  description:
      'Workspaces, projects, lists, items, comments, subtasks and sharing.',
  uri: '',
  endpoints: [
    TomApiEndpoint<Map<String, Object>, Object?>(
      id: 'appHealth',
      // `/status`, not `/health`: the framework's built-in TomHealthService
      // auto-mounts a plain-text `GET /health` liveness probe in every server,
      // so an app `/health` would collide with (and be shadowed by) it.
      uri: '/status',
      method: TomHttpMethod.get,
      includeBearerAuthentication: false,
      requestTypes: const [],
      access: TomPublicAccess(),
    ),
    TomApiEndpoint<List<Workspace>, Object?>(
      id: 'appListWorkspaces',
      uri: '/workspaces',
      method: TomHttpMethod.get,
      requestTypes: const [],
      access: TomAuthenticatedAccess(),
    ),
    // The scoped-entity write path: create/update/delete a workspace. The
    // creator becomes the owner (an explicit C-5 grant plus the `ownerId`
    // column), and update/delete are owner-only *by construction* — the
    // framework `@TomDbScope(field: 'ownerId')` write enforcement rejects a
    // non-owner's write with a `TomDataScopeAuthorizationException` (mapped to
    // 403), the one scoped-entity client write path in the sample.
    TomApiEndpoint<Workspace, Workspace>(
      id: 'appCreateWorkspace',
      uri: '/workspaces',
      method: TomHttpMethod.post,
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<Workspace, Workspace>(
      id: 'appUpdateWorkspace',
      uri: '/workspaces',
      method: TomHttpMethod.put,
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<void, EntityIdRequest>(
      id: 'appDeleteWorkspace',
      uri: '/workspaces/{id}',
      method: TomHttpMethod.delete,
      // `{id}` → `EntityIdRequest.id` (identity).
      urlParameterMapping: const {'id': 'id'},
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<List<Project>, Object?>(
      id: 'appListProjects',
      uri: '/projects',
      method: TomHttpMethod.get,
      // `?workspaceId=` names the workspace whose projects are listed. The
      // handler takes it as a bare parameter, which binds from the query by its
      // own name; declaring it here makes that binding part of the contract, so
      // a client builds the query from the declaration rather than spelling it.
      urlParameterMapping: const {'workspaceId': 'workspaceId'},
      requestTypes: const [],
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<Project, Project>(
      id: 'appCreateProject',
      uri: '/projects',
      method: TomHttpMethod.post,
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<List<TodoList>, Object?>(
      id: 'appListLists',
      uri: '/lists',
      method: TomHttpMethod.get,
      // `?projectId=`: the project whose lists are read (see `appListProjects`).
      urlParameterMapping: const {'projectId': 'projectId'},
      requestTypes: const [],
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<List<TodoItem>, Object?>(
      id: 'appListItems',
      uri: '/items',
      method: TomHttpMethod.get,
      // `?listId=`: the list whose items are read (see `appListProjects`).
      urlParameterMapping: const {'listId': 'listId'},
      requestTypes: const [],
      access: TomAuthenticatedAccess(),
    ),
    // The board's paperclip source: the `HEAD` facts for every attached file in
    // one list, so a board renders presence/type/size without moving bytes and
    // without one round trip per item. The response element is the kernel file
    // descriptor itself (wrapped by `FileDescriptorDto`), which is what keeps
    // this contract and the framework file endpoint in agreement.
    TomApiEndpoint<List<FileDescriptorDto>, Object?>(
      id: 'appListAttachments',
      uri: '/attachments',
      method: TomHttpMethod.get,
      // `?listId=`: the list whose attachments are described.
      urlParameterMapping: const {'listId': 'listId'},
      requestTypes: const [],
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<TodoItem, TodoItem>(
      id: 'appCreateItem',
      uri: '/items',
      method: TomHttpMethod.post,
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<TodoItem, TodoItem>(
      id: 'appUpdateItem',
      uri: '/items',
      method: TomHttpMethod.put,
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<void, EntityIdRequest>(
      id: 'appDeleteItem',
      uri: '/items/{id}',
      method: TomHttpMethod.delete,
      // `{id}` → `EntityIdRequest.id` (identity).
      urlParameterMapping: const {'id': 'id'},
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<TodoComment, AddCommentRequest>(
      id: 'appAddComment',
      uri: '/items/{id}/comments',
      method: TomHttpMethod.post,
      // `{id}` → `AddCommentRequest.id`, the parent item. The request carries
      // only the authored text besides it, so the path is the one statement of
      // the parent; a `TodoComment` body would name it a second time in
      // `itemId`.
      urlParameterMapping: const {'id': 'id'},
      access: TomAuthenticatedAccess(),
    ),
    // The comment *history* read, the counterpart of `appAddComment`. A
    // body-less GET that still binds its path capture onto a typed request DTO
    // (G-API-2): the framework folds URL parameters into the DTO map before
    // instantiating it, so `{id}` arrives as `EntityIdRequest.id` without a
    // bare-`String` handler parameter. Data scope (C-3) is applied server-side —
    // the history is only readable for an item the principal may read.
    TomApiEndpoint<List<TodoComment>, EntityIdRequest>(
      id: 'appListComments',
      uri: '/items/{id}/comments',
      method: TomHttpMethod.get,
      // `{id}` → `EntityIdRequest.id` (identity): the item whose thread is read.
      urlParameterMapping: const {'id': 'id'},
      access: TomAuthenticatedAccess(),
    ),
    // Subtasks: the sample's one-to-many child collection under an item. Read,
    // create and update — the update exists so toggling `done` exercises the
    // write gate on a child row rather than only on the parent item.
    TomApiEndpoint<List<Subtask>, EntityIdRequest>(
      id: 'appListSubtasks',
      uri: '/items/{id}/subtasks',
      method: TomHttpMethod.get,
      // `{id}` → `EntityIdRequest.id` (identity): the parent item.
      urlParameterMapping: const {'id': 'id'},
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<Subtask, AddSubtaskRequest>(
      id: 'appAddSubtask',
      uri: '/items/{id}/subtasks',
      method: TomHttpMethod.post,
      // `{id}` → `AddSubtaskRequest.id`, the parent item, as `appAddComment`
      // binds it: the request carries the caller-owned title and done flag and
      // nothing else that could name a parent.
      urlParameterMapping: const {'id': 'id'},
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<Subtask, Subtask>(
      id: 'appUpdateSubtask',
      uri: '/subtasks',
      method: TomHttpMethod.put,
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<void, ShareRequest>(
      id: 'appShare',
      uri: '/share',
      method: TomHttpMethod.post,
      access: TomAuthenticatedAccess(),
    ),
    // The one retained bare-`String` path-parameter example (G-API-2): no typed
    // request DTO and no `urlParameterMapping`, so the `{id}` capture reaches the
    // handler through the framework's primitive path-parameter coercion. Every
    // other by-id endpoint above binds `{id}` onto a typed request DTO instead.
    TomApiEndpoint<void, Object?>(
      id: 'appRevokeShare',
      uri: '/share/{id}',
      method: TomHttpMethod.delete,
      requestTypes: const [],
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<ResourceBundleDto, Object?>(
      id: 'appResources',
      uri: '/resources',
      method: TomHttpMethod.get,
      requestTypes: const [],
      access: TomAuthenticatedAccess(),
    ),
    TomApiEndpoint<Map<String, String>, Object?>(
      id: 'appResourceRoles',
      uri: '/resource-roles',
      method: TomHttpMethod.get,
      requestTypes: const [],
      access: TomAuthenticatedAccess(),
    ),
  ],
);

/// Registers [authApi], [adminApi] and [appApi] with the global
/// [tomRemoteApis] registry. Idempotent — registering an API replaces any prior
/// definition under the same id. Call once at client or server startup.
void registerAdvancedTodoApis() {
  tomRemoteApis
    ..register(authApi)
    ..register(adminApi)
    ..register(appApi);
}
