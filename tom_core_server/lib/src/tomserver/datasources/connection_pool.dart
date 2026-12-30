/// A bounded pool of database connections, shared by every driver.
///
/// A data source with one connection serialises its users: a transaction
/// holds the connection from its first statement to its conclusion, so every
/// other transaction on that database waits, and one slow request stalls all
/// of them. [TomConnectionPool] gives each user a connection of its own, up to
/// [TomConnectionPoolSettings.maxSize], and hands connections back for reuse.
///
/// The pool knows nothing about any database. A driver supplies a
/// [TomConnectionFactory] that opens, closes, checks and validates its own
/// connection type, and decides what a lease is held for: the MariaDB drivers
/// pin one connection to a transaction from its first statement to its end,
/// and lend one to a statement outside a transaction for that statement alone.
///
/// Pools that share a [TomConnectionBudget] are capped together: every
/// connection one of them opens holds a slot of the budget, and a pool that
/// finds the budget spent closes another member's idle connection before it
/// waits. The tenant pools of a node share one, so many quiet tenants cannot
/// take a database server past its connection limit.
library;

import 'dart:async';
import 'dart:collection';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../little_things/server_exception.dart';

/// Thrown when the pool cannot hand out a connection: it is closed, every
/// connection stayed busy past the acquire timeout, or its settings are
/// inconsistent.
///
/// A server-side condition, so it is not shown to the caller
/// (`clientThrow: false`); the key is what an operator matches on.
class TomConnectionPoolException extends TomServerException {
  /// Creates the exception with a message [key] and [defaultUserMessage].
  TomConnectionPoolException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.rootException,
    super.stack,
  }) : super(clientThrow: false);
}

/// How a [TomConnectionPool] sizes itself and when it retires a connection.
///
/// The defaults are the common ones of JDBC pools (HikariCP among them): at
/// most ten connections, none kept open for nothing, a thirty-second wait for a
/// free one, idle connections closed after ten minutes and every connection
/// replaced after thirty, and a connection that sat idle for more than thirty
/// seconds checked before it is lent out.
class TomConnectionPoolSettings {
  /// The most connections open at once, lent out or idle. At least 1.
  final int maxSize;

  /// How many idle connections the pool keeps open ahead of demand. At most
  /// [maxSize]; `0` opens connections only when they are asked for.
  final int minIdle;

  /// How long [TomConnectionPool.acquire] waits for a connection when all
  /// [maxSize] are lent out, before it fails.
  final Duration acquireTimeout;

  /// How long a connection may sit idle before the pool closes it (while more
  /// than [minIdle] are idle).
  ///
  /// Checked whenever the pool is used — and, with [sweepIdle], by a timer
  /// while idle connections are open: without it a pool with no traffic
  /// closes its idle connections when traffic resumes, since a timer would
  /// keep a process that never closes its data source from exiting.
  final Duration idleTimeout;

  /// Whether a timer closes idle connections past [idleTimeout] while the
  /// pool sees no traffic. For pools that are many and mostly quiet — a
  /// tenant's own — so a tenant nobody uses holds no connection; such a pool
  /// must be closed, or its timer keeps the process alive until the
  /// connections are retired.
  final bool sweepIdle;

  /// How long a connection is used at all before the pool replaces it.
  ///
  /// Bounds what a long-lived connection can accumulate — server-side session
  /// state, a load balancer's idea of where it points — and keeps the pool
  /// clear of the server's own idle disconnect.
  final Duration maxLifetime;

  /// A connection idle for longer than this is validated before it is lent,
  /// and replaced if the check fails. Shorter idle periods are trusted.
  final Duration validateAfterIdle;

  /// Creates settings; every value defaults to the pool's standard one.
  const TomConnectionPoolSettings({
    this.maxSize = 10,
    this.minIdle = 0,
    this.acquireTimeout = const Duration(seconds: 30),
    this.idleTimeout = const Duration(minutes: 10),
    this.maxLifetime = const Duration(minutes: 30),
    this.validateAfterIdle = const Duration(seconds: 30),
    this.sweepIdle = false,
  });

  /// Throws `error.datasource.pool.invalid_settings` unless every value is
  /// usable: [maxSize] at least 1, [minIdle] between 0 and [maxSize], and
  /// every duration positive.
  void validate() {
    String? fault;
    if (maxSize < 1) {
      fault = 'maxSize must be at least 1, was $maxSize';
    } else if (minIdle < 0 || minIdle > maxSize) {
      fault = 'minIdle must be between 0 and maxSize ($maxSize), was $minIdle';
    } else if (acquireTimeout <= Duration.zero ||
        idleTimeout <= Duration.zero ||
        maxLifetime <= Duration.zero ||
        validateAfterIdle < Duration.zero) {
      fault = 'every timeout must be positive';
    }
    if (fault == null) return;
    throw TomConnectionPoolException(
      'error.datasource.pool.invalid_settings',
      'Connection pool settings are not usable: $fault.',
      parameters: {'fault': fault},
    );
  }

  @override
  String toString() =>
      'TomConnectionPoolSettings(maxSize: $maxSize, minIdle: $minIdle, '
      'acquireTimeout: $acquireTimeout, idleTimeout: $idleTimeout, '
      'maxLifetime: $maxLifetime, validateAfterIdle: $validateAfterIdle, '
      'sweepIdle: $sweepIdle)';
}

/// What a driver tells a [TomConnectionPool] about its connection type [C].
abstract interface class TomConnectionFactory<C extends Object> {
  /// Opens a new connection. A failure propagates to the caller of
  /// [TomConnectionPool.acquire] that needed it.
  Future<C> open();

  /// Closes [connection]. Called once per connection, when the pool retires
  /// it; a failure is logged by the caller, never propagated.
  Future<void> close(C connection);

  /// Whether [connection] is still usable without asking the server — the
  /// driver's own record of whether its link is up.
  bool isUsable(C connection);

  /// Asks the server whether [connection] still works (a `SELECT 1`).
  Future<bool> validate(C connection);
}

/// The observed gauge of a [TomConnectionBudget], labelled `budget` and
/// `state` (`in_use`: connections its pools hold open or are opening; `max`:
/// its cap; `waiting`: acquires waiting for a slot).
const String tomDbPoolBudgetConnectionsMetric =
    'tom_db_pool_budget_connections';

/// The counter of idle connections a [TomConnectionBudget] closed in one pool
/// to let another open one, labelled `budget`.
const String tomDbPoolBudgetEvictionsMetric = 'tom_db_pool_budget_evictions';

/// A cap on the connections of several [TomConnectionPool]s together — a
/// node's tenant pools.
///
/// Each member pool still has its own [TomConnectionPoolSettings.maxSize];
/// the budget caps their sum, checked whenever a member opens a connection.
/// Every open connection of a member, lent or idle, holds one slot, given back
/// when the pool closes the connection. A member that needs a connection while
/// all [maxTotal] slots are held:
///
/// 1. closes the idle connection of another member that has been idle the
///    longest, and takes its slot — a quiet tenant's spare connection goes to
///    a busy one;
/// 2. when no member has an idle connection, waits for a slot until its
///    acquire deadline, and fails with `error.datasource.pool.budget_exhausted`.
///
/// A data source joins a budget through its `poolBudget` setting, the name a
/// budget is [register]ed under.
class TomConnectionBudget {
  /// A budget of [maxTotal] connections, named [name] in its metrics and in
  /// the `poolBudget` setting of its pools.
  TomConnectionBudget(this.name, this.maxTotal) {
    if (maxTotal < 1) {
      throw TomConnectionPoolException(
        'error.datasource.pool.invalid_settings',
        'Connection pool settings are not usable: the budget $name must allow '
            'at least 1 connection, was $maxTotal.',
        parameters: {'fault': 'budget maxTotal $maxTotal', 'budget': name},
      );
    }
  }

  /// The budget's name: its `poolBudget` setting and metric label.
  final String name;

  /// The most connections its pools may hold open together.
  final int maxTotal;

  static final Map<String, TomConnectionBudget> _registered = {};

  /// Registers [budget] under its [name], replacing a budget of that name,
  /// and reports it in [tomDbPoolBudgetConnectionsMetric] until it is
  /// [unregister]ed.
  static void register(TomConnectionBudget budget) {
    final previous = _registered[budget.name];
    if (identical(previous, budget)) return;
    previous?._stopObserving();
    _registered[budget.name] = budget;
    budget._observe();
  }

  /// Removes [budget] from the registry. Its pools keep it until they close.
  static void unregister(TomConnectionBudget budget) {
    if (!identical(_registered[budget.name], budget)) return;
    _registered.remove(budget.name);
    budget._stopObserving();
  }

  /// The budget registered under [name], or `null`.
  static TomConnectionBudget? named(String name) => _registered[name];

  int _held = 0;
  int _evictions = 0;
  final Set<TomConnectionPool<Object>> _pools = {};
  final List<Completer<void>> _waiters = [];
  TomMetricObservation? _observation;

  /// Connections its pools hold open or are opening — never above [maxTotal].
  int get inUse => _held;

  /// Acquires waiting for a slot.
  int get waitingCount => _waiters.length;

  /// Idle connections closed in one pool so another could open one.
  int get evictions => _evictions;

  /// The pools drawing on this budget that are not closed.
  int get poolCount => _pools.length;

  bool _tryTake() {
    if (_held >= maxTotal) return false;
    _held++;
    return true;
  }

  void _give() {
    _held--;
    _signal();
  }

  /// Wakes every waiter to try again: a slot came free, or a member's
  /// connection went idle and can be evicted.
  void _signal() {
    if (_waiters.isEmpty) return;
    final waiting = List.of(_waiters);
    _waiters.clear();
    for (final waiter in waiting) {
      if (!waiter.isCompleted) waiter.complete();
    }
  }

  /// Takes a slot for [requester], evicting another member's idle connection
  /// or waiting until [deadline] (read on [clock]).
  Future<void> _take(
    TomConnectionPool<Object> requester,
    DateTime deadline,
    DateTime Function() clock,
  ) async {
    while (true) {
      if (_tryTake()) return;
      if (await _evictFor(requester)) continue;
      final remaining = deadline.difference(clock());
      if (remaining <= Duration.zero) throw _exhausted(requester);
      final waiter = Completer<void>();
      _waiters.add(waiter);
      final timer = Timer(remaining, () {
        if (waiter.isCompleted) return;
        _waiters.remove(waiter);
        waiter.completeError(_exhausted(requester));
      });
      try {
        await waiter.future;
      } finally {
        timer.cancel();
      }
    }
  }

  TomConnectionPoolException _exhausted(TomConnectionPool<Object> requester) =>
      TomConnectionPoolException(
        'error.datasource.pool.budget_exhausted',
        'No database connection could be opened within '
            '${requester.settings.acquireTimeout.inMilliseconds} ms: all '
            '$maxTotal connections of the budget $name are in use and none is '
            'idle.',
        parameters: {
          'budget': name,
          'maxTotal': maxTotal,
          'timeoutMs': requester.settings.acquireTimeout.inMilliseconds,
        },
      );

  /// Closes the longest-idle connection of a member, preferring one other than
  /// [requester]; `false` when no member has an idle connection.
  Future<bool> _evictFor(TomConnectionPool<Object> requester) async {
    TomConnectionPool<Object>? victim;
    DateTime? victimIdleSince;
    for (final pool in _pools) {
      final idleSince = pool._oldestIdleAt;
      if (idleSince == null) continue;
      final better =
          victim == null ||
          (identical(victim, requester) && !identical(pool, requester)) ||
          (identical(victim, requester) == identical(pool, requester) &&
              idleSince.isBefore(victimIdleSince!));
      if (better) {
        victim = pool;
        victimIdleSince = idleSince;
      }
    }
    if (victim == null) return false;
    _evictions++;
    TomMetrics.registry
        .counter(
          tomDbPoolBudgetEvictionsMetric,
          help:
              'Idle connections a connection budget closed in one pool so '
              'another could open one, by budget.',
        )
        .add(1, {'budget': name});
    await victim._evictOldestIdle();
    return true;
  }

  void _observe() {
    _observation = TomMetrics.registry.observe(
      tomDbPoolBudgetConnectionsMetric,
      help:
          'Connections of a connection budget shared by several pools, by '
          'state: in_use (held open or opening), max (the cap) and waiting '
          '(acquires waiting for a slot).',
      observer: () {
        final labels = {'budget': name};
        return [
          TomObservedValue(_held, {...labels, 'state': 'in_use'}),
          TomObservedValue(maxTotal, {...labels, 'state': 'max'}),
          TomObservedValue(_waiters.length, {...labels, 'state': 'waiting'}),
        ];
      },
    );
  }

  void _stopObserving() {
    _observation?.cancel();
    _observation = null;
  }

  @override
  String toString() =>
      'TomConnectionBudget($name, in use: $_held of $maxTotal, '
      'waiting: ${_waiters.length}, evictions: $_evictions)';
}

/// One open connection and the times the pool judges it by.
class _Entry<C extends Object> {
  _Entry(this.connection, this.openedAt) : lastReleasedAt = openedAt;

  final C connection;
  final DateTime openedAt;
  DateTime lastReleasedAt;
}

/// A bounded pool of connections of type [C]; see the library documentation.
///
/// [acquire] lends a connection and [release] takes it back. A released
/// connection goes to the longest-waiting [acquire] first, so a caller that
/// arrived later cannot overtake one that has been waiting.
class TomConnectionPool<C extends Object> {
  /// Creates a pool over [factory]. [clock] is injectable for tests.
  ///
  /// With a [budget], every connection the pool opens also holds a slot of it
  /// ([TomConnectionBudget]).
  TomConnectionPool(
    this.factory, {
    this.settings = const TomConnectionPoolSettings(),
    this.budget,
    DateTime Function()? clock,
  }) : _clock = clock ?? tomSystemNow {
    settings.validate();
    budget?._pools.add(this);
  }

  /// Opens, closes and checks the connections.
  final TomConnectionFactory<C> factory;

  /// How the pool sizes itself and retires connections.
  final TomConnectionPoolSettings settings;

  /// The cap this pool shares with others, or `null`.
  final TomConnectionBudget? budget;

  final DateTime Function() _clock;

  /// Idle connections; the most recently released is at the end and is lent
  /// first, so the rest age out under [TomConnectionPoolSettings.idleTimeout].
  final List<_Entry<C>> _idle = [];

  /// Lent connections, by identity.
  final Map<C, _Entry<C>> _lent = HashMap.identity();

  /// Callers waiting for a connection, oldest first. Completed with a
  /// connection handed over by [release], or with `null` when capacity freed
  /// up and the caller should try again.
  final Queue<Completer<C?>> _waiters = Queue();

  int _opening = 0;
  bool _closed = false;

  /// Whether [close] has been called.
  bool get isClosed => _closed;

  /// Open connections, lent or idle, plus those being opened.
  int get size => _idle.length + _lent.length + _opening;

  /// Idle connections.
  int get idleCount => _idle.length;

  /// Lent connections.
  int get lentCount => _lent.length;

  /// Callers waiting in [acquire].
  int get waitingCount => _waiters.length;

  /// Every open connection, lent or idle.
  Iterable<C> get connections => [
    for (final e in _idle) e.connection,
    ..._lent.keys,
  ];

  /// The idle connections, which nothing is using.
  Iterable<C> get idleConnections => [for (final e in _idle) e.connection];

  /// Whether [connection] is currently lent out.
  bool isLent(C connection) => _lent.containsKey(connection);

  /// Lends a connection, opening one if there is room, or waiting up to
  /// [TomConnectionPoolSettings.acquireTimeout] for one to be released.
  ///
  /// Throws `error.datasource.pool.closed` once the pool is closed, and
  /// `error.datasource.pool.acquire_timeout` when the wait runs out. With a
  /// [budget], a connection the pool would open waits for a slot of it within
  /// the same timeout (`error.datasource.pool.budget_exhausted`). A failure
  /// to open a connection propagates as the factory raised it.
  Future<C> acquire() async {
    final deadline = _clock().add(settings.acquireTimeout);
    while (true) {
      _refuseIfClosed();
      _retireIdle();
      final idle = await _takeIdle();
      if (idle != null) return idle;
      if (size < settings.maxSize) return _openLent(deadline);

      final waiter = Completer<C?>();
      _waiters.add(waiter);
      final remaining = deadline.difference(_clock());
      final timer = Timer(remaining.isNegative ? Duration.zero : remaining, () {
        if (waiter.isCompleted) return;
        _waiters.remove(waiter);
        waiter.completeError(
          TomConnectionPoolException(
            'error.datasource.pool.acquire_timeout',
            'No database connection became free within '
                '${settings.acquireTimeout.inMilliseconds} ms; all '
                '${settings.maxSize} are in use.',
            parameters: {
              'maxSize': settings.maxSize,
              'timeoutMs': settings.acquireTimeout.inMilliseconds,
            },
          ),
        );
      });
      final C? handedOver;
      try {
        handedOver = await waiter.future;
      } finally {
        timer.cancel();
      }
      if (handedOver != null) return handedOver;
    }
  }

  /// Takes [connection] back.
  ///
  /// With [discard], or when the connection is no longer usable, past its
  /// [TomConnectionPoolSettings.maxLifetime], or the pool is closed, it is
  /// closed instead of kept. Otherwise it goes to the longest waiter, or to the
  /// idle list. Releasing a connection the pool did not lend throws
  /// [StateError]: that is a bookkeeping bug in the caller.
  Future<void> release(C connection, {bool discard = false}) async {
    final entry = _lent.remove(connection);
    if (entry == null) {
      // throws-outside-family: programmer error — a caller handing back a
      // connection the pool never lent has lost track of its own lease.
      throw StateError('$connection was not lent by this pool.');
    }
    if (discard ||
        _closed ||
        !factory.isUsable(connection) ||
        _expired(entry)) {
      await _destroy(entry);
      _wakeOne(null);
      _fillMinIdle();
      return;
    }
    entry.lastReleasedAt = _clock();
    if (_waiters.isNotEmpty) {
      _lent[connection] = entry;
      _wakeOne(connection);
      return;
    }
    _idle.add(entry);
    _retireIdle();
    _scheduleSweep();
    // A pool waiting for a slot of the budget may evict this one.
    budget?._signal();
  }

  Timer? _sweep;

  /// With [TomConnectionPoolSettings.sweepIdle], retires idle connections
  /// once the oldest of them has been idle for the idle timeout, and again
  /// while any remain.
  void _scheduleSweep() {
    if (!settings.sweepIdle || _closed || _sweep != null) return;
    if (_idle.length <= settings.minIdle) return;
    final oldest = _idle
        .map((e) => e.lastReleasedAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final due = settings.idleTimeout - _clock().difference(oldest);
    _sweep = Timer(due.isNegative ? Duration.zero : due, () {
      _sweep = null;
      _retireIdle();
      _scheduleSweep();
    });
  }

  /// Closes the pool: idle connections are closed now, lent ones when they are
  /// released, and every waiter fails with `error.datasource.pool.closed`.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    budget?._pools.remove(this);
    _sweep?.cancel();
    _sweep = null;
    while (_waiters.isNotEmpty) {
      _waiters.removeFirst().completeError(_closedException());
    }
    final idle = List.of(_idle);
    _idle.clear();
    for (final e in idle) {
      await _destroy(e);
    }
  }

  void _refuseIfClosed() {
    if (_closed) throw _closedException();
  }

  TomConnectionPoolException _closedException() => TomConnectionPoolException(
    'error.datasource.pool.closed',
    'The connection pool has been closed.',
  );

  /// Lends the most recently released usable idle connection, discarding the
  /// ones that are down, past their lifetime or fail validation.
  Future<C?> _takeIdle() async {
    while (_idle.isNotEmpty) {
      final entry = _idle.removeLast();
      if (!factory.isUsable(entry.connection) || _expired(entry)) {
        await _destroy(entry);
        continue;
      }
      _lent[entry.connection] = entry;
      final idleFor = _clock().difference(entry.lastReleasedAt);
      if (idleFor > settings.validateAfterIdle) {
        bool valid;
        try {
          valid = await factory.validate(entry.connection);
        } catch (_) {
          valid = false;
        }
        if (!valid) {
          _lent.remove(entry.connection);
          await _destroy(entry);
          continue;
        }
      }
      return entry.connection;
    }
    return null;
  }

  /// Opens a connection and lends it; the slot is reserved while opening so
  /// concurrent callers cannot open more than [TomConnectionPoolSettings.maxSize].
  /// With a [budget], a slot of it is taken first, by [deadline].
  Future<C> _openLent(DateTime deadline) async {
    _opening++;
    final budget = this.budget;
    if (budget != null) {
      try {
        await budget._take(this, deadline, _clock);
      } catch (_) {
        _opening--;
        _wakeOne(null);
        rethrow;
      }
    }
    C opened;
    try {
      opened = await factory.open();
    } catch (_) {
      _opening--;
      budget?._give();
      // The reserved slot is free again; a waiter may take it.
      _wakeOne(null);
      rethrow;
    }
    _opening--;
    _lent[opened] = _Entry(opened, _clock());
    if (_closed) {
      await release(opened, discard: true);
      throw _closedException();
    }
    return opened;
  }

  bool _expired(_Entry<C> entry) =>
      _clock().difference(entry.openedAt) >= settings.maxLifetime;

  /// Closes idle connections past their idle timeout or lifetime, keeping
  /// [TomConnectionPoolSettings.minIdle] of them.
  void _retireIdle() {
    final now = _clock();
    final retire = <_Entry<C>>[];
    var kept = _idle.length;
    for (final e in _idle) {
      final idleTooLong =
          now.difference(e.lastReleasedAt) >= settings.idleTimeout &&
          kept > settings.minIdle;
      if (_expired(e) || idleTooLong) {
        retire.add(e);
        kept--;
      }
    }
    for (final e in retire) {
      _idle.remove(e);
      unawaited(_destroy(e));
    }
  }

  /// Opens idle connections in the background until [TomConnectionPoolSettings.minIdle]
  /// are available. A failure is left for the next [acquire] to meet.
  void _fillMinIdle() {
    if (_closed) return;
    final missing = settings.minIdle - _idle.length;
    for (var i = 0; i < missing && size < settings.maxSize; i++) {
      // Ahead of demand only while the budget has a free slot: keeping idle
      // connections is never a reason to evict another pool's.
      if (budget != null && !budget!._tryTake()) return;
      _opening++;
      unawaited(
        factory.open().then(
          (c) {
            _opening--;
            final entry = _Entry(c, _clock());
            if (_closed) {
              unawaited(_destroy(entry));
              return;
            }
            if (_waiters.isNotEmpty) {
              _lent[c] = entry;
              _wakeOne(c);
            } else {
              _idle.add(entry);
            }
          },
          onError: (Object _) {
            _opening--;
            budget?._give();
            _wakeOne(null);
          },
        ),
      );
    }
  }

  void _wakeOne(C? connection) {
    if (_waiters.isEmpty) {
      if (connection != null) {
        // Nobody to hand it to after all: keep it idle.
        final entry = _lent.remove(connection);
        if (entry != null) _idle.add(entry);
      }
      return;
    }
    _waiters.removeFirst().complete(connection);
  }

  Future<void> _destroy(_Entry<C> entry) async {
    try {
      await factory.close(entry.connection);
    } catch (_) {
      // A connection being retired is gone either way; the driver's own
      // close logs what it knows.
    }
    budget?._give();
  }

  /// When the longest-idle connection was released, or `null` without one.
  DateTime? get _oldestIdleAt {
    DateTime? oldest;
    for (final e in _idle) {
      if (oldest == null || e.lastReleasedAt.isBefore(oldest)) {
        oldest = e.lastReleasedAt;
      }
    }
    return oldest;
  }

  /// Closes the longest-idle connection for the [budget].
  Future<void> _evictOldestIdle() async {
    if (_idle.isEmpty) return;
    var oldest = _idle.first;
    for (final e in _idle) {
      if (e.lastReleasedAt.isBefore(oldest.lastReleasedAt)) oldest = e;
    }
    _idle.remove(oldest);
    await _destroy(oldest);
  }

  @override
  String toString() =>
      'TomConnectionPool(lent: $lentCount, idle: $idleCount, '
      'waiting: $waitingCount, max: ${settings.maxSize}'
      '${_closed ? ', closed' : ''})';
}
