# ratelimit

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

Request rate limiting for a Tom server. A **rule** admits at most so many
requests per window, counted per signed-in user, per API key, per client
address, per tenant, per calling client, per account or per target address —
or several at once (`per: [account, address]`); a request over a rule is
answered `429 Too Many Requests` with `Retry-After`, and an admitted one
carries `RateLimit-*` headers.

**Operations and classes.** A rule may select named operations, operation
classes and the state a call runs in (`anonymous`, `pendingSignIn`,
`session`) instead of paths; it is counted once the operation is known — by
the endpoint pipeline after the arguments are bound, and by
`TomRateLimits.enforce` for what an operation does inside (a code sent to an
address). The class registry (`classes:`) declares each class's scope, limit
and window — a class without a limit counts nothing — and the operation
registry (`operations:`) the class of each operation, per state where it
differs (`enrolSecondFactor`: `authentication` in a pending sign-in,
`administration` in a session). A refused operation of a registry contract is
answered in its error arm when `operationRefusal` is installed; a protocol
binding and a standard protocol's endpoint (SCIM) answer `429`. Each rule
fails open or closed when the shared store does not answer (`failOpen`).

**Nothing is limited until a deployment says so** — a framework cannot know an
application's traffic. Rules come from the `rateLimits` configuration key or
`TomRateLimits.install`. Each key is a sliding-window counter, kept in this
process by default (so N nodes admit up to N times a limit) or in a table every
node shares. The middleware sits inside authentication, where the principal and
the API key it counts by are known; behind a proxy the client address is read
from `X-Forwarded-For` only when the peer lies in a trusted proxy range.

**Before anything else, the address.** The address guard is the outermost layer
of a server: an address in a **deny** range — or outside the **allow** ranges,
when any are set (deny beats allow) — is refused before it is authenticated,
logged or measured, with `403` or the connection closed without an answer. With
**blocks** configured, an address a blocking rule refuses is blocked (every
`address` rule unless it says `blocks: false`, which only answers `429`): 24 hours
the first time, 48 the second, a week the third, each further block twice the
one before (all configurable). Blocks are kept in this process or in the
`tom_rate_limit_block` table, so a restart lifts none; an operator lists and
lifts them through `TomAddressBlocks` (`list`, `lift`). Ranges are CIDR, IPv4
and IPv6, and the trusted proxies are ranges too.

## Key types

| Type | Responsibility |
| --- | --- |
| `TomRateLimits` | The rules, the limiter and the trusted proxies. `fromConfiguration` reads `rateLimits`; `install` / `reset` / `current`; `check` counts a request; `headersOf` and `tooManyRequests` are the responses. |
| `TomRateLimitRule` · `TomRateLimitScope` | One limit — name, scope, limit, window, optional path prefixes, whether it blocks the address (`blocks`, default for `address` rules only) — and what it counts by: `principal`, `apiKey`, `address`, or `key`, a part of the request the application names (`keyOf`, `headerKey`; counted by its SHA-256). |
| `TomRateLimitClass` · `TomRateLimitOperation` · `TomRateLimitOperations` | The class registry and the operation registry: which class each operation counts in, per call state, and the keys read from its arguments. |
| `TomRateLimitCall` · `TomRateLimitCallState` · `TomRateLimitRefusal` · `TomRateLimitedException` | One call being counted, the state it runs in, a refusal, and what `enforce` throws. |
| `TomRateLimitDecision` | One counted request's outcome; `slidingWindow` is the arithmetic both limiters share. |
| `TomRateLimiter` · `TomMemoryRateLimiter` · `TomSqlRateLimiter` | Where the counts live: this process, or the shared `tom_rate_limit` table, counted with one atomic statement per request. |
| `TomClientAddress` | The address an `address` rule counts by, and the one the filters and blocks judge. |
| `TomCidrRange` · `TomAddressFilters` | An address range in CIDR notation; the deny and allow lists. |
| `TomAddressBlocks` · `TomAddressBlockPolicy` · `TomAddressBlock` | The escalating blocks — `block`, `blockedUntil`, `list`, `lift`, `expire` —, how long they last, and one record. |
| `TomAddressBlockStore` · `TomMemoryAddressBlockStore` · `TomSqlAddressBlockStore` | Where blocks live: this process, or the shared `tom_rate_limit_block` table. |
| `TomAddressRefusal` · `TomAddressRefusalReason` | How an address refusal is answered (`close`, `forbidden`) and why it was made (`denied`, `notAllowed`, `blocked`). |
| `tomAddressGuardMiddleware` | The outermost middleware of `TomServer`: refuses a denied or blocked address before anything else. |
| `tomRateLimitMiddleware` | The middleware `TomServer` installs inside the authentication middleware. |
| `TomRateLimitException` · `TomAddressRangeException` | `rate_limit.exceeded`, `rate_limit.address.refused` and the `rate_limit.config.*`, `rate_limit.address.*` and `rate_limit.blocks.*` refusals. |

## Quick start

```dart
import 'package:tom_core_server/tom_core_server.dart';

Future<void> main() async {
  final rule = TomRateLimitRule(
    name: 'keys',
    scope: TomRateLimitScope.apiKey,
    limit: 2,
    window: const Duration(minutes: 1),
  );
  final limiter = TomMemoryRateLimiter();

  for (var i = 1; i <= 3; i++) {
    final decision = await limiter.hit('keys|k1', rule);
    print('request $i: allowed=${decision.allowed} '
        'remaining=${decision.remaining}');
    if (!decision.allowed) {
      print('Retry-After: ${decision.retryAfterSeconds}');
      print(TomRateLimits.headersOf(decision)['RateLimit-Remaining']); // 0
    }
  }

  // Another key has a budget of its own.
  print((await limiter.hit('keys|k2', rule)).allowed); // true
}
```

In a server the limiter is not called by hand: install the rules —
`TomRateLimits.install(TomRateLimits(rules: [rule]))`, or a `rateLimits` block in
the configuration — and the middleware counts every request.

The address side, configured under the same key:

```yaml
rateLimits:
  trustedProxies: [10.0.0.0/8]
  rules:
    - { name: burst, per: address, limit: 10, windowSeconds: 1, anonymousOnly: false }
  addressFilters:
    deny: [203.0.113.0/24]          # refused with 403 (response: forbidden)
    allow: []                       # when set, only these ranges are served
  blocks:
    durationsHours: [24, 48, 168]   # then twice the one before
    store: sql                      # kept in tom_rate_limit_block
    datasource: main
```

**Metrics.** Every refusal is counted in `tom_rate_limit_refusals`
(`tomRateLimitRefusalsMetric`) by rule and tenant, `none` (`tomNoTenantLabel`)
outside any; every count the store could not take in
`tom_rate_limit_store_failures` by rule and outcome; every request refused by its address in
`tom_rate_limit_address_refusals` by reason, every block in
`tom_rate_limit_blocks` by rule and every lift in `tom_rate_limit_block_lifts`
— see [`doc/metrics.md`](../../../../doc/metrics.md).

See [`doc/ratelimit.md`](../../../../doc/ratelimit.md) for the configuration, the
scopes, operations and classes, the sliding-window algorithm, per-node and shared counting, the
client address behind proxies, the address filters and blocks, the response
headers and starting values, and
`example/ratelimit/rate_limit_example.dart` for a service account's API key
counted, refused, rotated and revoked through the server's own middlewares,
checking its own results. `test/ratelimit_test.dart` and
`test/ratelimit_address_test.dart` cover the module without a database,
`test/ratelimit_operation_classes_test.dart` the class and operation
registries, the
latter through a running `TomServer` too, and
`test/ratelimit_api_keys_db_test.dart` (tagged `db`) runs the shared limiter
across two nodes and the block store across a restart against MariaDB or
PostgreSQL. `test/examples_test.dart` runs
the example.

---

Part of [`tom_core_server`](../../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
