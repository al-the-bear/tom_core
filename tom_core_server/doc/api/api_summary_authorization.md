# Tom Core Server API Reference: Authorization Module

Server-side authorization: the per-token principal cache, the four-state graded
authorization model, per-principal-per-resource role grants (C-5), delegation of
those roles (C-6), and the row scope that turns both into a `WHERE` clause.

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomAuthorizationCacheException](#tomauthorizationcacheexception)
  - [TomAuthorizationCacheEntry](#tomauthorizationcacheentry)
  - [TomAuthorizationCache](#tomauthorizationcache)
  - [TomAuthorizationCacheStoreMessage](#tomauthorizationcachestoremessage)
  - [TomAuthorizationCacheRetrieveMessage](#tomauthorizationcacheretrievemessage)
  - [TomAuthorizationCacheExecutor](#tomauthorizationcacheexecutor)
  - [TomAuthStateCodec](#tomauthstatecodec)
  - [TomResourceGrant](#tomresourcegrant)
  - [TomGradedAccessControlInformation](#tomgradedaccesscontrolinformation)
  - [TomDelegationMode](#tomdelegationmode)
  - [TomPrincipalDelegation](#tomprincipaldelegation)
  - [PrincipalDelegationStore](#principaldelegationstore)
  - [TomDelegationResolver](#tomdelegationresolver)
  - [RepositoryPrincipalDelegationStore](#repositoryprincipaldelegationstore)
  - [InMemoryPrincipalDelegationStore](#inmemoryprincipaldelegationstore)
  - [TomPrincipalResourceGrant](#tomprincipalresourcegrant)
  - [PrincipalResourceGrantStore](#principalresourcegrantstore)
  - [TomPrincipalResourceRoleResolver](#tomprincipalresourceroleresolver)
  - [RepositoryPrincipalResourceGrantStore](#repositoryprincipalresourcegrantstore)
  - [InMemoryPrincipalResourceGrantStore](#inmemoryprincipalresourcegrantstore)
  - [TomResourceDataScope](#tomresourcedatascope)
  - [TomQuorumException](#tomquorumexception)
  - [TomQuorumApprover](#tomquorumapprover)
  - [TomQuorumApproverSet](#tomquorumapproverset)
  - [TomQuorumRule](#tomquorumrule)
  - [TomQuorumPolicy](#tomquorumpolicy)
  - [TomQuorumStatus](#tomquorumstatus)
  - [TomQuorumProposalKind](#tomquorumproposalkind)
  - [TomQuorumSignature](#tomquorumsignature)
  - [TomQuorumProposal](#tomquorumproposal)
  - [TomQuorumStore](#tomquorumstore)
  - [TomMemoryQuorumStore](#tommemoryquorumstore)
  - [TomQuorum](#tomquorum)
  - [TomSqlQuorumStore](#tomsqlquorumstore)
  - [TomQuorumProposalRow](#tomquorumproposalrow)
  - [TomQuorumService](#tomquorumservice)
  - [TomQuorumServer](#tomquorumserver)
  - [TomQuorumConfiguration](#tomquorumconfiguration)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Sources: `lib/src/tomserver/authorization/authorization_cache.dart`,
`lib/src/tomserver/authorization/graded_authorization.dart`,
`lib/src/tomserver/authorization/principal_delegation.dart`,
`lib/src/tomserver/authorization/principal_resource_grant.dart`,
`lib/src/tomserver/authorization/quorum.dart`,
`lib/src/tomserver/authorization/quorum_configuration.dart`,
`lib/src/tomserver/authorization/quorum_endpoints.dart`,
`lib/src/tomserver/authorization/quorum_policy.dart`,
`lib/src/tomserver/authorization/quorum_proposal.dart`,
`lib/src/tomserver/authorization/quorum_sql.dart`,
`lib/src/tomserver/authorization/resource_data_scope.dart`.

`authorization_cache.dart` caches the `TomPrincipal` resolved for an
authentication token so the authorization lookup runs once per token; the cache
lives in the main isolate and worker isolates forward store/retrieve commands to
it via cross-isolate messages serviced by `TomAuthorizationCacheExecutor`. The
forwarding is transparent: a hit, a miss and an expiry are reported the same way
on either side of the isolate boundary, so a caller cannot tell where it runs.
The cache also remembers, per username, when that user's grants were last
revoked, and refuses a token issued at or before that instant whether or not it
holds a principal for it; `TomCacheInvalidator.revokePrincipal` in the cache
module raises a revocation on every node.

`graded_authorization.dart` adds the four-state authorization model
(`TomAuthState.none`/`disabled`/`read`/`full`): `TomResourceGrant` persists a
per-`(role, resourceKey)` grade, `TomAuthStateCodec` round-trips the state
to/from its stored column, and `TomGradedAccessControlInformation` resolves the
effective state for a key, falling back to the kernel's legacy binary list.

`principal_resource_grant.dart` (C-5) stores which role a principal holds on a
resource: `TomPrincipalResourceGrant` rows, a `PrincipalResourceGrantStore`
seam, and `TomPrincipalResourceRoleResolver` folding grants into a
`resourceKey → roleName` map. `principal_delegation.dart` (C-6) lends those
roles from one principal to another via `TomPrincipalDelegation` rows resolved by
`TomDelegationResolver`, in `share`/`absence`/`intentional` modes.

`resource_data_scope.dart` is where those two models stop being advisory:
`TomResourceDataScope` implements `TomResourceScopeSource` — declared by this
package's `object_persistence` module, which is the inversion that lets
persistence offer a grant-driven row scope without depending on this layer — so an
entity column annotated `@TomDbScope(scope: TomDbScope.resourceScope)` is
filtered by the keys the caller holds a grant on — readable at
`TomAuthState.read` or wider, writable only at `TomAuthState.full`. While no
source is installed the scope denies every row.

`quorum.dart` puts chosen operations under an M-of-N quorum, over the policy
and approvers of `quorum_policy.dart` and the proposals and store seam of
`quorum_proposal.dart`: the endpoint
pipeline asks `TomQuorum.holdIfRequired` after the access check, a request a
`TomQuorumRule` names is stored as a `TomQuorumProposal` and answered `202`,
approvers sign its digest, and the M-th valid signature runs it once as its
requester. `quorum_sql.dart` keeps proposals in `tom_quorum_proposal`,
`quorum_endpoints.dart` serves `/quorum`, and `quorum_configuration.dart` reads
the `quorum` configuration key.

## Class Hierarchy

```text
TomServerException  (little_things)
    └── TomAuthorizationCacheException

TomExecutor  (kernel)
    └── TomAuthorizationCacheExecutor

PrincipalDelegationStore  (abstract)
    ├── RepositoryPrincipalDelegationStore   (implements)
    └── InMemoryPrincipalDelegationStore     (implements)

PrincipalResourceGrantStore  (abstract)
    ├── RepositoryPrincipalResourceGrantStore  (implements)
    └── InMemoryPrincipalResourceGrantStore    (implements)

TomResourceScopeSource  (object_persistence, abstract)
    └── TomResourceDataScope                   (implements)

TomServerException  (little_things)
    └── TomQuorumException

TomQuorumStore  (abstract)
    ├── TomMemoryQuorumStore                   (implements)
    └── TomSqlQuorumStore                      (implements)

TomQuorumService  (abstract, @tomService)
    └── TomQuorumServer                        (implements, @tomComponent)

Standalone: TomAuthorizationCacheEntry, TomAuthorizationCache,
TomAuthorizationCacheStoreMessage, TomAuthorizationCacheRetrieveMessage,
TomAuthStateCodec, TomResourceGrant (@tomReflector),
TomGradedAccessControlInformation, TomPrincipalDelegation (@tomReflector),
TomDelegationResolver, TomPrincipalResourceGrant (@tomReflector),
TomPrincipalResourceRoleResolver, TomQuorum, TomQuorumPolicy, TomQuorumRule,
TomQuorumApprover, TomQuorumApproverSet, TomQuorumSignature,
TomQuorumProposal, TomQuorumProposalRow (@tomReflector),
TomQuorumConfiguration

Enums: TomDelegationMode, TomQuorumStatus, TomQuorumProposalKind

Typedef: TomQuorumRequesterResolver
```

## Classes

### TomAuthorizationCacheException

Raised by `TomAuthorizationCache` when a principal cannot be returned or cached.
Each condition carries its own key, because they call for different
responses.

- **Extends:** `TomServerException`

#### Error keys

| Key | Meaning |
| --- | --- |
| `authorization.cache.expired_principal` | A matching entry existed but its expiry had passed; it has been dropped, so the next read of the same token is a miss. The client should re-authorize. |
| `authorization.cache.revoked_principal` | The principal's grants were revoked after the presented token was issued; any principal cached for it has been dropped. Raised whether or not anything was cached. The client should re-authorize. |
| `authorization.cache.missing_expiry` | The token carries no readable `exp` claim -- absent, or not an integer -- so nothing was cached. |
| `authorization.cache.invalid_expiry` | The token's `exp` claim is an integer no clock can represent, so nothing was cached. |
| `authorization.cache.executor_not_registered` | A worker forwarded to a creator where nothing claimed the command, which means `TomAuthorizationCacheExecutor` was never registered. |

The two `exp` keys report a malformed token rather than anything about
the principal. Each carries three exception parameters -- the name of the claim,
the value found in it, and an excerpt of the token -- so the diagnosis does not
depend on the stack.

#### Constructors

```dart
TomAuthorizationCacheException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
  bool clientThrow = true,
})
```

`clientThrow` defaults to `true`, which is the opposite of most of the package
and is the point: all but the executor key are about the token the caller
presented, and two of them tell the caller what to do next. An answer the
caller cannot read leaves it retrying a token that will never be accepted.

### TomAuthorizationCacheEntry

A single cache entry: the authorized `TomPrincipal` paired with the deletion
time at which it should be considered stale and evicted. Both are required and
neither is settable afterwards -- an entry's lifetime is the lifetime of the
token its principal was authorized under, so there is no instant the class could
default to that would be right, and no later one it should accept.

#### Constructors

```dart
TomAuthorizationCacheEntry(TomPrincipal authorizedPrincipal, DateTime deletionTime)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `deletionTime` | `final DateTime` | Instant after which the entry is expired and may be evicted; normally the `exp` of the token the principal was authorized under. |
| `authorizedPrincipal` | `final TomPrincipal` | The principal resolved for the associated authentication token. |

### TomAuthorizationCache

Caches the `TomPrincipal` resolved for an authentication token, keyed by the JWT
token string. Lives in the main isolate; worker-isolate calls forward to the
creator isolate. A periodic sweep evicts expired entries, started by the first
stored principal and stoppable through `stopEviction` or `dispose`; a read that
meets an expired entry first rejects it and drops it in the same breath, so the
map holds about one entry per live session rather than one per login per sweep
interval. The sweep's
timer is created in `Zone.root`, not in the caller's zone, so the request that
happens to store first does not end up owning process-lifetime work.

Implements `TomDisposable`. The constructor is private: `instance` is the single
cache the static API uses, exposed so a server can register it for shutdown
(`tomShutdownCleanup.addDisposable(TomAuthorizationCache.instance)`). Every
instance would own a sweep, and a second one's sweep would walk a map nothing
can populate, so there is exactly one.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `instance` | `TomAuthorizationCache` | The one cache the static API reads and writes; register it with `tomShutdownCleanup` for orderly shutdown. |
| `evictionInterval` | `Duration` | How often the sweep runs when no other interval is asked for -- one hour. |
| `isEvicting` | `bool` | Whether a sweep is currently running. |
| `revocationRetention` | `Duration` | How long a revocation is remembered — one day by default, settable. A token that outlives it after a revocation is served with the grants it was issued with, so it must be at least the longest lifetime of a token the deployment issues. `TomSqlInvalidationChannel` keeps its log rows for the same span by default. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `getPrincipal` | `static Future<TomPrincipal?> getPrincipal(TomClientJwtToken authenticationToken)` | Returns the cached principal, or `null` on a cache miss. Throws `TomAuthorizationCacheException` keyed `revoked_principal` when `isRevoked(authenticationToken)` holds — whether or not anything is cached for the token, since its own claims still list the revoked grants — dropping any entry cached for it. Throws `expired_principal` when the entry has expired, and removes that entry as part of the same read -- so the expiry is reported once and a second read of the same token is an ordinary miss. Called from a worker isolate the lookup is forwarded to the main isolate, and all three answers survive the trip -- a hit returns the principal, a miss returns `null`, an expiry rethrows -- so callers need no isolate-dependent handling. |
| `storePrincipal` | `static Future<void> storePrincipal(TomClientJwtToken authenticationToken, TomPrincipal authorizedPrincipal)` | Stores the principal under the token, using the token's standard `exp` claim as expiry, and starts the eviction sweep if it is not already running. Throws `TomAuthorizationCacheException` (`missing_expiry` / `invalid_expiry`) when that claim is absent, is not an integer, or is an integer no clock can represent -- there is no fallback lifetime, because an invented one would keep a principal cached past the expiry of the token authorizing it. Nothing is cached in that case and the caller keeps resolving the principal per request. The future carries completion and failure only: a store either happens or throws, so there is nothing to branch on. |
| `startEviction` | `static void startEviction({Duration interval = evictionInterval})` | Starts the sweep at `interval`, replacing any sweep already running -- so the postcondition "a sweep is running at this interval" holds whenever it returns. Rarely needed: a store starts one at the hourly default. For a server that wants a different interval, and for tests that cannot wait an hour. Not needed to control the sweep's zone: it is created in `Zone.root` whichever path starts it. |
| `revokeLocally` | `static void revokeLocally(String username, DateTime at)` | Revokes, in this process, every token `username` holds that was issued at or before `at`: drops the user's cached principals and makes `getPrincipal` refuse such a token from now on. Of two revocations of one user the later instant is kept. Starts the sweep, which forgets a revocation once it is older than `revocationRetention`. This process only — a grant change calls `TomCacheInvalidator.revokePrincipal`, which calls this here and carries the revocation to every other node. Main isolate only. `username` is spelled as `TomTenantContext.qualify` spells it — the bare name in a deployment without tenancy, `tenant:<id>/<name>` for a tenant's account — which is what `isRevoked` compares against. |
| `revokedAt` | `static DateTime? revokedAt(String username)` | When `username`'s grants were last revoked in this process, or `null`. A tenant's account is asked by its qualified name (`TomTenantContext.qualify`). |
| `endSessionLocally` | `static void endSessionLocally(String sessionId, DateTime at)` | Refuses, in this process, every token naming the server-side session `sessionId` in its `sid` claim, whenever it was issued. Raised on every node by `TomCacheInvalidator.endSession`. |
| `revokeTenantLocally` | `static void revokeTenantLocally(String tenant, DateTime at)` | Revokes, in this process, every token of `tenant` issued at or before `at`, and drops the tenant's cached principals. Raised on every node by `TomCacheInvalidator.revokeTenant`. |
| `revokeTokenLocally` | `static void revokeTokenLocally(String tokenId, DateTime at)` | Refuses, in this process, the token whose `jti` claim is `tokenId`, whenever it was issued. Raised on every node by `TomCacheInvalidator.revokeToken`. |
| `isSessionEnded` | `static bool isSessionEnded(String sessionId)` | Whether the session was ended, as far as this process knows. |
| `isRevoked` | `static bool isRevoked(TomClientJwtToken token)` | Whether `token` was issued at or before its user's last revocation. Compared in whole seconds, the precision of the token's `iat` claim, falling back to `nbf`: a token issued within the revocation's second counts as revoked — the safe direction to round — and a token carrying neither claim cannot show it was issued afterwards and counts as revoked too. A token with no `username` claim is never revoked by user. The `username` claim is qualified by the token's `tenant` claim first, so a token is compared against its own tenant's revocations only. A token naming an ended session (`sid`), or whose own `jti` was revoked, is revoked whenever it was issued, and a token of a revoked tenant like a user's. |
| `stopEviction` | `static void stopEviction()` | Cancels the sweep; a no-op when none is running. Cached entries are left in place -- stopping the sweep suspends the bounding of the map, it does not invalidate its contents. Reads still reject expired entries and still drop the ones they reject, so a stopped cache sheds the tokens anyone asks about, just not the ones nobody does. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `dispose` | `void dispose()` | *(override)* Stops the sweep, drops every cached principal and forgets every revocation. Synchronous: cancelling a timer and clearing a map need nothing more. |

### TomAuthorizationCacheStoreMessage

Cross-isolate command asking the main isolate to store a principal for a token.
Handled by `TomAuthorizationCacheExecutor`.

#### Constructors

```dart
TomAuthorizationCacheStoreMessage(
  TomClientJwtToken authenticationToken,
  TomPrincipal authorizedPrincipal,
)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `authenticationToken` | `TomClientJwtToken` | The token the principal is stored under. |
| `authorizedPrincipal` | `TomPrincipal` | The principal to store. |

### TomAuthorizationCacheRetrieveMessage

Cross-isolate command asking the main isolate to return the cached principal for
a token. Handled by `TomAuthorizationCacheExecutor`.

#### Constructors

```dart
TomAuthorizationCacheRetrieveMessage(TomClientJwtToken authenticationToken)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `authenticationToken` | `TomClientJwtToken` | The token whose cached principal is requested. |

### TomAuthorizationCacheExecutor

Runs in the main isolate and services the store/retrieve commands forwarded from
worker isolates, delegating to `TomAuthorizationCache`. Returns
`TomExecutor.noResult` for any other command.

- **Extends:** `TomExecutor`

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `execute` | `Object execute(Object command)` | *(override)* Dispatches store/retrieve messages to `TomAuthorizationCache`, returning the delegate's future rather than awaiting it -- so a creator-side failure (an expired entry on a retrieve, an unreadable `exp` on a store) reaches the asking worker as a throw. Returns `TomExecutor.noResult` otherwise. |

### TomAuthStateCodec

Round-trips a `TomAuthState` to and from the string value stored in a database
column, and bridges the legacy binary granted/denied model. All members are
static; the class is not instantiable (private const constructor).

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toStored` | `static String toStored(TomAuthState state)` | The canonical stored token for `state` (its `TomAuthState.name`). |
| `fromStored` | `static TomAuthState fromStored(String? stored, {TomAuthState orElse = TomAuthState.none})` | Parses `stored` back to a `TomAuthState`; a null/unrecognised value yields `orElse` rather than throwing. |
| `fromLegacyGranted` | `static TomAuthState fromLegacyGranted(bool granted)` | Bridges the legacy binary model: granted → `TomAuthState.full`, denied → `TomAuthState.none`. |
| `fromDbColumn` | `static TomAuthState fromDbColumn(TomDbType column)` | `TomDbColumn` read converter: a stored `TomDbString` column → `TomAuthState`. |
| `toDbColumn` | `static TomDbString toDbColumn(dynamic state)` | `TomDbColumn` write converter: a `TomAuthState` → the stored `TomDbString`. |

### TomResourceGrant

A persistable grant of a single `TomAuthState` to a `(roleName, resourceKey)`
pair — the storage row behind the four-state authorization model. Mapped to
`tom_resource_grant` and reflection-discoverable (`@tomReflector`,
`@TomDbTable`), and a tenant table (`@TomTenantTable`).

#### Constructors

```dart
TomResourceGrant({
  int id = -1,
  String tenantId = '',
  String roleName = '',
  String resourceKey = '',
  TomAuthState accessLevel = TomAuthState.none,
})
```

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `createTableSql` | `static const String` | The canonical DDL for the `tom_resource_grant` table. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `int` | Surrogate primary key (`-1` until persisted). |
| `tenantId` | `String` | The row's tenant (`@TomTenantTable`): filled by the repository from the tenant in context and bound into every statement; `DEFAULT 'default'` leads the unique key. |
| `roleName` | `String` | The role the grant applies to. |
| `resourceKey` | `String` | The resource key being graded. |
| `accessLevel` | `TomAuthState` | The graded access level for `(roleName, resourceKey)`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* `'TomResourceGrant(role, key -> level)'`. |

### TomGradedAccessControlInformation

A graded view over resource-key authorization that resolves the effective
`TomAuthState` for a key, from persisted `TomResourceGrant`s and an optional
binary fallback ACI.

#### Constructors

```dart
TomGradedAccessControlInformation({
  Map<String, TomAuthState>? grades,
  TomAccessControlInformation? binary,
})

factory TomGradedAccessControlInformation.fromGrants(
  Iterable<TomResourceGrant> grants, {
  TomAccessControlInformation? binary,
})
```

The `fromGrants` factory folds duplicate keys to the most permissive grade
(`TomAuthState.widen`).

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `grades` | `Map<String, TomAuthState>` | Unmodifiable view of the explicit per-key grades. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolveState` | `TomAuthState resolveState(String resourceKey)` | The effective state for the key: the explicit grade when present, otherwise the binary fallback. |
| `toGrants` | `List<TomResourceGrant> toGrants(String roleName)` | Materialises the explicit grades back into persistable grants for `roleName` (inverse of `fromGrants`). |

### TomDelegationMode

How a `TomPrincipalDelegation` lends the delegator's roles to the delegate.

- **Enum values:** `share`, `absence`, `intentional`

### TomPrincipalDelegation

A persistable delegation of a delegator's C-5 roles to a delegate — the storage
row behind share/absence/intentional delegation. Mapped to
`tom_principal_delegation` and reflection-discoverable (`@tomReflector`,
`@TomDbTable`), and a tenant table (`@TomTenantTable`).

#### Constructors

```dart
TomPrincipalDelegation({
  int id = -1,
  String tenantId = '',
  String delegatorId = '',
  String delegateId = '',
  String mode = '',
  String? resourceKey,
  String? role,
  DateTime? validFrom,
  DateTime? validTo,
  bool revoked = false,
})
```

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `createTableSql` | `static const String` | The canonical DDL for the `tom_principal_delegation` table; the delegate index covers `(delegate_id, revoked)` and the window columns are `DATETIME(6)`. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `int` | Surrogate primary key (`-1` until persisted). |
| `tenantId` | `String` | The row's tenant (`@TomTenantTable`): filled by the repository from the tenant in context and bound into every statement; `DEFAULT 'default'`, indexed for that predicate. |
| `delegatorId` | `String` | The principal whose roles are lent (A, the delegator). `@TomDataSubject()`: erasing the principal deletes the row. |
| `delegateId` | `String` | The principal receiving the lent roles (B, the delegate). `@TomDataSubject()`: erasing the principal deletes the row. |
| `mode` | `String` | The delegation mode, stored as the `TomDelegationMode` name. |
| `resourceKey` | `String?` | For `share` the resource shared; for `absence`/`intentional` an optional single resource to narrow the inherited roles. |
| `role` | `String?` | For `share` the role granted; for `absence`/`intentional` an optional override applied to every inherited resource. |
| `validFrom` | `DateTime?` | Inclusive window start; `null` = unbounded. An **instant**, stored and read as UTC `DATETIME(6)` by the datasource's instant convention, so every node reads the same window. |
| `validTo` | `DateTime?` | Inclusive window end; `null` = unbounded. An instant on the same terms as `validFrom`. |
| `revoked` | `bool` | Manual kill-switch: a revoked delegation is inactive at every timestamp. |
| `delegationMode` | `TomDelegationMode?` | The parsed mode, or `null` when `mode` is unknown/blank. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `isActiveAt` | `bool isActiveAt(DateTime now)` | Whether the delegation is in force at `now`: not revoked and within the validity window. |
| `toString` | `String toString()` | *(override)* Human-readable summary of the delegation. |

### PrincipalDelegationStore

The delegation-lookup seam the `TomDelegationResolver` reads through.

- **Abstract**

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `activeDelegationsForDelegate` | `Future<List<TomPrincipalDelegation>> activeDelegationsForDelegate(String delegateId, DateTime at)` | The delegations targeting `delegateId` that are **in force at** `at` — those `isActiveAt` admits; empty when none target them, or none of theirs is live at that instant. The instant is a parameter rather than a post-filter so an implementation can answer the question where the rows are. |

### TomDelegationResolver

Resolves the roles a delegate receives via C-6 delegation and merges them with
the delegate's own C-5 direct grants, folding under the C-5 strength ordering.

#### Constructors

```dart
TomDelegationResolver(
  PrincipalDelegationStore delegationStore,
  TomPrincipalResourceRoleResolver directResolver, {
  String Function(String a, String b)? strongerRole,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `delegationStore` | `PrincipalDelegationStore` | The store active delegations are read through. |
| `directResolver` | `TomPrincipalResourceRoleResolver` | Resolves a delegator's (and the delegate's own) direct C-5 roles. |
| `strongerRole` | `String Function(String a, String b)` | Ranks two competing roles on one resource, returning the stronger. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolveDelegatedRoles` | `Future<Map<String, String>> resolveDelegatedRoles(String delegateId, DateTime at)` | The `resourceKey → roleName` map received purely via delegations active at `at`. Costs one grant read per *distinct* delegator named by the active rows, not one per row; the reuse lasts only this call. |
| `resolveEffectiveRoles` | `Future<Map<String, String>> resolveEffectiveRoles(String principalId, DateTime at)` | Direct grants merged with every delegated role, folded to the stronger role per resource. |
| `resolveAdapter` | `Future<TomResourceRoleAdapter> resolveAdapter(String principalId, DateTime at)` | Resolves effective roles at `at` and wraps them in a kernel `TomResourceRoleAdapter`. |

### RepositoryPrincipalDelegationStore

The query-backed `PrincipalDelegationStore` wired at boot, reading through a
`TomPrincipalDelegation` repository over the `main` datasource.

- **Implements:** `PrincipalDelegationStore`

#### Constructors

```dart
const RepositoryPrincipalDelegationStore(
  TomSqlDatasourceRepository<TomPrincipalDelegation, int> repository,
)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `repository` | `TomSqlDatasourceRepository<TomPrincipalDelegation, int>` | The repository the store reads delegation rows through. |
| `activeDelegationsQuery` | `static const String` | The query sentence the store runs — the SQL expression of `isActiveAt`. Named so a test can compile the real sentence rather than a copy of it. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `activeDelegationsForDelegate` | `Future<List<TomPrincipalDelegation>> activeDelegationsForDelegate(String delegateId, DateTime at)` | *(override)* Runs `activeDelegationsQuery`: the delegate, `revoked = false`, and both window bounds tested at the database, each admitting `NULL`. Only live rows come back. |

### InMemoryPrincipalDelegationStore

A seeded, database-free `PrincipalDelegationStore` for tests.

- **Implements:** `PrincipalDelegationStore`

#### Constructors

```dart
InMemoryPrincipalDelegationStore(List<TomPrincipalDelegation> delegations)
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `activeDelegationsForDelegate` | `Future<List<TomPrincipalDelegation>> activeDelegationsForDelegate(String delegateId, DateTime at)` | *(override)* Filters the seeded rows by delegate id **and** `isActiveAt(at)` — the same two filters the repository store pushes into SQL. |

### TomPrincipalResourceGrant

A persistable grant of a single role to a `(principalId, resourceKey)` pair — the
storage row behind per-principal-per-resource roles (C-5). Mapped to
`tom_principal_resource_grant` and reflection-discoverable (`@tomReflector`,
`@TomDbTable`), and a tenant table (`@TomTenantTable`).

#### Constructors

```dart
TomPrincipalResourceGrant({
  int id = -1,
  String tenantId = '',
  String principalId = '',
  String resourceKey = '',
  String role = '',
})
```

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `createTableSql` | `static const String` | The canonical DDL for the `tom_principal_resource_grant` table. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `int` | Surrogate primary key (`-1` until persisted). |
| `tenantId` | `String` | The row's tenant (`@TomTenantTable`): filled by the repository from the tenant in context and bound into every statement; `DEFAULT 'default'` leads the unique key. |
| `principalId` | `String` | The principal the grant applies to, by its tenant-qualified id (`TomPrincipal.qualifiedId`). `@TomDataSubject()`: erasing the principal deletes the row. |
| `resourceKey` | `String` | The resource the role is scoped to (a resource key / `tomId`). |
| `role` | `String` | The role the principal holds on the resource. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* `'TomPrincipalResourceGrant(principal, key -> role)'`. |

### PrincipalResourceGrantStore

The grant-lookup seam the `TomPrincipalResourceRoleResolver` reads through.

- **Abstract**

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `grantsForPrincipal` | `Future<List<TomPrincipalResourceGrant>> grantsForPrincipal(String principalId)` | Every grant for the principal; empty when they have none. |

### TomPrincipalResourceRoleResolver

Resolves a principal's grant rows into the `resourceKey → roleName` map that
feeds `TomAccessControlInformation.resourceRoles`.

#### Constructors

```dart
TomPrincipalResourceRoleResolver(
  PrincipalResourceGrantStore store, {
  String Function(String a, String b)? strongerRole,
})
```

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `foldRoles` | `static Map<String, String> foldRoles(Iterable<MapEntry<String, String>> entries, String Function(String a, String b) stronger)` | Folds `resourceKey → roleName` entries, collapsing duplicate resources to the stronger role. |
| `registryStrength` | `static String registryStrength(String a, String b)` | Default strength ordering: the role with the wider registered `TomAuthState` wins. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `store` | `PrincipalResourceGrantStore` | The store the resolver loads grant rows through. |
| `strongerRole` | `String Function(String a, String b)` | Ranks two competing roles on the same resource, returning the stronger. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolveResourceRoles` | `Future<Map<String, String>> resolveResourceRoles(String principalId)` | Loads the principal's grants and folds them into a `resourceKey → roleName` map. |
| `resolveAdapter` | `Future<TomResourceRoleAdapter> resolveAdapter(String principalId)` | Resolves the principal's roles and wraps them in a kernel `TomResourceRoleAdapter`. |

### RepositoryPrincipalResourceGrantStore

The query-backed `PrincipalResourceGrantStore` wired at boot, reading through a
`TomPrincipalResourceGrant` repository over the `main` datasource.

- **Implements:** `PrincipalResourceGrantStore`

#### Constructors

```dart
const RepositoryPrincipalResourceGrantStore(
  TomSqlDatasourceRepository<TomPrincipalResourceGrant, int> repository,
)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `repository` | `TomSqlDatasourceRepository<TomPrincipalResourceGrant, int>` | The repository the store reads grant rows through. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `grantsForPrincipal` | `Future<List<TomPrincipalResourceGrant>> grantsForPrincipal(String principalId)` | *(override)* Queries `FIND BY principal_id = :principalId`. |

### InMemoryPrincipalResourceGrantStore

A seeded, database-free `PrincipalResourceGrantStore` for tests.

- **Implements:** `PrincipalResourceGrantStore`

#### Constructors

```dart
InMemoryPrincipalResourceGrantStore(List<TomPrincipalResourceGrant> grants)
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `grantsForPrincipal` | `Future<List<TomPrincipalResourceGrant>> grantsForPrincipal(String principalId)` | *(override)* Filters the seeded rows by principal id. |

### TomResourceDataScope

The grant-driven row scope: an entity column annotated
`@TomDbScope(field: …, scope: TomDbScope.resourceScope)` is filtered by the
resource keys the calling principal holds a grant on. Resolution is **live** —
the grant and delegation tables are read per resolution rather than trusted from
the token — so a revoked share stops granting access at revocation instead of at
token expiry.

Delegations are folded in *through* `TomDelegationResolver`, so every rule that
model already enforces (validity window, revocation, mode semantics,
non-transitivity) governs the row scope without being restated.

- **Implements:** `TomResourceScopeSource` (this package's `object_persistence`
  module — see `api_summary_object_persistence.md`)

#### Constructors

```dart
TomResourceDataScope(
  TomDelegationResolver delegationResolver, {
  DateTime Function()? now,
  String Function(TomPrincipal)? principalId,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `delegationResolver` | `TomDelegationResolver` | Resolves the principal's effective per-resource roles — direct grants folded with the delegations active at `now`. |
| `now` | `DateTime Function()` | The clock delegation validity is evaluated against; injectable for tests. Defaults to `DateTime.now`. |
| `principalId` | `String Function(TomPrincipal)` | Maps the request's principal to the id the grant rows are keyed by. Defaults to `TomPrincipal.qualifiedId`, the principal id qualified by its tenant; a deployment keying grants by username or by an external subject claim overrides it. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `install` | `static TomResourceDataScope install(TomDelegationResolver delegationResolver, {DateTime Function()? now, String Function(TomPrincipal)? principalId})` | Builds the source and registers it as `TomDataScopeRegistry.resourceScopeSource`. Returns it, so a caller that also wants to hold or assert on it need not rebuild it. |
| `uninstall` | `static void uninstall()` | Clears the registered source, returning the `resource` scope to deny-all. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `isInstalled` | `static bool` | Whether a source is registered — and therefore whether the `resource` scope admits anything at all. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `readableResourceKeys` | `Future<List<Object?>> readableResourceKeys(TomPrincipal? principal)` | *(override)* The keys whose role is registered at `TomAuthState.read` or wider. A `null` principal resolves to no keys, so an unauthenticated query sees nothing. |
| `writableResourceKeys` | `Future<List<Object?>> writableResourceKeys(TomPrincipal? principal)` | *(override)* The keys whose role is registered at `TomAuthState.full`. The narrower answer is what makes a viewer's shared project listable and openable but not modifiable — an out-of-scope write is rejected with `TomDataScopeAuthorizationException`. |

An unregistered role grades as nothing and therefore grants nothing: a typo in a
grant row closes a door rather than opening one. Role grades come from the
kernel's `TomResourceRoleRegistry`.

### TomQuorumException

A refused quorum step. A client error (`clientThrow: true`); the `/quorum`
endpoints answer it with `status` and `{"error": key, "message": ...}`. The
keys are listed in `doc/authorization.md` (Quorum failure keys).

- **Extends:** `TomServerException`

#### Constructors

```dart
TomQuorumException(String key, String defaultUserMessage, {int status = 409, Map<String, Object?>? parameters})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `status` | `int` | The HTTP status the endpoints answer it with. |

### TomQuorumApprover

One approver: a public key with its algorithm (a `TomSignatures` name:
`ed25519`, `ml-dsa-65`, `ml-dsa-65-ed25519`), or a username that approves by
signing in.

#### Constructors

```dart
TomQuorumApprover({required String id, Uint8List? publicKey, String? algorithm, String? username})
factory TomQuorumApprover.fromJson(Object? json)
```

Throws `quorum.approvers.invalid` for an empty id, neither key nor username, a
key without its algorithm, or (from JSON) a key that is not base64.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | Its id in signatures. |
| `publicKey` | `Uint8List?` | Its public key. |
| `algorithm` | `String?` | The key's signature algorithm. |
| `username` | `String?` | The user who approves by signing in. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toJson` | `Map<String, Object?> toJson()` | `id`, `publicKey` (base64), `algorithm`, `username`. |

### TomQuorumApproverSet

`M` of `N`: `threshold` of `approvers`.

#### Constructors

```dart
TomQuorumApproverSet(List<TomQuorumApprover> approvers, int threshold)
factory TomQuorumApproverSet.fromJson(Object? json)
```

Throws `quorum.approvers.invalid` unless the ids are unique and
`1 <= threshold <= approvers.length`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `approvers` | `List<TomQuorumApprover>` | The approvers. |
| `threshold` | `int` | How many must approve. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `byId` | `TomQuorumApprover? byId(String id)` | The approver with [id], or `null`. |
| `toJson` | `Map<String, Object?> toJson()` | `threshold` and `approvers`. |

### TomQuorumRule

The requests one rule holds: `methods` (empty: every method) and `path` (the
endpoint's route pattern, or a prefix ending in `*`), or `permission` (the
endpoint's resource key or automatic keys).

#### Constructors

```dart
TomQuorumRule({Set<String> methods = const {}, String? path, String? permission})
```

Throws `quorum.config.invalid_rule` (500) when it names neither path nor
permission.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `methods` | `Set<String>` | The methods, upper case; empty for every method. |
| `path` | `String?` | The route pattern or prefix. |
| `permission` | `String?` | The permission. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `matches` | `bool matches(String method, String route, Iterable<String> permissions)` | Whether it holds a request of [method] to [route] protected by [permissions]. |

### TomQuorumPolicy

Which operations need a quorum, the approvers at first start, and how long a
proposal waits.

```dart
typedef TomQuorumRequesterResolver = Future<TomPrincipal?> Function(String username, String? tenant);
```

#### Constructors

```dart
TomQuorumPolicy({required List<TomQuorumRule> rules, required TomQuorumApproverSet approvers, Duration proposalLifetime = const Duration(days: 7), TomQuorumRequesterResolver? resolveRequester})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `rules` | `List<TomQuorumRule>` | The operations under the quorum. |
| `approvers` | `TomQuorumApproverSet` | The approvers until a quorum records another set. |
| `proposalLifetime` | `Duration` | How long a proposal waits for its signatures. |
| `resolveRequester` | `TomQuorumRequesterResolver?` | Finds the requester of a proposal held by another node. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ruleFor` | `TomQuorumRule? ruleFor(String method, String route, Iterable<String> permissions)` | The first rule that holds the request, or `null`. |

### TomQuorumStatus

`pending`, `executing`, `executed`, `failed`, `expired`, `withdrawn`,
`rejected`; `isOpen` is true for `pending` alone.

### TomQuorumProposalKind

`request` (runs a held request) or `approvers` (replaces the approver set with
the one in its body).

### TomQuorumSignature

One approval or rejection.

#### Constructors

```dart
const TomQuorumSignature({required String approverId, required DateTime at, String? signature, bool rejects = false})
factory TomQuorumSignature.fromJson(Map json)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `approverId` | `String` | Who signed. |
| `signature` | `String?` | The base64 signature; `null` for a signed-in username approver. |
| `at` | `DateTime` | When. |
| `rejects` | `bool` | Whether it is a rejection. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toJson` | `Map<String, Object?> toJson()` | Its JSON form. |

### TomQuorumProposal

A held request or approver change, immutable; `copyWith` raises `version`.

#### Constructors

```dart
TomQuorumProposal({required String id, required TomQuorumProposalKind kind, required String method, required String uri, required String contentType, required Uint8List body, required String requester, required DateTime createdAt, required DateTime expiresAt, String? requesterTenant, TomQuorumStatus status = TomQuorumStatus.pending, List<TomQuorumSignature> signatures = const [], int version = 0, int? resultStatus, String? resultBody, TomPrincipal? requesterPrincipal})
factory TomQuorumProposal.fromJson(Map json)
```

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `approvalLabel` | `static const String` | `tom-quorum-approval-v1`, the first line of the approval message. |
| `rejectionLabel` | `static const String` | `tom-quorum-rejection-v1`, the first line of the rejection message. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` · `kind` · `method` · `uri` · `contentType` · `body` | as declared | What it runs: the method, the URI with its query, the content type and the canonical body. |
| `requester` · `requesterTenant` | `String` · `String?` | Who asked, in which tenant. |
| `createdAt` · `expiresAt` | `DateTime` | When it was made and when it lapses. |
| `status` · `signatures` · `version` | `TomQuorumStatus` · `List<TomQuorumSignature>` · `int` | Where it stands, the signatures so far, the version writes are conditional on. |
| `resultStatus` · `resultBody` | `int?` · `String?` | The run's answer (the body cut at 4,096 characters). |
| `requesterPrincipal` | `TomPrincipal?` | The requester's principal, in the process that held it only; never stored. |
| `digest` | `String` | The base64url SHA-256 over its id, kind, method, URI, content type, body hash, requester and expiry. |
| `approvalMessage` · `rejectionMessage` | `Uint8List` | What an approver signs: the label, a newline and the digest. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `digestOf` | `static String digestOf({required String id, required TomQuorumProposalKind kind, required String method, required String uri, required String contentType, required List<int> body, required String requester, required DateTime expiresAt})` | The digest of those values. |
| `canonicalBody` | `static Uint8List canonicalBody(String contentType, List<int> body)` | A JSON body with its keys sorted and no whitespace; any other body as it is. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `approvalsUnder` · `rejectionsUnder` | `Set<String> approvalsUnder(TomQuorumApproverSet set)` | The ids of the approvers of [set] that approved (rejected). |
| `copyWith` | `TomQuorumProposal copyWith({TomQuorumStatus? status, List<TomQuorumSignature>? signatures, int? resultStatus, String? resultBody})` | The proposal changed, its version raised. |
| `toJson` | `Map<String, Object?> toJson()` | Its JSON form, without the principal. |

### TomQuorumStore

Where proposals and the approver set in force live.

| Method | Signature | Description |
| --- | --- | --- |
| `insert` | `Future<void> insert(TomQuorumProposal proposal)` | Stores a new proposal. |
| `find` | `Future<TomQuorumProposal?> find(String id)` | The proposal, or `null`. |
| `list` | `Future<List<TomQuorumProposal>> list({TomQuorumStatus? status})` | The proposals, newest first. |
| `replace` | `Future<bool> replace(TomQuorumProposal proposal, int expectedVersion)` | Writes [proposal] when the stored one is still at [expectedVersion]; `false` otherwise. |
| `approvers` | `Future<TomQuorumApproverSet?> approvers()` | The set a quorum recorded, or `null`. |
| `setApprovers` | `Future<void> setApprovers(TomQuorumApproverSet set)` | Records the set. |

### TomMemoryQuorumStore

- **Implements:** `TomQuorumStore`

Proposals in this process.

### TomQuorum

The quorum.

#### Constructors

```dart
TomQuorum({required TomQuorumPolicy policy, TomQuorumStore? store, Future<Response> Function(Request request)? executor, DateTime Function()? clock})
```

`store` defaults to a `TomMemoryQuorumStore`, `executor` to
`globalSettingExecutor`, `clock` to `tomNow`.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `approvedContextKey` | `static const String` | `tom.quorum.approved`: the request-context key of an approved request's run, which is not held again. |
| `auditTarget` | `static const String` | `quorum.proposal`, the audit target of every step. |
| `globalSettingExecutor` | `static Future<Response> Function(Request)?` | What runs an approved request; `TomServer.start` sets it to its router. |
| `current` | `static TomQuorum?` | The installed quorum; `null` holds nothing. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `install` | `static void install(TomQuorum quorum)` | Installs it. |
| `reset` | `static void reset()` | Removes it. |
| `acceptedResponse` | `static Response acceptedResponse(TomQuorumProposal proposal, TomQuorumApproverSet approvers)` | The `202`: `proposalId`, `status`, `digest`, `expiresAt`, `threshold`, `approvers`, and `Location: /quorum/proposals/<id>`. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `policy` | `TomQuorumPolicy` | The policy. |
| `store` | `TomQuorumStore` | Where proposals live. |
| `executor` | `Future<Response> Function(Request)?` | What runs an approved request. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `currentApprovers` | `Future<TomQuorumApproverSet> currentApprovers()` | The store's set, else the policy's. |
| `holdIfRequired` | `Future<Response?> holdIfRequired(Request request, {required String route, String? method, Iterable<String> permissions = const []})` | The `202` holding [request], or `null` when no rule holds it or it is an approved run. `method` matches the rules instead of the request's own: a protocol binding passes its operation's, so a rule naming the operation holds it on every route that reaches it. |
| `propose` | `Future<TomQuorumProposal> propose({required TomQuorumProposalKind kind, required String method, required String uri, required String contentType, required List<int> body})` | Records and audits a proposal by the principal in the zone. |
| `proposeApprovers` | `Future<TomQuorumProposal> proposeApprovers(TomQuorumApproverSet set)` | Proposes replacing the approver set. |
| `proposal` | `Future<TomQuorumProposal> proposal(String id)` | The proposal, `expired` once lapsed; `quorum.proposal.unknown` (404). |
| `proposals` | `Future<List<TomQuorumProposal>> proposals({TomQuorumStatus? status})` | The proposals, newest first. |
| `sign` | `Future<TomQuorumProposal> sign(String id, String approverId, {String? signature})` | Adds an approval; the one meeting the threshold runs the proposal once. |
| `reject` | `Future<TomQuorumProposal> reject(String id, String approverId, {String? signature})` | Adds a rejection; rejected once the threshold cannot be met. |
| `withdraw` | `Future<TomQuorumProposal> withdraw(String id)` | Withdrawn by its requester; `quorum.withdraw.not_requester` (403) for anyone else. |

### TomSqlQuorumStore

- **Implements:** `TomQuorumStore`

Proposals and the approver set in `tom_quorum_proposal` of a shared data
source; every write to a proposal is conditional on its version.

#### Constructors

```dart
TomSqlQuorumStore(TomDataSource datasource, {String table = defaultQuorumProposalTable, bool createSchema = true})
```

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `approverSetId` | `static const String` | `approver-set`, the id of the row holding the approver set. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The system data source of the one given. |
| `table` | `String` | The table's name. |
| `createSchema` | `bool` | Whether it creates its table on first use. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table when `createSchema` asks for it; once per store. |
| `deleteAll` | `Future<void> deleteAll()` | Deletes every row. Test support. |

### TomQuorumProposalRow

One row as the data source maps it: `id`, `document` (`@tomReflector`).

### TomQuorumService

The `/quorum` endpoints (`@tomService`): `listProposals` (`GET
/quorum/proposals`), `getProposal` (`GET /quorum/proposals/<id>`), `sign`,
`uploadSignatures`, `reject` (`POST /quorum/proposals/<id>/sign`, `/signatures`,
`/reject`; public), `withdraw` (`POST /quorum/proposals/<id>/withdraw`),
`approvers` (`GET /quorum/approvers`) and `proposeApprovers` (`PUT
/quorum/approvers`, answered `202`). All but the three public ones need a
signed-in principal.

### TomQuorumServer

- **Implements:** `TomQuorumService` (`@tomComponent`)

Answers from `TomQuorum.current`: `404 quorum.not_installed` without one, a
`TomQuorumException` with its status and key, a body that is no JSON object
`400 quorum.request.malformed`.

### TomQuorumConfiguration

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `configurationKey` | `static const String` | `quorum`. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `fromConfiguration` | `static TomQuorum? fromConfiguration([TomServerConfigResourceProvider? config])` | The quorum the `quorum` key describes (`threshold`, `approvers`, `rules`, `lifetimeHours`, `store`, `datasource`), or `null` without it; `quorum.config.invalid` (500) for the wrong shape. |

## Global Functions and Constants

| Name | Signature | Description |
| --- | --- | --- |
| `defaultQuorumProposalTable` | `const String defaultQuorumProposalTable = 'tom_quorum_proposal'` | The proposal table's default name. |
| `quorumProposalTable` | `TomFrameworkTable quorumProposalTable(String table)` | The table's declaration: `id`, `kind`, `status`, `requester`, `created_at`, `expires_at`, `version`, `document`; a system table. |
