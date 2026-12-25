/// Escalating address blocks: an address that exceeds one of its rate limits
/// is blocked, longer each time it comes back.
///
/// ## The escalation
///
/// The first block lasts the first of the policy's durations (24 hours by
/// default), the second the second (48 hours), the third the third (a week);
/// every block past the list lasts twice the one before, up to the policy's
/// maximum. A block counts towards the next one's length while it is no older
/// than the policy's memory (90 days by default); an address that stayed quiet
/// longer starts again at the first.
///
/// ## Where blocks live
///
/// In a [TomAddressBlockStore]: [TomMemoryAddressBlockStore] in this process,
/// or `TomSqlAddressBlockStore` in the `tom_rate_limit_block` table, which
/// every node reads and a restart does not empty. A node remembers what it
/// read for a few seconds ([TomAddressBlocks.cacheFor]), so a block taken on
/// another node, or lifted there, reaches it within that time.
library;

import 'dart:io';
import 'dart:math';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'address_ranges.dart';

/// One address's block record.
final class TomAddressBlock {
  /// A record: the [count]th block of [address], lasting [until], taken at
  /// [blockedAt] because [rule] was exceeded.
  const TomAddressBlock({
    required this.address,
    required this.count,
    required this.until,
    required this.blockedAt,
    this.rule,
  });

  /// The blocked address.
  final String address;

  /// Which block this is within the policy's memory: 1 for the first.
  final int count;

  /// When the block ends.
  final DateTime until;

  /// When the block began.
  final DateTime blockedAt;

  /// The rule whose limit the address exceeded; `null` for a block an
  /// operator took.
  final String? rule;

  /// Whether the block still holds at [now].
  bool activeAt(DateTime now) => until.isAfter(now);

  @override
  String toString() =>
      'TomAddressBlock($address, #$count until ${until.toUtc()}'
      '${rule == null ? '' : ', rule $rule'})';
}

/// Where block records are kept.
abstract class TomAddressBlockStore {
  /// The record of [address], or `null`.
  Future<TomAddressBlock?> find(String address);

  /// Writes [block], replacing the record of its address.
  Future<void> put(TomAddressBlock block);

  /// Removes the record of [address]; whether there was one.
  Future<bool> remove(String address);

  /// Every record, the latest block first.
  Future<List<TomAddressBlock>> all();

  /// Removes the records whose block ended before [endedBefore] and began
  /// before [blockedBefore] — those that no longer hold and no longer count
  /// towards the next block. Answers how many were removed.
  Future<int> expire({
    required DateTime endedBefore,
    required DateTime blockedBefore,
  });
}

/// A [TomAddressBlockStore] in this process: its blocks end with it.
class TomMemoryAddressBlockStore implements TomAddressBlockStore {
  final Map<String, TomAddressBlock> _blocks = {};

  @override
  Future<TomAddressBlock?> find(String address) async => _blocks[address];

  @override
  Future<void> put(TomAddressBlock block) async =>
      _blocks[block.address] = block;

  @override
  Future<bool> remove(String address) async => _blocks.remove(address) != null;

  @override
  Future<List<TomAddressBlock>> all() async =>
      _blocks.values.toList()
        ..sort((a, b) => b.blockedAt.compareTo(a.blockedAt));

  @override
  Future<int> expire({
    required DateTime endedBefore,
    required DateTime blockedBefore,
  }) async {
    final before = _blocks.length;
    _blocks.removeWhere(
      (_, b) =>
          !b.until.isAfter(endedBefore) && b.blockedAt.isBefore(blockedBefore),
    );
    return before - _blocks.length;
  }
}

/// How long blocks last.
final class TomAddressBlockPolicy {
  /// A policy: the first blocks last [durations], each one past them twice
  /// the one before, none longer than [maximum]; a block counts towards the
  /// next for [memory].
  TomAddressBlockPolicy({
    this.durations = const [
      Duration(hours: 24),
      Duration(hours: 48),
      Duration(days: 7),
    ],
    this.memory = const Duration(days: 90),
    this.maximum = const Duration(days: 365),
  }) {
    if (durations.isEmpty ||
        durations.any((d) => d <= Duration.zero) ||
        memory < Duration.zero ||
        maximum <= Duration.zero) {
      throw TomAddressRangeException(
        'rate_limit.blocks.invalid_policy',
        'An address block policy needs at least one positive duration, a '
            'positive maximum and a memory of zero or more.',
      );
    }
  }

  /// How long the first, second, third ... block lasts.
  final List<Duration> durations;

  /// How long a block counts towards the next one's length.
  final Duration memory;

  /// The longest a block lasts.
  final Duration maximum;

  /// How long the [count]th block (from 1) lasts.
  Duration durationOf(int count) {
    if (count <= durations.length) {
      final d = durations[max(0, count - 1)];
      return d > maximum ? maximum : d;
    }
    var d = durations.last;
    for (var i = durations.length; i < count && d < maximum; i++) {
      d *= 2;
    }
    return d > maximum ? maximum : d;
  }
}

/// The metric counting addresses blocked, labelled `rule` (`operator` for a
/// block an operator took).
const String tomRateLimitBlocksMetric = 'tom_rate_limit_blocks';

/// The metric counting blocks lifted before they ended.
const String tomRateLimitBlockLiftsMetric = 'tom_rate_limit_block_lifts';

/// The metric counting requests refused by their address, labelled `reason`:
/// `denied`, `notAllowed` or `blocked` ([TomAddressRefusalReason]).
const String tomRateLimitAddressRefusalsMetric =
    'tom_rate_limit_address_refusals';

/// Escalating blocks of the addresses that exceed their rate limits.
class TomAddressBlocks {
  /// Blocks under [policy], kept in [store] (in this process by default),
  /// a refused request answered as [response]; what the store answered is
  /// believed for [cacheFor].
  TomAddressBlocks({
    TomAddressBlockPolicy? policy,
    TomAddressBlockStore? store,
    this.response = TomAddressRefusal.close,
    this.cacheFor = const Duration(seconds: 5),
    DateTime Function()? clock,
  }) : policy = policy ?? TomAddressBlockPolicy(),
       store = store ?? TomMemoryAddressBlockStore(),
       _clock = clock ?? tomNow;

  /// The `rateLimits.blocks` settings:
  ///
  /// ```yaml
  /// blocks:
  ///   durationsHours: [24, 48, 168]  # then twice the one before
  ///   rememberDays: 90
  ///   maximumDays: 365
  ///   response: close                # or forbidden
  ///   store: sql                     # memory or sql; default [defaultStore]
  ///   datasource: main               # with sql; passed to [openSqlStore]
  ///   cacheSeconds: 5
  /// ```
  ///
  /// [openSqlStore] opens the shared store over the named data source (`null`
  /// when the settings name none). Throws `rate_limit.blocks.invalid_settings`
  /// for a value of the wrong shape, and what the policy and the response
  /// refuse.
  factory TomAddressBlocks.fromSettings(
    Object? raw, {
    required TomAddressBlockStore Function(Object? datasource) openSqlStore,
    String defaultStore = 'memory',
  }) {
    const setting = 'rateLimits.blocks';
    Never invalid(String message, [Map<String, Object?>? parameters]) =>
        throw TomAddressRangeException(
          'rate_limit.blocks.invalid_settings',
          message,
          parameters: parameters,
        );
    if (raw is! Map) {
      invalid("'$setting' must be a map, not a ${raw.runtimeType}.");
    }
    final unknown = raw.keys
        .map((k) => '$k')
        .where(
          (k) => !const {
            'durationsHours',
            'rememberDays',
            'maximumDays',
            'response',
            'store',
            'datasource',
            'cacheSeconds',
          }.contains(k),
        );
    if (unknown.isNotEmpty) {
      invalid("Unknown '$setting' settings: ${unknown.join(', ')}.", {
        'keys': unknown.join(', '),
      });
    }
    int number(Object? value, String key) {
      final parsed = value is int ? value : int.tryParse('$value');
      if (parsed == null || parsed < 0) {
        invalid(
          "'$setting.$key' needs whole numbers of zero or more, not "
          "'$value'.",
          {'field': key},
        );
      }
      return parsed;
    }

    final hours = raw['durationsHours'];
    if (hours != null && (hours is! List || hours.isEmpty)) {
      invalid(
        "'$setting.durationsHours' must be a list of hours: the first, "
        'second, third ... block.',
        {'field': 'durationsHours'},
      );
    }
    final defaults = TomAddressBlockPolicy();
    final policy = TomAddressBlockPolicy(
      durations: hours == null
          ? defaults.durations
          : [
              for (final h in hours as List)
                Duration(hours: number(h, 'durationsHours')),
            ],
      memory: raw['rememberDays'] == null
          ? defaults.memory
          : Duration(days: number(raw['rememberDays'], 'rememberDays')),
      maximum: raw['maximumDays'] == null
          ? defaults.maximum
          : Duration(days: number(raw['maximumDays'], 'maximumDays')),
    );
    final kind = '${raw['store'] ?? defaultStore}'.toLowerCase();
    final store = switch (kind) {
      'memory' => TomMemoryAddressBlockStore(),
      'sql' => openSqlStore(raw['datasource']),
      _ => invalid(
        "Unknown address block store '$kind'; expected memory or sql.",
        {'field': 'store'},
      ),
    };
    return TomAddressBlocks(
      policy: policy,
      store: store,
      response: raw['response'] == null
          ? TomAddressRefusal.close
          : TomAddressRefusal.parse(raw['response'], '$setting.response'),
      cacheFor: raw['cacheSeconds'] == null
          ? const Duration(seconds: 5)
          : Duration(seconds: number(raw['cacheSeconds'], 'cacheSeconds')),
    );
  }

  /// How long blocks last.
  final TomAddressBlockPolicy policy;

  /// Where the blocks are kept.
  final TomAddressBlockStore store;

  /// How a blocked address's request is answered.
  final TomAddressRefusal response;

  /// How long a node believes what the store answered about an address.
  final Duration cacheFor;

  final DateTime Function() _clock;

  /// The most addresses remembered between reads of the store; past it the
  /// memory starts again, so a flood of addresses cannot grow it.
  static const int cacheLimit = 10000;

  final Map<String, ({DateTime? until, DateTime readAt})> _cache = {};
  int _blocksTaken = 0;

  /// [address] as the records key it — its canonical text (`2001:db8::9`
  /// for `2001:0db8:0:0::9`, the IPv4 address for one mapped into IPv6) — or
  /// `null` for text that is no address, an IPv4 octet with a leading zero
  /// (`010.1.1.1`) among it.
  static String? keyOf(String address) {
    final parsed = InternetAddress.tryParse(address.trim());
    if (parsed == null) return null;
    var raw = parsed.rawAddress;
    // A dual-stack socket reports an IPv4 peer as `::ffff:a.b.c.d`: the
    // same caller, so the same record.
    if (raw.length == 16 &&
        raw.sublist(0, 10).every((b) => b == 0) &&
        raw[10] == 0xff &&
        raw[11] == 0xff) {
      raw = raw.sublist(12);
    }
    return InternetAddress.fromRawAddress(raw).address;
  }

  /// Until when [address] is blocked, or `null` when it is not (text that is
  /// no address is never blocked).
  Future<DateTime?> blockedUntil(String text) async {
    final address = keyOf(text);
    if (address == null) return null;
    final now = _clock();
    final cached = _cache[address];
    if (cached != null && now.difference(cached.readAt) < cacheFor) {
      final until = cached.until;
      return until != null && until.isAfter(now) ? until : null;
    }
    final record = await store.find(address);
    final until = record != null && record.activeAt(now) ? record.until : null;
    _remember(address, until, now);
    return until;
  }

  /// Blocks [address] for exceeding [rule] (`null`: an operator's block):
  /// the next block of its escalation, unless it is blocked already — then
  /// the block in force is answered unchanged. Throws
  /// `rate_limit.blocks.invalid_address` for text that is no address.
  Future<TomAddressBlock> block(String text, {String? rule}) async {
    final address = keyOf(text);
    if (address == null) {
      throw TomAddressRangeException(
        'rate_limit.blocks.invalid_address',
        "'$text' is not an address and cannot be blocked.",
        parameters: {'address': text},
      );
    }
    final now = _clock();
    final old = await store.find(address);
    if (old != null && old.activeAt(now)) {
      _remember(address, old.until, now);
      return old;
    }
    final count = old == null || now.difference(old.blockedAt) > policy.memory
        ? 1
        : old.count + 1;
    final block = TomAddressBlock(
      address: address,
      count: count,
      until: now.add(policy.durationOf(count)),
      blockedAt: now,
      rule: rule,
    );
    await store.put(block);
    _remember(address, block.until, now);
    TomMetrics.registry
        .counter(
          tomRateLimitBlocksMetric,
          help: 'Addresses blocked for exceeding a rate limit, by rule.',
        )
        .add(1, {'rule': rule ?? 'operator'});
    tomLog.warn(
      'Blocked an address (block $count, until ${block.until.toUtc()}) for '
      "exceeding the rate limit '${rule ?? 'operator'}'.",
    );
    if (++_blocksTaken % 100 == 0) await _expireQuietly();
    return block;
  }

  /// Every block record the store keeps, the latest first; with
  /// [activeOnly], only the blocks in force.
  Future<List<TomAddressBlock>> list({bool activeOnly = false}) async {
    final now = _clock();
    final all = await store.all();
    return activeOnly
        ? [
            for (final b in all)
              if (b.activeAt(now)) b,
          ]
        : all;
  }

  /// Lifts the block of [address]: it is served again, and its next block
  /// starts the escalation at the first duration. Answers whether a block was
  /// in force.
  Future<bool> lift(String text) async {
    final address = keyOf(text) ?? text;
    final now = _clock();
    final old = await store.find(address);
    await store.remove(address);
    _cache.remove(address);
    final active = old != null && old.activeAt(now);
    if (active) {
      TomMetrics.registry
          .counter(
            tomRateLimitBlockLiftsMetric,
            help: 'Address blocks lifted before they ended.',
          )
          .add(1);
      tomLog.info('Lifted the block of an address (block ${old.count}).');
    }
    return active;
  }

  /// Removes the records that no longer hold and no longer count towards a
  /// next block; answers how many. Also run now and then by [block].
  Future<int> expire() {
    final now = _clock();
    return store.expire(
      endedBefore: now,
      blockedBefore: now.subtract(policy.memory),
    );
  }

  Future<void> _expireQuietly() async {
    try {
      await expire();
    } on Object catch (e) {
      // Records left behind are merely unread; the next sweep retries.
      tomLog.warn('Expiring the address blocks failed: $e');
    }
  }

  void _remember(String address, DateTime? until, DateTime now) {
    if (cacheFor <= Duration.zero) return;
    if (_cache.length >= cacheLimit) _cache.clear();
    _cache[address] = (until: until, readAt: now);
  }

  /// Forgets what was read from the store. Test-support.
  void clearCache() => _cache.clear();
}
