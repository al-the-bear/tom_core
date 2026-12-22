# Tom Core Server API Reference: Item Authorization Module

Item authorizations kept by an external authority — Tom UAM — used by a Tom
application that keeps none of its own: the port to the authority, a client
that asks and caches, and the row scope it feeds.

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomItemAuthorizationRecord](#tomitemauthorizationrecord)
  - [TomItemShareRequest](#tomitemsharerequest)
  - [TomAccessibleItemsPage](#tomaccessibleitemspage)
  - [TomSharedItemsPage](#tomshareditemspage)
  - [TomItemAuthority](#tomitemauthority)
  - [TomItemAuthorizationException](#tomitemauthorizationexception)
  - [TomItemAuthorizationClient](#tomitemauthorizationclient)
  - [TomItemAuthorityScopeSource](#tomitemauthorityscopesource)
  - [TomItemAuthorityConnection](#tomitemauthorityconnection)
  - [TomHttpItemAuthorityException](#tomhttpitemauthorityexception)
  - [TomHttpItemAuthority](#tomhttpitemauthority)
- [Enums](#enums)
  - [TomShareSubjectKind](#tomsharesubjectkind)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Sources: `lib/src/tomserver/item_authorization/http_item_authority.dart`, `lib/src/tomserver/item_authorization/item_authority.dart`, `lib/src/tomserver/item_authorization/item_authority_scope_source.dart`, `lib/src/tomserver/item_authorization/item_authorization_client.dart`.

`TomItemAuthority` is the transport-neutral port to the authority. The
application's own questions — `checkItemPermission` on up to 100 items,
`queryAccessibleItems` page by page, `readItemAuthorizationChanges` — use the
application's credentials and name the principal; the user's acts —
`shareItem`, `changeItemAuthorization`, `revokeItemAuthorization`,
`listItemsSharedWithMe` — carry the signed-in user's token. Items cross it as
item keys `<type>:<id>`, levels as level names, `null` for none.

`TomItemAuthorizationClient` answers checks from `TomItemAuthorizationCache`
where it can and asks the rest in chunks, gathers and caches accessible-item
lists, passes the user's acts on and drops the answers each affects on every
node, and builds the change-feed follower. An answer given while an
invalidation was applied is not cached, and neither is one given while acting
for a delegator. `TomItemAuthorityScopeSource` feeds the `resource` row scope
from the client: per item type, the items at the weakest level granting `read`
are readable, those at the weakest level granting `full` writable.

`TomHttpItemAuthority` is the port over Tom UAM's item interface, the kernel's
`tomItemAuthorityApi`: per tenant the authority's address and the
application's client credentials (`TomItemAuthorityConnection`); the
application's calls with the tenant's client-credentials token, the user's acts
with the user's token; the result envelope's error arm mapped by its code, and
`UAM-409-CONFLICT` on the change feed turned into
`TomItemAuthorizationFeedExpiredException`.

## Class Hierarchy

```text
TomItemAuthorizationRecord

TomItemShareRequest

TomAccessibleItemsPage

TomSharedItemsPage

TomItemAuthority  (interface)

TomServerException  (little_things)
    ├── TomItemAuthorizationException
    └── TomHttpItemAuthorityException

TomItemAuthorityConnection

TomHttpItemAuthority  implements TomItemAuthority

TomItemAuthorizationClient

TomResourceScopeSource  (object_persistence)
    └── TomItemAuthorityScopeSource
```

## Classes

### TomItemAuthorizationRecord

One item authorization as the authority keeps it: `subjectKind` `subjectId`
holds `level` on `item`, from `validFrom` to `validTo`.

#### Constructors

```dart
const TomItemAuthorizationRecord({required String id, required String item, required TomShareSubjectKind subjectKind, required String subjectId, required String level, DateTime? validFrom, DateTime? validTo})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The authorization's id at the authority (final). |
| `item` | `String` | The item key, `<type>:<id>` (final). |
| `subjectKind` | `TomShareSubjectKind` | Whether `subjectId` is a user or a group (final). |
| `subjectId` | `String` | The user or group (final). |
| `level` | `String` | The level, a level name of the item's type (final). |
| `validFrom` | `DateTime?` | When the authorization starts, or `null` for at once (final). |
| `validTo` | `DateTime?` | When it ends, or `null` for never (final). |
| `invalidationSubject` | `String?` | The subject an invalidation of this authorization names: the user, or `null` for a group, whose members the application cannot list. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* The id, subject, level and item, for a log line. |

### TomItemShareRequest

What a user asks for when sharing an item.

#### Constructors

```dart
const TomItemShareRequest({required String item, required TomShareSubjectKind subjectKind, required String subjectId, required String level, DateTime? validFrom, DateTime? validTo, bool? notify, String? idempotencyKey})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `item` | `String` | The item key, `<type>:<id>` (final). |
| `subjectKind` | `TomShareSubjectKind` | Whether `subjectId` is a user or a group (final). |
| `subjectId` | `String` | The user or group (final). |
| `level` | `String` | The level to give (final). |
| `validFrom` | `DateTime?` | When the authorization starts, or `null` for at once (final). |
| `validTo` | `DateTime?` | When it ends, or `null` for never (final). |
| `notify` | `bool?` | Whether the subject is notified of the share; `null` follows the tenant's setting. The notification links to the item through its registration's link (final). |
| `idempotencyKey` | `String?` | Makes a repeated request — a retry after a lost answer — share once (final). |

### TomAccessibleItemsPage

One page of the items of a type a principal reaches.

#### Constructors

```dart
const TomAccessibleItemsPage({required List<String> itemIds, String? nextPage})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `itemIds` | `List<String>` | The application's ids of the items, the part after `<type>:` (final). |
| `nextPage` | `String?` | The token of the next page, or `null` on the last (final). |

### TomSharedItemsPage

One page of the authorizations shared with the signed-in user.

#### Constructors

```dart
const TomSharedItemsPage({required List<TomItemAuthorizationRecord> authorizations, String? nextPage})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `authorizations` | `List<TomItemAuthorizationRecord>` | The authorizations, each naming its item, level and validity (final). |
| `nextPage` | `String?` | The token of the next page, or `null` on the last (final). |

### TomItemAuthority

The operations a Tom application needs from its item-authorization authority —
an `abstract interface class`, implemented by an adapter that speaks the
authority's protocol or by a test fake. A multi-tenant adapter reads the tenant
from `TomTenantContext`.

#### Static Members

| Member | Type | Description |
| --- | --- | --- |
| `maximumItemsPerCheck` | `int` | 100: the most items one `checkItemPermission` call may name. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `registerItem` | `Future<void> registerItem(String itemKey, String ownerId, {String? parentKey, String? label, Uri? link, String? idempotencyKey})` | Registers an item (`<type>:<id>`) owned by `ownerId`, with the parent it inherits from, its name and its link in the application; an item can be shared only once registered. `idempotencyKey` registers a repeated call once; registering a registered item updates it. Application credentials. |
| `removeItem` | `Future<void> removeItem(String itemKey)` | Removes an item with its authorizations, when the application deletes it. Application credentials. |
| `checkItemPermission` | `Future<List<String?>> checkItemPermission(String principalId, List<String> items, {String? actingFor})` | The level `principalId` holds on each of `items`, in request order; `null` for none or an unknown item. With `actingFor`, the levels reached acting for that delegator. Application credentials. |
| `queryAccessibleItems` | `Future<TomAccessibleItemsPage> queryAccessibleItems(String principalId, String itemType, {required String minimumLevel, String? actingFor, String? page})` | One page of the ids of the items of `itemType` that `principalId` reaches at `minimumLevel` or above. Application credentials. |
| `readItemAuthorizationChanges` | `Future<TomItemAuthorizationChangePage> readItemAuthorizationChanges(String? cursor)` | The changes since `cursor`, `null` for the current position; throws `TomItemAuthorizationFeedExpiredException` for a cursor the feed no longer holds. Application credentials. |
| `shareItem` | `Future<TomItemAuthorizationRecord> shareItem(String userToken, TomItemShareRequest request)` | Shares an item as the user `userToken` belongs to. |
| `changeItemAuthorization` | `Future<TomItemAuthorizationRecord> changeItemAuthorization(String userToken, String authorizationId, {String? level, DateTime? validTo})` | Changes an authorization's level or end of validity, as the user. |
| `revokeItemAuthorization` | `Future<void> revokeItemAuthorization(String userToken, String authorizationId)` | Revokes an authorization — or leaves it, when the user is its subject. |
| `listItemsSharedWithMe` | `Future<TomSharedItemsPage> listItemsSharedWithMe(String userToken, {String? itemType, String? page})` | One page of the authorizations shared with the user. |

### TomItemAuthorizationException

A row scope over more items than the client may gather, refused rather than cut
short. Key `error.item_authority.scope_too_large`, with `itemType` and
`maximum`; `clientThrow: false` by default.

- **Extends:** `TomServerException`

#### Constructors

```dart
TomItemAuthorizationException(String key, String defaultUserMessage, {Map<String, Object?>? parameters, bool clientThrow = false})
```

### TomItemAuthorizationClient

Asks the authority about items, caching each answer in
`TomItemAuthorizationCache`, and carries the user's sharing acts to it. A
principal is the subject by its id; a principal that is not signed in holds no
level and the authority is not asked. Answers given while acting for a
delegator are not cached, and an answer during which an invalidation was
applied on this isolate (`TomItemAuthorizationCache.generation`) is returned
but not stored. For the item types in `copiedTypes` it answers checks and
accessible-item lists from a local copy per signed-in user instead — every item
the user reaches with its level, held in memory on each node, loaded at sign-in
by `loadCopy` or on first use, and dropped by the same changes.

#### Constructors

```dart
TomItemAuthorizationClient(TomItemAuthority authority, {int maximumScopeItems = defaultMaximumScopeItems, List<TomItemType> copiedTypes = const []})
```

#### Static Members

| Member | Type | Description |
| --- | --- | --- |
| `defaultMaximumScopeItems` | `int` | 10,000. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `authority` | `TomItemAuthority` | The authority asked (final). |
| `maximumScopeItems` | `int` | The most item ids `accessibleItemIds` gathers — and a local copy holds per item type — before refusing (final). |
| `copiedTypes` | `List<TomItemType>` | The item types answered from a local copy per signed-in user; the others are asked online (final, unmodifiable). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `loadCopy` | `Future<void> loadCopy(TomPrincipal? principal)` | Loads the principal's local copy of every copied type, replacing what is held — one accessible-item query per level of the type; called at sign-in. Nothing for a principal that is not signed in; throws `TomItemAuthorizationException` when a type reaches more than `maximumScopeItems` items. |
| `levelOn` | `Future<String?> levelOn(TomPrincipal? principal, TomItemType type, String itemId, {String? actingFor})` | The level `principal` holds on one item, or `null`. |
| `levelsOn` | `Future<Map<String, String?>> levelsOn(TomPrincipal? principal, TomItemType type, List<String> itemIds, {String? actingFor})` | The level on each item, keyed by id in request order; for a copied type read from the local copy, otherwise cached answers used and the rest asked in calls of at most `maximumItemsPerCheck`; a level the type does not declare is none. |
| `allows` | `Future<bool> allows(TomPrincipal? principal, TomItemType type, String itemId, String level, {String? actingFor})` | Whether the principal holds `level` or a stronger one; `ArgumentError` for an undeclared `level`. |
| `accessibleItemIds` | `Future<List<String>> accessibleItemIds(TomPrincipal? principal, TomItemType type, {required String minimumLevel, String? actingFor})` | The ids of the items of `type` the principal reaches at `minimumLevel` or above, gathered page by page and cached, or read from the local copy for a copied type; throws `TomItemAuthorizationException` past `maximumScopeItems`, `ArgumentError` for an undeclared level. |
| `registerItem` | `Future<void> registerItem(TomItemType type, String itemId, String ownerId, {String? parentKey, String? label, Uri? link, String? idempotencyKey})` | Registers item `itemId` of `type` (`type.keyFor(itemId)`) with the authority — when the application creates it. |
| `removeItem` | `Future<void> removeItem(TomItemType type, String itemId)` | Removes the item from the authority — when the application deletes it — then drops every subject's cached answers on it, the local copies included, on every node. |
| `share` | `Future<TomItemAuthorizationRecord> share(String userToken, TomItemShareRequest request)` | Shares as the user, then drops the subject's answers on the item on every node. |
| `change` | `Future<TomItemAuthorizationRecord> change(String userToken, TomItemAuthorizationRecord authorization, {String? level, DateTime? validTo})` | Changes an authorization as the user, then drops the answers it affects. |
| `revoke` | `Future<void> revoke(String userToken, TomItemAuthorizationRecord authorization)` | Revokes as the user, then drops the answers it affects. |
| `sharedWithMe` | `Future<TomSharedItemsPage> sharedWithMe(String userToken, {String? itemType, String? page})` | One page of what was shared with the user; not cached. |
| `followChanges` | `TomItemAuthorizationFeedFollower followChanges({Duration pollInterval = TomItemAuthorizationFeedFollower.defaultPollInterval, String? tenantId})` | A follower of the authority's change feed. |

### TomItemAuthorityScopeSource

A `TomResourceScopeSource` that asks the authority, through the client, which
items of each of `itemTypes` a principal reaches. Keys are item keys, so the
scoped table's resource-key column holds item keys.

- **Implements:** `TomResourceScopeSource`

#### Constructors

```dart
TomItemAuthorityScopeSource(TomItemAuthorizationClient client, Iterable<TomItemType> itemTypes)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `client` | `TomItemAuthorizationClient` | The client asked (final). |
| `itemTypes` | `List<TomItemType>` | The item types whose items the scoped tables hold (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `install` | `void install()` | Installs the source behind the built-in `resource` scope kind. |
| `readableResourceKeys` | `Future<List<Object?>> readableResourceKeys(TomPrincipal? principal)` | *(override)* Per type, the items at its weakest level granting `read`. |
| `writableResourceKeys` | `Future<List<Object?>> writableResourceKeys(TomPrincipal? principal)` | *(override)* Per type, the items at its weakest level granting `full`; nothing for a type with no such level. |

### TomItemAuthorityConnection

Where a tenant's item authority is and how the application signs in to it.
Equal when every field is.

#### Constructors

```dart
const TomItemAuthorityConnection({required Uri baseUri, required Uri tokenUri, required String clientId, required String clientSecret, String? scope})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `baseUri` | `Uri` | The authority's root; the API's `/api/v1` is appended (final). |
| `tokenUri` | `Uri` | The token endpoint of the application's client-credentials grant (final). |
| `clientId` | `String` | The application's client id (final). |
| `clientSecret` | `String` | The application's client secret (final). |
| `scope` | `String?` | The scopes the application asks for (final). |
| `hashCode` | `int` | *(override)* Over every field. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `operator ==` | `bool operator ==(Object other)` | *(override)* Every field equal. |

### TomHttpItemAuthorityException

`item_authorization.http.no_connection` — a tenant `connectionFor` answers
`null` for (`tenant`) — and `item_authorization.http.item_key` — an item key
that is not `<type>:<id>` (`item`).

- **Extends:** `TomServerException`

#### Constructors

```dart
TomHttpItemAuthorityException(String key, String defaultUserMessage, {Map<String, Object?>? parameters})
```

### TomHttpItemAuthority

The `TomItemAuthority` over HTTP. Each call reads `TomTenantContext.currentId`
and asks `connectionFor`; the application's calls carry the token of the
tenant's `TomClientCredentialsGrant` (cached per tenant, asked again once after
a `401`), the user's acts the token passed. Refusals are thrown as the kernel's
`TomItemAuthorityApiClient` maps them; `UAM-409-CONFLICT` on
`readItemAuthorizationChanges` is a `TomItemAuthorizationFeedExpiredException`.

- **Implements:** `TomItemAuthority`

#### Constructors

```dart
TomHttpItemAuthority({required TomItemAuthorityConnection? Function(String? tenantId) connectionFor, http.Client? client, Duration maximumRateLimitWait = const Duration(seconds: 10), Future<void> Function(Duration wait)? delay})
TomHttpItemAuthority.single(TomItemAuthorityConnection connection, {http.Client? client, Duration maximumRateLimitWait = const Duration(seconds: 10), Future<void> Function(Duration wait)? delay})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `connectionFor` | `TomItemAuthorityConnection? Function(String? tenantId)` | The connection of a tenant, `null` for none (final). |
| `maximumRateLimitWait` | `Duration` | The longest `retryAfter` a call waits out (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `registerItem` | `Future<void> registerItem(String itemKey, String ownerId, {String? parentKey, String? label, Uri? link, String? idempotencyKey})` | *(override)* `registerItem` with `itemType`, `externalId`, `ownerId` and the parent's id as `parentExternalId`. |
| `removeItem` | `Future<void> removeItem(String itemKey)` | *(override)* `removeItem` with `itemType` and `externalId`. |
| `checkItemPermission` | `Future<List<String?>> checkItemPermission(String principalId, List<String> items, {String? actingFor})` | *(override)* The levels, in request order. |
| `queryAccessibleItems` | `Future<TomAccessibleItemsPage> queryAccessibleItems(String principalId, String itemType, {required String minimumLevel, String? actingFor, String? page})` | *(override)* The page's `items` and `nextPage`. |
| `readItemAuthorizationChanges` | `Future<TomItemAuthorizationChangePage> readItemAuthorizationChanges(String? cursor)` | *(override)* The changes after `cursor`; `UAM-409-CONFLICT` is the feed-expired exception. |
| `shareItem` | `Future<TomItemAuthorizationRecord> shareItem(String userToken, TomItemShareRequest request)` | *(override)* With the user's token. |
| `changeItemAuthorization` | `Future<TomItemAuthorizationRecord> changeItemAuthorization(String userToken, String authorizationId, {String? level, DateTime? validTo})` | *(override)* With the user's token. |
| `revokeItemAuthorization` | `Future<void> revokeItemAuthorization(String userToken, String authorizationId)` | *(override)* With the user's token. |
| `listItemsSharedWithMe` | `Future<TomSharedItemsPage> listItemsSharedWithMe(String userToken, {String? itemType, String? page})` | *(override)* With the user's token. |

## Enums

### TomShareSubjectKind

Whom an item is shared with.

| Value | Meaning |
| --- | --- |
| `user` | One user. |
| `group` | A group; every member reaches the item. |

## Global Functions and Constants

None.
