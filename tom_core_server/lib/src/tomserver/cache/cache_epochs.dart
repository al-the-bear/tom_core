/// Cluster-wide cache epochs: a counter per namespace and key, raised with the
/// change it stands for, against which cached values are checked.
library;

import 'package:meta/meta.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'server_cache.dart';

/// The observed gauge the installed [TomCacheEpochs] reports its [age] in:
/// the seconds since this node last read the epochs.
const String tomCacheEpochAgeMetric = 'tom_cache_epoch_age_seconds';

/// The longest namespace an epoch can have — the width of its column.
const int tomCacheEpochNamespaceLength = 64;

/// The longest key an epoch can have — the width of its column.
const int tomCacheEpochKeyLength = 191;

/// The epoch a cached value was computed at: the [epoch] of [namespace] and
/// [key] as this node knew it when the computation began.
///
/// Taken with [TomCacheEpochs.tag] **before** the data the value is computed
/// from is read, so a change that commits while the value is being computed
/// leaves the value tagged with the epoch before it — and dropped once the
/// node reads the raised epoch.
@immutable
class TomCacheEpochTag {
  /// The tag of a value computed at [epoch] of [namespace] and [key].
  const TomCacheEpochTag(this.namespace, this.key, this.epoch);

  /// The kind of cached data, e.g. `rights`.
  final String namespace;

  /// The part of it the epoch covers, e.g. a tenant id.
  final String key;

  /// The epoch the value was computed at; 0 before the first raise.
  final int epoch;

  @override
  bool operator ==(Object other) =>
      other is TomCacheEpochTag &&
      other.namespace == namespace &&
      other.key == key &&
      other.epoch == epoch;

  @override
  int get hashCode => Object.hash(namespace, key, epoch);

  @override
  String toString() => 'TomCacheEpochTag($namespace/$key@$epoch)';
}

/// Named epochs per namespace and key, and the cached values tagged with them.
///
/// An epoch is a counter that only grows. A change that makes cached values
/// wrong — a role granted in a tenant, a policy edited — [raise]s the epoch of
/// what it changed (namespace `rights`, key the tenant), and every value
/// cached from the data before the change carries an older epoch in its
/// [TomCacheEpochTag]. When a node learns the raised epoch it drops every
/// entry tagged with an older one, in every [TomCache] it holds, and a read of
/// such an entry ([TomCache.fromNameCache]) answers a miss.
///
/// Unlike an invalidation, which names the entries to drop, an epoch names the
/// data that changed: an entry need not be found to be dropped, and an entry
/// computed from the old data and stored after the change is dropped too.
///
/// One store is installed per process ([install]); the caches and the store
/// live in the main isolate, as the invalidation channel does. Two exist:
///
/// | Store | Reaches | [stalenessBound] |
/// | ----- | ------- | ---------------- |
/// | [TomMemoryCacheEpochs] — the default | this process | zero |
/// | `TomSqlCacheEpochs` | every node reading the same table | the poll interval, plus one query |
abstract class TomCacheEpochs {
  /// A store that knows no epoch yet.
  TomCacheEpochs();

  static TomCacheEpochs _installed = TomMemoryCacheEpochs();
  static TomMetricObservation? _ageObservation;

  /// The store the caches check tags against; [TomMemoryCacheEpochs] until
  /// another is installed.
  static TomCacheEpochs get installed => _installed;

  /// Makes [epochs] the store of this process: stops the one installed,
  /// starts [epochs] and reports its [age] in [tomCacheEpochAgeMetric].
  ///
  /// Called at start-up, before a cached value is tagged; a tag taken from
  /// the store installed before means nothing to the new one.
  static Future<void> install(TomCacheEpochs epochs) async {
    if (identical(_installed, epochs)) return;
    await _installed.stop();
    _installed = epochs;
    await epochs.start();
    _observeAge();
  }

  /// Installs a fresh [TomMemoryCacheEpochs], which a test does between cases.
  static Future<void> reset() => install(TomMemoryCacheEpochs());

  static void _observeAge() {
    if (_ageObservation != null) return;
    _ageObservation = TomMetrics.registry.observe(
      tomCacheEpochAgeMetric,
      help:
          'Seconds since this node last read the cache epochs; above the '
          'staleness bound the node may serve values a raised epoch '
          'retired.',
      unit: 's',
      observer: () {
        final age = _installed.age;
        return [
          if (age != null)
            TomObservedValue(
              age.inMicroseconds / Duration.microsecondsPerSecond,
            ),
        ];
      },
    );
  }

  final Map<String, Map<String, int>> _known = {};
  DateTime? _readAt;

  /// The longest time from a committed [raise] on any node to this node
  /// dropping the entries it retired.
  Duration get stalenessBound;

  /// Raises the epoch of [namespace] and [key] by one and answers the new
  /// epoch.
  ///
  /// Inside a transaction the raise is part of it: committed with the change
  /// it stands for, gone with a rollback. How soon this and the other nodes
  /// learn it is the store's [stalenessBound]. Throws a [TomCacheException]
  /// keyed `cache.epoch.name_too_long` for a [namespace] longer than
  /// [tomCacheEpochNamespaceLength] or a [key] longer than
  /// [tomCacheEpochKeyLength].
  Future<int> raise(String namespace, String key);

  /// Starts learning the epochs: reads them once, then keeps reading.
  Future<void> start();

  /// Stops reading the epochs.
  Future<void> stop();

  /// Reads the epochs of every namespace in use now, with one query, and
  /// drops the entries they retired. What a node calls after its own
  /// transaction to see its own raise at once.
  Future<void> refresh();

  /// The epoch of [namespace] and [key] as this node knows it; 0 for one never
  /// raised.
  int epochOf(String namespace, String key) => _known[namespace]?[key] ?? 0;

  /// The tag for a value about to be computed from the data [namespace] and
  /// [key] cover: their epoch as this node knows it now.
  ///
  /// Puts [namespace] among the namespaces read ([use]); a namespace this node
  /// had not used before is read at the next interval.
  TomCacheEpochTag tag(String namespace, String key) {
    use(namespace);
    return TomCacheEpochTag(namespace, key, epochOf(namespace, key));
  }

  /// Puts [namespace] among the namespaces this node reads.
  void use(String namespace) {
    _checkLength(namespace, tomCacheEpochNamespaceLength, 'namespace');
    _known.putIfAbsent(namespace, () => {});
  }

  /// The namespaces this node reads.
  Set<String> get namespaces => _known.keys.toSet();

  /// Whether a value tagged [tag] is still current: no epoch it depends on
  /// was raised since it was taken.
  bool isCurrent(TomCacheEpochTag tag) =>
      tag.epoch >= epochOf(tag.namespace, tag.key);

  /// How long ago this node last read the epochs; `null` before the first
  /// read. Past [stalenessBound] plus a query, the reads are failing.
  Duration? get age {
    final at = _readAt;
    return at == null ? null : tomSystemNow().difference(at);
  }

  /// Records a read of [epochs] (namespace → key → epoch), made at the
  /// moment this is called, and drops the cache entries a raised epoch
  /// retired; answers how many it dropped.
  ///
  /// An epoch only grows: a value below the one known is ignored, so a read
  /// overtaken by a raise this node already knows does not undo it.
  @protected
  int recordRead(Map<String, Map<String, int>> epochs) {
    _readAt = tomSystemNow();
    return learn(epochs);
  }

  /// Takes [epochs] (namespace → key → epoch) into what this node knows,
  /// without counting it as a read, and drops the cache entries a raised
  /// epoch retired; answers how many it dropped.
  @protected
  int learn(Map<String, Map<String, int>> epochs) {
    var raised = false;
    for (final MapEntry(key: namespace, value: keys) in epochs.entries) {
      final known = _known.putIfAbsent(namespace, () => {});
      for (final MapEntry(:key, value: epoch) in keys.entries) {
        if (epoch > (known[key] ?? 0)) {
          known[key] = epoch;
          raised = true;
        }
      }
    }
    return raised ? TomCacheManager.dropRetired(this) : 0;
  }

  /// Refuses a [namespace] or [key] wider than its column.
  @protected
  void checkNames(String namespace, String key) {
    _checkLength(namespace, tomCacheEpochNamespaceLength, 'namespace');
    _checkLength(key, tomCacheEpochKeyLength, 'key');
  }

  static void _checkLength(String value, int length, String what) {
    if (value.length <= length) return;
    throw TomCacheException(
      'cache.epoch.name_too_long',
      'A cache epoch $what is at most $length characters long.',
      parameters: {what: value, 'length': length},
    );
  }
}

/// The epochs of one process, held in memory: a [raise] is known at once and
/// to nobody else.
///
/// The default store. On one node without a shared database it is all there
/// is to do; it does not follow a transaction — a raise counts whether the
/// change it stands for commits or not, so at worst it drops entries that
/// were still current.
class TomMemoryCacheEpochs extends TomCacheEpochs {
  @override
  Duration get stalenessBound => Duration.zero;

  @override
  Future<int> raise(String namespace, String key) async {
    checkNames(namespace, key);
    final epoch = epochOf(namespace, key) + 1;
    recordRead({
      namespace: {key: epoch},
    });
    return epoch;
  }

  @override
  Future<void> start() async => recordRead(const {});

  @override
  Future<void> stop() async {}

  @override
  Future<void> refresh() async => recordRead(const {});
}
