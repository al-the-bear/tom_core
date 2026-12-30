/// The connection pool every SQL driver shares.
///
/// Driven through a fake factory and an injected clock, so sizing, reuse,
/// waiting, hand-over, retirement and closing are each observable without a
/// database. How a driver pins a pooled connection to a transaction is the
/// MariaDB data source's suite; how two transactions run side by side against
/// a real server is `datasources_db_test.dart`.
library;

import 'dart:async';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

class _Conn {
  _Conn(this.id);
  final int id;
  bool usable = true;
  bool valid = true;
  bool closed = false;
  @override
  String toString() => 'conn#$id';
}

class _Factory implements TomConnectionFactory<_Conn> {
  int opened = 0;
  int validations = 0;
  Object? openFailure;
  final List<_Conn> closedConns = [];

  @override
  Future<_Conn> open() async {
    if (openFailure != null) throw openFailure!;
    return _Conn(++opened);
  }

  @override
  Future<void> close(_Conn c) async {
    c.closed = true;
    closedConns.add(c);
  }

  @override
  bool isUsable(_Conn c) => c.usable && !c.closed;

  @override
  Future<bool> validate(_Conn c) async {
    validations++;
    return c.valid;
  }
}

/// A factory over a shared count, so connections open across several pools
/// can be held against a budget.
class _CountingFactory extends _Factory {
  _CountingFactory(this.counter);
  final _OpenCounter counter;

  @override
  Future<_Conn> open() async {
    final c = await super.open();
    counter.open++;
    if (counter.open > counter.peak) counter.peak = counter.open;
    return c;
  }

  @override
  Future<void> close(_Conn c) async {
    counter.open--;
    await super.close(c);
  }
}

class _OpenCounter {
  int open = 0;
  int peak = 0;
}

Future<String> _scrape() async {
  final handler = const Pipeline()
      .addMiddleware(tomMetricsEndpointMiddleware())
      .addHandler((_) => Response.notFound(''));
  final response = await handler(
    Request('GET', Uri.parse('http://localhost/metrics')),
  );
  return response.readAsString();
}

Matcher _poolError(String key) =>
    throwsA(isA<TomConnectionPoolException>().having((e) => e.key, 'key', key));

void main() {
  late _Factory factory;
  late DateTime now;
  TomConnectionPool<_Conn> pool([
    TomConnectionPoolSettings settings = const TomConnectionPoolSettings(),
  ]) => TomConnectionPool(factory, settings: settings, clock: () => now);

  setUp(() {
    factory = _Factory();
    now = DateTime.utc(2026, 10, 12, 12);
  });

  group('settings', () {
    test('the defaults are the common JDBC-pool values', () {
      const s = TomConnectionPoolSettings();
      expect(s.maxSize, 10);
      expect(s.minIdle, 0);
      expect(s.acquireTimeout, const Duration(seconds: 30));
      expect(s.idleTimeout, const Duration(minutes: 10));
      expect(s.maxLifetime, const Duration(minutes: 30));
      expect(s.validateAfterIdle, const Duration(seconds: 30));
    });

    test('unusable settings are refused when the pool is built', () {
      for (final s in const [
        TomConnectionPoolSettings(maxSize: 0),
        TomConnectionPoolSettings(maxSize: 2, minIdle: 3),
        TomConnectionPoolSettings(minIdle: -1),
        TomConnectionPoolSettings(acquireTimeout: Duration.zero),
      ]) {
        expect(
          () => pool(s),
          _poolError('error.datasource.pool.invalid_settings'),
          reason: '$s',
        );
      }
    });
  });

  group('lending', () {
    test('opens nothing until asked, and one connection per caller', () async {
      final p = pool();
      expect(factory.opened, 0);
      final a = await p.acquire();
      final b = await p.acquire();
      expect(identical(a, b), isFalse);
      expect(factory.opened, 2);
      expect(p.lentCount, 2);
    });

    test('a released connection is lent again rather than a new one', () async {
      final p = pool();
      final a = await p.acquire();
      await p.release(a);
      expect(p.idleCount, 1);
      expect(await p.acquire(), same(a));
      expect(factory.opened, 1);
    });

    test('never opens more than maxSize', () async {
      final p = pool(const TomConnectionPoolSettings(maxSize: 2));
      await Future.wait([p.acquire(), p.acquire()]);
      final third = p.acquire();
      await Future<void>.delayed(Duration.zero);
      expect(factory.opened, 2);
      expect(p.waitingCount, 1);
      unawaited(third.catchError((_) => _Conn(0)));
      await p.close();
    });

    test('releasing what was not lent is a bookkeeping error', () async {
      final p = pool();
      expect(() => p.release(_Conn(99)), throwsStateError);
    });

    test('a failed open propagates and frees its slot', () async {
      final p = pool(const TomConnectionPoolSettings(maxSize: 1));
      factory.openFailure = StateError('server down');
      await expectLater(p.acquire(), throwsStateError);
      factory.openFailure = null;
      expect(p.size, 0);
      expect((await p.acquire()).id, 1);
    });
  });

  group('waiting', () {
    test('a waiter receives the next released connection', () async {
      final p = pool(const TomConnectionPoolSettings(maxSize: 1));
      final a = await p.acquire();
      final waiting = p.acquire();
      await Future<void>.delayed(Duration.zero);
      await p.release(a);
      expect(await waiting, same(a));
      expect(p.lentCount, 1);
      expect(p.idleCount, 0);
    });

    test('waiters are served in arrival order', () async {
      final p = pool(const TomConnectionPoolSettings(maxSize: 1));
      final a = await p.acquire();
      final order = <String>[];
      final first = p.acquire().then((c) {
        order.add('first');
        return c;
      });
      final second = p.acquire().then((c) {
        order.add('second');
        return c;
      });
      await Future<void>.delayed(Duration.zero);
      await p.release(a);
      await p.release(await first);
      await second;
      expect(order, ['first', 'second']);
    });

    test('a discarded connection lets a waiter open a fresh one', () async {
      final p = pool(const TomConnectionPoolSettings(maxSize: 1));
      final a = await p.acquire();
      final waiting = p.acquire();
      await Future<void>.delayed(Duration.zero);
      await p.release(a, discard: true);
      final b = await waiting;
      expect(identical(a, b), isFalse);
      expect(a.closed, isTrue);
    });

    test('the wait ends with a typed timeout', () async {
      final p = pool(
        const TomConnectionPoolSettings(
          maxSize: 1,
          acquireTimeout: Duration(milliseconds: 20),
        ),
      );
      await p.acquire();
      await expectLater(
        p.acquire(),
        _poolError('error.datasource.pool.acquire_timeout'),
      );
      expect(p.waitingCount, 0);
    });
  });

  group('retiring', () {
    test('a connection that went down is replaced, not lent', () async {
      final p = pool();
      final a = await p.acquire();
      await p.release(a);
      a.usable = false;
      final b = await p.acquire();
      expect(identical(a, b), isFalse);
      expect(a.closed, isTrue);
    });

    test('a connection released unusable is closed', () async {
      final p = pool();
      final a = await p.acquire();
      a.usable = false;
      await p.release(a);
      expect(a.closed, isTrue);
      expect(p.idleCount, 0);
    });

    test('a briefly idle connection is lent without validation', () async {
      final p = pool();
      final a = await p.acquire();
      await p.release(a);
      now = now.add(const Duration(seconds: 10));
      await p.acquire();
      expect(factory.validations, 0);
    });

    test(
      'a long-idle connection is validated, and replaced when it fails',
      () async {
        final p = pool();
        final a = await p.acquire();
        await p.release(a);
        now = now.add(const Duration(minutes: 1));
        a.valid = false;
        final b = await p.acquire();
        expect(factory.validations, 1);
        expect(identical(a, b), isFalse);
        expect(a.closed, isTrue);
      },
    );

    test('an idle connection past the idle timeout is closed', () async {
      final p = pool();
      final a = await p.acquire();
      final b = await p.acquire();
      await p.release(a);
      now = now.add(const Duration(minutes: 11));
      await p.release(b);
      expect(a.closed, isTrue);
      expect(p.idleConnections, [b]);
    });

    test('minIdle connections survive the idle timeout', () async {
      final p = pool(const TomConnectionPoolSettings(minIdle: 1));
      final a = await p.acquire();
      await p.release(a);
      now = now.add(const Duration(minutes: 11));
      final b = await p.acquire();
      expect(b, same(a));
    });

    test('a connection past its lifetime is replaced on release', () async {
      final p = pool();
      final a = await p.acquire();
      now = now.add(const Duration(minutes: 31));
      await p.release(a);
      expect(a.closed, isTrue);
      expect(p.idleCount, 0);
    });
  });

  group('closing', () {
    test(
      'closes idle connections, then the lent ones as they return',
      () async {
        final p = pool();
        final a = await p.acquire();
        final b = await p.acquire();
        await p.release(a);
        await p.close();
        expect(a.closed, isTrue);
        expect(b.closed, isFalse);
        await p.release(b);
        expect(b.closed, isTrue);
      },
    );

    test('refuses to lend once closed, and fails its waiters', () async {
      final p = pool(const TomConnectionPoolSettings(maxSize: 1));
      await p.acquire();
      final waiting = p.acquire();
      await Future<void>.delayed(Duration.zero);
      final refused = expectLater(
        waiting,
        _poolError('error.datasource.pool.closed'),
      );
      await p.close();
      await refused;
      await expectLater(
        p.acquire(),
        _poolError('error.datasource.pool.closed'),
      );
    });

    test('closing twice is harmless', () async {
      final p = pool();
      await p.close();
      await p.close();
      expect(p.isClosed, isTrue);
    });
  });
  group('a shared budget', () {
    late _OpenCounter counter;
    TomConnectionPool<_Conn> member(
      TomConnectionBudget budget, {
      int maxSize = 4,
      Duration acquireTimeout = const Duration(seconds: 30),
    }) => TomConnectionPool(
      _CountingFactory(counter),
      settings: TomConnectionPoolSettings(
        maxSize: maxSize,
        acquireTimeout: acquireTimeout,
      ),
      budget: budget,
      clock: () => now,
    );

    setUp(() => counter = _OpenCounter());

    test('BU-1: fifty pools stay under the cap together', () async {
      final budget = TomConnectionBudget('bu1', 10);
      final pools = [for (var i = 0; i < 50; i++) member(budget, maxSize: 2)];
      // Each pool is used in turn and keeps its connection idle: past the
      // tenth, every pool takes an idle connection from another.
      for (final p in pools) {
        final c = await p.acquire();
        await p.release(c);
        expect(budget.inUse, lessThanOrEqualTo(10));
      }
      // And all at once: every pool asks for two at the same time.
      final lent = <(TomConnectionPool<_Conn>, _Conn)>[];
      Future<void> burst(TomConnectionPool<_Conn> p) async {
        final c = await p.acquire();
        lent.add((p, c));
        await Future<void>.delayed(Duration.zero);
        await p.release(c);
      }

      await Future.wait([
        for (final p in pools) ...[burst(p), burst(p)],
      ]);
      expect(counter.peak, 10, reason: 'the cap is used, never passed');
      expect(budget.inUse, lessThanOrEqualTo(10));
      expect(lent, hasLength(100));
      expect(budget.evictions, greaterThan(0));
      for (final p in pools) {
        await p.close();
      }
      expect(budget.inUse, 0);
      expect(counter.open, 0);
    });

    test('BU-2: under the cap, a pool takes another pool\'s idle '
        'connection', () async {
      final budget = TomConnectionBudget('bu2', 1);
      final a = member(budget);
      final b = member(budget);
      final ca = await a.acquire();
      await a.release(ca);
      expect(a.idleCount, 1);

      final cb = await b.acquire();
      expect(ca.closed, isTrue, reason: "a's idle connection was closed");
      expect(a.idleCount, 0);
      expect(b.lentCount, 1);
      expect(budget.inUse, 1);
      expect(budget.evictions, 1);
      await b.release(cb);
    });

    test(
      'BU-3: the longest-idle connection of another pool goes first',
      () async {
        final budget = TomConnectionBudget('bu3', 3);
        final a = member(budget);
        final b = member(budget);
        final c = member(budget);
        final ca = await a.acquire();
        final cc = await c.acquire();
        final cb = await b.acquire();
        await a.release(ca);
        now = now.add(const Duration(seconds: 5));
        await c.release(cc);
        now = now.add(const Duration(seconds: 5));
        await b.release(cb);

        // b's own idle connection is the newest; a's is the oldest of the
        // others'. A second connection for b is taken from a.
        final first = await b.acquire();
        expect(first, same(cb), reason: 'a pool uses its own idle one first');
        final second = await b.acquire();
        expect(ca.closed, isTrue);
        expect(cc.closed, isFalse);
        expect(b.lentCount, 2);
        await b.release(first);
        await b.release(second);
      },
    );

    test('BU-4: with nothing idle, an acquire waits for a connection to go '
        'idle elsewhere', () async {
      final budget = TomConnectionBudget('bu4', 1);
      final a = member(budget);
      final b = member(budget);
      final ca = await a.acquire();
      var served = false;
      final waiting = b.acquire().then((c) {
        served = true;
        return c;
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(served, isFalse);
      expect(budget.waitingCount, 1);

      await a.release(ca);
      final cb = await waiting;
      expect(ca.closed, isTrue);
      expect(budget.inUse, 1);
      await b.release(cb);
    });

    test('BU-5: an acquire that finds no slot within its timeout fails '
        'naming the budget', () async {
      final budget = TomConnectionBudget('bu5', 1);
      final a = member(budget);
      final b = member(
        budget,
        acquireTimeout: const Duration(milliseconds: 20),
      );
      final ca = await a.acquire();
      await expectLater(
        b.acquire(),
        throwsA(
          isA<TomConnectionPoolException>()
              .having(
                (e) => e.key,
                'key',
                'error.datasource.pool.budget_exhausted',
              )
              .having((e) => e.parameters?['budget'], 'budget', 'bu5'),
        ),
      );
      expect(b.size, 0, reason: 'the reserved slot was given back');
      expect(budget.waitingCount, 0);
      await a.release(ca);
    });

    test('BU-6: a connection that fails to open gives its slot back', () async {
      final budget = TomConnectionBudget('bu6', 1);
      final failing = _Factory()..openFailure = StateError('down');
      final p = TomConnectionPool(failing, budget: budget, clock: () => now);
      await expectLater(p.acquire(), throwsStateError);
      expect(budget.inUse, 0);
      final ok = member(budget);
      await ok.release(await ok.acquire());
    });

    test('BU-7: closing a pool frees its idle slots now and its lent ones on '
        'release', () async {
      final budget = TomConnectionBudget('bu7', 2);
      final a = member(budget);
      final idle = await a.acquire();
      final lent = await a.acquire();
      await a.release(idle);
      await a.close();
      expect(budget.inUse, 1);
      expect(
        budget.poolCount,
        0,
        reason: 'a closed pool is no eviction target',
      );
      await a.release(lent);
      expect(budget.inUse, 0);
    });

    test('BU-8: a budget needs a positive cap, and a registered one is '
        'found by name and reported', () async {
      expect(
        () => TomConnectionBudget('bad', 0),
        _poolError('error.datasource.pool.invalid_settings'),
      );
      final budget = TomConnectionBudget('bu8', 7);
      TomConnectionBudget.register(budget);
      addTearDown(() => TomConnectionBudget.unregister(budget));
      expect(TomConnectionBudget.named('bu8'), same(budget));
      final p = member(budget);
      final c = await p.acquire();
      final text = await _scrape();
      expect(
        text,
        allOf([
          contains(
            'tom_db_pool_budget_connections{budget="bu8",state="in_use"} 1',
          ),
          contains(
            'tom_db_pool_budget_connections{budget="bu8",state="max"} 7',
          ),
          contains(
            'tom_db_pool_budget_connections{budget="bu8",state="waiting"} 0',
          ),
        ]),
      );
      await p.release(c);
      TomConnectionBudget.unregister(budget);
      expect(TomConnectionBudget.named('bu8'), isNull);
      expect(await _scrape(), isNot(contains('budget="bu8"')));
    });
  });
}
