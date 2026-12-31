/// Request rate limiting: per principal, per API key and per client address,
/// answered with `429 Too Many Requests` and `Retry-After`.
///
/// ## Nothing is limited until a deployment says so
///
/// A framework cannot know an application's traffic, so no rule ships enabled:
/// limits are configured (`rateLimits:` in the server configuration, or
/// [TomRateLimits.install]). Starting values that suit a typical API are 100
/// requests a minute per principal, 600 per API key and 60 per anonymous
/// address; `doc/ratelimit.md` explains each.
///
/// ## How a request is counted
///
/// Each rule keys a request by what its scope names — the signed-in user, the
/// API key, the client address, or a part of the request the application
/// names (a header, a token, a path segment) — and counts it in a **sliding
/// window**: the
/// count of the current fixed window plus the previous window's count weighted
/// by how much of it still overlaps the sliding one. That is the standard
/// sliding-window counter; it needs two numbers per key rather than a log of
/// every request, and is exact when the traffic is even across a window.
///
/// A request is counted **before** it is checked, refused or not, which is what
/// keeps the shared limiter atomic across nodes with one `INSERT … ON DUPLICATE
/// KEY UPDATE`. A caller that keeps retrying before its `Retry-After` therefore
/// extends its own wait — the behaviour a limit exists to produce.
///
/// ## Where the count lives
///
/// [TomMemoryRateLimiter], the default, counts in this process: on a cluster of
/// N nodes behind a load balancer a caller gets up to N times the configured
/// limit. A deployment that needs one global limit installs
/// `TomSqlRateLimiter`, which counts in a table every node shares.
///
/// ## Before anything else: the address
///
/// [tomAddressGuardMiddleware] is the outermost layer of a server's pipeline.
/// It refuses a request from an address the [TomAddressFilters] deny, or from
/// one [TomAddressBlocks] blocked for exceeding a blocking rule (every
/// `address` rule unless it says `blocks: false`) — before the request is
/// authenticated, logged or measured. A block escalates: 24 hours, 48 hours,
/// a week, then twice the one before. A rule with `blocks: false` only
/// answers `429`, and serves the address again when its window allows.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../authentication/api_keys.dart';
import '../configuration/base_server_configuration.dart';
import '../datasources/datasource_initialization.dart';
import '../little_things/server_exception.dart';
import '../little_things/error_response.dart';
import 'address_blocks.dart';
import 'address_ranges.dart';
import 'rate_limit_operations.dart';
import 'sql_address_block_store.dart';
import 'sql_rate_limiter.dart';

/// A failure of rate limiting or its configuration, keyed
/// `rate_limit.<area>.<condition>`.
class TomRateLimitException extends TomServerException {
  /// A failure with [key] and [defaultUserMessage].
  TomRateLimitException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.clientThrow = false,
  });
}

/// What a rule counts requests by.
enum TomRateLimitScope {
  /// The signed-in user: requests carrying a bearer token whose principal is
  /// authenticated. Keyed by tenant and username.
  principal,

  /// The API key a service account presented. Keyed by key id.
  apiKey,

  /// The client's address. Keyed by IP address; by default only requests with
  /// no authenticated principal are counted (see
  /// [TomRateLimitRule.anonymousOnly]).
  address,

  /// A part of the request the application names: what
  /// [TomRateLimitRule.keyOf] answers — an instance token, a mailbox
  /// recipient, a path segment. A request it answers null for is not counted.
  /// Keyed by the SHA-256 of the key, so a token never reaches a counter
  /// table.
  key,

  /// The tenant the call runs in (`TomTenantContext.currentId`, else the
  /// principal's). A call outside any tenant is not counted.
  tenant,

  /// The calling client: the token's `client_id` (or `azp`) claim, else the
  /// principal's application. A call without one is not counted.
  client,

  /// The account an unauthenticated call names — the username a sign-in
  /// enters — as the operation's [TomRateLimitOperation.keysOf] or the
  /// caller of [TomRateLimits.enforce] supplies it; else the signed-in
  /// principal's. Hashed in the counter key.
  account,

  /// The address a call is aimed at — the SMS number or e-mail address a code
  /// or a confirmation goes to — as the operation or the caller supplies it.
  /// Hashed in the counter key.
  target;

  /// The scope named [raw] (`principal`, `apiKey` / `api-key`, `address`,
  /// `key`, `tenant`, `client`, `account`, `target`).
  static TomRateLimitScope parse(String raw) {
    final normalized = raw.replaceAll(RegExp(r'[_\-\s]'), '').toLowerCase();
    for (final value in values) {
      if (value.name.toLowerCase() == normalized) return value;
    }
    throw TomRateLimitException(
      'rate_limit.config.unknown_scope',
      "Unknown rate-limit scope '$raw'; expected one of "
          "${values.map((v) => v.name).join(', ')}.",
      parameters: {'scope': raw},
    );
  }
}

/// One limit: at most [limit] requests per [window] per key of [scope] (and
/// [alsoPer]).
class TomRateLimitRule {
  /// The rule's name — part of every counter's key, and named in a refusal.
  final String name;

  /// What requests are counted by.
  final TomRateLimitScope scope;

  /// Further scopes the key combines with [scope]: `per: [account, address]`
  /// counts each account from each address. A call missing any of the values
  /// is not counted.
  final List<TomRateLimitScope> alsoPer;

  /// Every scope the key is made of: [scope], then [alsoPer].
  List<TomRateLimitScope> get scopes => [scope, ...alsoPer];

  /// The named operations the rule counts; empty for any.
  final List<String> operations;

  /// The operation classes the rule counts; empty for any.
  final List<String> classes;

  /// The call states the rule counts in; empty for every state.
  final List<TomRateLimitCallState> states;

  /// Whether a call is admitted when its count cannot be taken (the shared
  /// store does not answer). Default `false`: the rule fails closed and
  /// refuses it.
  final bool failOpen;

  /// Whether the rule is counted once the operation is known ([operations]
  /// or [classes] named) rather than by the path middleware.
  bool get selectsOperations => operations.isNotEmpty || classes.isNotEmpty;

  /// The requests allowed per [window].
  final int limit;

  /// The window the limit is measured over.
  final Duration window;

  /// The path prefixes the rule applies to; empty for every path.
  final List<String> pathPrefixes;

  /// For an [TomRateLimitScope.address] rule: whether only requests with no
  /// authenticated principal are counted. Default `true`, so that one office
  /// behind one address is limited per person once its people sign in.
  final bool anonymousOnly;

  /// Whether a refusal by this rule also blocks the requesting address
  /// ([TomRateLimits.blocks], when configured). Default `true` for an
  /// [TomRateLimitScope.address] rule and `false` for every other: a rule
  /// with `blocks: false` answers `429` and serves the address again once
  /// its window allows.
  final bool blocks;

  /// For a [TomRateLimitScope.key] rule: the key of a request — a header's
  /// value, a token, a path segment — or null for a request the rule does
  /// not count.
  final String? Function(Request request)? keyOf;

  /// A rule. [limit] must be positive and [window] longer than zero; a
  /// [TomRateLimitScope.key] rule needs [keyOf]. [blocks] defaults to whether
  /// [scope] is [TomRateLimitScope.address].
  TomRateLimitRule({
    required this.name,
    required this.scope,
    required this.limit,
    required this.window,
    this.alsoPer = const [],
    this.pathPrefixes = const [],
    this.operations = const [],
    this.classes = const [],
    this.states = const [],
    this.anonymousOnly = true,
    this.failOpen = false,
    bool? blocks,
    this.keyOf,
  }) : blocks = blocks ?? scope == TomRateLimitScope.address {
    if (limit <= 0 || window <= Duration.zero) {
      throw TomRateLimitException(
        'rate_limit.config.invalid_rule',
        "Rate-limit rule '$name' needs a positive limit and window, but has "
            '$limit per $window.',
        parameters: {'rule': name},
      );
    }
    if (scope == TomRateLimitScope.key && keyOf == null) {
      throw TomRateLimitException(
        'rate_limit.config.invalid_rule',
        "Rate-limit rule '$name' counts per key but names no key: give it "
            "keyOf (or 'header' in the configuration).",
        parameters: {'rule': name},
      );
    }
  }

  /// A [keyOf] reading the request header [name]: its value, or null when
  /// the request has none (or an empty one).
  static String? Function(Request request) headerKey(String name) => (request) {
    final value = request.headers[name];
    return value == null || value.isEmpty ? null : value;
  };

  /// Whether the rule applies to a request for [path].
  bool appliesTo(String path) =>
      pathPrefixes.isEmpty || pathPrefixes.any(path.startsWith);

  /// Whether the rule counts [call]: its operation among [operations], its
  /// class among [classes] and its state among [states], each when named.
  bool appliesToCall(TomRateLimitCall call) =>
      (operations.isEmpty || operations.contains(call.operation)) &&
      (classes.isEmpty || classes.contains(call.rateLimitClass)) &&
      (states.isEmpty || states.contains(call.state));

  /// The scopes written as [raw] — one name or a list — for [owner].
  static List<TomRateLimitScope> scopesOf(Object? raw, String owner) {
    if (raw == null) return const [];
    final names = raw is List ? raw : [raw];
    return [for (final n in names) TomRateLimitScope.parse('$n')];
  }
}

/// The outcome of counting one request against one rule.
class TomRateLimitDecision {
  /// Whether the request is within the limit.
  final bool allowed;

  /// The rule's limit.
  final int limit;

  /// How many more requests the window admits now.
  final int remaining;

  /// When the counting window resets.
  final Duration reset;

  /// How long to wait before the next request is admitted; zero when
  /// [allowed].
  final Duration retryAfter;

  /// A decision.
  const TomRateLimitDecision({
    required this.allowed,
    required this.limit,
    required this.remaining,
    required this.reset,
    required this.retryAfter,
  });

  /// The decision of a sliding-window counter whose current window holds
  /// [current] requests (this one included) and whose previous window held
  /// [previous], [elapsed] into a [window] of [limit].
  ///
  /// The one place the arithmetic lives, so the in-process and the shared
  /// limiter cannot disagree about what a count means.
  factory TomRateLimitDecision.slidingWindow({
    required int limit,
    required Duration window,
    required Duration elapsed,
    required int current,
    required int previous,
  }) {
    final w = window.inMicroseconds;
    final e = elapsed.inMicroseconds.clamp(0, w);
    final weight = (w - e) / w;
    final estimate = previous * weight + current;
    final reset = Duration(microseconds: w - e);
    if (estimate <= limit) {
      return TomRateLimitDecision(
        allowed: true,
        limit: limit,
        remaining: max(0, (limit - estimate).floor()),
        reset: reset,
        retryAfter: Duration.zero,
      );
    }
    // The wait until a next request would be admitted: within this window
    // when only the previous window's weight is in the way, otherwise into the
    // next one, where this window becomes the weighted previous.
    double waitMicros;
    if (current + 1 > limit) {
      final share = (limit - 1) / current;
      waitMicros = (w - e) + (share >= 1 ? 0 : w * (1 - share));
    } else {
      waitMicros = (w - e) - w * (limit - 1 - current) / previous;
    }
    return TomRateLimitDecision(
      allowed: false,
      limit: limit,
      remaining: 0,
      reset: reset,
      retryAfter: Duration(microseconds: max(0, waitMicros.ceil())),
    );
  }

  /// The refusal of a call [rule] could not count (its store does not
  /// answer) and that it fails closed on: retry after the rule's window, at
  /// most a minute.
  factory TomRateLimitDecision.unavailable(TomRateLimitRule rule) {
    final wait = rule.window < const Duration(minutes: 1)
        ? rule.window
        : const Duration(minutes: 1);
    return TomRateLimitDecision(
      allowed: false,
      limit: rule.limit,
      remaining: 0,
      reset: wait,
      retryAfter: wait,
    );
  }

  /// [retryAfter] as whole seconds, at least one — the value of a
  /// `Retry-After` header.
  int get retryAfterSeconds =>
      max(1, (retryAfter.inMilliseconds / 1000).ceil());
}

/// Counts requests per key.
abstract class TomRateLimiter {
  /// Counts one request for [bucket] under [rule] and decides it.
  Future<TomRateLimitDecision> hit(String bucket, TomRateLimitRule rule);
}

/// The default limiter: sliding-window counters in this process.
///
/// **Per node.** Behind a load balancer of N nodes a caller gets up to N times
/// the configured limit; install a `TomSqlRateLimiter` for one shared limit.
class TomMemoryRateLimiter implements TomRateLimiter {
  /// A limiter whose idea of the present is [clock].
  TomMemoryRateLimiter({DateTime Function()? clock}) : _clock = clock ?? tomNow;

  final DateTime Function() _clock;
  final Map<String, _Counter> _counters = {};
  int _hits = 0;

  /// How many keys have a counter. Test-support.
  int get size => _counters.length;

  @override
  Future<TomRateLimitDecision> hit(String bucket, TomRateLimitRule rule) async {
    final now = _clock().microsecondsSinceEpoch;
    final w = rule.window.inMicroseconds;
    final index = now ~/ w;
    if (++_hits % 1024 == 0) _prune(now);
    final counter = _counters[bucket];
    final int previous;
    final int current;
    if (counter == null || counter.index < index - 1) {
      previous = 0;
      current = 1;
    } else if (counter.index == index - 1) {
      previous = counter.count;
      current = 1;
    } else {
      previous = counter.previous;
      current = counter.count + 1;
    }
    _counters[bucket] = _Counter(index, current, previous, w);
    return TomRateLimitDecision.slidingWindow(
      limit: rule.limit,
      window: rule.window,
      elapsed: Duration(microseconds: now - index * w),
      current: current,
      previous: previous,
    );
  }

  /// Drops counters whose two windows have both passed.
  void _prune(int now) => _counters.removeWhere(
    (_, counter) => counter.index < now ~/ counter.window - 1,
  );

  /// Discards every counter. Test-support.
  void clear() => _counters.clear();
}

class _Counter {
  _Counter(this.index, this.count, this.previous, this.window);

  final int index;
  final int count;
  final int previous;
  final int window;
}

/// Which address a request came from.
abstract final class TomClientAddress {
  /// The request context key shelf's server adapter stores the connection
  /// information under.
  static const String connectionInfoKey = 'shelf.io.connection_info';

  /// The client address of [request], or `null` when it cannot be told.
  ///
  /// The socket's peer, unless that peer lies in one of [trustedProxies]: then
  /// the `X-Forwarded-For` chain is read from the right, skipping addresses in
  /// a trusted range, and the first address no trusted proxy appended is the
  /// client. The header is never believed from an untrusted peer — anyone can
  /// send one, and a limit keyed by a header the caller writes is no limit.
  static String? of(
    Request request, {
    List<TomCidrRange> trustedProxies = const [],
  }) {
    final info = request.context[connectionInfoKey];
    final peer = info is HttpConnectionInfo ? info.remoteAddress.address : null;
    bool trusted(String address) => tomAddressInRanges(address, trustedProxies);
    if (peer == null || !trusted(peer)) return peer;
    final forwarded = request.headers['x-forwarded-for'];
    if (forwarded == null) return peer;
    final chain = forwarded
        .split(',')
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .toList();
    for (final address in chain.reversed) {
      if (!trusted(address)) return address;
    }
    return chain.isEmpty ? peer : chain.first;
  }
}

/// The configured rules and the limiter that counts for them.
class TomRateLimits {
  /// The configuration key the rules are read from.
  static const String configurationKey = 'rateLimits';

  /// The rules, each applied to every request it covers.
  final List<TomRateLimitRule> rules;

  /// What counts the requests.
  final TomRateLimiter limiter;

  /// The address ranges of the proxies whose `X-Forwarded-For` is believed
  /// (see [TomClientAddress.of]).
  final List<TomCidrRange> trustedProxies;

  /// The deny and allow lists [tomAddressGuardMiddleware] applies; `null` for
  /// none.
  final TomAddressFilters? addressFilters;

  /// The escalating blocks of addresses that exceed a blocking rule
  /// ([TomRateLimitRule.blocks]); `null` when an exceeded rule only answers
  /// `429`.
  final TomAddressBlocks? blocks;

  /// The operation registry: the class each named operation counts in.
  final TomRateLimitOperations operations;

  /// The class registry: every class an operation may name, counted or not.
  final List<TomRateLimitClass> classes;

  /// How a refused named operation is answered — the contract's error arm —
  /// instead of the default `429`; `null` for the `429`. Never used on a
  /// protocol binding or by the path middleware.
  final TomRateLimitOperationRefusal? operationRefusal;

  /// Every rule: [rules], then one per counted class of [classes].
  final List<TomRateLimitRule> _allRules;

  /// Limits applying [rules] and the rules of the counted [classes], counted
  /// by [limiter] (in this process by default), with the optional
  /// [addressFilters], [blocks], the operation registry [operations] and the
  /// refusal answer of a named operation [operationRefusal].
  TomRateLimits({
    this.rules = const [],
    TomRateLimiter? limiter,
    this.trustedProxies = const [],
    this.addressFilters,
    this.blocks,
    TomRateLimitOperations? operations,
    this.classes = const [],
    this.operationRefusal,
  }) : limiter = limiter ?? TomMemoryRateLimiter(),
       operations = operations ?? TomRateLimitOperations(),
       _allRules = [...rules, for (final c in classes) ?c.toRule()] {
    final classNames = {for (final c in classes) c.name};
    if (classNames.isNotEmpty) {
      for (final operation in this.operations.all) {
        for (final name in [
          ?operation.rateLimitClass,
          ...operation.classByState.values,
        ]) {
          if (!classNames.contains(name)) {
            throw TomRateLimitException(
              'rate_limit.config.unknown_class',
              "Operation '${operation.name}' counts in the class '$name', "
                  'which the class registry does not declare.',
              parameters: {'operation': operation.name, 'class': name},
            );
          }
        }
      }
    }
    final names = <String>{};
    for (final rule in _allRules) {
      if (!names.add(rule.name)) {
        throw TomRateLimitException(
          'rate_limit.config.duplicate_rule',
          "Two rate-limit rules are named '${rule.name}'; a name keys the "
              'counters, so it must be unique.',
          parameters: {'rule': rule.name},
        );
      }
    }
  }

  /// Every rule counted: [rules] and the rules of the counted classes.
  List<TomRateLimitRule> get allRules => List.unmodifiable(_allRules);

  static TomRateLimits? _current;

  /// The installed limits, or `null` — no limits.
  static TomRateLimits? get current => _current;

  /// Installs [limits] for the request pipeline.
  static void install(TomRateLimits limits) => _current = limits;

  /// Removes the installed limits.
  static void reset() => _current = null;

  /// Reads the limits from the `rateLimits:` configuration key, or `null` when
  /// the key is absent.
  ///
  /// ```yaml
  /// rateLimits:
  ///   limiter: memory            # or: sql (with datasource:)
  ///   trustedProxies: [10.0.0.0/8]
  ///   rules:
  ///     - { name: users, per: principal, limit: 100, windowSeconds: 60 }
  ///     - { name: keys, per: apiKey, limit: 600, windowSeconds: 60 }
  ///     - { name: anonymous, per: address, limit: 60, windowSeconds: 60 }
  ///     # refuses without blocking the address:
  ///     - { name: pairing, per: address, limit: 20, windowSeconds: 3600,
  ///         paths: [/v1/pair/], blocks: false }
  ///     # counts per value of a header; a request without it is not counted:
  ///     - { name: puts, per: key, header: x-instance-token, limit: 600,
  ///         windowSeconds: 3600 }
  ///   addressFilters:            # optional
  ///     deny: [203.0.113.0/24]
  ///     allow: []                # when set, only these ranges are served
  ///     response: forbidden      # or close
  ///   blocks:                    # optional; blocks need blocking rules
  ///     durationsHours: [24, 48, 168]
  ///     rememberDays: 90
  ///     maximumDays: 365
  ///     response: close          # or forbidden
  ///     store: memory            # or sql (datasource: default the limiter's)
  ///     cacheSeconds: 5
  /// ```
  static TomRateLimits? fromConfiguration([
    TomServerConfigResourceProvider? config,
  ]) {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    if (!provider.exists(configurationKey)) return null;
    final raw = provider.get(configurationKey);
    if (raw is! Map) {
      throw TomRateLimitException(
        'rate_limit.config.not_a_map',
        "Configuration '$configurationKey' must be a map, but was a "
            '${raw.runtimeType}.',
      );
    }
    final rules = <TomRateLimitRule>[];
    for (final entry in (raw['rules'] as List?) ?? const []) {
      if (entry is! Map) {
        throw TomRateLimitException(
          'rate_limit.config.invalid_rule',
          "Each entry of '$configurationKey.rules' must be a map.",
        );
      }
      int number(String key) {
        final value = entry[key];
        final parsed = value is int ? value : int.tryParse('$value');
        if (parsed == null) {
          throw TomRateLimitException(
            'rate_limit.config.invalid_rule',
            "Rate-limit rule '${entry['name']}' needs a whole-number '$key'.",
            parameters: {'rule': '${entry['name']}', 'field': key},
          );
        }
        return parsed;
      }

      final name = '${entry['name'] ?? entry['per']}';
      final blocks = entry['blocks'];
      if (blocks != null && blocks is! bool) {
        throw TomRateLimitException(
          'rate_limit.config.invalid_rule',
          "Rate-limit rule '$name' has 'blocks: $blocks'; expected true or "
              'false.',
          parameters: {'rule': name, 'field': 'blocks'},
        );
      }
      final header = entry['header'];
      final scopes = TomRateLimitRule.scopesOf(entry['per'], name);
      if (scopes.isEmpty) {
        throw TomRateLimitException(
          'rate_limit.config.invalid_rule',
          "Rate-limit rule '$name' names no scope ('per').",
          parameters: {'rule': name, 'field': 'per'},
        );
      }
      List<String> names(String key) => [
        for (final v in (entry[key] as List?) ?? const []) '$v',
      ];
      rules.add(
        TomRateLimitRule(
          name: name,
          scope: scopes.first,
          alsoPer: scopes.skip(1).toList(),
          limit: number('limit'),
          window: Duration(seconds: number('windowSeconds')),
          pathPrefixes: names('paths'),
          operations: names('operations'),
          classes: names('classes'),
          states: [
            for (final state in names('states'))
              TomRateLimitCallState.parse(state),
          ],
          anonymousOnly: entry['anonymousOnly'] != false,
          failOpen: entry['failOpen'] == true,
          blocks: blocks as bool?,
          keyOf: header == null
              ? null
              : TomRateLimitRule.headerKey('$header'.toLowerCase()),
        ),
      );
    }
    final limiterType = '${raw['limiter'] ?? 'memory'}'.toLowerCase();
    final TomRateLimiter limiter;
    switch (limiterType) {
      case 'memory':
        limiter = TomMemoryRateLimiter();
      case 'sql':
        limiter = TomSqlRateLimiter(
          _datasourceOf(raw['datasource'], "The 'sql' rate limiter"),
        );
      default:
        throw TomRateLimitException(
          'rate_limit.config.unknown_limiter',
          "Unknown rate limiter '$limiterType'; expected memory or sql.",
          parameters: {'limiter': limiterType},
        );
    }
    final filters = raw['addressFilters'];
    final blocks = raw['blocks'];
    return TomRateLimits(
      rules: rules,
      limiter: limiter,
      classes: TomRateLimitClass.fromSettings(raw['classes']),
      operations: TomRateLimitOperations.fromSettings(raw['operations']),
      trustedProxies: TomCidrRange.parseAll(
        raw['trustedProxies'],
        '$configurationKey.trustedProxies',
      ),
      addressFilters: filters == null
          ? null
          : TomAddressFilters.fromSettings(filters),
      blocks: blocks == null
          ? null
          : TomAddressBlocks.fromSettings(
              blocks,
              defaultStore: limiterType,
              openSqlStore: (name) => TomSqlAddressBlockStore(
                _datasourceOf(
                  name ?? raw['datasource'],
                  "The 'sql' address block store",
                ),
              ),
            ),
    );
  }

  /// The registered data source [name], or the refusal naming [user].
  static TomDataSource _datasourceOf(Object? name, String user) {
    final info = name == null
        ? null
        : TomDataSourceInfo.getBaseDataSourceInfo('$name');
    if (info == null) {
      throw TomRateLimitException(
        'rate_limit.config.missing_datasource',
        "$user needs a registered 'datasource'.",
        parameters: {'datasource': '$name'},
      );
    }
    return info.datasource;
  }

  /// The counter key of [request] under [rule], or `null` when the rule does
  /// not count it.
  String? bucketOf(TomRateLimitRule rule, Request request) =>
      _bucket(rule, request, const {});

  /// The counter key of [call] under [rule], or `null` when the rule does not
  /// count it.
  String? bucketOfCall(TomRateLimitRule rule, TomRateLimitCall call) =>
      _bucket(rule, call.request, call.keys);

  String? _bucket(
    TomRateLimitRule rule,
    Request? request,
    Map<TomRateLimitScope, String> keys,
  ) {
    final parts = <String>[];
    for (final scope in rule.scopes) {
      final part = _keyPart(scope, rule, request, keys);
      if (part == null) return null;
      parts.add(part);
    }
    return '${rule.name}|${parts.join('|')}';
  }

  /// The part of a counter key [scope] contributes, or `null` when the call
  /// has no value for it.
  String? _keyPart(
    TomRateLimitScope scope,
    TomRateLimitRule rule,
    Request? request,
    Map<TomRateLimitScope, String> keys,
  ) {
    String hashed(String value) =>
        sha256.convert(utf8.encode(value)).toString();
    final principal = getFromCurrentZone<TomPrincipal>();
    final apiKey = getFromCurrentZone<TomApiKeyIdentity>();
    final signedIn = principal != null && principal.authenticated;
    final supplied = keys[scope];
    switch (scope) {
      case TomRateLimitScope.principal:
        if (supplied != null) return supplied;
        if (!signedIn || apiKey != null) return null;
        final tenant = principal.tenant;
        return '${tenant == null ? '' : '$tenant/'}${principal.username}';
      case TomRateLimitScope.apiKey:
        return supplied ?? apiKey?.keyId;
      case TomRateLimitScope.address:
        if (supplied != null) return supplied;
        if (rule.anonymousOnly && signedIn) return null;
        return request == null
            ? null
            : TomClientAddress.of(request, trustedProxies: trustedProxies);
      case TomRateLimitScope.key:
        final key =
            supplied ?? (request == null ? null : rule.keyOf?.call(request));
        return key == null ? null : 'k:${hashed(key)}';
      case TomRateLimitScope.tenant:
        final tenant =
            supplied ?? TomTenantContext.currentId ?? principal?.tenant;
        return tenant == null ? null : 't:$tenant';
      case TomRateLimitScope.client:
        final payload = getFromCurrentZone<TomClientJwtToken>()?.payload;
        final client =
            supplied ??
            _claim(payload, 'client_id') ??
            _claim(payload, 'azp') ??
            principal?.application;
        return client == null || client.isEmpty ? null : 'c:$client';
      case TomRateLimitScope.account:
        final account =
            supplied ??
            (signedIn
                ? '${principal.tenant ?? ''}/${principal.username}'
                : null);
        return account == null ? null : 'a:${hashed(account.toLowerCase())}';
      case TomRateLimitScope.target:
        return supplied == null
            ? null
            : 'g:${hashed(supplied.trim().toLowerCase())}';
    }
  }

  static String? _claim(Map<String, dynamic>? payload, String name) {
    final value = payload?[name];
    return value is String && value.isNotEmpty ? value : null;
  }

  /// Counts [bucket] under [rule]: the decision, or — when the store fails —
  /// `null` for a rule that fails open, and the unavailable refusal for one
  /// that fails closed; each failure counted in
  /// [tomRateLimitStoreFailuresMetric].
  Future<(TomRateLimitDecision?, bool)> _hit(
    String bucket,
    TomRateLimitRule rule,
  ) async {
    try {
      return (await limiter.hit(bucket, rule), false);
    } on Object catch (error) {
      TomMetrics.registry
          .counter(
            tomRateLimitStoreFailuresMetric,
            help:
                'Rate-limit counts the store could not take, by rule and '
                'outcome (admitted: the rule fails open; refused: closed).',
          )
          .add(1, {
            'rule': rule.name,
            'outcome': rule.failOpen ? 'admitted' : 'refused',
          });
      tomLog.warn(
        "Rate limit '${rule.name}' could not count a call "
        '(${rule.failOpen ? 'admitted: fails open' : 'refused: fails closed'}): '
        '$error',
      );
      if (rule.failOpen) return (null, false);
      return (TomRateLimitDecision.unavailable(rule), true);
    }
  }

  /// Counts [request] against every path rule that covers it: the refusal of
  /// the first rule it exceeds, or the decision closest to its limit when
  /// none. Rules that select by operation or class are counted by
  /// [checkCall] once the operation is known.
  ///
  /// [path] counts it as a request for that path instead of its own, and
  /// [exceptPath] leaves out the rules that cover that path. A protocol
  /// binding passes both: its request is counted again under the rules of its
  /// operation's route ([path]) that its own route ([exceptPath]) did not
  /// already count it under, so an operation is limited alike on every route
  /// that reaches it.
  Future<(TomRateLimitDecision?, TomRateLimitRule?)> check(
    Request request, {
    String? path,
    String? exceptPath,
  }) async {
    TomRateLimitDecision? tightest;
    TomRateLimitRule? tightestRule;
    final checkedPath = path ?? request.requestedUri.path;
    for (final rule in _allRules) {
      if (rule.selectsOperations) continue;
      if (!rule.appliesTo(checkedPath)) continue;
      if (exceptPath != null && rule.appliesTo(exceptPath)) continue;
      final bucket = bucketOf(rule, request);
      if (bucket == null) continue;
      final (decision, _) = await _hit(bucket, rule);
      if (decision == null) continue;
      if (!decision.allowed) {
        if (rule.blocks) await _blockAddressOf(request, rule);
        return (decision, rule);
      }
      if (tightest == null || decision.remaining < tightest.remaining) {
        tightest = decision;
        tightestRule = rule;
      }
    }
    return (tightest, tightestRule);
  }

  /// The call of [operation] running now, in the state of the zone: its
  /// class from [operations] (or [rateLimitClass]), and its keys from the
  /// operation's [TomRateLimitOperation.keysOf] over [arguments], then
  /// [keys].
  TomRateLimitCall callOf(
    String? operation, {
    String? rateLimitClass,
    TomRateLimitCallState? state,
    List<Object?> arguments = const [],
    Map<TomRateLimitScope, String> keys = const {},
    Request? request,
  }) {
    final callState = state ?? TomRateLimitCallState.current();
    final registered = operation == null ? null : operations[operation];
    return TomRateLimitCall(
      operation: operation,
      rateLimitClass: rateLimitClass ?? registered?.classIn(callState),
      state: callState,
      keys: {...?registered?.keysOf?.call(arguments), ...keys},
      request: request,
    );
  }

  /// Counts [call] against every rule that selects by operation or class and
  /// covers it: the refusal of the first rule it exceeds, or `null`.
  Future<TomRateLimitRefusal?> checkCall(TomRateLimitCall call) async {
    for (final rule in _allRules) {
      if (!rule.selectsOperations || !rule.appliesToCall(call)) continue;
      final bucket = bucketOfCall(rule, call);
      if (bucket == null) continue;
      final (decision, unavailable) = await _hit(bucket, rule);
      if (decision == null || decision.allowed) continue;
      if (rule.blocks && call.request != null) {
        await _blockAddressOf(call.request!, rule);
      }
      countRefusal(rule);
      tomLog.info(
        "Rate limit '${rule.name}' refused a call of "
        "'${call.operation ?? call.rateLimitClass}'; retry after "
        '${decision.retryAfterSeconds}s.',
      );
      return TomRateLimitRefusal(rule, decision, unavailable: unavailable);
    }
    return null;
  }

  /// Counts what an operation does inside — a code sent to a delivery
  /// address, an e-mail to an entered address — as a call of [counter] (an
  /// operation name the rules select) with [keys], and throws
  /// [TomRateLimitedException] when a rule refuses it.
  Future<void> enforce(
    String counter, {
    String? rateLimitClass,
    Map<TomRateLimitScope, String> keys = const {},
    TomRateLimitCallState? state,
  }) async {
    final refusal = await checkCall(
      callOf(counter, rateLimitClass: rateLimitClass, keys: keys, state: state),
    );
    if (refusal != null) throw TomRateLimitedException(refusal);
  }

  /// The answer to a refused named operation: [operationRefusal]'s, or the
  /// `429`.
  Response refuseCall(TomRateLimitRefusal refusal, Request request) =>
      operationRefusal?.call(refusal, request) ??
      tooManyRequests(refusal.decision, refusal.rule, request);

  /// Blocks the address [request] came from for exceeding [rule], when
  /// [blocks] are configured.
  ///
  /// A store that cannot be written does not turn the `429` into a failure:
  /// the request is refused all the same, and the failure is logged.
  Future<void> _blockAddressOf(Request request, TomRateLimitRule rule) async {
    final blocks = this.blocks;
    if (blocks == null) return;
    final address = TomClientAddress.of(
      request,
      trustedProxies: trustedProxies,
    );
    if (address == null || TomAddressBlocks.keyOf(address) == null) return;
    try {
      await blocks.block(address, rule: rule.name);
    } on TomException catch (e) {
      tomLog.warn("Blocking an address for rule '${rule.name}' failed: $e");
    }
  }

  /// The `RateLimit-*` headers describing [decision].
  static Map<String, String> headersOf(TomRateLimitDecision decision) => {
    'RateLimit-Limit': '${decision.limit}',
    'RateLimit-Remaining': '${decision.remaining}',
    'RateLimit-Reset':
        '${max(1, (decision.reset.inMilliseconds / 1000).ceil())}',
  };

  /// The `429` refusing [request], which [rule] does not admit, counted in
  /// [tomRateLimitRefusalsMetric] and logged; the middleware and a protocol
  /// binding (limited under its operation's route) both refuse through it.
  static Response refuse(
    TomRateLimitDecision decision,
    TomRateLimitRule rule,
    Request request,
  ) {
    countRefusal(rule);
    tomLog.info(
      "Rate limit '${rule.name}' refused a request to "
      '${request.requestedUri.path}; retry after '
      '${decision.retryAfterSeconds}s.',
    );
    return tooManyRequests(decision, rule, request);
  }

  /// Counts a refusal by [rule] in [tomRateLimitRefusalsMetric], under the
  /// tenant of the call.
  static void countRefusal(TomRateLimitRule rule) => TomMetrics.registry
      .counter(
        tomRateLimitRefusalsMetric,
        help: 'Requests refused by a rate limit, by rule and tenant.',
      )
      .add(1, {
        'rule': rule.name,
        'tenant': TomTenantContext.currentId ?? tomNoTenantLabel,
      });

  /// The `429` refusing a request [rule] does not admit, in the error format
  /// [request] asks for ([tomErrorResponse]).
  static Response tooManyRequests(
    TomRateLimitDecision decision,
    TomRateLimitRule rule, [
    Request? request,
  ]) => tomErrorResponse(
    TomRateLimitException(
      'rate_limit.exceeded',
      'Too many requests; try again in ${decision.retryAfterSeconds} '
          'seconds.',
      parameters: {'rule': rule.name, 'retryAfter': decision.retryAfterSeconds},
      clientThrow: true,
    ),
    status: 429,
    request: request,
    headers: {
      'Retry-After': '${decision.retryAfterSeconds}',
      ...headersOf(decision),
    },
  );
}

/// The counter of requests a rate limit refused, labelled `rule` and
/// `tenant` ([tomNoTenantLabel] outside any tenant).
const String tomRateLimitRefusalsMetric = 'tom_rate_limit_refusals';

/// The counter of rate-limit counts the store could not take, labelled
/// `rule` and `outcome` (`admitted` for a rule that fails open, `refused` for
/// one that fails closed).
const String tomRateLimitStoreFailuresMetric = 'tom_rate_limit_store_failures';

/// The `tenant` label of a series recorded outside any tenant's context.
const String tomNoTenantLabel = 'none';

/// The rate-limiting [Middleware] of a `TomServer`.
///
/// Placed inside the authentication middleware, where the request's principal
/// and API key are in the zone. A no-op while no limits are installed, and for
/// a CORS preflight, which is the browser's question rather than the caller's
/// request.
Middleware tomRateLimitMiddleware() =>
    (innerHandler) => (request) async {
      final limits = TomRateLimits.current;
      if (limits == null || request.method == 'OPTIONS') {
        return innerHandler(request);
      }
      final (decision, rule) = await limits.check(request);
      if (decision == null) return innerHandler(request);
      if (!decision.allowed) {
        return TomRateLimits.refuse(decision, rule!, request);
      }
      final response = await innerHandler(request);
      return response.change(headers: TomRateLimits.headersOf(decision));
    };
