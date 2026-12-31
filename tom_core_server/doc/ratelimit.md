# Rate Limiting Module

Request rate limiting for a Tom server: at most so many requests per window,
counted per signed-in user, per API key, per client address, per tenant, per
calling client, per account or per target address — or several of them at
once — selected by path, by named operation, by operation class and by the
state a call runs in, and answered with `429 Too Many Requests` and a
`Retry-After` once a caller is over, or in an operation contract's error arm. The module
says which requests a rule counts, where the counts live — in this process, or
in a table every node shares — and what a refused and an admitted response
carry. Before any of that, it decides whether an address is served at all: deny
and allow lists of address ranges, and escalating blocks of the addresses that
exceed a limit.

**Nothing is limited until a deployment says so.** A framework cannot know an
application's traffic, so no rule ships enabled: a server without a `rateLimits`
configuration key and without an installed `TomRateLimits` counts nothing and
adds no header. [Starting Values](#starting-values) gives numbers that suit a
typical API.

API keys — the credential the `apiKey` scope counts by — belong to the
authentication module: see
[Service Accounts and API Keys](authentication.md#service-accounts-and-api-keys).

## Table of Contents

- [Overview](#overview)
- [Configuration](#configuration)
  - [Rules in code](#rules-in-code)
- [Scopes](#scopes)
  - [Keyed rules](#keyed-rules)
- [Operations and Classes](#operations-and-classes)
  - [The class registry](#the-class-registry)
  - [The operation registry and the call state](#the-operation-registry-and-the-call-state)
  - [Counting inside an operation](#counting-inside-an-operation)
  - [A refused operation](#a-refused-operation)
- [How a Request Is Counted](#how-a-request-is-counted)
  - [The sliding-window counter](#the-sliding-window-counter)
  - [Counted before it is checked](#counted-before-it-is-checked)
  - [Several rules](#several-rules)
- [Where the Count Lives](#where-the-count-lives)
  - [Per node](#per-node)
  - [Shared across the cluster](#shared-across-the-cluster)
- [The Client Address](#the-client-address)
- [Address Filters and Blocks](#address-filters-and-blocks)
  - [Address ranges](#address-ranges)
  - [The filters](#the-filters)
  - [Escalating blocks](#escalating-blocks)
  - [Where blocks live](#where-blocks-live)
  - [Listing and lifting blocks](#listing-and-lifting-blocks)
- [Responses](#responses)
- [Where It Sits in the Pipeline](#where-it-sits-in-the-pipeline)
- [When the Store Fails](#when-the-store-fails)
- [Starting Values](#starting-values)
- [Failure Keys](#failure-keys)
- [Not Yet Implemented](#not-yet-implemented)
- [Verification](#verification)
- [Core Components](#core-components)
- [Dependencies](#dependencies)

---

## Overview

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomRateLimits` | class | The configured rules, the limiter that counts for them and the trusted proxies; installed once per process |
| `TomRateLimitRule` | class | One limit: at most `limit` requests per `window` per key of its scopes, on some paths, named operations, classes or call states only, failing open or closed |
| `TomRateLimitScope` | enum | `principal`, `apiKey`, `address`, `key`, `tenant`, `client`, `account` or `target` — what a rule counts requests by |
| `TomRateLimitClass` | class | One class of the class registry: its scope, limit and window; a class without a limit counts nothing |
| `TomRateLimitOperation` · `TomRateLimitOperations` | class / class | The operation registry: the class each named operation counts in, per call state where it differs, and the keys read from its arguments |
| `TomRateLimitCallState` | enum | `anonymous`, `pendingSignIn` or `session` — the state a call runs in |
| `TomRateLimitCall` | class | One call being counted: operation, class, state, keys and request |
| `TomRateLimitRefusal` | class | A call a rule refused: the rule, its decision, and whether the store could not count |
| `TomRateLimitedException` | class | What `TomRateLimits.enforce` throws for a refused call: `rate_limit.exceeded` with `retryAfter` |
| `TomRateLimitOperationRefusal` | typedef | How a refused operation of a registry contract is answered: its error arm instead of the `429` |
| `TomRateLimitDecision` | class | The outcome of counting one request against one rule: allowed, remaining, reset, retry-after |
| `TomRateLimiter` | abstract class | Counts one request for a key under a rule and decides it |
| `TomMemoryRateLimiter` | class | The default limiter: sliding-window counters in this process |
| `TomSqlRateLimiter` | class | The shared limiter: sliding-window counters in a table every node writes |
| `TomRateLimitRow` | class | One counter row, as `TomSqlRateLimiter` reads it back; reflected (`@tomReflector`) |
| `TomClientAddress` | abstract final class | The address a request came from — the socket peer, or `X-Forwarded-For` behind a trusted proxy. Statics only |
| `TomCidrRange` | final class | An address range in CIDR notation, IPv4 or IPv6, for the filters and the trusted proxies |
| `TomAddressFilters` | final class | The deny and allow lists checked before anything else |
| `TomAddressRefusal` · `TomAddressRefusalReason` | enums | How an address refusal is answered (`close`, `forbidden`), and why it was made (`denied`, `notAllowed`, `blocked`) |
| `TomAddressBlocks` | class | Escalating blocks of the addresses that exceed an `address` rule: `block`, `blockedUntil`, `list`, `lift`, `expire` |
| `TomAddressBlockPolicy` | final class | How long blocks last: 24 hours, 48 hours, a week, then twice the one before |
| `TomAddressBlock` | final class | One address's block record |
| `TomAddressBlockStore` · `TomMemoryAddressBlockStore` · `TomSqlAddressBlockStore` | abstract class / class / class | Where blocks are kept: this process, or the shared `tom_rate_limit_block` table |
| `TomAddressBlockRow` | class | One block row, as `TomSqlAddressBlockStore` reads it back; reflected (`@tomReflector`) |
| `TomAddressRangeException` | class | A range or address setting that cannot be used (`rate_limit.address.*`, `rate_limit.blocks.*`) |
| `tomAddressGuardMiddleware` | function | The outermost middleware of `TomServer`: refuses a denied or blocked address before anything else |
| `tomAddressInRanges` | function | Whether an address lies in any of a list of ranges |
| `addressBlockTable` · `defaultAddressBlockTable` | function / const String | The `tom_rate_limit_block` declaration and its default name |
| `tomRateLimitBlocksMetric` · `tomRateLimitBlockLiftsMetric` · `tomRateLimitAddressRefusalsMetric` | const Strings | The counters of blocks taken, blocks lifted and requests refused by their address |
| `TomRateLimitException` | class | A rate-limit configuration that cannot be used, and the refusal a `429` carries |
| `tomRateLimitMiddleware` | function | The rate-limiting middleware `TomServer` installs inside the authentication middleware |
| `rateLimitTable` | function | The `tom_rate_limit` declaration, from which the limiter's DDL derives |
| `defaultRateLimitTable` | const String | `'tom_rate_limit'` — the counter table's default name |
| `tomRateLimitRefusalsMetric` | const String | `'tom_rate_limit_refusals'` — the counter of refused requests, by rule and tenant |
| `tomRateLimitStoreFailuresMetric` | const String | `'tom_rate_limit_store_failures'` — the counter of counts the store could not take, by rule and outcome |
| `tomNoTenantLabel` | const String | `'none'` — the `tenant` label outside any tenant |

The module is seven files: `rate_limit.dart` holds the rules, the decision
arithmetic, the in-process limiter, the client address, the installed limits and
the rate-limiting middleware; `rate_limit_operations.dart` the class and
operation registries, the call, its state and its refusal;
`sql_rate_limiter.dart` holds the shared limiter
and its table; `address_ranges.dart` the ranges and the filters;
`address_blocks.dart` the blocks, their policy and settings, the in-process
store and the address metrics; `sql_address_block_store.dart` the shared block
store and its table; and `address_guard.dart` the address guard.

## Configuration

`TomRateLimits.fromConfiguration()` reads the `rateLimits` key
(`TomRateLimits.configurationKey`) of the server configuration, and
`TomServer.start` installs what it reads — when the key is present and no
limits were installed before it:

```yaml
rateLimits:
  limiter: memory              # memory (the default) or sql
  datasource: main             # with limiter: sql — a registered data source
  trustedProxies: [10.0.0.0/8] # whose X-Forwarded-For is believed
  rules:
    - { name: users,     per: principal, limit: 100, windowSeconds: 60 }
    - { name: keys,      per: apiKey,    limit: 600, windowSeconds: 60 }
    - { name: anonymous, per: address,   limit: 60,  windowSeconds: 60 }
    - name: login
      per: address
      limit: 10
      windowSeconds: 60
      paths: [/auth/]
      anonymousOnly: true
    - name: pairing            # refuses without blocking the address
      per: address
      limit: 20
      windowSeconds: 3600
      paths: [/v1/pair/]
      blocks: false
    - name: puts               # per value of a header
      per: key
      header: x-instance-token
      limit: 600
      windowSeconds: 3600
    - name: codes-per-target   # an operation's counter, per delivery address
      per: target
      operations: [sendSecondFactorCode]
      limit: 5
      windowSeconds: 3600
    - name: lookups            # one operation, only before sign-in
      per: [address]
      operations: [lookupTenant]
      states: [anonymous]
      anonymousOnly: false
      limit: 20
      windowSeconds: 60
      failOpen: true           # admitted when the store does not answer
  classes:                     # the class registry; a class without a limit counts nothing
    administration: {per: [principal, tenant], limit: 120, windowSeconds: 60, failOpen: true}
    authorization:  {per: [client, tenant],    limit: 600, windowSeconds: 60, failOpen: true}
    task:           {per: tenant,              limit: 10,  windowSeconds: 60}
    public:         {per: address,             limit: 20,  windowSeconds: 60}
    authentication: {per: [account, address],  limit: 10,  windowSeconds: 60}
    test-support:   {}
    local:          {}
  operations:                  # the class each named operation counts in
    signIn: authentication
    listUsers: administration
    confirmSecurityRecipient: public
    enrolSecondFactor: {class: administration, pendingSignIn: authentication}
  addressFilters:              # optional
    deny: [203.0.113.0/24]
    allow: []                  # when set, only these ranges are served
    response: forbidden        # or close
  blocks:                      # optional
    durationsHours: [24, 48, 168]
    rememberDays: 90
    maximumDays: 365
    response: close            # or forbidden
    store: sql                 # memory or sql; default: the limiter's
    datasource: main           # default: the limiter's
    cacheSeconds: 5
```

| Key | Default | Meaning |
| --- | --- | --- |
| `limiter` | `memory` | `memory` counts in this process; `sql` counts in the `tom_rate_limit` table of `datasource`. |
| `datasource` | — | With `limiter: sql`, the registered data source the counter table lives in. |
| `trustedProxies` | none | The address ranges (CIDR; a bare address is a range of one) whose `X-Forwarded-For` header is read — see [The Client Address](#the-client-address). |
| `rules` | none | The rules, each applied to every request it covers. |
| `rules[].name` | the `per` value | The rule's name: part of every counter key, and named in a refusal. Unique. |
| `rules[].per` | — | The scope: `principal`, `apiKey` (also `api-key` / `api_key`), `address`, `key`, `tenant`, `client`, `account` or `target` — or a list of them, counted together (`[account, address]`). |
| `rules[].limit` | — | The requests admitted per window; a positive whole number. |
| `rules[].windowSeconds` | — | The window, in seconds; a positive whole number. |
| `rules[].paths` | every path | Path prefixes the rule applies to. |
| `rules[].operations` | any | Named operations the rule counts; a rule naming operations or classes is counted once the operation is known, not by the path middleware. |
| `rules[].classes` | any | Operation classes the rule counts. |
| `rules[].states` | every state | Call states the rule counts in: `anonymous`, `pendingSignIn`, `session`. |
| `rules[].failOpen` | `false` | Whether a call is admitted when the store cannot count it; `false` refuses it. See [When the Store Fails](#when-the-store-fails). |
| `rules[].anonymousOnly` | `true` | For an `address` rule: count only requests with no authenticated principal. |
| `rules[].blocks` | `true` for `address`, else `false` | Whether a refusal by the rule also blocks the address (with `blocks` configured). `false` answers `429` and serves the address again once the window allows. |
| `rules[].header` | — | For a `key` rule (required): the request header whose value is the key; a request without it is not counted. |
| `addressFilters.deny` | none | Address ranges refused before anything else. |
| `addressFilters.allow` | none | When set, only addresses in these ranges are served. Deny beats allow. |
| `addressFilters.response` | `forbidden` | `forbidden` answers `403`; `close` closes the connection without an answer. |
| `blocks` | absent: no blocks | Present (even empty), a refusal by a blocking rule (`rules[].blocks`) blocks the address. |
| `blocks.durationsHours` | `[24, 48, 168]` | How long the first, second, third ... block lasts; each further block lasts twice the one before. |
| `blocks.rememberDays` | `90` | How long a block counts towards the next one's length. |
| `blocks.maximumDays` | `365` | The longest a block lasts. |
| `blocks.response` | `close` | How a blocked address's request is answered. |
| `blocks.store` | the `limiter` | `memory` keeps blocks in this process; `sql` in the `tom_rate_limit_block` table of `blocks.datasource`. |
| `blocks.datasource` | `datasource` | With `store: sql`, the registered data source the block table lives in. |
| `blocks.cacheSeconds` | `5` | How long a node believes what the block store answered about an address. |
| `classes` | none | The class registry: per class `per`, `limit`, `windowSeconds`, `failOpen`, `blocks` (default `false`); a class without `limit` counts nothing. Each counted class becomes a rule named after it. |
| `operations` | none | The operation registry: operation → class, or operation → `{class: <class>, <state>: <class>}`. With `classes` set, a class no class declares is refused. |

An absent `rateLimits` key reads as `null` — no limits, filters or blocks — and
`TomServer.start` installs nothing. A present key with no `rules` installs limits
that count nothing; its `addressFilters` still apply.

### Rules in code

The same configuration built in code, installed before the server starts:

```dart
TomRateLimits.install(
  TomRateLimits(
    rules: [
      TomRateLimitRule(
        name: 'users',
        scope: TomRateLimitScope.principal,
        limit: 100,
        window: const Duration(minutes: 1),
      ),
      TomRateLimitRule(
        name: 'anonymous',
        scope: TomRateLimitScope.address,
        limit: 60,
        window: const Duration(minutes: 1),
      ),
    ],
    limiter: TomSqlRateLimiter(datasource),   // omit for the in-process default
    trustedProxies: [TomCidrRange.parse('10.0.0.0/8')],
    addressFilters: TomAddressFilters(
      deny: [TomCidrRange.parse('203.0.113.0/24')],
    ),
    blocks: TomAddressBlocks(store: TomSqlAddressBlockStore(datasource)),
  ),
);
```

`TomRateLimits.install` replaces any installed limits and `TomRateLimits.reset`
removes them; `TomRateLimits.current` is the installed set, or `null`.

## Scopes

Each rule keys a request by what its scope names, and a request the scope does
not name is not counted by that rule:

| Scope | Counts | Key | Not counted |
| --- | --- | --- | --- |
| `principal` | requests by a signed-in user — a bearer token whose principal is authenticated | `<rule>\|<tenant>/<username>`, or `<rule>\|<username>` outside tenancy | anonymous requests, and requests authenticated by an API key |
| `apiKey` | requests a service account's API key authenticated | `<rule>\|<keyId>` | every request not authenticated by a key |
| `address` | requests by client address | `<rule>\|<address>` | with `anonymousOnly` (the default), requests with an authenticated principal; and requests whose address cannot be told |
| `key` | requests by a part of the request the application names: `keyOf(request)` in code, a header in configuration | `<rule>\|k:<SHA-256 of the key, hex>` | requests `keyOf` answers null for (no such header) |
| `tenant` | calls by the tenant they run in — the tenant context, else the principal's | `<rule>\|t:<tenant>` | calls outside any tenant |
| `client` | calls by the calling client — the token's `client_id` (or `azp`) claim, else the principal's application | `<rule>\|c:<client>` | calls without one |
| `account` | calls by the account they name — the username a sign-in enters, read by the operation ([The operation registry](#the-operation-registry-and-the-call-state)) — else the signed-in principal's | `<rule>\|a:<SHA-256 of the account in lower case>` | an unauthenticated call that names none |
| `target` | calls by the address they aim at — the SMS number or e-mail address a code or a confirmation goes to — as the operation or its counter supplies it | `<rule>\|g:<SHA-256 of the address, trimmed, in lower case>` | calls that name none |

A rule may count by several scopes at once — `per: [account, address]` counts
each account from each address, `per: [principal, tenant]` each user in each
tenant — its key the parts joined; a call missing any part is not counted by
it. Every scope's value can also be supplied by the caller
(`TomRateLimitCall.keys`), and a supplied value wins over what the zone holds.

The `principal` scope keys by tenant and username, so two tenants' `alice` are
two callers. A service account's requests count against `apiKey` rules only:
each key has its own budget, so an integration that holds two keys for two jobs
is limited per job.

`anonymousOnly` exists for the office behind one address. Before its people sign
in they share the address rule; once they sign in each is counted by the
`principal` rule instead. Set `anonymousOnly: false` for an address rule that
caps an address whoever is signed in.

### Keyed rules

A `key` rule counts by whatever the application names — an instance token in a
header, a mailbox recipient in the path, a session id — so a limit per token or
per recipient is a rule like the others, counted by the same limiter:

```dart
TomRateLimitRule(
  name: 'recipient',
  scope: TomRateLimitScope.key,
  limit: 30,
  window: const Duration(hours: 1),
  pathPrefixes: const ['/v1/mailbox/'],
  keyOf: (request) {
    final segments = request.url.pathSegments; // v1/mailbox/<recipient>
    return segments.length == 3 ? segments[2] : null;
  },
)
```

`TomRateLimitRule.headerKey('x-instance-token')` is the `keyOf` the
configuration's `header:` builds. A request `keyOf` answers null for is not
counted by the rule. The key enters a counter only as its SHA-256: a token is
never written to the shared limiter's table, and every key has the same length
(the bucket column holds 191 characters, so a rule name stays under 120).
A key rule does not block an address unless it says `blocks: true`.

## Operations and Classes

A path rule is counted by the middleware before the request is routed, and
knows a path and nothing else. A rule that names `operations` or `classes` is
counted once the operation is known: by the endpoint pipeline after the
operation's arguments are bound, before its transaction starts — and by
application code (`TomRateLimits.enforce`) for what an operation does inside.
The two kinds never count one request twice: the middleware skips operation
rules, and `checkCall` skips path rules. An operation's name is its contract
id (`TomApiEndpoint.id`), or its handler method's name.

### The class registry

`classes:` (or `TomRateLimits(classes: [...])`) declares every class an
operation may count in, each with its scope, limit and window
(`TomRateLimitClass`). A counted class becomes a rule named after it that
selects its class; a class without a limit — Tom UAM's `test-support` and
`local` — counts nothing. Tom UAM's registry, as an installation configures it:

| Class | Counted per | Limit | Fails |
| --- | --- | --- | --- |
| `administration` | principal and tenant | 120 a minute | open |
| `authorization` | client and tenant | 600 a minute | open |
| `task` | tenant | 10 a minute | closed |
| `public` | address | 20 a minute | closed |
| `authentication` | account and address | 10 a minute | closed |
| `test-support` | not counted | — | — |
| `local` | not counted | — | — |

A class's refusal does not block the address unless it says `blocks: true`.

### The operation registry and the call state

`operations:` (or `TomRateLimitOperations`) names each operation's class.
Where the class depends on the state the call runs in, the class per state:

```dart
TomRateLimitOperation(
  'enrolSecondFactor',
  rateLimitClass: 'administration',
  classByState: {TomRateLimitCallState.pendingSignIn: 'authentication'},
  keysOf: (arguments) => {
    TomRateLimitScope.account: (arguments.first as EnrolRequest).username,
  },
)
```

`TomRateLimitCallState.current()` reads the state from the zone:
`pendingSignIn` while the request's token owes a second factor
(`requires2FA`) — before any session opens — `session` for an authenticated
principal, `anonymous` otherwise. `enrolSecondFactor` therefore counts in
`authentication`, per account and address, during a sign-in, and in
`administration`, per principal and tenant, from a session. A rule's `states`
restricts it to calls in those states.

`keysOf` reads, from the bound arguments, what an unauthenticated call is
counted by: the account a sign-in names, the address a code goes to. An
operation registered in code may carry it; one named in configuration only
gets its class.

### Counting inside an operation

What an operation does inside is counted the same way, as a call of a counter
name the rules select, with the keys the operation knows:

```dart
await TomRateLimits.current?.enforce(
  'sendSecondFactorCode',
  keys: {TomRateLimitScope.target: phoneNumber},
);
```

`enforce` throws `TomRateLimitedException` (`rate_limit.exceeded`,
`retryAfter`) when a rule refuses. Rules such as `codes-per-target` (`per:
target`) and `codes-per-tenant` (`per: tenant`) on `sendSecondFactorCode`
count the codes sent per delivery address and per tenant; the same holds for
the tenant-discovery e-mails per entered address and the confirmations to a
security-event recipient per address and tenant. `checkCall` and `callOf` are
the parts `enforce` is built of.

### A refused operation

A refused operation of a registry contract is answered by
`TomRateLimits.operationRefusal` when one is installed — the contract's error
arm, in the status every application error of the contract uses. Tom UAM
answers `UAM-429-RATE-LIMITED` with `error.retryAfter`, a `Retry-After` header
and a `2xx` status:

```dart
TomRateLimits(
  classes: classes,
  operations: operations,
  operationRefusal: (refusal, request) => Response.ok(
    jsonEncode({
      'error': {
        'code': 'UAM-429-RATE-LIMITED',
        'retryAfter': refusal.decision.retryAfterSeconds,
      },
    }),
    headers: {
      'content-type': 'application/json',
      'Retry-After': '${refusal.decision.retryAfterSeconds}',
    },
  ),
)
```

Without one, and always on a protocol binding and on an endpoint of a
standard protocol that has no registry contract (SCIM 2.0), the refusal is the
`429` of [Responses](#responses).

## How a Request Is Counted

### The sliding-window counter

Each key's count is a **sliding-window counter**: the count of the current
fixed window plus the previous window's count, weighted by how much of the
previous window still overlaps a window ending now. Twenty seconds into a
one-minute window, the previous minute counts at two thirds. The counter holds
two numbers per key rather than a log of every request, and it is exact when the
traffic is even across a window; a burst at a window boundary is smoothed rather
than admitted twice, which is the failure of a plain fixed window.

`TomRateLimitDecision.slidingWindow` is the one place the arithmetic lives, so
the in-process and the shared limiter cannot disagree about what a count means.
It answers:

- **allowed** when the estimate — `previous × weight + current`, this request
  included — is within the limit, with `remaining` the whole requests the window
  still admits;
- otherwise **refused**, with `retryAfter` the wait until a next request would
  be admitted: within this window when only the previous window's weight is in
  the way, otherwise into the next window, where this window becomes the
  weighted previous one. `retryAfterSeconds` rounds it up to at least one
  second, the value of `Retry-After`.

`reset` is the time until the current fixed window ends.

### Counted before it is checked

A request is counted **before** it is decided, refused or not. That is what
keeps the shared limiter atomic across nodes — one `INSERT … ON DUPLICATE KEY
UPDATE` both counts and reads the count — and it has a consequence a caller
sees: a client that keeps retrying before its `Retry-After` extends its own
wait. That is the behaviour a limit exists to produce.

### Several rules

`TomRateLimits.check` walks the rules in order. A rule that does not apply to
the path, or whose scope does not name the request, is skipped. Every other rule
counts the request; the first one that refuses it decides — later rules are not
counted — and when none refuses, the decision with the fewest requests remaining
is the one the response describes.

## Where the Count Lives

### Per node

`TomMemoryRateLimiter`, the default, counts in this process. On a cluster of N
nodes behind a load balancer a caller is counted by whichever node serves each
request, so it gets up to N times the configured limit. For many deployments
that is acceptable — a limit is a guard against a runaway client, not a quota —
and it costs nothing: no database call per request. Counters whose two windows
have both passed are pruned as the limiter is written.

### Shared across the cluster

`TomSqlRateLimiter` counts in the `tom_rate_limit` table of a data source every
node shares, so a limit is one limit across the cluster:

| Column | Type | Meaning |
| --- | --- | --- |
| `bucket` | `VARCHAR(191)` | The counter key, naming the rule |
| `rule` | `VARCHAR(64)` | The rule's name, for the sweep |
| `window_index` | `BIGINT` | The fixed window, in the rule's own window length |
| `hits` | `INT` | The requests counted in it |

The primary key is `(bucket, window_index)`, with a second key on
`(rule, window_index)`. A request is counted with one statement, the data
source dialect's `incrementCounter` — on MariaDB
`INSERT … VALUES (…, LAST_INSERT_ID(1)) ON DUPLICATE KEY UPDATE hits = LAST_INSERT_ID(hits + 1)`,
on PostgreSQL
`INSERT … ON CONFLICT (bucket, window_index) DO UPDATE SET hits = <table>.hits + 1 RETURNING hits`
— atomic on the server, which hands back
*this* request's place in the count as the statement's generated id. Reading the count
with a second statement would be wrong under concurrency: every request of a
burst would see the burst's final total and nearly all of it would be refused.
The previous window's count is read beside it, and the decision follows the same
arithmetic as the in-process limiter.

Rows two windows old are deleted by an occasional sweep, per rule — a window
index is measured in its own rule's window length, so one cut-off for every rule
would delete a long rule's live rows. A failed sweep is logged and leaves rows
that are merely unread.

The cost is two statements per counted request against a shared database: the
price of one global number. The limiter creates its table on first use unless
`createSchema` is `false`; `rateLimitTable(table)` is the declaration a
deployment's own migration can render.

```dart
final limiter = TomSqlRateLimiter(
  TomDataSourceInfo.getDataSourceInfo('main')!.datasource,
);
```

The table is a system table: the limiter keeps it in the system data source
whichever pool it was built over. Its keys already name the tenant where the
scope does.

## The Client Address

`TomClientAddress.of(request, trustedProxies:)` is the address an `address`
rule counts by, and the one the filters and blocks judge: the socket's peer, as
shelf's adapter records it under `TomClientAddress.connectionInfoKey`.

Behind a reverse proxy or a load balancer every request's peer is the proxy, so
the client is in `X-Forwarded-For`. The header is read **only when the peer lies
in one of the `trustedProxies` ranges**, and then from the right: each trusted
proxy appends the address it received from, so the first address from the right
that lies in no trusted range is the client. A load balancer whose nodes come
and go is trusted by its subnet (`10.0.0.0/24`) rather than by each address. The header is never believed from an
untrusted peer — anyone can send one, and a limit keyed by a header the caller
writes is no limit. A request whose address cannot be told — no connection
information — is not counted by an address rule.

| Peer | `X-Forwarded-For` | Address |
| --- | --- | --- |
| `203.0.113.9`, not trusted | anything | `203.0.113.9` |
| `10.0.0.2`, trusted | `198.51.100.4` | `198.51.100.4` |
| `10.0.0.2`, trusted | `1.2.3.4, 198.51.100.4` | `198.51.100.4` — the leftmost entry is whatever the client wrote |
| `10.0.0.2`, trusted | `198.51.100.4, 10.0.0.3`, with `10.0.0.3` trusted | `198.51.100.4` |
| `10.0.0.2`, trusted | none | `10.0.0.2` |

The request-id policy trusts its proxies the same way: `requestIds.trustedProxies`
is a list of ranges too — see [server.md](server.md).

## Address Filters and Blocks

`tomAddressGuardMiddleware` is the **outermost** layer of a `TomServer`'s
pipeline. It judges the client address before the request is drained,
measured, logged or authenticated, so a refused request costs the server as
little as it can — the protection a public server needs against a flood. It is a
no-op while the installed limits have neither `addressFilters` nor `blocks`.

### Address ranges

`TomCidrRange.parse` reads an address range in CIDR notation, IPv4 or IPv6:
`10.0.0.0/8`, `2001:db8::/32`, `198.51.100.7/32`, or a bare address — the range
of that one address. A prefix length need not fall on a byte boundary
(`10.0.0.8/29` is eight addresses), `/0` is every address of its family, and an
IPv4 address mapped into IPv6 (`::ffff:192.0.2.1`, how a dual-stack socket
reports an IPv4 peer) lies in the IPv4 ranges its IPv4 address lies in. Text that
is no range is refused with `rate_limit.address.invalid_range` when the
configuration is read, so a mistyped range stops the start.

### The filters

`TomAddressFilters` holds a `deny` list and an `allow` list:

- an address in a `deny` range is refused (reason `denied`);
- when `allow` is not empty, an address in no `allow` range is refused
  (`notAllowed`) — an address that cannot be told or parsed included, since an
  allow list admits only what it can place;
- **deny beats allow**: an address in both is refused, so an allow list of a
  whole network can carry exceptions.

A refusal is answered as `response` says: `forbidden` (the default) answers
`403` with the error envelope of `rate_limit.address.refused` (`clientThrow:
true`), naming neither the list nor the range; `close` takes the connection over
and closes it without a byte, so nothing tells the caller a server is there. A
request that cannot be taken over — one not served from a socket — is answered
`403` instead.

### Escalating blocks

With `blocks` configured, a request a blocking rule refuses blocks its
address. Every `address` rule blocks unless it says `blocks: false`; a rule of
another scope blocks only when it says `blocks: true` — a signed-in user or a
key is limited, not shut out. The refusing request itself is answered `429` as
always; from then on the guard refuses the address before anything else sees
it.

A rule with `blocks: false` is a limit, not a defence: an address that makes
more than its 20 pairing attempts an hour is answered `429` and served again
once the window allows, while the denial-of-service windows beside it (10 a
second, 120 a minute) still block.

| Block | Lasts (defaults) |
| --- | --- |
| 1st | 24 hours |
| 2nd | 48 hours |
| 3rd | 7 days |
| 4th | 14 days |
| each further | twice the one before, at most `maximumDays` (365) |

A block counts towards the next one's length while it is no older than
`rememberDays` (90): an address that stayed quiet longer starts again at the
first. An address blocked already keeps its block — a second refusal in the same
burst does not escalate it. `TomAddressBlockPolicy.durationOf` is the
arithmetic. Each block taken is logged at warn level and counted in
`tom_rate_limit_blocks` by rule.

A blocked address is answered as `blocks.response` says — by default `close`,
the connection closed without an answer. For an `address` rule that should be
able to block, set `anonymousOnly: false`: with the default, a signed-in
caller's requests are not counted by the rule and never block their address.

Addresses are keyed by their canonical text (`TomAddressBlocks.keyOf`):
`2001:0db8:0:0::9` and `2001:db8::9` are one record, and an IPv4 address mapped into
IPv6 is its IPv4 address. Text that is no address is never blocked — an IPv4
octet with a leading zero (`010.1.1.1`) among it, which an octal reader takes for
another address.

### Where blocks live

`TomMemoryAddressBlockStore`, the default, keeps the blocks in this process —
they end with it. `TomSqlAddressBlockStore` keeps them in the
`tom_rate_limit_block` table of a data source every node reads, so **a restart
lifts no block** and a block taken on one node holds on all of them:

| Column | Type | Meaning |
| --- | --- | --- |
| `address` | `VARCHAR(64)` | The address, its canonical text; the primary key |
| `block_count` | `INT` | Which block of the escalation this is |
| `blocked_until` | `DATETIME(6)` | When the block ends |
| `blocked_at` | `DATETIME(6)` | When it began; keyed, for expiry |
| `rule` | `VARCHAR(64)` | The rule exceeded; `NULL` for an operator's block |

A node believes what the store answered about an address for `cacheSeconds`
(5 by default), so the guard costs no database read per request from an address
it has just judged; a block taken or lifted on another node reaches it within
that time. At most `TomAddressBlocks.cacheLimit` (10,000) addresses are
remembered; past it the memory starts again, so a flood of addresses cannot grow
it. The store creates its table on first use unless `createSchema` is `false`;
`example/ratelimit/migrations/system/main/tomcore/[2]-create_tom_rate_limit_block.sql`
is the reference migration, in PostgreSQL's and SQLite's form beside it.

Records that no longer hold and no longer count towards a next block are removed
by `TomAddressBlocks.expire`, which every hundredth block also runs. A block
store that cannot be read lets the request through with a warning — a database
outage must not take every caller down with it — and one that cannot be written
leaves the `429` as it is and logs the failure.

### Listing and lifting blocks

An operator reads and lifts blocks through the installed limits:

```dart
final blocks = TomRateLimits.current!.blocks!;
for (final block in await blocks.list(activeOnly: true)) {
  print('${block.address}: block ${block.count} until ${block.until}');
}
await blocks.lift('198.51.100.9');     // served again; its next block is the first
await blocks.block('203.0.113.66');    // an operator's block: rule null
```

`lift` answers whether a block was in force and counts it in
`tom_rate_limit_block_lifts`; it removes the record, so the address's next block
starts the escalation again.

## Responses

A refused request is answered by the middleware, before any handler runs:

```http
HTTP/1.1 429 Too Many Requests
Retry-After: 12
RateLimit-Limit: 60
RateLimit-Remaining: 0
RateLimit-Reset: 12

{"errorType": "TomRateLimitException", "errorKey": "rate_limit.exceeded", "clientThrow": true, ...}
```

The body is the framework error envelope (`tomErrorEnvelope`) of a
`TomRateLimitException` keyed `rate_limit.exceeded`, with `clientThrow: true` —
or, for a request whose `Accept` names `application/problem+json`, the same
fields as an RFC 9457 problem document (`"type":
"urn:tom:error:rate_limit.exceeded", "title": "Too Many Requests", "status":
429`) declared `application/problem+json`; `tomErrorResponse` picks the format.
Neither body names the rule, so a caller learns when to come back and
not which limit it met; the server's log names the rule. `Retry-After` is whole
seconds and at least one.

An admitted request's response carries the `RateLimit-Limit`,
`RateLimit-Remaining` and `RateLimit-Reset` headers of the tightest rule that
counted it (`TomRateLimits.headersOf`), so a well-behaved client can slow down
before it is refused. A request no rule counted carries none.

## Where It Sits in the Pipeline

`TomServer.start` installs two middlewares. `tomAddressGuardMiddleware()` is the
outermost layer, before the shutdown gate, the metrics, the access log and
authentication — see [Address Filters and Blocks](#address-filters-and-blocks).
`tomRateLimitMiddleware()` sits directly **inside the
authentication middleware**, where the request's principal and the API key it
authenticated with are in the zone — a limit keyed per user or per key has
nothing to key by before authentication. See
[server.md](server.md#the-pipeline).

The middleware is a no-op while no limits are installed, and for an `OPTIONS`
request: a CORS preflight is the browser's question rather than the caller's
request, and counting it would halve every browser client's budget. A request
the authentication middleware answers itself — a tenancy refusal — never reaches
it and is not counted.

A refusal is logged at info level with the rule's name and the path, never with
the caller's credential, and counted in the `tom_rate_limit_refusals` counter
(`tomRateLimitRefusalsMetric`) labelled with the rule's name and the request's
tenant — `none` (`tomNoTenantLabel`) outside any. The counter is not labelled by
caller: a user, a key or an address is an unbounded dimension, and the log line
is where an operator finds who was refused. The guard counts the requests it
refuses in `tom_rate_limit_address_refusals` (`tomRateLimitAddressRefusalsMetric`)
labelled with the `reason` — `denied`, `notAllowed` or `blocked` — and the
blocks in `tom_rate_limit_blocks` (by rule) and `tom_rate_limit_block_lifts`;
it does not log each refusal, since a flood would flood the log too. See
[metrics.md](metrics.md#caches-and-rate-limits).

## When the Store Fails

A limiter that cannot count — the shared table unreachable — is answered per
rule. A rule with `failOpen: true` admits the call uncounted; every other rule
(the default) refuses it, with a `Retry-After` of the rule's window, at most a
minute. Each such count is logged as a warning and counted in
`tom_rate_limit_store_failures` (`tomRateLimitStoreFailuresMetric`), labelled
with the rule and the `outcome` — `admitted` or `refused`. With Tom UAM's
registry an outage refuses `authentication` and admits `administration`.

## Starting Values

No rule is enabled by default. For a typical API, start with:

| Rule | Scope | Limit | Why |
| --- | --- | --- | --- |
| signed-in users | `principal` | 100 per minute | A person working through a UI rarely exceeds one request a second sustained; a script under a user's token does, and should be a service account instead. |
| service accounts | `apiKey` | 600 per minute | An integration batches; ten a second is room for a nightly import without letting one runaway job starve the server. |
| anonymous callers | `address` | 60 per minute | The login, public pages and a provider's redirect. Low, because anonymous traffic is where scraping and credential stuffing come from, and anonymousOnly lifts the office behind one address off it once its people sign in. |

Tighten a path that is expensive or sensitive with its own rule and `paths`.
Raise a number when the `RateLimit-Remaining` header of legitimate traffic
approaches zero, not before.

The login's own protections are separate and stay in force whatever is
configured here: the second-factor attempt counter and the pace of delivered
codes belong to the authentication module — see
[authentication.md](authentication.md#the-attempt-counter-and-what-makes-it-a-bound).

## Failure Keys

| Key | Raised by | Meaning |
| --- | --- | --- |
| `rate_limit.exceeded` | the middleware, the endpoint pipeline, `TomRateLimits.enforce` | A request over a limit; the body of the `429` (`clientThrow: true`), or the `TomRateLimitedException` `enforce` throws, with `retryAfter`. |
| `rate_limit.config.not_a_map` | `TomRateLimits.fromConfiguration` | `rateLimits` is not a map. |
| `rate_limit.config.invalid_rule` | `TomRateLimitRule`, `fromConfiguration` | A rule that is not a map, has a `limit` or `windowSeconds` that is not a whole number, or a limit or window that is not positive. |
| `rate_limit.config.duplicate_rule` | `TomRateLimits` | Two rules with one name — a name keys the counters. |
| `rate_limit.config.unknown_scope` | `TomRateLimitScope.parse` | A `per` naming no scope. |
| `rate_limit.config.unknown_state` | `TomRateLimitCallState.parse` | A state other than `anonymous`, `pendingSignIn` or `session`. |
| `rate_limit.config.invalid_class` | `TomRateLimitClass` | The class registry not a map, a number that is not a whole number, or a class with a limit and no scope or window. |
| `rate_limit.config.invalid_operations` | `TomRateLimitOperations.fromSettings` | The operation registry not a map. |
| `rate_limit.config.unknown_class` | `TomRateLimits` | An operation counting in a class the class registry does not declare. |
| `rate_limit.config.unknown_limiter` | `fromConfiguration` | A `limiter` other than `memory` or `sql`. |
| `rate_limit.config.missing_datasource` | `fromConfiguration` | `limiter: sql`, or `blocks.store: sql`, without a registered `datasource`. |
| `rate_limit.address.refused` | `tomAddressGuardMiddleware` | A request refused by its address; the body of the `403` (`clientThrow: true`). |
| `rate_limit.address.invalid_range` | `TomCidrRange.parse`, `parseAll` | Text that is no address range, or range settings that are not a list. |
| `rate_limit.address.invalid_filters` | `TomAddressFilters.fromSettings` | `addressFilters` not a map, or an unknown setting. |
| `rate_limit.address.invalid_response` | `TomAddressRefusal.parse` | A `response` other than `close` or `forbidden`. |
| `rate_limit.blocks.invalid_policy` | `TomAddressBlockPolicy` | No positive duration, a duration or maximum that is not positive, or a negative memory. |
| `rate_limit.blocks.invalid_settings` | `TomAddressBlocks.fromSettings` | `blocks` not a map, an unknown setting, a `durationsHours` that is not a non-empty list, a number that is not a whole number of zero or more, or a `store` other than `memory` or `sql`. |
| `rate_limit.blocks.invalid_address` | `TomAddressBlocks.block` | Text that is no address. |

`TomRateLimitException` and `TomAddressRangeException` extend
`TomServerException`. The configuration keys are
raised when the server starts, so a misconfigured limit stops the start rather
than the first request.

## Not Yet Implemented

- **The default limiter counts per node.** On N nodes a caller gets up to N
  times the limit; `TomSqlRateLimiter` is the shared alternative.
  <!-- unpinned: decision — the in-process limiter is the default because it costs no database call per request -->
- **Nothing is limited by default.** Limits are deployment configuration.
  <!-- pinned: test/ratelimit_test.dart › are absent without the key: nothing is limited by default -->
- **By default only `address` rules block.** A principal, an API key or a key
  rule over its limit is answered `429` and not blocked unless the rule says
  `blocks: true`; blocking is the answer to an address, which a caller cannot
  change at will once a deployment trusts no forwarded header. An `address`
  rule that is a limit rather than a defence says `blocks: false`.
  <!-- pinned: test/ratelimit_keyed_rules_test.dart › RK-02: the default: an address rule blocks, a principal, API key or key rule does not -->
- **No quota or billing period.** A rule is a rate over a sliding window of
  seconds to minutes; a monthly allowance per customer is application logic.
  <!-- unpinned: absence — quotas are not rate limits -->

## Verification

`test/ratelimit_test.dart` covers the module without a database: the
sliding-window arithmetic — what remains, the previous window's weight, the wait
into the next window and the wait for the previous window's weight to drop, and a
`Retry-After` of at least one second; `TomMemoryRateLimiter` admitting the limit,
refusing the next and admitting again in time; rules that need a positive limit
and window and a unique name, read from the `rateLimits` key and absent without
it, with an unknown scope or limiter refused by name; `TomClientAddress` reading
the socket peer, ignoring `X-Forwarded-For` from an untrusted peer and reading it
from the right behind trusted proxies; and the middleware — a `429` with
`Retry-After` per address, a path a rule does not cover, a preflight, a limit per
API key apart from the address rule, a refused key counted by its address, no
limits installed, and a principal rule keyed by tenant and name.

`test/ratelimit_operation_classes_test.dart` covers operations and classes:
Tom UAM's seven classes read from configuration, five counted and two counting
nothing; an operation naming an undeclared class refused; sign-in counted per
account and address; counts per tenant and per client; the codes sent per
delivery address and per tenant, the discovery e-mails per entered address and
the recipient confirmations per address and tenant; the two public link
operations sharing the `public` count per address; `enrolSecondFactor` counted
in `authentication` in a pending sign-in and in `administration` in a session;
a rule restricted to a state; a store outage refusing `authentication` and
admitting `administration` with its metric; `failOpen` read per rule and
honoured by the path middleware; class refusals counted per rule and tenant;
and path and operation rules never counting one request twice.
`test/protocol_binding_test.dart` (PB-13) answers a refused contract operation
in its error arm, a `2xx` with `Retry-After`, and its binding with `429`;
`test/scim_test.dart` answers a rule on a SCIM operation with `429`.

`test/ratelimit_address_test.dart` covers the address side without a database:
`TomCidrRange` for IPv4 and IPv6 — a network and its edges, a mask off a byte
boundary, `/0`, `/32`, `/128` and a bare address, an IPv4 address mapped into
IPv6, and text that is no range; the filters — a deny range, allow ranges, deny
beating allow, and their settings; trusted proxies as ranges, IPv4 and IPv6;
the block policy's escalation and maximum; `TomAddressBlocks` — the escalation
sequence, a block in force not escalating, the memory, canonical keys, listing,
lifting and expiry with their metrics, and a node believing its cache; the
`blocks` and `addressFilters` configuration and its refusals; the guard refusing
a denied and a blocked address before an authentication middleware sees it, a
`429` turning into a block that ends, and a closed connection; and a running
`TomServer` whose authentication never sees a refused request, answered `403` or
closed.

`test/ratelimit_api_keys_db_test.dart`, tagged `db`, runs `TomSqlRateLimiter`
against the database the DB suites run against — MariaDB or PostgreSQL: two nodes counting into one limit, concurrent requests each
counted once, and a new window admitting again weighted by the previous one; and
`TomSqlAddressBlockStore` — a block surviving a restart, escalating there and
lifted from another node, and expiry removing the records that no longer
count.
`testkit :test --profile db` (MariaDB) or `testkit :test --profile db-postgres`
(PostgreSQL) starts a database for it.

```bash
dart run example/ratelimit/rate_limit_example.dart
```

`example/ratelimit/rate_limit_example.dart` walks a service account through seven
steps without a database, through the same two middlewares a `TomServer` stacks:
a key scoped to one of its account's roles, the request it authenticates, a limit
per key refusing the fourth request in a minute, the `Retry-After` of the
refusal, anonymous callers counted by address apart from the key, a rotation and
a revocation. Every step checks its own result, and `test/examples_test.dart`
runs it.

## Core Components

- **`TomRateLimits`** — the rules, the limiter and the trusted proxies; reading
  them (`fromConfiguration`, `configurationKey`), their lifecycle (`install`,
  `reset`, `current`), counting a request (`bucketOf`, `check`) and a call
  (`callOf`, `bucketOfCall`, `checkCall`, `enforce`), the rules (`allRules`) and
  the responses (`headersOf`, `tooManyRequests`, `refuseCall`, `countRefusal`).
- **`TomRateLimitClass`**, **`TomRateLimitOperation`**,
  **`TomRateLimitOperations`**, **`TomRateLimitCallState`**,
  **`TomRateLimitCall`**, **`TomRateLimitRefusal`**,
  **`TomRateLimitedException`**, **`TomRateLimitOperationRefusal`** — the class
  and operation registries (`fromSettings`, `toRule`, `classIn`), the call and
  its state (`current`, `parse`) and its refusal.
- **`TomRateLimitRule`** / **`TomRateLimitScope`** — one limit and what it
  counts by; `appliesTo` reads the rule's paths, `appliesToCall` its
  operations, classes and states, `scopesOf` a configured scope list and
  `TomRateLimitScope.parse` a configured scope; `TomRateLimitDecision.unavailable`
  is the refusal of a store that does not answer.
- **`TomRateLimitDecision`** — one counted request's outcome;
  `TomRateLimitDecision.slidingWindow` is the arithmetic, `retryAfterSeconds` the
  header value.
- **`TomRateLimiter`**, **`TomMemoryRateLimiter`**, **`TomSqlRateLimiter`** —
  where the counts live; `TomSqlRateLimiter` over `rateLimitTable` and
  `TomRateLimitRow`.
- **`TomClientAddress`** — the address an `address` rule counts by.
- **`TomCidrRange`**, **`TomAddressFilters`**, **`TomAddressRefusal`**,
  **`TomAddressRefusalReason`** — address ranges (`parse`, `parseAll`,
  `contains`, `containsText`, `tomAddressInRanges`) and the deny and allow
  lists (`fromSettings`, `refusalOf`).
- **`TomAddressBlocks`**, **`TomAddressBlockPolicy`**, **`TomAddressBlock`**,
  **`TomAddressBlockStore`**, **`TomMemoryAddressBlockStore`**,
  **`TomSqlAddressBlockStore`** — the escalating blocks (`block`,
  `blockedUntil`, `list`, `lift`, `expire`, `keyOf`), their policy
  (`durationOf`) and where they live, over `addressBlockTable` and
  `TomAddressBlockRow`.
- **`tomAddressGuardMiddleware`** — the outermost middleware `TomServer`
  installs; counts each refusal in `tomRateLimitAddressRefusalsMetric`, each
  block in `tomRateLimitBlocksMetric` and each lift in
  `tomRateLimitBlockLiftsMetric`.
- **`tomRateLimitMiddleware`** — the middleware `TomServer` installs; counts
  each refusal in `tomRateLimitRefusalsMetric`, labelled with `tomNoTenantLabel`
  outside any tenant.
- **`TomRateLimitException`** and **`TomAddressRangeException`** — every
  refusal this module raises.

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:convert` | dart | `rate_limit.dart` | `utf8`, the bytes of a key rule's key before it is hashed |
| `dart:io` | dart | `address_blocks.dart`, `address_ranges.dart`, `rate_limit.dart` | `HttpConnectionInfo`, the socket peer shelf's adapter records, and `InternetAddress`, which parses an address and its raw bytes |
| `dart:math` | dart | `address_blocks.dart`, `rate_limit.dart` | `max`, for the remaining count, the whole-second headers and a block's place in the policy |
| `dart:typed_data` | dart | `address_ranges.dart` | `Uint8List`, a range's network bytes |
| `crypto` | package | `rate_limit.dart` | `sha256`, which a key rule's key is counted by |
| `shelf` | package | `address_guard.dart`, `rate_limit.dart`, `rate_limit_operations.dart` | `Request`, `Response` and `Middleware` |
| `tom_core_kernel` | package | `address_blocks.dart`, `address_guard.dart`, `rate_limit.dart`, `rate_limit_operations.dart`, `sql_address_block_store.dart`, `sql_rate_limiter.dart` | `getFromCurrentZone`, `TomPrincipal`, `TomClientJwtToken` and `Tom2FAClaims` (the call state and the `client` scope), `TomTenantContext`, `tomLog`, `TomMetrics`, `tomNow` and `tomReflector` |
| [authentication](authentication.md) | module | `rate_limit.dart` | `TomApiKeyIdentity`, the key a request authenticated with |
| [configuration](configuration.md) | module | `rate_limit.dart` | `TomServerConfigResourceProvider`, which `fromConfiguration` reads the `rateLimits` key from |
| [datasources](datasources.md) | module | `rate_limit.dart`, `sql_address_block_store.dart`, `sql_rate_limiter.dart` | `TomDataSourceInfo` (the `datasource` a configured `sql` limiter or block store names), `TomDataSource`, `TomFrameworkTable`, `TomSchemaProvisioning` and `TomLiteralSelect` for the shared tables, and `sqlInstant` / `parseSqlInstant` for the block times |
| [little_things](little_things.md) | module | `address_guard.dart`, `address_ranges.dart`, `rate_limit.dart` | `TomServerException`, the base of `TomRateLimitException` and `TomAddressRangeException`, and `tomErrorResponse`, which answers a `429` or `403` with the envelope or a problem document |
| [object_persistence](object_persistence.md) | module | `sql_address_block_store.dart`, `sql_rate_limiter.dart` | `TomDbTable` and `TomDbColumn`, mapping `TomRateLimitRow` and `TomAddressBlockRow` |
