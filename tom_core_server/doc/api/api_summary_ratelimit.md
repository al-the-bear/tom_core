# Tom Core Server API Reference: Rate Limiting Module

Request rate limiting: rules counting requests per signed-in user, per API key
or per client address over a sliding window, counted in this process or in a
table every node shares, and answered with `429 Too Many Requests` and
`Retry-After`; and, before anything else, the client address: deny and allow
lists of CIDR ranges, trusted proxies as ranges, and escalating blocks of the
addresses that exceed an `address` rule, kept in this process or in a table.

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomRateLimitException](#tomratelimitexception)
  - [TomRateLimitRule](#tomratelimitrule)
  - [TomRateLimitDecision](#tomratelimitdecision)
  - [TomRateLimiter](#tomratelimiter)
  - [TomMemoryRateLimiter](#tommemoryratelimiter)
  - [TomClientAddress](#tomclientaddress)
  - [TomRateLimits](#tomratelimits)
  - [TomSqlRateLimiter](#tomsqlratelimiter)
  - [TomRateLimitRow](#tomratelimitrow)
  - [TomAddressRangeException](#tomaddressrangeexception)
  - [TomCidrRange](#tomcidrrange)
  - [TomAddressFilters](#tomaddressfilters)
  - [TomAddressBlock](#tomaddressblock)
  - [TomAddressBlockStore](#tomaddressblockstore)
  - [TomMemoryAddressBlockStore](#tommemoryaddressblockstore)
  - [TomSqlAddressBlockStore](#tomsqladdressblockstore)
  - [TomAddressBlockRow](#tomaddressblockrow)
  - [TomAddressBlockPolicy](#tomaddressblockpolicy)
  - [TomAddressBlocks](#tomaddressblocks)
- [Enums](#enums)
  - [TomRateLimitScope](#tomratelimitscope)
  - [TomAddressRefusal](#tomaddressrefusal)
  - [TomAddressRefusalReason](#tomaddressrefusalreason)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Source: `lib/src/tomserver/ratelimit/rate_limit.dart`,
`lib/src/tomserver/ratelimit/sql_rate_limiter.dart`,
`lib/src/tomserver/ratelimit/address_ranges.dart`,
`lib/src/tomserver/ratelimit/address_blocks.dart`,
`lib/src/tomserver/ratelimit/sql_address_block_store.dart`,
`lib/src/tomserver/ratelimit/address_guard.dart`.

Nothing is limited until a deployment says so: `TomRateLimits` holds the
configured `TomRateLimitRule`s, the `TomRateLimiter` that counts for them and
the proxies whose `X-Forwarded-For` is believed, and is installed once per
process — by `TomRateLimits.install`, or by `TomServer.start` from the
`rateLimits` configuration key. `tomRateLimitMiddleware`, which `TomServer`
places inside the authentication middleware, counts every request against every
rule that covers it and answers the first refusal with a `429`, counting it in
`tom_rate_limit_refusals` (`tomRateLimitRefusalsMetric`) by rule and tenant.

A rule's `TomRateLimitScope` says what it counts by — the signed-in principal,
the API key (`TomApiKeyIdentity`, from the authentication module) or the client
address (`TomClientAddress`). Each key is a sliding-window counter whose
arithmetic is `TomRateLimitDecision.slidingWindow`, shared by
`TomMemoryRateLimiter` (per process, the default) and `TomSqlRateLimiter` (one
atomic statement per request against the shared `tom_rate_limit` table).
`TomRateLimitException` is every refusal the module raises.

Before authentication, `tomAddressGuardMiddleware` — the outermost layer of a
`TomServer` — refuses a request from an address the installed
`TomAddressFilters` deny or `TomAddressBlocks` hold blocked, answering `403` or
closing the connection (`TomAddressRefusal`) and counting it in
`tom_rate_limit_address_refusals` by `TomAddressRefusalReason`. A refusal by a
blocking rule (every `address` rule unless it says `blocks: false`) blocks the
address: the first block lasts 24 hours, the second
48, the third a week, each further one twice the one before
(`TomAddressBlockPolicy`), kept in a `TomAddressBlockStore` —
`TomMemoryAddressBlockStore`, or `TomSqlAddressBlockStore` over the
`tom_rate_limit_block` table, which a restart does not empty. `TomCidrRange` is
an address range in CIDR notation, used for the filters and the trusted
proxies; `TomAddressRangeException` is every refusal of a range or of the
address settings.

## Class Hierarchy

```text
TomServerException  (little_things)
    ├── TomRateLimitException
    └── TomAddressRangeException

TomRateLimiter  (abstract)
    ├── TomMemoryRateLimiter  (implements, per-process, the default)
    └── TomSqlRateLimiter     (implements, over tom_rate_limit, shared)

TomRateLimitScope     (enum)
TomRateLimitRule      (standalone)
TomRateLimitDecision  (standalone, immutable)
TomClientAddress      (abstract final, statics only)
TomRateLimits         (standalone, statics hold the installed one)
TomRateLimitRow       (@tomReflector, @TomDbTable row type)

TomAddressBlockStore  (abstract)
    ├── TomMemoryAddressBlockStore  (implements, per-process, the default)
    └── TomSqlAddressBlockStore     (implements, over tom_rate_limit_block)

TomCidrRange          (final, immutable)
TomAddressFilters     (final, immutable)
TomAddressBlock       (final, immutable)
TomAddressBlockPolicy (final, immutable)
TomAddressBlocks      (standalone, held by TomRateLimits.blocks)
TomAddressBlockRow    (@tomReflector, @TomDbTable row type)
TomAddressRefusal     (enum)
TomAddressRefusalReason (enum)
```

## Classes

### TomRateLimitException

A failure of rate limiting or its configuration, keyed
`rate_limit.<area>.<condition>`.

| Key | Meaning |
| --- | --- |
| `rate_limit.exceeded` | A request over a limit — the body of a `429` (`clientThrow: true`). |
| `rate_limit.config.not_a_map` | `rateLimits` is not a map. |
| `rate_limit.config.invalid_rule` | A rule that is not a map, with a `limit` or `windowSeconds` that is not a whole number, or with a limit or window that is not positive. |
| `rate_limit.config.duplicate_rule` | Two rules share a name. |
| `rate_limit.config.unknown_scope` | A scope other than `principal`, `apiKey` or `address`. |
| `rate_limit.config.unknown_limiter` | A limiter other than `memory` or `sql`. |
| `rate_limit.config.missing_datasource` | The `sql` limiter, or the `sql` block store, without a registered data source. |
| `rate_limit.address.refused` | A request refused by its address — the body of the `403` (`clientThrow: true`). |

- **Extends:** `TomServerException`

#### Constructors

```dart
TomRateLimitException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  bool clientThrow = false,
})
```

### TomRateLimitRule

One limit: at most `limit` requests per `window` per key of `scope`.

- **Extends:** none

#### Constructors

```dart
TomRateLimitRule({
  required String name,
  required TomRateLimitScope scope,
  required int limit,
  required Duration window,
  List<String> pathPrefixes = const [],
  bool anonymousOnly = true,
  bool? blocks,
  String? Function(Request request)? keyOf,
})
```

Throws `rate_limit.config.invalid_rule` unless `limit` is positive and `window`
longer than zero, and for a `key` rule without `keyOf`. `blocks` defaults to
whether `scope` is `address`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `name` | `String` | The rule's name — part of every counter's key, and named in the log line of a refusal (final). |
| `scope` | `TomRateLimitScope` | What requests are counted by (final). |
| `limit` | `int` | The requests allowed per `window` (final). |
| `window` | `Duration` | The window the limit is measured over (final). |
| `pathPrefixes` | `List<String>` | The path prefixes the rule applies to; empty for every path (final). |
| `anonymousOnly` | `bool` | For an `address` rule: whether only requests with no authenticated principal are counted (final). |
| `blocks` | `bool` | Whether a refusal by this rule also blocks the requesting address (when `TomRateLimits.blocks` is set); `true` by default for an `address` rule, `false` for the others. With `false` the rule answers `429` and serves the address again once its window allows (final). |
| `keyOf` | `String? Function(Request request)?` | For a `key` rule: the request's key (a header's value, a token, a path segment), or null for a request the rule does not count (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `appliesTo` | `bool appliesTo(String path)` | Whether the rule applies to a request for `path`: always with no `pathPrefixes`, otherwise when `path` starts with one. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `headerKey` | `static String? Function(Request request) headerKey(String name)` | A `keyOf` reading the request header `name`: its value, or null when the request has none or an empty one. |

### TomRateLimitDecision

The outcome of counting one request against one rule.

- **Extends:** none

#### Constructors

```dart
const TomRateLimitDecision({
  required bool allowed,
  required int limit,
  required int remaining,
  required Duration reset,
  required Duration retryAfter,
})
factory TomRateLimitDecision.slidingWindow({
  required int limit,
  required Duration window,
  required Duration elapsed,
  required int current,
  required int previous,
})
```

`slidingWindow` is the decision of a sliding-window counter whose current fixed
window holds `current` requests — this one included — and whose previous window
held `previous`, `elapsed` into a `window` of `limit`. The estimate is
`previous × (window − elapsed) / window + current`; within `limit` the request
is allowed, with `remaining` the whole requests still admitted. Over it,
`retryAfter` is the wait until a next request would be admitted — within this
window when only the previous window's weight is in the way, otherwise into the
next window. It is the one place the arithmetic lives, so the two limiters
cannot disagree about what a count means.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `allowed` | `bool` | Whether the request is within the limit (final). |
| `limit` | `int` | The rule's limit (final). |
| `remaining` | `int` | How many more requests the window admits now (final). |
| `reset` | `Duration` | When the counting window resets (final). |
| `retryAfter` | `Duration` | How long to wait before the next request is admitted; zero when `allowed` (final). |
| `retryAfterSeconds` | `int` | *(getter)* `retryAfter` as whole seconds, rounded up and at least one — the value of a `Retry-After` header. |

### TomRateLimiter

Counts requests per key.

- **Extends:** none (abstract)

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `hit` | `Future<TomRateLimitDecision> hit(String bucket, TomRateLimitRule rule)` | Counts one request for `bucket` under `rule` and decides it. The request is counted whether or not it is allowed. |

### TomMemoryRateLimiter

The default limiter: sliding-window counters in this process. **Per node** —
behind a load balancer of N nodes a caller gets up to N times the configured
limit. Counters whose two windows have both passed are pruned every 1024 hits.

- **Implements:** `TomRateLimiter`

#### Constructors

```dart
TomMemoryRateLimiter({DateTime Function()? clock})
```

`clock` is the limiter's idea of the present, `DateTime.now` by default.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `size` | `int` | *(getter)* How many keys have a counter. Test-support. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `hit` | `Future<TomRateLimitDecision> hit(String bucket, TomRateLimitRule rule)` | *(override)* |
| `clear` | `void clear()` | Discards every counter. Test-support. |

### TomClientAddress

Which address a request came from. Statics only.

- **Extends:** none (abstract final)

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `connectionInfoKey` | `static const String` | `'shelf.io.connection_info'` — the request context key shelf's server adapter stores the `HttpConnectionInfo` under. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `of` | `static String? of(Request request, {List<TomCidrRange> trustedProxies = const []})` | The client address of `request`, or `null` when it cannot be told. The socket's peer, unless the peer lies in one of `trustedProxies`: then `X-Forwarded-For` is read from the right, skipping addresses in a trusted range, and the first address no trusted proxy appended is the client. The header is never believed from an untrusted peer. |

### TomRateLimits

The configured rules and the limiter that counts for them.

- **Extends:** none

#### Constructors

```dart
TomRateLimits({
  List<TomRateLimitRule> rules = const [],
  TomRateLimiter? limiter,
  List<TomCidrRange> trustedProxies = const [],
  TomAddressFilters? addressFilters,
  TomAddressBlocks? blocks,
})
```

`limiter` defaults to a new `TomMemoryRateLimiter`. Throws
`rate_limit.config.duplicate_rule` for two rules sharing a name.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `configurationKey` | `static const String` | `'rateLimits'` — the configuration key the rules are read from. |
| `current` | `static TomRateLimits?` | *(getter)* The installed limits, or `null` — no limits. |
| `rules` | `List<TomRateLimitRule>` | The rules, each applied to every request it covers (final). |
| `limiter` | `TomRateLimiter` | What counts the requests (final). |
| `trustedProxies` | `List<TomCidrRange>` | The address ranges of the proxies whose `X-Forwarded-For` is believed (final). |
| `addressFilters` | `TomAddressFilters?` | The deny and allow lists `tomAddressGuardMiddleware` applies; `null` for none (final). |
| `blocks` | `TomAddressBlocks?` | The escalating blocks of addresses that exceed an `address` rule; `null` when an exceeded rule only answers `429` (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `install` | `static void install(TomRateLimits limits)` | Installs `limits` for the request pipeline, replacing any installed. |
| `reset` | `static void reset()` | Removes the installed limits. |
| `fromConfiguration` | `static TomRateLimits? fromConfiguration([TomServerConfigResourceProvider? config])` | The limits the `rateLimits` key describes — `limiter` (`memory` or `sql` with `datasource`), `trustedProxies` (address ranges), `rules` (`name`, `per`, `limit`, `windowSeconds`, `paths`, `anonymousOnly`, `blocks`, and `header` for a `key` rule), `addressFilters` (`TomAddressFilters.fromSettings`) and `blocks` (`TomAddressBlocks.fromSettings`, its store the limiter's kind and data source unless the settings name others) — or `null` when the key is absent. Reads `TomServerConfigResourceProvider.getServerConfig()` unless one is passed. Throws the `rate_limit.config.*`, `rate_limit.address.*` and `rate_limit.blocks.*` keys. |
| `bucketOf` | `String? bucketOf(TomRateLimitRule rule, Request request)` | The counter key of `request` under `rule` — `<rule>\|<tenant>/<username>` for `principal`, `<rule>\|<keyId>` for `apiKey`, `<rule>\|<address>` for `address`, `<rule>\|k:<SHA-256 of the key>` for `key` — or `null` when the rule does not count it. Reads the principal and `TomApiKeyIdentity` from the request zone. |
| `check` | `Future<(TomRateLimitDecision?, TomRateLimitRule?)> check(Request request, {String? path, String? exceptPath})` | Counts `request` against every rule that covers it, in order: the refusal of the first rule it exceeds, or, when none refuses, the decision with the fewest requests remaining. `(null, null)` when no rule counted it. A refusal by a rule with `blocks` (every `address` rule unless it says `blocks: false`) blocks the request's address when `blocks` are set; a store that cannot be written is logged and the request refused all the same. `path` counts it as a request for that path instead of its own, and `exceptPath` leaves out the rules covering that path: a protocol binding is counted again under the rules of its operation's route that its own route did not already count it under. |
| `headersOf` | `static Map<String, String> headersOf(TomRateLimitDecision decision)` | The `RateLimit-Limit`, `RateLimit-Remaining` and `RateLimit-Reset` headers describing `decision`; the reset in whole seconds, at least one. |
| `refuse` | `static Response refuse(TomRateLimitDecision decision, TomRateLimitRule rule, Request request)` | The `429` refusing `request`, counted in `tom_rate_limit_refusals` (by rule and tenant) and logged; the middleware and a protocol binding both refuse through it. |
| `tooManyRequests` | `static Response tooManyRequests(TomRateLimitDecision decision, TomRateLimitRule rule, [Request? request])` | The `429` refusing a request: `rate_limit.exceeded` (`clientThrow: true`) in the error format `request` asks for (`tomErrorResponse` — the envelope, or a problem document for an `Accept` naming `application/problem+json`), with `Retry-After` and the `RateLimit-*` headers. Without a request it is the envelope. |

### TomSqlRateLimiter

The shared limiter: sliding-window counters in a table every node writes, so a
limit is one limit across the cluster. One row per key and fixed window; a
request is counted with one statement, the dialect's `incrementCounter` — on
MariaDB `INSERT … ON DUPLICATE KEY UPDATE hits = LAST_INSERT_ID(hits + 1)`, on
PostgreSQL `INSERT … ON CONFLICT … DO UPDATE … RETURNING hits` — atomic on the
server, which hands back this
request's place in the count as the statement's generated id — exact under
concurrency. The previous window's count is read beside it. Every 512 hits the
limiter deletes the rule's rows of windows that can no longer be read; a failed
sweep is logged.

- **Implements:** `TomRateLimiter`

#### Constructors

```dart
TomSqlRateLimiter(
  TomDataSource datasource, {
  String table = defaultRateLimitTable,
  bool createSchema = true,
  DateTime Function()? clock,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The data source the counters live in (final). |
| `table` | `String` | The counter table's name (final). |
| `createSchema` | `bool` | Whether the limiter creates its table on first use (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table when `createSchema` asks for it; once per limiter, however many first calls arrive together. |
| `hit` | `Future<TomRateLimitDecision> hit(String bucket, TomRateLimitRule rule)` | *(override)* |
| `deleteAll` | `Future<void> deleteAll()` | Deletes every counter. Test-support. |

### TomRateLimitRow

One counter row, as `TomSqlRateLimiter` reads it back — reflected,
`@TomDbTable`-mapped, and internal to the limiter.

#### Properties

| Property | Type | Column | Description |
| --- | --- | --- | --- |
| `windowIndex` | `int` | `window_index` | The fixed window, in the rule's own window length. |
| `hits` | `int` | `hits` | The requests counted in it. |

### TomAddressRangeException

A failure reading an address range or the address settings, keyed
`rate_limit.address.<condition>` and `rate_limit.blocks.<condition>`.

| Key | Meaning |
| --- | --- |
| `rate_limit.address.invalid_range` | Text that is no address range, or a value of range settings that is not a list. |
| `rate_limit.address.invalid_filters` | `rateLimits.addressFilters` is not a map, or has an unknown setting. |
| `rate_limit.address.invalid_response` | A `response` other than `close` or `forbidden`. |
| `rate_limit.blocks.invalid_policy` | A block policy without a positive duration, with a duration or maximum that is not positive, or a negative memory. |
| `rate_limit.blocks.invalid_address` | Text that is no address given to `TomAddressBlocks.block`. |
| `rate_limit.blocks.invalid_settings` | `rateLimits.blocks` is not a map, has an unknown setting, a `durationsHours` that is not a non-empty list, a number that is not a whole number of zero or more, or a `store` other than `memory` or `sql`. |

- **Extends:** `TomServerException`

#### Constructors

```dart
TomAddressRangeException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
})
```

### TomCidrRange

An address range in CIDR notation, IPv4 or IPv6: `10.0.0.0/8`,
`2001:db8::/32`, or a bare address — the range of that one address. An IPv4
address mapped into IPv6 (`::ffff:a.b.c.d`) lies in the IPv4 ranges its IPv4
address lies in.

- **Extends:** none (final)

#### Constructors

```dart
factory TomCidrRange.parse(String text)
```

Throws `rate_limit.address.invalid_range` for an unparsable address or a prefix
length outside 0–32 (IPv4) or 0–128 (IPv6).

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `text` | `String` | The range as written (final). |
| `prefixLength` | `int` | The number of leading bits a member shares with the range (final). |
| `isIPv6` | `bool` | *(getter)* Whether the range is an IPv6 range. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `parseAll` | `static List<TomCidrRange> parseAll(Object? raw, String setting)` | The ranges a list of range texts names; `null` for none. Throws `rate_limit.address.invalid_range`, naming `setting`, for a value that is not a list and for an entry that is no range. |
| `contains` | `bool contains(InternetAddress address)` | Whether `address` lies in the range; an address of the other family lies in none. |
| `containsText` | `bool containsText(String text)` | Whether the address `text` lies in the range; an unparsable text lies in none. |
| `toString` | `String toString()` | *(override)* The range as written. |

### TomAddressFilters

The deny and allow lists `tomAddressGuardMiddleware` checks before anything
else. Deny beats allow: an address in both is refused.

- **Extends:** none (final)

#### Constructors

```dart
const TomAddressFilters({
  List<TomCidrRange> deny = const [],
  List<TomCidrRange> allow = const [],
  TomAddressRefusal response = TomAddressRefusal.forbidden,
})
factory TomAddressFilters.fromSettings(Object? raw)
```

`fromSettings` reads the `addressFilters` map — `deny`, `allow` (range lists)
and `response` (`forbidden` by default, or `close`) — and throws
`rate_limit.address.invalid_filters`, `rate_limit.address.invalid_range` and
`rate_limit.address.invalid_response`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `deny` | `List<TomCidrRange>` | The ranges refused (final). |
| `allow` | `List<TomCidrRange>` | The ranges served; empty for every address not denied (final). |
| `response` | `TomAddressRefusal` | How a refused request is answered (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `refusalOf` | `TomAddressRefusalReason? refusalOf(String? address)` | Why `address` is refused — `denied` or `notAllowed` — or `null` when it passes. An address that cannot be told or parsed passes with no allow ranges and is refused (`notAllowed`) with them. |

### TomAddressBlock

One address's block record.

- **Extends:** none (final)

#### Constructors

```dart
const TomAddressBlock({
  required String address,
  required int count,
  required DateTime until,
  required DateTime blockedAt,
  String? rule,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `address` | `String` | The blocked address, its canonical text (final). |
| `count` | `int` | Which block this is within the policy's memory: 1 for the first (final). |
| `until` | `DateTime` | When the block ends (final). |
| `blockedAt` | `DateTime` | When the block began (final). |
| `rule` | `String?` | The rule whose limit the address exceeded; `null` for a block an operator took (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `activeAt` | `bool activeAt(DateTime now)` | Whether the block still holds at `now`. |
| `toString` | `String toString()` | *(override)* |

### TomAddressBlockStore

Where block records are kept.

- **Extends:** none (abstract)

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `find` | `Future<TomAddressBlock?> find(String address)` | The record of `address`, or `null`. |
| `put` | `Future<void> put(TomAddressBlock block)` | Writes `block`, replacing the record of its address. |
| `remove` | `Future<bool> remove(String address)` | Removes the record of `address`; whether there was one. |
| `all` | `Future<List<TomAddressBlock>> all()` | Every record, the latest block first. |
| `expire` | `Future<int> expire({required DateTime endedBefore, required DateTime blockedBefore})` | Removes the records whose block ended by `endedBefore` and began before `blockedBefore`; answers how many. |

### TomMemoryAddressBlockStore

A `TomAddressBlockStore` in this process: its blocks end with it.

- **Implements:** `TomAddressBlockStore`

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `find` | `Future<TomAddressBlock?> find(String address)` | *(override)* |
| `put` | `Future<void> put(TomAddressBlock block)` | *(override)* |
| `remove` | `Future<bool> remove(String address)` | *(override)* |
| `all` | `Future<List<TomAddressBlock>> all()` | *(override)* |
| `expire` | `Future<int> expire({required DateTime endedBefore, required DateTime blockedBefore})` | *(override)* |

### TomSqlAddressBlockStore

The shared block store: one row per address in the `tom_rate_limit_block` table
every node reads, so a block taken on one node holds on all of them and a
restart lifts none. A system table, kept in the system data source whichever
pool the store was built over.

- **Implements:** `TomAddressBlockStore`

#### Constructors

```dart
TomSqlAddressBlockStore(
  TomDataSource datasource, {
  String table = defaultAddressBlockTable,
  bool createSchema = true,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The data source the blocks live in (final). |
| `table` | `String` | The block table's name (final). |
| `createSchema` | `bool` | Whether the store creates its table on first use (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table when `createSchema` asks for it; once per store. |
| `find` | `Future<TomAddressBlock?> find(String address)` | *(override)* |
| `put` | `Future<void> put(TomAddressBlock block)` | *(override)* One replace of the address's row. |
| `remove` | `Future<bool> remove(String address)` | *(override)* |
| `all` | `Future<List<TomAddressBlock>> all()` | *(override)* |
| `expire` | `Future<int> expire({required DateTime endedBefore, required DateTime blockedBefore})` | *(override)* |
| `deleteAll` | `Future<void> deleteAll()` | Deletes every record. Test-support. |

### TomAddressBlockRow

One block row, as `TomSqlAddressBlockStore` reads it back — reflected,
`@TomDbTable`-mapped, and internal to the store.

#### Properties

| Property | Type | Column | Description |
| --- | --- | --- | --- |
| `address` | `String` | `address` | The blocked address. |
| `blockCount` | `int` | `block_count` | Which block this is. |
| `blockedUntil` | `String` | `blocked_until` | When the block ends, as the database returns it. |
| `blockedAt` | `String` | `blocked_at` | When the block began, as the database returns it. |
| `rule` | `String?` | `rule` | The rule exceeded, or `null`. |

### TomAddressBlockPolicy

How long blocks last.

- **Extends:** none (final)

#### Constructors

```dart
TomAddressBlockPolicy({
  List<Duration> durations = const [
    Duration(hours: 24),
    Duration(hours: 48),
    Duration(days: 7),
  ],
  Duration memory = const Duration(days: 90),
  Duration maximum = const Duration(days: 365),
})
```

Throws `rate_limit.blocks.invalid_policy` without a positive duration, with a
duration or maximum that is not positive, or with a negative memory.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `durations` | `List<Duration>` | How long the first, second, third ... block lasts (final). |
| `memory` | `Duration` | How long a block counts towards the next one's length (final). |
| `maximum` | `Duration` | The longest a block lasts (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `durationOf` | `Duration durationOf(int count)` | How long the `count`th block (from 1) lasts: the `count`th duration, and past the list twice the one before, never longer than `maximum`. |

### TomAddressBlocks

Escalating blocks of the addresses that exceed their rate limits. Addresses are
keyed by their canonical text (`keyOf`). A node believes what the store
answered about an address for `cacheFor`, so a block taken or lifted on another
node reaches it within that time.

- **Extends:** none

#### Constructors

```dart
TomAddressBlocks({
  TomAddressBlockPolicy? policy,
  TomAddressBlockStore? store,
  TomAddressRefusal response = TomAddressRefusal.close,
  Duration cacheFor = const Duration(seconds: 5),
  DateTime Function()? clock,
})
```

```dart
factory TomAddressBlocks.fromSettings(
  Object? raw, {
  required TomAddressBlockStore Function(Object? datasource) openSqlStore,
  String defaultStore = 'memory',
})
```

`policy` defaults to `TomAddressBlockPolicy()`, `store` to a new
`TomMemoryAddressBlockStore`, `clock` to the framework clock. `fromSettings`
reads the `rateLimits.blocks` map — `durationsHours`, `rememberDays`,
`maximumDays`, `response` (`close` by default), `store` (`defaultStore` by
default; `sql` opened by `openSqlStore` with the `datasource` setting, `null`
when none is named) and `cacheSeconds` — and throws
`rate_limit.blocks.invalid_settings`, `rate_limit.blocks.invalid_policy` and
`rate_limit.address.invalid_response`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `policy` | `TomAddressBlockPolicy` | How long blocks last (final). |
| `store` | `TomAddressBlockStore` | Where the blocks are kept (final). |
| `response` | `TomAddressRefusal` | How a blocked address's request is answered (final). |
| `cacheFor` | `Duration` | How long a node believes what the store answered about an address (final). |
| `cacheLimit` | `static const int` | `10000` — the most addresses remembered between reads of the store; past it the memory starts again. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `keyOf` | `static String? keyOf(String address)` | The canonical text records key `address` by — `2001:db8::9` for `2001:0db8:0:0::9`, the IPv4 address for one mapped into IPv6 — or `null` for text that is no address. |
| `blockedUntil` | `Future<DateTime?> blockedUntil(String text)` | Until when the address is blocked, or `null` (text that is no address is never blocked). |
| `block` | `Future<TomAddressBlock> block(String text, {String? rule})` | Blocks the address for exceeding `rule` (`null`: an operator's block): the next block of its escalation, the count starting again after the policy's memory; an address blocked already keeps its block unchanged. Counted in `tom_rate_limit_blocks`. Throws `rate_limit.blocks.invalid_address`. Every 100th block also runs `expire`. |
| `list` | `Future<List<TomAddressBlock>> list({bool activeOnly = false})` | Every record the store keeps, the latest first; with `activeOnly` only the blocks in force. |
| `lift` | `Future<bool> lift(String text)` | Lifts the address's block — served again, its next block the first of the escalation; whether a block was in force. A lift of a block in force is counted in `tom_rate_limit_block_lifts`. |
| `expire` | `Future<int> expire()` | Removes the records that no longer hold and no longer count towards a next block; answers how many. |
| `clearCache` | `void clearCache()` | Forgets what was read from the store. Test-support. |

## Enums

### TomRateLimitScope

What a rule counts requests by.

| Value | Meaning |
| --- | --- |
| `principal` | The signed-in user: a bearer token whose principal is authenticated, keyed by tenant and username. A request authenticated by an API key is not counted. |
| `apiKey` | The API key a service account presented, keyed by key id. |
| `address` | The client's address; by default only requests with no authenticated principal (`TomRateLimitRule.anonymousOnly`). |
| `key` | A part of the request the application names (`TomRateLimitRule.keyOf`), keyed by its SHA-256; a request it answers null for is not counted. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `parse` | `static TomRateLimitScope parse(String raw)` | The scope named `raw`, ignoring case, `_`, `-` and spaces — so `apiKey`, `api-key` and `api_key` all read as `apiKey`. Throws `rate_limit.config.unknown_scope`. |

### TomAddressRefusal

How a server answers a request it refuses by its address.

| Value | Meaning |
| --- | --- |
| `close` | The connection is closed without an answer; a request that cannot be taken over (not served from a socket) is answered `403` instead. The default of blocks. |
| `forbidden` | Answered `403 Forbidden` with `rate_limit.address.refused`. The default of the filters. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `parse` | `static TomAddressRefusal parse(Object? raw, String setting)` | The refusal named `raw`; throws `rate_limit.address.invalid_response` naming `setting`. |

### TomAddressRefusalReason

Why a request was refused by its address — the `reason` label of
`tom_rate_limit_address_refusals`.

| Value | Meaning |
| --- | --- |
| `denied` | The address is in a deny range. |
| `notAllowed` | Allow ranges are set and the address is in none. |
| `blocked` | The address is blocked for exceeding a rate limit. |

## Global Functions and Constants

| Name | Signature | Description |
| --- | --- | --- |
| `tomRateLimitMiddleware` | `Middleware tomRateLimitMiddleware()` | The rate-limiting middleware `TomServer` installs inside the authentication middleware, where the principal and the API key are in the zone. A no-op while no limits are installed and for an `OPTIONS` request. A refused request is answered with `TomRateLimits.tooManyRequests`, passed the request so the refusal takes the error format it asks for, and logged at info level with the rule's name; an admitted one runs and its response gains `TomRateLimits.headersOf` the tightest decision. |
| `tomRateLimitRefusalsMetric` | `const String` | `'tom_rate_limit_refusals'` — the counter `tomRateLimitMiddleware` adds one to for every refused request, labelled `rule` (the refusing rule's name) and `tenant`. See [metrics.md](../metrics.md#caches-and-rate-limits). |
| `tomNoTenantLabel` | `const String` | `'none'` — the `tenant` label of a series recorded outside any tenant's context. |
| `defaultRateLimitTable` | `const String` | `'tom_rate_limit'` — the counter table's default name. |
| `rateLimitTable` | `TomFrameworkTable rateLimitTable(String table)` | The counter table's single declaration — `bucket` (`VARCHAR(191)`), `rule` (`VARCHAR(64)`), `window_index` (`BIGINT`), `hits` (`INT`), primary key `(bucket, window_index)` and a key on `(rule, window_index)` — from which the limiter's DDL derives. |
| `tomAddressGuardMiddleware` | `Middleware tomAddressGuardMiddleware()` | The outermost middleware of a `TomServer`: refuses a request from an address the installed `TomRateLimits.addressFilters` deny or its `blocks` hold blocked, before it is authenticated, logged or measured, counting it in `tom_rate_limit_address_refusals`. A no-op while no limits, filters or blocks are installed; a block store that cannot be read lets the request through with a warning. |
| `tomAddressInRanges` | `bool tomAddressInRanges(String address, Iterable<TomCidrRange> ranges)` | Whether `address` lies in any of `ranges`; an unparsable address lies in none. |
| `tomRateLimitBlocksMetric` | `const String` | `'tom_rate_limit_blocks'` — the counter of addresses blocked, labelled `rule` (`operator` for an operator's block). |
| `tomRateLimitBlockLiftsMetric` | `const String` | `'tom_rate_limit_block_lifts'` — the counter of blocks lifted before they ended. |
| `tomRateLimitAddressRefusalsMetric` | `const String` | `'tom_rate_limit_address_refusals'` — the counter of requests refused by their address, labelled `reason`. |
| `defaultAddressBlockTable` | `const String` | `'tom_rate_limit_block'` — the block table's default name. |
| `addressBlockTable` | `TomFrameworkTable addressBlockTable(String table)` | The block table's single declaration — `address` (`VARCHAR(64)`, the primary key), `block_count` (`INT`), `blocked_until` and `blocked_at` (`DATETIME(6)`), `rule` (`VARCHAR(64)`, nullable), a key on `blocked_at` — from which the store's DDL derives. |

`tomRateLimitMiddleware`, `tomRateLimitRefusalsMetric` and `tomNoTenantLabel`
live in `rate_limit.dart`; `tomAddressGuardMiddleware` in `address_guard.dart`;
`defaultRateLimitTable` and `rateLimitTable` in `sql_rate_limiter.dart`, beside
the limiter; `tomAddressInRanges` in `address_ranges.dart`; the three address
metrics in `address_blocks.dart`; `defaultAddressBlockTable` and
`addressBlockTable` in `sql_address_block_store.dart`.
