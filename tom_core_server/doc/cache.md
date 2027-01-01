# Cache Module

A lightweight in-memory cache for the server. Caches are registered by name in a
`TomCacheManager`, physically held in the main isolate, and reached from any
isolate through a small set of static helpers. A cache is LRU-bounded by default
and unbounded on request, and can expire entries by age or clear itself on a
schedule. On a cluster, `TomCacheInvalidator` carries an invalidation — of an
entry, of a whole cache, of a user's tokens in the authorization cache, or of
the item-authorization answers an item and a subject name — to every node
through an installed channel — a polled table or a message bus. Those answers come from a remote authority such
as Tom UAM, and its webhook and change feed say when they changed.

## Table of Contents

- [Overview](#overview)
- [Walkthrough](#walkthrough)
  - [1. Registering a cache and using it](#1-registering-a-cache-and-using-it)
  - [2. An expired entry reads as a miss](#2-an-expired-entry-reads-as-a-miss)
  - [3. Caching forever](#3-caching-forever)
  - [4. LRU eviction in a bounded cache](#4-lru-eviction-in-a-bounded-cache)
  - [5. A cache named after the type it holds](#5-a-cache-named-after-the-type-it-holds)
  - [6. Reading a value as the wrong type](#6-reading-a-value-as-the-wrong-type)
  - [7. A `null` is not a storable value](#7-a-null-is-not-a-storable-value)
  - [8. Storing an entry with its own lifetime](#8-storing-an-entry-with-its-own-lifetime)
  - [9. Stopping the timers](#9-stopping-the-timers)
  - [10. Installing a manager](#10-installing-a-manager)
- [Registering a Cache](#registering-a-cache)
  - [Leaving the registry](#leaving-the-registry)
- [Reading, Storing, Removing](#reading-storing-removing)
- [Expiry and Bounds](#expiry-and-bounds)
  - [A cache is bounded unless you say otherwise](#a-cache-is-bounded-unless-you-say-otherwise)
  - [Two reads, and only one of them expires](#two-reads-and-only-one-of-them-expires)
- [Isolate Model](#isolate-model)
  - [One crossing per operation](#one-crossing-per-operation)
- [Failures Are Internal](#failures-are-internal)
- [Tenant-Scoped Entries](#tenant-scoped-entries)
- [Cross-Node Invalidation](#cross-node-invalidation)
  - [Channels and their staleness bound](#channels-and-their-staleness-bound)
  - [Choosing an invalidation channel](#choosing-an-invalidation-channel)
  - [Installing a channel at start-up](#installing-a-channel-at-start-up)
  - [What each kind does](#what-each-kind-does)
  - [The SQL channel](#the-sql-channel)
  - [The bus channel](#the-bus-channel)
  - [Failures](#failures)
- [Cache Epochs](#cache-epochs)
  - [Raising an epoch with the change](#raising-an-epoch-with-the-change)
  - [Tagging what is cached](#tagging-what-is-cached)
  - [The epoch stores and their staleness bound](#the-epoch-stores-and-their-staleness-bound)
  - [One query per interval](#one-query-per-interval)
  - [The epoch age](#the-epoch-age)
- [Item-Authorization Answers](#item-authorization-answers)
  - [The answer cache](#the-answer-cache)
  - [Dropping answers by item and subject](#dropping-answers-by-item-and-subject)
  - [The webhook](#the-webhook)
  - [The change feed](#the-change-feed)
  - [How long a revoked share keeps granting](#how-long-a-revoked-share-keeps-granting)
- [Core Components](#core-components)
- [Not Yet Implemented](#not-yet-implemented)
- [Verification](#verification)
- [Dependencies](#dependencies)

---

## Overview

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomCache` | class | A named cache; static helpers read/store/remove by cache name or type |
| `TomCacheEntry` | class | A cached value plus its optional `deletionTime` |
| `TomCacheManager` | class | Registry of named caches; decides local vs. forwarded operation |
| `TomCacheException` | class | Missing cache, or a cached value whose type does not match |
| `TomCacheStoreMessage` | class | Cross-isolate store, run in the main isolate |
| `TomCacheRemoveMessage` | class | Cross-isolate remove, run in the main isolate |
| `TomCacheRetrieveMessage` | class | Cross-isolate read, run in the main isolate |
| `TomCacheInvalidator` | abstract final class | Cluster-wide entry point: revoke a principal, invalidate an entry or a cache on every node |
| `TomCacheInvalidation` | class | One invalidation as it travels between nodes |
| `TomInvalidationKind` | enum | `principal`, `cacheEntry`, `cache`, `item`, `session`, `tenant`, `token` |
| `TomInvalidationChannel` | abstract interface class | How invalidations reach the other nodes, and how fast (`stalenessBound`) |
| `TomLocalInvalidationChannel` | class | The default channel for a single process; bound zero |
| `TomSqlInvalidationChannel` | class | A channel over a table every node polls; bound is the poll interval. Also a `TomInvalidationLog` |
| `TomBusInvalidationChannel` | class | A channel over a `TomMessageBus`, each node its own ephemeral group; bound is stated, one second by default |
| `TomInvalidationLog` | abstract interface class | Where the bus channel remembers the revocations still in force |
| `TomMemoryInvalidationLog` | class | An invalidation log in memory, for one process and tests |
| `tomInvalidationTopic` | const String | `tom.cache.invalidation` — the bus channel's default topic |
| `TomCacheInvalidateMessage` | class | Cross-isolate invalidation, run in the main isolate |
| `TomCacheInvalidationRow` | class | One row of the invalidation log, as the SQL channel reads it |
| `TomItemAuthorizationCache` | abstract final class | The answers a remote authority gave on items, keyed by item and subject |
| `TomCachedItemLevel` | class | One cached answer: the level held, or none |
| `TomItemAuthorizationChange` | class | One change the authority reports: an item and, where it concerns one user, that user |
| `TomItemAuthorizationChangePage` | class | One answer of the change feed: changes, next cursor, whether more wait |
| `TomItemAuthorizationWebhook` | class | Verifies an `itemAuthorization.changed` delivery and drops the answers it names |
| `TomItemAuthorizationFeedFollower` | class | Reads the change feed on a timer and drops the answers each change names |
| `TomItemAuthorizationWebhookException` | class | A webhook delivery that cannot be trusted or read |
| `TomItemAuthorizationFeedExpiredException` | class | The change feed no longer holds the cursor asked with |
| `invalidationTable` / `invalidationTableDdl` / `defaultInvalidationTable` | functions / const String | The invalidation log, declared once as a framework-owned table |
| `TomCacheEpochs` | abstract class | Named epochs per namespace and key: `raise` one with the change, `tag` a value with it, drop what a raise retired; `install` / `installed` / `reset` |
| `TomMemoryCacheEpochs` | class | The default epoch store, in this process's memory; bound zero |
| `TomSqlCacheEpochs` | class | Epochs in a table every node reads with one query per interval; raised in the caller's transaction; bound is the poll interval |
| `TomCacheEpochTag` | class | The epoch a cached value was computed at: namespace, key and epoch |
| `TomCacheEpochRow` | class | One row of the epoch table, as the SQL store reads it |
| `cacheEpochTable` / `cacheEpochTableDdl` / `defaultCacheEpochTable` | functions / const String | The epoch table, declared once as a framework-owned table |
| `tomCacheEpochAgeMetric` | const String | `tom_cache_epoch_age_seconds` — the gauge the installed store reports its age in |
| `tomCacheEpochNamespaceLength` / `tomCacheEpochKeyLength` | const int | 64 and 191 — the longest namespace and key an epoch can have |
| `tomCacheLookupsMetric` | const String | `tom_cache_lookups` — the counter value reads are counted in, by cache and result |

## Walkthrough

The ten subsections below are the ten numbered steps of
`example/cache/cache_example.dart`, one for one and in order. The snippets are
that file with its `print` and `check` lines taken out, so each is code the
suite has run rather than code that merely reads well — the example checks every
result and `test/cache_test.dart` requires it to exit 0, which is what keeps
these honest once nobody runs it by hand.

The pairing is not a convention someone has to remember: the same suite counts
the example's numbered steps and the subsections here and fails when the two
disagree, so a step added on one side and not the other turns a test red. The
sections after this one are the reference — they say *why* each rule is what it
is, and are linked from the steps that demonstrate them.

### 1. Registering a cache and using it

```dart
TomCacheManager.addCache(
  TomCache('greetings', deleteEntriesAfterSeconds: 300),
);

await TomCache.toNameCache('greetings', 'en', 'hello');
final greeting = await TomCache.fromNameCache<String>('greetings', 'en');

greeting;   // hello
```

`deleteEntriesAfterSeconds: 300` gives every entry stored without an explicit
deletion time a five-minute lifetime.

### 2. An expired entry reads as a miss

```dart
await TomCache.toNameCache(
  'greetings',
  'old',
  'stale',
  DateTime.now().subtract(const Duration(seconds: 1)),
);

final expired = await TomCache.fromNameCache<String>('greetings', 'old');

expired;   // null
```

The read drops the stale entry as it returns, so the space is reclaimed on
access rather than waiting for the deletion timer.

### 3. Caching forever

```dart
TomCacheManager.addCache(TomCache('forever'));

await TomCache.toNameCache('forever', 'pi', '3.14159');
final kept = await TomCache.fromNameCache<String>('forever', 'pi');

kept;   // 3.14159
```

With no `deleteEntriesAfterSeconds` and no explicit deletion time the entry
carries no expiry instant at all. This is the other half of step 2's rule: an
entry expires only if it *has* a deletion time that has passed, so one with none
never expires on its own.

### 4. LRU eviction in a bounded cache

```dart
TomCacheManager.addCache(
  TomCache('lru', maximumEntries: 2, deleteEntriesAfterSeconds: 300),
);

await TomCache.toNameCache('lru', 'a', 1);
await TomCache.toNameCache('lru', 'b', 2);
await TomCache.toNameCache('lru', 'c', 3);   // evicts 'a', the least recent

await TomCache.fromNameCache<int>('lru', 'a');   // null
await TomCache.fromNameCache<int>('lru', 'c');   // 3
```

A read counts as a touch: reading `a` before storing `c` would have made `b` the
eviction candidate instead. See [Expiry and Bounds](#expiry-and-bounds).

### 5. A cache named after the type it holds

```dart
class User {
  final String id;
  User(this.id);
}

TomCacheManager.addCache(
  TomCache.forType(User, deleteEntriesAfterSeconds: 300),
);

await TomCache.toTypeCache<User>('u-42', User('42'));
final user = await TomCache.fromTypeCache<User>('u-42');

user?.id;   // 42

await TomCache.removeFromTypeCache<User>('u-42');
await TomCache.fromTypeCache<User>('u-42');   // null
```

`TomCache.forType(User, …)` names the cache `User.toString()`, which is exactly
the name `toTypeCache<User>` and `fromTypeCache<User>` compute — so the two sides
agree without a shared constant.

### 6. Reading a value as the wrong type

```dart
await TomCache.toNameCache('greetings', 'num', 123);

try {
  await TomCache.fromNameCache<String>('greetings', 'num');
} on TomCacheException catch (e) {
  e.key;   // error.cache_retrieve.types_dont_match
}
```

The cache stores `Object`, so nothing prevents a heterogeneous cache; the type
parameter is checked at the point of reading. The exception carries the cast's
`TypeError` as `e.rootException` and the cast site's trace as `e.stack`, so the
mismatch can be diagnosed from the log without reproducing it — see
[Failures Are Internal](#failures-are-internal).

### 7. A `null` is not a storable value

```dart
// Does not compile: `toNameCache` takes a non-nullable `Object`.
// await TomCache.toNameCache('greetings', 'nothing', null);

final dynamic store = TomCache.toNameCache;
var refused = false;
try {
  await store('greetings', 'nothing', null);
} on TypeError {
  refused = true;
}

refused;   // true

await TomCache.fromNameCache<String>('greetings', 'nothing');   // null
```

Both entrances refuse one, so the key simply stays absent: the analyzer stops an
ordinary call site before the program runs, and the dynamic call above — how a
script or a reflective caller reaches the same helper — is refused with a
`TypeError` at the call. The reason is step 2's rule, spelled out under
[Reading, Storing, Removing](#reading-storing-removing).

### 8. Storing an entry with its own lifetime

```dart
await TomCache.toNameCache(
  'greetings',
  'flash',
  TomCacheEntry(
    'short-lived',
    DateTime.now().subtract(const Duration(seconds: 1)),
  ),
);

final flash = await TomCache.fromNameCache<String>('greetings', 'flash');

flash;   // null
```

Passing a `TomCacheEntry` as the value stores it directly and keeps its own
`deletionTime`, overriding the cache's default lifetime for that one entry. The
past instant is what makes that observable rather than merely stated: `greetings`
carries a 300-second default that would have kept this entry readable, so the
miss can only come from the entry's own instant having been the one used.

### 9. Stopping the timers

```dart
final ticking = TomCache('ticking', clearIntervalSeconds: 60);
TomCacheManager.addCache(ticking);

ticking.clearanceTimer?.isActive;   // true

ticking.stopTimers();

ticking.clearanceTimer;   // null
```

A cache installs its periodic timers on construction, and a running timer keeps
the isolate alive. A program that finishes while a cache exists must either stop
the timers or exit explicitly — the example does the latter, with `exit(0)`.

`stopTimers` cancels each timer **and clears the field**, so `clearanceTimer ==
null` is a straight answer to "is this cache still ticking?" rather than one that
holds only until the first stop.

### 10. Installing a manager

```dart
TomCacheManager.getCache('greetings');   // the cache registered in step 1

TomCacheManager.setCurrent(TomCacheManager(true));

TomCacheManager.getCache('greetings');   // null
```

Replacing the current manager discards the registered caches with it, which is
what makes it useful between tests. The positional flag says caches are served
from this isolate; in the main isolate it is forced to `true` regardless.

What it discards is the **registry**, not the caches' timers — and that is
deliberate, because the swap cannot know whether it is final. The *outgoing*
manager is what comes back, which is the handle for releasing it when it is:

```dart
TomCacheManager.setCurrent(TomCacheManager(true)).dispose();
```

See [Leaving the registry](#leaving-the-registry).

## Registering a Cache

Create a cache and register it once at startup — `TomCacheManager.addCache` is
the entrance, and `removeCache` the way out (see [Leaving the
registry](#leaving-the-registry)). A cache is named either by a string
or, through `TomCache.forType`, after the Dart type it holds, which is what pairs
it with the `…TypeCache` helpers. The constructor's four knobs are independent
and all optional: [step 1](#1-registering-a-cache-and-using-it) registers a named
cache with a default lifetime, [step 4](#4-lru-eviction-in-a-bounded-cache) adds
an LRU bound, and [step 5](#5-a-cache-named-after-the-type-it-holds) registers a
type cache. Combining them is just passing more than one:

```dart
TomCacheManager.addCache(
  TomCache.forType(
    User,
    maximumEntries: 1000,           // LRU-bounded
    deleteEntriesAfterSeconds: 300, // entries expire 5 min after they are stored
  ),
);
```

### Leaving the registry

A cache installs its periodic timers in its constructor, so leaving the registry
is not on its own enough to stop one: a cache nothing can look up goes on
sweeping and clearing its map, and a pending timer keeps the isolate alive.
Unregistering and stopping are therefore one operation.

| Call | Does |
| --- | --- |
| `TomCacheManager.removeCache(name)` | unregisters that cache, stops its timers, and returns it — `null` if no such cache was registered |
| `manager.dispose()` | the same for every cache the manager holds, and empties the registry |
| `TomCacheManager.setCurrent(other)` | swaps the registry and **stops nothing**, returning the displaced manager |

`setCurrent` stays a pure swap because it cannot know whether the swap is final.
A caller that swaps a manager out in order to swap it back would get its caches
returned dead, and a `setCurrent` that restarted them on the way back would be
doing two things and guessing which was wanted. So it hands back the outgoing
manager instead, and `dispose()` is how a caller says "finished with this one".

Neither call destroys anything. `stopTimers` is reversible by contract, so a
removed cache keeps its entries and `createTimers()` starts it again — which is
what a caller re-registering it later, or reading the map one last time, needs.
`dispose` is idempotent, so a shutdown path that reaches it twice is not a fault.

## Reading, Storing, Removing

The static helpers come in a *by-name* and a *by-type* form. The by-type form
simply uses `T.toString()` as the cache name:

```dart
// by name
await TomCache.toNameCache('User', 'u-42', user);
final cached = await TomCache.fromNameCache<User>('User', 'u-42');
await TomCache.removeFromNameCache('User', 'u-42');

// by type (cache named after T)
await TomCache.toTypeCache<User>('u-42', user);
final same = await TomCache.fromTypeCache<User>('u-42');
await TomCache.removeFromTypeCache<User>('u-42');
```

`fromNameCache` returns `null` on a miss or an expired entry (an expired entry
is removed in passing), and on nothing else. It throws `TomCacheException` if
the stored value is not a `T`. Both answers hold whichever isolate the read runs
in — see [Isolate Model](#isolate-model).

**A `null` is not a storable value.** The store helpers take a non-nullable
`Object`, and `TomCacheEntry.value` is non-nullable too, so both entrances to
the cache refuse one — the analyzer stops an ordinary call site, and a dynamic
or reflective caller gets a `TypeError` at the call. The reason is the paragraph
above: `null` is already the answer for a miss and for an expiry, so an entry
holding one would be a value no read could ever surface, while it went on
occupying a slot and counting against a bounded cache's `maximumEntries`. It is
the per-entry form of the black hole the constructor refuses under
[Expiry and Bounds](#expiry-and-bounds) — a store that reports success while
every read misses. A caller holding a nullable value decides what absence means
to it: skip the store, or store a sentinel of its own that a read can hand back.

The four mutators — `toNameCache`, `toTypeCache`, `removeFromNameCache` and
`removeFromTypeCache` — return `Future<bool>`, and each answers the one question
the write already knows the answer to:

| Call | `true` means |
| --- | --- |
| `toNameCache` / `toTypeCache` | the key was **already held** — this was a replacement, not an insert |
| `removeFromNameCache` / `removeFromTypeCache` | there **was** an entry, and it is gone |

Both facts are free at the write site and were previously discarded, so a caller
that needed either had to read first: a second operation, and from a worker
isolate a second round trip for a fact the first crossing already had in hand. A
forwarded mutation carries its answer back, so it reports what a local one
reports.

The store's answer is about *this key*, not about the cache: an insert that
pushes a bounded cache past `maximumEntries` evicts a different key and still
answers `false`. And a removal that answers `false` is still not an error —
removing a key the cache does not hold never was — it is merely distinguishable
now.

A value that *is already* a `TomCacheEntry` is stored verbatim, so it keeps its
own `deletionTime` and the cache's `deleteEntriesAfterSeconds` does not apply to
it. This is how a single entry opts out of the cache-wide default — see
[step 8](#8-storing-an-entry-with-its-own-lifetime).

> **Entries without a deletion time are kept forever.** A value stored with
> neither a `deleteEntriesAfterSeconds` default nor an explicit `deletionTime`
> has `deletionTime == null`: it never expires on its own and is returned by
> every read until it is removed or evicted by an LRU bound or a clear. Only an
> entry whose `deletionTime` lies in the past is treated as expired (and dropped
> in passing on read).

## Expiry and Bounds

A cache has two independent eviction mechanisms plus an optional periodic clear:

- **Per-entry expiry** — a stored value expires at an explicit `deletionTime`,
  or after `deleteEntriesAfterSeconds` from when it was stored. Expired entries
  are dropped lazily when read *through the static helpers* and swept by a
  *deletion timer* every `deletionIntervalSeconds` (default one hour). The
  sweep only ever reclaims entries that carry a `deletionTime` in the first
  place. `getEntry` deliberately does not apply the rule — see [Two reads, and
  only one of them
  expires](#two-reads-and-only-one-of-them-expires).
- **LRU bound** — the entries form a most-recently-used list; reading or writing
  an entry moves it to the front, and exceeding `maximumEntries` evicts the
  least-recently-used one. **On by default**, at
  `TomCache.defaultMaximumEntries` (100) — see [A cache is bounded unless you
  say otherwise](#a-cache-is-bounded-unless-you-say-otherwise).
- **Periodic clear** — when `clearIntervalSeconds` is set a *clearance timer*
  empties the whole cache on that interval.

Expiry and the periodic clear are off by default; the bound is on.
`TomCache('x')` with no further arguments holds a hundred entries, keeps them
forever, and runs an hourly sweep that finds nothing to sweep.

### A cache is bounded unless you say otherwise

`maximumEntries` defaults to `TomCache.defaultMaximumEntries` — a hundred — and
`maximumEntries: null` is how a caller asks for no bound at all.

A bound is the default because an unbounded cache with no lifetime grows for the
life of the process. Whether that is a leak depends entirely on the shape of the
key:

| Key | Unbounded is |
| --- | --- |
| a route, a template name, a configuration section | **fine** — the key space is bounded by its own shape, and the cache stops growing on its own |
| a user id, a request parameter, a tenant | **a leak** — the key space is as large as the traffic, and nothing in the process will correct it |

Nothing in the API distinguishes them, so the default has to be the answer that
is merely *wrong* in the first case rather than *unbounded* in the second. A
cache holding a hundred routing entries instead of a hundred and twenty misses a
little more often; a cache holding every user id a long-running server ever saw
is a defect.

The number matters less than the fact that there is one. A hundred is large
enough that a small fixed key space fits — most such caches hold a handful — and
small enough that a hundred of anything is cheap to hold. A deployment that
knows its key space says so:

```dart
TomCache('sessions', maximumEntries: 10000);  // a bound of your own
TomCache('routes', maximumEntries: null);     // bounded by its own key space
```

`null` means exactly what it always meant, and zero is still refused: `null` is
how a feature is switched off, so zero is never a second way of saying that —
see the constructor.

### Two reads, and only one of them expires

`fromNameCache` applies the expiry rule and `getEntry` does not. That asymmetry
is a decision rather than an omission, and it is the reason both exist.

| Read | Level | On an expired entry |
| --- | --- | --- |
| `TomCache.fromNameCache<T>(cache, key)` | the **value** | drops it and answers `null` |
| `cache.getEntry(key)` | the **structure** | hands it back, `deletionTime` and all |

`getEntry` answers what the map holds and where the MRU chain puts it. Expiry is
a policy *about a value*, and applying it at the structural level would collapse
two different answers into one `null`: "there is no such key" and "there is a
key whose value has died" — which is precisely the distinction a structural read
exists to keep. It would also make a read a mutation, since honouring the rule
means dropping the entry, and `getEntry` is the accessor `putEntry` and the
deletion sweep are peers of.

So the rule lives once, in the value-level read, and the entry the accessor
hands back carries its own verdict: a caller holding a `TomCacheEntry` has its
`deletionTime` and can decide for itself.

**Which to use.** Read values through `fromNameCache` / `toNameCache` — that is
what they are for, and they also forward correctly from a worker isolate.
`getEntry` and `putEntry` are public for the case the static helpers do not
cover: storing an entry with a lifetime of its own, and inspecting what is
actually held. A caller that reaches for them is asking about the structure, and
gets a structural answer.

**Value reads are counted; structural reads are not.** Every
`fromNameCache` / `fromTypeCache` read adds one to the `tom_cache_lookups`
counter (`tomCacheLookupsMetric`), labelled with the cache's name and its
`result`: `hit`, `miss`, `expired` — the entry found past its deletion time,
which the caller receives as a miss — or `retired`, an entry tagged with an
epoch raised since ([Cache Epochs](#cache-epochs)), also received as a miss.
The hit rate is `hit` over the sum of the four. A read forwarded from a worker isolate is counted once, by the isolate
that holds the cache. `getEntry` counts nothing, being the structural read. See
[metrics.md](metrics.md#caches-and-rate-limits).

**All four configuration numbers must be positive or `null`.** `null` is how
each is switched off, so zero is never a second way of saying that — it is a
caller whose arithmetic produced a number the cache cannot honour, and the
constructor refuses it with an `ArgumentError` naming the parameter. What the
number would otherwise do differs by parameter, and none of it is visible from
outside: a non-positive `maximumEntries` or `deleteEntriesAfterSeconds` makes
the cache a black hole that accepts every store and misses every read — for want
of room in the first case, because the entry is stored already expired in the
second — while a non-positive `deletionIntervalSeconds` or
`clearIntervalSeconds` makes that sweep a busy loop. `Timer.periodic` reads a
zero period as *as fast as the event loop will run it* rather than as *never*,
and treats a negative period the same way; measured, a zero-period timer ticks
tens of thousands of times per 50 ms, burning a core on a sweep that reports
nothing.

That last one costs more than the wasted sweep: **a live timer keeps the isolate
alive**. The deletion sweep is installed by the constructor and is on by
default, so a program that builds a cache no longer exits once its work is
done. A server never notices, since it is meant to stay up. A script, a sample
or a one-shot job has to call `stopTimers()` on the caches it created — or exit
explicitly — to return at all. The module readme's quick start ends that way,
and a test runs it to keep the promise honest — see
[Verification](#verification).

Both timers run in **`Zone.root`**, wherever the cache was constructed. That
matters because a cache is a process-lifetime object — `TomCacheManager` holds it
for the life of the isolate — while nothing constrains where it is built, and
`TomCache.forType` is reached lazily from endpoint code. The endpoint pipeline
runs each request in its own zone to carry the principal, so timers created with
`Zone.current` would leave process-lifetime work answering to one request's error
handling and teardown, with the zone decided by whichever caller happened to
arrive first. Root rather than a zone the server installs at boot, because
neither sweep wants anything a zone can give it: both walk a plain map, need no
principal and no transaction, and a failure in either belongs to the process
rather than to any request. Constructing a cache at start-up is therefore not a
way of getting the zone right — it was already right.

## Isolate Model

The caches live in the **main isolate**. `TomCacheManager.useInThisIsolate` is
forced to `true` there. When a static helper runs in a worker isolate that does
not hold the named cache, it forwards the operation to the main isolate as a
`TomCommand` (`TomCacheStoreMessage` / `TomCacheRemoveMessage` /
`TomCacheRetrieveMessage`) via `TomWorker.executeInCreator`:

```text
worker isolate                         main isolate
──────────────                         ────────────
TomCache.toNameCache(...)  ──forward──► TomCacheStoreMessage.execute()
                                          └─► TomCache.toNameCache(...)  (local)
```

The forward carries every argument, so a store made from a worker lands with
the `deletionTime` the worker asked for and not the target cache's default. That
matters more than it looks: a dropped argument here cannot surface as an error,
because the receiving side would simply apply `deleteEntriesAfterSeconds`
instead and report success — the write looks fine and the entry outlives its
intended lifetime, which is only discovered at some later read.

If neither a local cache nor forwarding is available, the helper throws
`TomCacheException`. The three static helpers (`from…`, `to…`, `removeFrom…`)
share the same forward-or-throw rule, each with its own key:

| Helper | Key when no cache of that name is reachable |
| --- | --- |
| `from…` (read) | `error.cache_retrieve.not_found` |
| `to…` (store) | `error.cache_store.not_found` |
| `removeFrom…` (remove) | `error.cache_remove.cache_not_found` |

A failure raised on the main isolate comes back as a **throw**, so a forwarded
operation fails the way it would have failed locally: a store into a cache that
exists nowhere raises rather than returning the `0` that means success, and a
read of one raises rather than reporting an empty cache.

Two of a read's answers are not failures, though, and the transport has nothing
to say about either — a value that crossed intact and then failed to convert to
`T`, and a miss, which arrives as `TomExecutor.noResult` because
`executeInCreator` never resolves to `null`. `fromNameCache` settles both at the
call site, so a forwarded read answers exactly as a local one does: the type
mismatch throws, and the miss is `null` rather than a sentinel object handed
back as though it were the cached value. The sentinel translation is exact
because a creator-side `null` has only the one meaning: a cached value is never
`null`, so nothing but a miss can arrive that way.

### One crossing per operation

Each helper forwards its own operation. Ten cached lookups from a worker are ten
round trips through the back channel, each an `await` on a completer the main
isolate has to schedule, and asking twice for the same key costs twice. There is
no batch command and no worker-side copy.

That stands, and the reasons are worth stating because the alternatives are
obvious ones:

- **A batch command** — a fourth `TomCommand` carrying a list of keys and
  returning a map — only helps a call site that knows its keys up front. A
  handler resolving a user, then their tenant from the user, then a policy from
  the tenant cannot name the second key until the first has answered, and that
  is the shape most cached lookups have.
- **A worker-side read-through copy** is the only option that would help an
  unmodified call site, and it is the one that costs the module its central
  simplification: today there is exactly **one** copy of a cached value, in the
  main isolate, so every reader sees the same value and an invalidation is a
  single `removeFromNameCache`. A second copy brings a coherence problem the
  module does not have.

**The size of the cost is unmeasured**, and saying so is part of the position
rather than an omission from it: this is a decision not to pay for a fix whose
cost nobody has established, not a claim that the crossing is cheap. A
deployment that finds it matters has two remedies, and neither needs the
framework to change:

- **Resolve once per request.** The crossing is per *operation*, so a handler
  that reads a key once and holds the value for the rest of the request pays for
  one. Re-reading the same key inside one request is the case the round trip
  punishes hardest and the easiest to avoid.
- **Register the cache in the worker too.** `fromNameCache` looks the local
  registry up *before* it considers forwarding, so a cache registered in a
  worker is served there with no crossing at all. That is the read-through copy,
  made explicit: the deployment takes on the second copy and the coherence
  question, for data where it knows the answer — immutable reference data,
  compiled templates, resolved configuration. `tom_uam`'s server start shows the
  shape, registering its caches in `initializeAnyIsolate` rather than in the
  main isolate alone.

## Failures Are Internal

`TomCacheException` defaults to **`clientThrow: false`**, so the endpoints
pipeline treats a cache failure as internal and does not surface its message to
the caller. Both of the module's failures earn that:

- **"No cache with name X found."** names an entry in a server-side registry.
  That is a deployment detail, and the caller never addressed the cache in the
  first place — it asked for a resource, and whether the server answers it from
  a cache is an implementation choice the error has no business disclosing.
- **A type mismatch** says the server stored something other than what it now
  reads back. There is nothing for the caller to do about it.

The type-mismatch message names the **runtime type** of the stored value, not
the value itself. A cache holds whatever a caller put in it — a session token as
readily as a greeting — and the contents never explain why the cast failed,
while the type always does. Rendering the payload into a message that is logged
would be a leak that buys no diagnosis.

Being internal does not mean being undiagnosable. The mismatch is the module's
one failure with an underlying cause, and it keeps it: the cast's `TypeError`
is attached as `rootException` and the cast site's trace as `stack`, both of
which reach the log. The runtime's message names the target type as it was
resolved — generics and nullability included, where the type parameter is only
as specific as the caller wrote it — and reports types only, never the value,
so attaching it does not widen the leak the paragraph above rules out.

The flag is a constructor parameter, so a raise site with a genuinely public
cache can pass `clientThrow: true`. It survives the isolate boundary intact, so
a forwarded failure carries the same `key` **and** the same `clientThrow` as a
local one.

## Tenant-Scoped Entries

In a multi-tenant deployment (see [tenancy.md](tenancy.md)) two tenants caching
one key hold two entries. Every entry point of the static API — `fromNameCache`,
`toNameCache`, `removeFromNameCache` and the type-cache variants built on them —
qualifies the key by the tenant in context with
`TomTenantContext.qualify(key, TomTenantContext.currentId)`, which is
`tenant:<id>/<key>`, or the key unchanged with no tenant:

```dart
await TomTenantContext.run('acme', () => TomCache.toNameCache('plans', 'plan', 'gold'));

final globex = await TomTenantContext.run(
  'globex',
  () => TomCache.fromNameCache<String>('plans', 'plan'),
); // null — globex's 'plan' is another entry
```

A tenant therefore reads, replaces and removes only its own entries, without a
tenant argument on any call. A value meant for every tenant is cached outside
any tenant's context, under the bare key. The instance methods — `getEntry`,
`putEntry`, `removeEntry` — take the key as given: they are the structural layer
under the static API, and the key they receive is already qualified.

The cluster-wide calls follow the same rule.
`TomCacheInvalidator.invalidateCacheEntry(cacheName, key)` invalidates the
current tenant's entry, qualified exactly as `TomCache` keyed it, and
`revokePrincipal(username)` revokes the current tenant's account of that name
only — another tenant's `alice` is a different person (see
[authorization.md](authorization.md#revocation-per-tenant)).
`invalidateCache(cacheName)` raised in a tenant's context empties that tenant's
entries only — the invalidation carries the tenant, and every node removes the
keys qualified with it — so one tenant's invalidation does not empty another's.
Raised outside any tenant it empties the whole cache, every tenant's entries
together.

## Cross-Node Invalidation

Every cache in this module lives in one process, and so does the
`TomAuthorizationCache`. On one node, removing an entry or revoking a principal
there is the whole job. On a cluster it is not: the other nodes keep serving
what they hold, and for the authorization cache that is a security problem — a
withdrawn grant would stay usable on every node but the one that withdrew it.

`TomCacheInvalidator` is the cluster-wide entry point. Each call applies the
invalidation on this node first and then publishes it through the installed
`TomInvalidationChannel`, which delivers it to the other nodes, where the
invalidator applies it in turn:

| Call | On every node |
| --- | --- |
| `TomCacheInvalidator.revokePrincipal(username)` | refuses every token `username` holds that was issued now or earlier, and drops the principals cached for them |
| `TomCacheInvalidator.endSession(sessionId)` | refuses every token naming the server-side session in its `sid` claim (`TomSessions.end`) |
| `TomCacheInvalidator.revokeTenant(tenant)` | refuses every token of `tenant` issued now or earlier (`TomSessions.endAllForTenant`) |
| `TomCacheInvalidator.revokeToken(tokenId)` | refuses the one token whose `jti` claim is `tokenId` (the authorization server's revocation endpoint) |
| `TomCacheInvalidator.invalidateCacheEntry(cacheName, key)` | removes `key` from the cache named `cacheName` |
| `TomCacheInvalidator.invalidateCache(cacheName)` | empties the cache named `cacheName` — the current tenant's entries only, in a tenant's context |
| `TomCacheInvalidator.invalidateItemAuthorization(item, subject: subject)` | drops the cached item-authorization answers on `item` for `subject`, or for every subject — see [Item-Authorization Answers](#item-authorization-answers) |

**A grant change calls `revokePrincipal`** — a role removed, a resource grant
withdrawn, an account disabled. The user's tokens then stop yielding a principal
on every node within the channel's staleness bound, and the client
re-authorizes and receives a token carrying the current grants. What a revoked
token does on arrival is described in the authorization guide, under
"Revoking a principal".

The calls work from any isolate: a worker forwards the invalidation to the main
isolate as a `TomCacheInvalidateMessage`, because the caches and the channel
live there. `TomCacheInvalidator.raise(invalidation)` takes a prepared
`TomCacheInvalidation`, and `apply(invalidation)` applies one to this process
only — it is the callback a channel delivers to.

### Channels and their staleness bound

A channel states how stale another node can be, as
`TomInvalidationChannel.stalenessBound`: the longest time from `publish` on one
node to delivery on another.

| Channel | Reaches | `stalenessBound` |
| --- | --- | --- |
| `TomLocalInvalidationChannel` — the default | no other node | zero: on one node an invalidation applied here is applied everywhere there is |
| `TomSqlInvalidationChannel` | every node polling the same table | the poll interval (default two seconds), plus one query |
| `TomBusInvalidationChannel` | every node subscribed to the same topic of a message bus | the broker's delivery time, stated by the channel: one second by default |

A deployment of one process needs nothing. A deployment of several installs the
same channel on every node: the SQL channel over a data source they all share,
or the bus channel over a broker they all reach.

A channel never delivers a node's own invalidations back to it: each carries
its `origin`, the `TomCacheInvalidator.nodeId` of the process that raised it,
which is random per process.

### Choosing an invalidation channel

| | `TomLocalInvalidationChannel` | `TomSqlInvalidationChannel` | `TomBusInvalidationChannel` |
| --- | --- | --- | --- |
| Deployment | one process | several nodes sharing a database | several nodes sharing a message broker |
| Infrastructure | none | a data source every node reaches — none a deployment does not already have | a broker with a `TomMessageBus` adapter (`tom_core_message_bus_nats` over NATS JetStream, `tom_core_message_bus_rabbitmq` over RabbitMQ, `tom_core_message_bus_kafka` over Kafka), and a `TomInvalidationLog` |
| `stalenessBound` | zero | the poll interval, two seconds by default, plus one query | near-immediate; stated as one second by default (`stalenessBound:`), the delivery time expected of the broker |
| Load while idle | none | one query per node every poll interval | none: the broker pushes |
| A node starting later | nothing to catch up | reads the revocations in force from the table | reads the revocations in force from its log |

**The local channel** is the default and the whole answer for one process.

**The SQL channel** needs nothing a clustered deployment does not already have,
and its bound is the poll interval: shorter for fresher nodes, at the cost of
one query per node per interval.

**The bus channel** evicts on every node as soon as the broker delivers. It
needs a broker every node reaches, and a log: the bus delivers a message only to
the groups subscribed when it was published, so the revocations a node starting
later must still apply are read from the log, not from the broker. The log is
normally the SQL channel's table — `TomSqlInvalidationChannel` is a
`TomInvalidationLog`, and as the log it is written and read, never polled.
`TomMemoryInvalidationLog` keeps the log in memory instead: for one process, and
for tests. The bound is stated rather than measured, because the bus contract
promises delivery at least once, not a latency; pass the bound your broker
keeps.

```dart
import 'package:tom_core_message_bus_nats/tom_core_message_bus_nats.dart';
import 'package:tom_core_server/tom_core_server.dart';

// After the data sources are initialised, before the server starts serving.
final bus = await TomNatsMessageBus.connect(Uri.parse('nats://nats.internal:4222'));
await TomCacheInvalidator.install(
  TomBusInvalidationChannel(
    bus: bus,
    log: TomSqlInvalidationChannel.named('main'),
  ),
);
```

See [The bus channel](#the-bus-channel) for what it does.

### Installing a channel at start-up

`TomCacheInvalidator.install(channel)` stops the channel it replaces and starts
the new one with `apply` as its delivery callback. Call it once at start-up,
after the data sources are registered and **before the server answers
requests**: a channel that keeps history delivers the revocations still in
force from `start`, so a node that joins the cluster, or restarts, does not
serve a token another node revoked before it was there.

```dart
// After the data sources are initialised, before the server starts serving.
await TomCacheInvalidator.install(TomSqlInvalidationChannel.named('main'));

// Wherever a user's grants change:
await TomCacheInvalidator.revokePrincipal('alice');
```

`TomSqlInvalidationChannel.named(datasourceName)` looks the data source up in
the registry; `TomSqlInvalidationChannel(datasource)` takes one directly. Both
accept `table`, `pollInterval`, `retention` and `createSchema`.
`TomCacheInvalidator.channel` answers which channel is installed, and
`TomCacheInvalidator.reset()` puts the local channel back — test support.

### What each kind does

An invalidation is a `TomCacheInvalidation`: a `TomInvalidationKind`, a
`target`, an optional entry `key`, the UTC instant `at` it was raised and its
`origin`. `apply` maps each kind onto this process's caches:

| `TomInvalidationKind` | `target` | Applied as |
| --- | --- | --- |
| `principal` | the username, qualified by tenant (`tenant:<id>/<name>`) when raised in a tenant | `TomAuthorizationCache.revokeLocally(target, at)` — tokens issued at or before `at` are refused, and the user's cached principals are dropped |
| `cacheEntry` | the cache name | `removeEntry(key)` on the cache registered under that name; `key` is already qualified by tenant when raised in one |
| `cache` | the cache name; `key` the tenant when raised in one | `clear()` on the cache registered under that name — or, with a tenant, `removeWhere` over the keys qualified with it (`tenant:<id>/`) |
| `item` | the item key, pattern `<type>:<prefix>*` or `*`, qualified by tenant when raised in one; `key` is the subject or `null` | `TomItemAuthorizationCache.invalidateLocally(target, key)` — drops the answers on the matching items for that subject, or for every subject |
| `session` | the session id | `TomAuthorizationCache.endSessionLocally(target, at)` — every token naming the session is refused, whenever it was issued |
| `tenant` | the tenant id | `TomAuthorizationCache.revokeTenantLocally(target, at)` — the tenant's tokens issued at or before `at` are refused, and its cached principals are dropped |
| `token` | the token's `jti` | `TomAuthorizationCache.revokeTokenLocally(target, at)` — that token is refused, whenever it was issued |

A cache name nothing registered on this node is nothing to invalidate, and is
skipped. `TomCache.clear()` is the same reset the clearance timer performs: the
map and the most-recently-used chain together.

### The SQL channel

`TomSqlInvalidationChannel` needs no infrastructure a deployment does not
already have. `publish` inserts one row into the invalidation log; every node
polls the log every `pollInterval` for the rows above the highest id it has
seen and applies the ones other nodes wrote.

The log is a framework-owned table, `tom_cache_invalidation` by default,
declared once by `invalidationTable(table)` and listed by
`frameworkOwnedTables`:

| Column | Type | Carries |
| --- | --- | --- |
| `id` | `BIGINT` auto-increment, primary key | the order every node reads by — an instant could not, since two nodes' clocks disagree |
| `kind` | `VARCHAR(16)` | the `TomInvalidationKind` name |
| `target` | `VARCHAR(191)` | the username, the cache name, or the tenant-qualified item — an item key longer than that with its tenant prefix cannot be published |
| `entry_key` | `VARCHAR(512)`, nullable | the key of a single-entry invalidation, or the subject of an item invalidation |
| `origin` | `VARCHAR(32)` | the node that wrote the row |
| `raised_at` | `DATETIME(6)`, indexed, UTC | the retention sweep and the start-up catch-up |

With `createSchema` left `true` the channel creates the table on first use.
Where the application's database user may not run DDL, apply the reference
migration `example/cache/migrations/system/main/tomcore/[1]-create_tom_cache_invalidation.sql`
and pass `createSchema: false`; for a renamed table, apply what
`invalidationTableDdl(name)` returns.

What the channel does, in order:

- **`start`** creates the table if asked, takes the log's highest id as its
  watermark, delivers every `principal` row raised within `retention` and at or
  below the watermark — the revocations still in force — and then starts a
  periodic poll timer in `Zone.root`, so the flow that installed the channel
  does not own process-lifetime work.
- **`poll`** reads up to a thousand rows above the last id seen, delivers each
  one whose `origin` is not this node, and advances. A poll still running when
  the next is due is not overlapped. At most once per `retention` / 24 it also
  deletes the rows older than `retention`. `poll` runs on the timer and is
  callable directly.
- **`publish`** inserts the row.
- **`stop`** cancels the timer; `isRunning` answers whether it is polling.

`retention` defaults to `TomAuthorizationCache.revocationRetention`, one day: a
revocation has to be remembered as long as a token issued before it can still
be live, so a node starting up must see every revocation that young.

### The bus channel

`TomBusInvalidationChannel({bus, log, topic, stalenessBound, nodeId})` carries
invalidations on a `TomMessageBus` — the contract of
[`tom_core_message_bus`](../../tom_core_message_bus/doc/message_bus.md), over
whichever broker its adapter reaches.

- **`publish`** records the invalidation in `log`, then publishes it on
  `topic` — `tomInvalidationTopic`, `tom.cache.invalidation`, unless the
  channel names another — as the JSON `invalidationToJson` writes.
- **Every node subscribes with a group of its own**, `group`:
  `tom-cache-invalidation-<node id>`, subscribed `ephemeral`. Groups of their
  own make it a fan-out — every node receives every invalidation, where one
  shared group would hand each to one node only — and an ephemeral group lives
  only while its node is subscribed, so a node that stops leaves nothing behind
  on the broker (see the bus guide's
  [Ephemeral groups](../../tom_core_message_bus/doc/message_bus.md#ephemeral-groups)).
  A node drops the invalidations whose `origin` is its own `nodeId`
  (`TomCacheInvalidator.nodeId` unless the channel is given one).
- **`start`** subscribes first and then delivers the revocations in force from
  `log.revocationsInForce()` that other nodes raised. A revocation raised while
  the node was starting arrives both ways — applied twice at worst, which
  revocation tolerates — and none falls between the two.
- **`stop`** cancels the subscription; `isRunning` answers whether the channel
  is subscribed.

**The log, not the broker, is the memory.** How long a broker keeps a message
differs per broker; the log holds exactly the revocation window.
`TomInvalidationLog` is two methods: `record(invalidation)` and
`revocationsInForce()`, the revocations — of principals, sessions, tenants and
tokens (`TomCacheInvalidation.revocationKinds`) — raised within the log's retention,
oldest first. `TomSqlInvalidationChannel` implements it over its
table — `record` writes a row, `revocationsInForce` reads the rows of those kinds
within `retention` — so the SQL table serves as the bus channel's log without
polling. `TomMemoryInvalidationLog({retention, clock})` keeps the principal
revocations of one process for `retention`
(`TomAuthorizationCache.revocationRetention` by default).

**The bound is stated.** `stalenessBound` is one second unless the channel is
given another: the delivery time the deployment expects of its broker. Over
NATS a revocation on one node is refused on another well within it.

### Failures

**A publish failure propagates.** The invalidation has already been applied on
this node — that happens first, so the node raising it is consistent whatever
the database does — and then the exception reaches the caller of
`revokePrincipal`, who learns that the other nodes did not hear of it.

**A poll failure is logged and retried.** The failure is logged at warning
level and the next poll reads again from the same row, so no invalidation is
skipped by a transient database error; the cost is staleness for as long as
the database is unreachable.

**With the bus channel, a failure to record or to publish propagates** the same
way. A delivery the broker repeats is applied again, which is harmless: every
invalidation is idempotent.

| Key | Raised when |
| --- | --- |
| `cache.invalidation.unknown_datasource` | `TomSqlInvalidationChannel.named` names a data source that is not registered. A `TomCacheException` (`clientThrow: false`), carrying the name as `datasource` — a configuration error, best caught at start-up. |

## Cache Epochs

An invalidation names the entries to drop. That works when the node that
makes a change knows which entries it spoils; it does not when the change
spoils a kind of data — every rights answer cached for a tenant whose role
model was edited — and the entries are many, keyed by user, on every node. An
**epoch** names the data that changed instead.

An epoch is a counter per **namespace** (the kind of cached data, `rights`)
and **key** (the part of it, a tenant id) that only grows. A change raises the
epoch of what it changed; every value cached from the data before the change
carries an older epoch; each node learns the raised epoch and drops every entry
tagged with an older one, in every `TomCache` it holds. An entry need not be
found to be dropped, and a value computed from the old data but stored after
the change is dropped too.

Epochs sit next to the invalidation channel, not instead of it: an
invalidation drops named entries and revokes principals, an epoch retires
everything computed from one part of the data. A deployment uses either or
both.

### Raising an epoch with the change

```dart
await TomTransactionManager.runInTransaction((_) async {
  await roles.save(role);                               // the change
  await TomCacheEpochs.installed.raise('rights', tenantId); // in the same transaction
});
```

With `TomSqlCacheEpochs`, `raise` adds one to the epoch's row in the caller's
transaction, so it commits with the change it stands for and a rollback leaves
it as it was. Under `schema` tenancy the raise rides on the tenant's own
connection when that reaches the system table on the same server
(`TomFrameworkTable.transactionTarget`, which the job queue's enqueue uses too),
so the change and the raise commit in one branch. `raise` answers the new
epoch; an epoch never raised is 0.

A raise made inside a transaction is known on the nodes — this one included —
at their next read; one made outside a transaction is known on this node at
once. A node that must see its own raise at once calls `refresh()` after the
transaction.

### Tagging what is cached

```dart
final tag = TomCacheEpochs.installed.tag('rights', tenantId); // before reading
final rights = await computeRights(user);                     // from the data
await TomCache.toNameCacheAtEpoch('rights', user.id, rights, tag);
```

`tag` is taken **before** the data the value is computed from is read: a
change that commits while the value is computed then leaves it tagged with the
epoch before the change, and it is dropped once the node reads the raise. A
read (`fromNameCache`) of an entry whose epoch is no longer current answers a
miss, drops the entry and counts it in `tom_cache_lookups` as `retired`. An
entry built by hand carries a tag through `TomCacheEntry.atEpoch`. Taking a tag
puts its namespace among those the node reads.

The epoch store lives in the main isolate with the caches, as the invalidation
channel does: a tag is taken there.

### The epoch stores and their staleness bound

| Store | Reaches | `stalenessBound` |
| --- | --- | --- |
| `TomMemoryCacheEpochs` — the default | this process | zero; a raise counts at once, whether its transaction commits or not |
| `TomSqlCacheEpochs` | every node reading the same table | the poll interval (default two seconds), plus one query |

The **staleness bound** of `TomSqlCacheEpochs` is the poll interval: an entry
retired by a raise committed on any node is dropped on every node within the
poll interval plus one query. It works the same on a single node, which reads
its own table. Install it at start-up, before a value is tagged:

```dart
await TomCacheEpochs.install(TomSqlCacheEpochs.named('main'));
```

The table is `tom_cache_epoch` (`cacheEpochTable`), a system table: one row per
namespace and key, created on first use unless `createSchema: false`, with the
reference migration under `example/cache/migrations/`. A data source that is
not registered is refused with `cache.epoch.unknown_datasource`; a namespace
longer than 64 characters or a key longer than 191 with
`cache.epoch.name_too_long`.

| Key | Raised when |
| --- | --- |
| `cache.epoch.unknown_datasource` | `TomSqlCacheEpochs.named` names a data source that is not registered. A `TomCacheException` (`clientThrow: false`), carrying the name as `datasource` — a configuration error, best caught at start-up. |
| `cache.epoch.name_too_long` | `raise`, `tag` or `use` is given a namespace longer than 64 characters or a key longer than 191 — wider than their columns. Carries the name and the `length` allowed. |
| `cache.epoch.raise_unreported` | `TomSqlCacheEpochs.raise` cannot read back the row its increment wrote — a data source that does not answer what it was told to store. Carries the `table`, `namespace` and `key`. |

### One query per interval

Every `pollInterval` a node reads the epochs of all the namespaces it uses —
those it tagged values with, or named with `use` — with one `SELECT … WHERE
namespace IN (…)`, however many keys and caches there are. It drops the
entries the raised epochs retired and only then counts the read. A read that
fails is logged at warning level and tried again at the next interval; the
entries stay as they are meanwhile.

### The epoch age

`age` is how long ago the node last read the epochs. The installed store
reports it as the gauge `tom_cache_epoch_age_seconds` (`tomCacheEpochAgeMetric`).
An age past the staleness bound plus a query means the reads are failing and
the node may be serving values a raised epoch retired — the condition an alert
on the gauge watches for.

## Item-Authorization Answers

An application whose item authorizations live in a remote authority — Tom UAM
keeps who may view, comment on or edit which document — asks that authority
"which level does this user hold on this item?" and keeps the answer instead of
asking on every request. The answer stays good until the authority reports that
the item or the subject changed. This section is the receiving end of those
reports: a cache of the answers, an invalidation keyed by item and subject, and
two ways the reports arrive. The levels themselves are the kernel's item
permission levels (`TomItemType`); the client that asks the authority supplies
the answers and the feed reader.

### The answer cache

`TomItemAuthorizationCache` is a `TomCache` named
`TomItemAuthorizationCache.cacheName`. It lives on the main isolate like every
other cache — a worker's read and store are forwarded — and its entries are the
current tenant's.

| Call | Does |
| --- | --- |
| `install(timeToLive: …, maximumEntries: …, copyTimeToLive: …, maximumCopies: …)` | registers the cache; each answer is kept for `timeToLive` (five minutes by default) when no change names it, and the cache holds `maximumEntries` (10,000 by default). The local copies go to a second cache, `copyCacheName`, kept `copyTimeToLive` (twelve hours by default) and bounded by `maximumCopies` (1,000 by default) |
| `store(subject, item, level)` | caches `level` — `null` for "holds none" — as `subject`'s answer on `item` |
| `lookup(subject, item)` | the cached `TomCachedItemLevel`, or `null` on a miss; a cached "none" is `TomCachedItemLevel(null)`, not a miss |
| `lookupAccessible(subject, itemType, minimumLevel)` / `storeAccessible(…, itemIds)` | the cached ids of the items of a type the subject reaches at a minimum level — the input of a row scope |
| `lookupCopy(subject, itemType)` / `storeCopy(…, levels)` | the subject's **local copy** of a type: the level it holds on every item it reaches, so an item the copy does not hold is one it does not reach |
| `invalidateLocally(qualifiedItem, subject)` | drops the matching answers on this node, with the accessible-item lists and local copies of the subject — or every subject — for the item's type, or every type for `*`; `apply` calls it |
| `generation` | counts the invalidations applied on this isolate, so a reader stores an answer only when none arrived while it asked |
| `uninstall()` | removes the cache — test support |

An item is named by its resource key, `<type>:<id>`; a subject by the id the
authority names it by in its change reports — the user's id. The client that
fills the cache is `TomItemAuthorizationClient` in the
[item_authorization](item_authorization.md) module. Neither may
contain a NUL character, which separates them in the stored key.

`TomCache.removeWhere(test)` is what makes an invalidation by item and subject
possible: it drops every entry whose stored key passes `test`, through
`removeEntry`, and answers how many.

### Dropping answers by item and subject

`TomCacheInvalidator.invalidateItemAuthorization(item, subject: subject)` drops
the answers on every node, like every other invalidation:

| `item` | Drops the answers on |
| --- | --- |
| `document:a1` | that item |
| `document:finance/*` | every item whose key starts with `document:finance/` — a category, a folder |
| `*` | every item of the tenant |

A `subject` narrows the drop to that subject's answers; without one every
subject's answers on the matching items go. Raised in a tenant's context, the
item is qualified by the tenant, so one tenant's report never drops another
tenant's answers. The pattern grammar is the one item permission levels use.

The accessible-item lists and the local copies go with any drop that reaches
their type: a change on an item of the type that names their subject — or no
subject — drops them, and `*` drops them for every type. That is how a change
the authority cannot pin to items reaches them: a user who joins or leaves a
group, or a delegation to the user that starts or ends, is reported as `*` for
that user, and every answer, list and copy of that user goes.

### The webhook

`TomItemAuthorizationWebhook` verifies one `itemAuthorization.changed`
delivery and raises an item invalidation for each change it carries. The
application's own endpoint hands it the headers and the raw body:

```dart
final webhook = TomItemAuthorizationWebhook(
  [subscriptionSecret], // two during a rotation
  tenantId: tenantId, // the subscription's tenant, when it is one
);
final applied = await webhook.receive(requestHeaders, requestBody);
```

A delivery carries three headers, read in any case:

| Header | Content |
| --- | --- |
| `x-tom-event-id` | the event id |
| `x-tom-timestamp` | when it was sent, in seconds since the epoch |
| `x-tom-signature` | `sha256=` and the hex HMAC-SHA256 of `<event id>.<timestamp>.<body>`, keyed by the subscription's secret |

`TomItemAuthorizationWebhook.sign(secret, eventId, timestamp, body)` computes
the signature, which is what a sender — or a test — needs. It is the webhook
transport's signature (`TomWebhookSigner`, messaging module): the receiver
verifies with that signer, its first secret the current one and its second
the previous one. The body is
`{"type": "itemAuthorization.changed", "changes": [...]}`, each change as
`TomItemAuthorizationChange.fromJson` reads it:
`{"item": "document:42", "subject": "u-7", "subjectKind": "user"}`. A change for
a group or another kind of subject changes the answers of members the
application cannot list, so it drops every subject's answers on the item.
Other event types are accepted and ignored, so one endpoint can receive all of
a subscription's events. `receive` answers how many changes it applied.

| Key | Raised when |
| --- | --- |
| `error.item_authorization.webhook.signature_invalid` | a header is missing, or the signature matches none of the secrets |
| `error.item_authorization.webhook.timestamp_stale` | the timestamp lies further than `tolerance` (five minutes) from now, so a captured delivery cannot be replayed later |
| `error.item_authorization.webhook.payload_invalid` | the body is not an event, or a change names no item |

Each is a `TomItemAuthorizationWebhookException`, which the endpoint answers
with a client error; the authority then retries.

### The change feed

A webhook can be lost, and needs the application reachable from the authority.
`TomItemAuthorizationFeedFollower` is the catch-up: it reads the authority's
change feed since its cursor and raises an item invalidation for each change.
The function that reads the feed comes from the authority's client:

```dart
final follower = TomItemAuthorizationFeedFollower(
  (cursor) => readChangeFeed(cursor), // the client's call
  pollInterval: const Duration(seconds: 30),
  tenantId: tenantId,
);
await follower.start();
```

The function answers a `TomItemAuthorizationChangePage` — the `changes`, the
`nextCursor` and whether more changes wait (`hasMore`) — and throws
`TomItemAuthorizationFeedExpiredException`
(`error.item_authorization.feed.cursor_expired`) for a cursor older than the
feed keeps.

- **The first poll takes the current position** by asking with no cursor, and
  then drops every answer of the tenant: whatever changed before that position
  is out of reach. The order matters — an answer cached after the position was
  taken is still ahead of the cursor.
- **Each poll reads until no more changes wait**, raises their invalidations,
  and advances the cursor only after a page is applied, so a failure — logged
  at warning level — makes the next poll read the same page again.
- **An expired cursor** starts over as the first poll does.
- **The cursor lives in the follower.** A restarted node pays one full drop of
  its tenant's answers.

Running the follower on every node is correct, since dropping an answer twice
is harmless; one per cluster is enough. Run the webhook and the follower
together: the webhook for speed, the feed for what the webhook missed.

### How long a revoked share keeps granting

| Path | Delay until every node stops granting |
| --- | --- |
| webhook delivered | the invalidation channel's `stalenessBound` (two seconds with the SQL channel, one second as stated by the bus channel) |
| webhook lost, feed followed | `follower.stalenessBound`: the poll interval plus the channel's bound — 32 seconds with the defaults |
| neither | the cache's `timeToLive`, five minutes by default; for a local copy its `copyTimeToLive`, twelve hours by default |

## Core Components

- **`TomCache`** — the cache and its static accessor helpers. Instance methods
  `getEntry` / `putEntry` / `removeEntry` implement the MRU bookkeeping and are
  *structural* — see [Two reads, and only one of them
  expires](#two-reads-and-only-one-of-them-expires); `clear` empties the map
  and the chain together, `removeWhere` drops the entries a test selects; `createTimers` / `stopTimers` manage the background
  timers.
- **`TomCacheEntry`** — value object: the cached `value`, which is non-nullable,
  and its `deletionTime`.
- **`TomCacheManager`** — the per-isolate registry and the `useInThisIsolate`
  switch.
- **`TomCacheException`** — raised on a missing cache or a type mismatch;
  `clientThrow: false` by default, since neither is the caller's business.
- **`TomCacheStoreMessage` / `TomCacheRemoveMessage` / `TomCacheRetrieveMessage`**
  — the cross-isolate commands.
- **`TomCacheInvalidator`** — the cluster-wide entry point: `install`,
  `revokePrincipal`, `invalidateCacheEntry`, `invalidateCache`,
  `invalidateItemAuthorization`, `raise`,
  `apply`, `reset`, `channel` and `nodeId`.
- **`TomCacheInvalidation` + `TomInvalidationKind`** — one invalidation and what
  it invalidates; `TomCacheInvalidateMessage` carries one from a worker.
- **`TomInvalidationChannel`** — the transport seam, with
  `TomLocalInvalidationChannel` (the default), `TomSqlInvalidationChannel`
  (the polled log, read through `TomCacheInvalidationRow`) and
  `TomBusInvalidationChannel` (a message bus, with `tomInvalidationTopic`).
- **`TomInvalidationLog` / `TomMemoryInvalidationLog`** — where the bus channel
  remembers the revocations in force; `TomSqlInvalidationChannel` is one too.
- **`invalidationTable` / `invalidationTableDdl` / `defaultInvalidationTable`**
  — the log's single declaration.
- **`TomCacheEpochs`** — the epoch store: `install`, `installed`, `reset`,
  `raise`, `tag`, `use`, `epochOf`, `isCurrent`, `refresh`, `age` and
  `stalenessBound`; `TomMemoryCacheEpochs` (the default) and
  `TomSqlCacheEpochs` (the table, read through `TomCacheEpochRow`), with
  `TomCacheEpochTag` on each tagged entry and
  `cacheEpochTable` / `cacheEpochTableDdl` / `defaultCacheEpochTable` as the
  table's declaration.
- **`TomItemAuthorizationCache` + `TomCachedItemLevel`** — the answers a remote
  authority gave on items, keyed by item and subject, the accessible-item lists
  and the local copies.
- **`TomItemAuthorizationChange` / `TomItemAuthorizationChangePage`** — what the
  authority reports, one change and one page of the feed.
- **`TomItemAuthorizationWebhook` / `TomItemAuthorizationFeedFollower`** — the
  two ways the reports arrive, with `TomItemAuthorizationWebhookException` and
  `TomItemAuthorizationFeedExpiredException`.

## Not Yet Implemented

The module's two standing decisions — what `getEntry` answers, and the cost of
a crossing — are stated where the behaviour is, under [Expiry and
Bounds](#expiry-and-bounds) and [Isolate Model](#isolate-model) respectively.

## Verification

`example/cache/cache_example.dart` walks the module in ten steps, in the main
isolate and with no setup of any kind — store and read, expiry, the entry that
never expires, LRU eviction, the type cache, the mismatch, the refusal of a
`null`, an entry carrying its own lifetime, stopping the timers, and replacing
the manager. Those ten steps are reproduced above as the
[Walkthrough](#walkthrough). Every step checks
its own result through the shared `example/_support/check.dart` and the run
fails when one does not hold, so a green run is a verification rather than a
transcript — see
[A green run is a verification](../README.md#a-green-example-run-is-a-verification)
for why that helper throws instead of asserting, and what holds the property
for every example at once.

`test/cache_test.dart` covers it end to end in one process — the static helpers
and the raw entry accessors, expiry and bounds, the MRU chain across evictions,
sweeps and clears (including a differential check against a naive LRU of the
same bound under a randomised operation mix), the timer lifecycle, the
`clientThrow` decision at all four raise sites, and the cross-isolate forwarding
against a **real spawned `TomWorker`** rather than a stubbed transport, which is
the only way to establish that an argument survives the crossing. It needs no
external server and carries no tag, so all of it runs in the default
`testkit :test`.

Cross-node invalidation has two suites. `test/cache_invalidation_test.dart`
needs no database: a fake channel plays the other node, recording what this
node publishes and delivering "remote" invalidations through the callback the
invalidator gave it — revocation and its second-granularity comparison, a
publish failure that still revokes here, entry and cache invalidations, channel
replacement and the retention sweep. `test/item_authorization_invalidation_test.dart`
covers the item answers the same way: drops by item, pattern, subject and
tenant, published and received; local copies kept apart per tenant and
dropped by type, subject, `*` for a user, and tenant; the webhook's signature, rotation, tolerance,
payload and group subjects; and the feed follower's position, pages, expired
cursor and failed read. `test/cache_invalidation_db_test.dart`,
tagged `db`, runs `TomSqlInvalidationChannel` against MariaDB or PostgreSQL: own-origin rows
skipped, the start-up catch-up of revocations in force, retention pruning, and
a revoked item share that drops the cached answer on the reading node, and a
grant revoked on one node refused on a second — a spawned isolate, whose
static caches are its own — within the poll interval, and the table as the bus
channel's log: revocations within the retention only, applied by a node
starting later.

Cache epochs have two suites. `test/cache_epochs_test.dart` needs no database:
the memory store's raises and tags, names too long, the age, the sweep that
drops tagged entries in every cache while leaving the rest, a value tagged
before a raise and stored after it reading as a miss and counted `retired`,
and installing. `test/cache_epochs_db_test.dart`, tagged `db`, runs
`TomSqlCacheEpochs` against MariaDB or PostgreSQL: raises counting from 1, a
raise stored with its committed transaction and known after the next read, a
rolled-back raise leaving nothing, one query reading every namespace in use,
the bound and the poll, a single node dropping its own retired entries, and an
epoch raised in a committed transaction on one node dropping a second node's
entries — a spawned isolate — within the poll interval, where a rolled-back
raise before it changed nothing.

`test/bus_invalidation_channel_test.dart` runs `TomBusInvalidationChannel` over
the in-memory bus, with no broker and no database: BI-1 an invalidation reaches
every other node, and not its own; BI-2 a grant revoked on one node is refused
on the other within the channel's bound; BI-3 a node starting later applies the
revocations still in force from the log; BI-4 a stopped node leaves nothing
behind on the bus; BI-5 the memory log keeps revocations for its retention;
BI-6 the bound is stated, a second by default; BI-7 an invalidation survives
its JSON form. Over a real broker, `tom_core_message_bus_nats`'s NB-V1 runs the
channel between two isolates over NATS: a grant revoked on one node is refused
on the other within the channel's bound.

The two are linked in both directions — the example's header names the suite,
and the suite runs the example, under exactly the command that header documents,
requiring exit 0. The suite also holds the [Walkthrough](#walkthrough) to the
example, counting the numbered steps in one and the subsections in the other and
failing when they disagree, so the pairing the walkthrough claims cannot quietly
stop being true. The module readme's "Quick start" is run too, by
`test/readme_quick_start_test.dart`, which does the same for every module in the
package: it extracts the `dart` block under that heading and runs it under a
watchdog. The regression it guards here is a program that never returns — this
module is the one that makes that easy — and a hang reported as a hang says less
than a hang reported as a named failure.

So each of this module's prose artefacts is falsifiable from the suite: the
example, the walkthrough above and the readme's quick start. None of them can
drift quietly while nobody is reading.

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:async` | dart | `bus_invalidation_channel.dart`, `cache_invalidation.dart`, `item_authorization_changes.dart`, `server_cache.dart`, `sql_cache_epochs.dart`, `sql_invalidation_channel.dart` | `Future`, `Timer`, `Zone` |
| `dart:convert` | dart | `item_authorization_changes.dart` | `jsonDecode`, for a webhook body |
| `dart:isolate` | dart | `server_cache.dart` | `Isolate` |
| `dart:math` | dart | `cache_invalidation.dart` | `Random.secure`, for the per-process `nodeId` |
| `meta` | package | `cache_epochs.dart` | `@immutable` and `@protected` |
| `tom_core_kernel` | package | 7 of 10 files | `TomWorker`, `TomCommand`, `TomTenantContext`, and the logging helpers; `tomNow` / `tomSystemNow`, the clocks its time reads go through |
| `tom_core_message_bus` | package | `bus_invalidation_channel.dart` | `TomMessageBus` and `TomBusSubscription`, which the bus channel publishes and subscribes through |
| [authorization](authorization.md) | module | `bus_invalidation_channel.dart`, `cache_invalidation.dart`, `sql_invalidation_channel.dart` | `TomAuthorizationCache` — `revokeLocally`, which a principal invalidation applies, and `revocationRetention`, the default retention of the SQL channel and of `TomMemoryInvalidationLog` |
| [datasources](datasources.md) | module | `cache_epoch_sql.dart`, `invalidation_sql.dart`, `sql_cache_epochs.dart`, `sql_invalidation_channel.dart` | `TomFrameworkTable` (the tables' declarations, `transactionTarget`), `TomSchemaProvisioning`, `TomDataSource` and `TomDataSourceInfo` (named data sources), `parseSqlInstant` |
| [little_things](little_things.md) | module | `item_authorization_changes.dart`, `server_cache.dart` | `TomServerException`, the base of `TomCacheException` and the item-authorization exceptions |
| [messaging](messaging.md) | module | `item_authorization_changes.dart` | `TomWebhookSigner`, which verifies a delivery's signature, and `TomMessagingException`, its refusals |
| [object_persistence](object_persistence.md) | module | `sql_cache_epochs.dart`, `sql_invalidation_channel.dart` | `TomDbTable` / `TomDbColumn` on `TomCacheInvalidationRow` and `TomCacheEpochRow` |
| [transactions](transactions.md) | module | `sql_cache_epochs.dart` | `TomTransactionManager` — the current transaction a raise joins, and the scopes the schema and the reads run in |
