/// The framework's clock: `TomControllableClock` over its setting stores, the
/// bean locator's resolution of it, and the scheduler's `runDue` moving with
/// it — on one node, and on two nodes sharing a clock file, a job store and a
/// lease lock.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_kernel/tom_core_kernel_io.dart';

/// An actual time a test moves by hand.
class _Actual extends TomClock {
  _Actual(this.time);
  DateTime time;
  @override
  DateTime now() => time;
}

class _Ok extends TomCommand {
  @override
  Future<Object?> execute() async => 'ok';
}

class _Boom extends TomCommand {
  @override
  Future<Object?> execute() async => throw StateError('boom');
}

/// A store that writes only asynchronously, as object storage does.
class _AsyncOnlyStore extends TomClockSettingStore {
  TomClockSetting? stored;
  int writes = 0;

  @override
  TomClockSetting? read() => stored;

  @override
  TomClockSetting? update(
    TomClockSetting? Function(TomClockSetting? current) change,
  ) => throw TomClockException.asynchronousStore('a test store');

  @override
  Future<TomClockSetting?> updateAsync(
    TomClockSetting? Function(TomClockSetting? current) change,
  ) async {
    await Future<void>.delayed(Duration.zero);
    writes++;
    return stored = change(stored);
  }
}

final _t0 = DateTime.utc(2030, 3, 1, 8);

void main() {
  late _Actual actual;
  late TomControllableClock clock;

  setUp(() {
    actual = _Actual(_t0);
    clock = TomControllableClock(enabled: true, actual: actual);
  });
  tearDown(TomClock.reset);

  group('TomControllableClock', () {
    test('CLK-01: answers the actual time until set', () {
      expect(clock.now(), _t0);
      expect(clock.isSet, isFalse);
      actual.time = _t0.add(const Duration(seconds: 5));
      expect(clock.now(), _t0.add(const Duration(seconds: 5)));
    });

    test('CLK-02: set frozen stands still; set running runs on', () {
      final at = DateTime.utc(2031);
      clock.set(at, frozen: true);
      actual.time = actual.time.add(const Duration(hours: 1));
      expect(clock.now(), at);
      clock.set(at.add(const Duration(minutes: 1)));
      actual.time = actual.time.add(const Duration(seconds: 30));
      expect(clock.now(), at.add(const Duration(minutes: 1, seconds: 30)));
    });

    test('CLK-03: advance moves forward, frozen or running as it was', () {
      clock.set(DateTime.utc(2031), frozen: true);
      clock.advance(const Duration(days: 2));
      expect(clock.now(), DateTime.utc(2031, 1, 3));
      expect(clock.setting!.frozen, isTrue);
      clock.resume();
      actual.time = actual.time.add(const Duration(seconds: 10));
      expect(clock.now(), DateTime.utc(2031, 1, 3, 0, 0, 10));
      clock.freeze();
      actual.time = actual.time.add(const Duration(hours: 5));
      expect(clock.now(), DateTime.utc(2031, 1, 3, 0, 0, 10));
    });

    test('CLK-04: an unset clock advances from the actual time, running', () {
      clock.advance(const Duration(hours: 3));
      expect(clock.now(), _t0.add(const Duration(hours: 3)));
      actual.time = actual.time.add(const Duration(minutes: 1));
      expect(clock.now(), _t0.add(const Duration(hours: 3, minutes: 1)));
    });

    test('CLK-05: never back between resets; reset returns to the actual '
        'time', () {
      clock.set(_t0.add(const Duration(days: 1)), frozen: true);
      expect(
        () => clock.set(_t0),
        throwsA(
          isA<TomClockException>().having(
            (e) => e.key,
            'key',
            'clock.error.backwards',
          ),
        ),
      );
      expect(
        () => clock.advance(const Duration(seconds: -1)),
        throwsA(isA<TomClockException>()),
      );
      expect(
        () => clock.set(_t0.subtract(const Duration(hours: 1))),
        throwsA(isA<TomClockException>()),
      );
      clock.reset();
      expect(clock.now(), _t0);
      clock.set(_t0.add(const Duration(minutes: 1)));
      expect(clock.now(), _t0.add(const Duration(minutes: 1)));
    });

    test('CLK-05b: the first setting after a reset may name a time before '
        'the actual one; after that, not', () {
      clock.set(DateTime.utc(2020, 1, 1), frozen: true);
      expect(clock.now(), DateTime.utc(2020, 1, 1));
      expect(
        () => clock.set(DateTime.utc(2019, 12, 31)),
        throwsA(isA<TomClockException>()),
      );
      clock.reset();
      clock.set(DateTime.utc(2019, 12, 31));
      expect(clock.now(), DateTime.utc(2019, 12, 31));
    });

    test('CLK-06: a running setting does not go back when the actual time is '
        'corrected backwards', () {
      clock.set(_t0.add(const Duration(hours: 1)));
      actual.time = _t0.add(const Duration(seconds: 20));
      final later = clock.now();
      actual.time = _t0.add(const Duration(seconds: 5));
      expect(clock.now(), later);
    });

    test('CLK-07: without test support the clock answers the actual time, '
        'refuses to be set, and reports a stored setting once', () {
      final store = TomMemoryClockSettingStore()
        ..update(
          (_) =>
              TomClockSetting(at: DateTime.utc(2040), setAt: _t0, frozen: true),
        );
      final reported = <TomClockSetting>[];
      final production = TomControllableClock(
        store: store,
        actual: actual,
        onIgnoredSetting: reported.add,
      );
      expect(production.now(), _t0);
      expect(production.now(), _t0);
      expect(reported, hasLength(1));
      expect(reported.single.at, DateTime.utc(2040));
      expect(production.isSet, isFalse);
      expect(
        () => production.set(DateTime.utc(2041)),
        throwsA(
          isA<TomClockException>().having(
            (e) => e.key,
            'key',
            'clock.error.not_enabled',
          ),
        ),
      );
      expect(() => production.reset(), throwsA(isA<TomClockException>()));
      // Looked at again once a minute: the same setting is not reported again,
      // a new one is.
      actual.time = _t0.add(const Duration(minutes: 2));
      production.now();
      expect(reported, hasLength(1));
      store.update(
        (_) =>
            TomClockSetting(at: DateTime.utc(2042), setAt: _t0, frozen: true),
      );
      actual.time = _t0.add(const Duration(minutes: 4));
      production.now();
      expect(reported, hasLength(2));
    });

    test('CLK-08: a setting is read from its store at most once per '
        'refreshEvery', () {
      final store = TomMemoryClockSettingStore();
      final reader = TomControllableClock(
        store: store,
        enabled: true,
        actual: actual,
      );
      expect(reader.now(), _t0);
      store.update(
        (_) =>
            TomClockSetting(at: DateTime.utc(2035), setAt: _t0, frozen: true),
      );
      actual.time = _t0.add(const Duration(milliseconds: 500));
      expect(reader.now(), _t0.add(const Duration(milliseconds: 500)));
      actual.time = _t0.add(const Duration(seconds: 1));
      expect(reader.now(), DateTime.utc(2035));
    });

    test('CLK-09: TomClockSetting round-trips as JSON and refuses anything '
        'else', () {
      final setting = TomClockSetting(
        at: DateTime.utc(2030, 1, 2),
        setAt: _t0,
        frozen: false,
      );
      expect(TomClockSetting.fromJson(setting.toJson()), setting);
      expect(
        () => TomClockSetting.fromJson({'at': 'yesterday'}),
        throwsA(
          isA<TomClockException>().having(
            (e) => e.key,
            'key',
            'clock.error.malformed_setting',
          ),
        ),
      );
    });
  });

  group('the asynchronous operations', () {
    test(
      'CLK-15: setAsync, advanceAsync, freezeAsync, resumeAsync and '
      'resetAsync work on a synchronous store as their synchronous twins',
      () async {
        await clock.setAsync(DateTime.utc(2031), frozen: true);
        expect(clock.now(), DateTime.utc(2031));
        await clock.advanceAsync(const Duration(hours: 2));
        expect(clock.now(), DateTime.utc(2031, 1, 1, 2));
        await clock.resumeAsync();
        actual.time = actual.time.add(const Duration(seconds: 3));
        expect(clock.now(), DateTime.utc(2031, 1, 1, 2, 0, 3));
        await clock.freezeAsync();
        expect(clock.setting!.frozen, isTrue);
        await clock.resetAsync();
        expect(clock.now(), actual.time);
      },
    );

    test(
      'CLK-16: a store that writes only asynchronously is changed through '
      'the async operations; the synchronous ones say why they cannot',
      () async {
        final store = _AsyncOnlyStore();
        final asyncClock = TomControllableClock(
          store: store,
          enabled: true,
          actual: actual,
          refreshEvery: Duration.zero,
        );
        expect(
          () => asyncClock.set(DateTime.utc(2031)),
          throwsA(
            isA<TomClockException>().having(
              (e) => e.key,
              'key',
              'clock.error.asynchronous_store',
            ),
          ),
        );
        await asyncClock.setAsync(DateTime.utc(2031), frozen: true);
        await asyncClock.advanceAsync(const Duration(days: 1));
        expect(asyncClock.now(), DateTime.utc(2031, 1, 2));
        expect(store.writes, 2);
        expect(
          () => asyncClock.advanceAsync(const Duration(seconds: -1)),
          throwsA(isA<TomClockException>()),
        );
      },
    );
  });

  group('TomFileClockSettingStore', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('tom_clock_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('CLK-10: two clocks over one clock file answer the same time; a set '
        'or advance on either moves both', () {
      final path = '${dir.path}/clock.json';
      final a = TomControllableClock(
        store: TomFileClockSettingStore(path),
        enabled: true,
        actual: actual,
      );
      final b = TomControllableClock(
        store: TomFileClockSettingStore(path),
        enabled: true,
        actual: actual,
      );
      expect(File(path).existsSync(), isFalse);
      a.set(DateTime.utc(2032, 6, 1), frozen: true);
      actual.time = actual.time.add(const Duration(seconds: 2));
      expect(b.now(), DateTime.utc(2032, 6, 1));
      b.advance(const Duration(hours: 4));
      actual.time = actual.time.add(const Duration(seconds: 2));
      expect(a.now(), DateTime.utc(2032, 6, 1, 4));
      a.reset();
      expect(File(path).existsSync(), isFalse);
      actual.time = actual.time.add(const Duration(seconds: 2));
      expect(b.now(), actual.time);
    });
  });

  group('the bean locator', () {
    tearDown(TomBean.resetBeanContext);

    test('CLK-11: a clock registered under TomClock becomes the framework '
        'clock; reset takes it back', () {
      TomBean.overrideWithType<TomClock>(clock);
      expect(TomClock.current, same(clock));
      clock.set(DateTime.utc(2033), frozen: true);
      expect(tomNow(), DateTime.utc(2033));
      TomBean.resetBeanContext();
      expect(TomClock.current, same(TomClock.system));
    });
  });

  group('TomScheduler.runDue', () {
    TomJobDefinition hourly(List<String> ran, {bool fail = false}) =>
        TomJobDefinition(
          name: 'hourly',
          schedule: TomIntervalSchedule(const Duration(hours: 1)),
          retryPolicy: const TomRetryPolicy(maxAttempts: 1),
          body: (run) {
            ran.add(run.scheduledFor.toIso8601String());
            return fail ? _Boom() : _Ok();
          },
        );

    test('CLK-12: a due job moves with the controllable clock, and runDue '
        'returns each run with its outcome', () async {
      TomClock.current = clock;
      clock.set(_t0.add(const Duration(minutes: 30)), frozen: true);
      final ran = <String>[];
      final scheduler = TomScheduler(
        store: TomMemoryJobStore(),
        dispatcher: const TomInlineJobDispatcher(),
        onAlert: (_) {},
      )..register(hourly(ran));
      addTearDown(scheduler.close);

      expect(await scheduler.runDue(), isEmpty);
      expect(ran, isEmpty);

      clock.advance(const Duration(hours: 1));
      final runs = await scheduler.runDue();
      expect(ran, ['2030-03-01T09:00:00.000Z']);
      expect(runs.single.jobName, 'hourly');
      expect(runs.single.state, TomJobRunState.succeeded);
      expect(await scheduler.runDue(), isEmpty, reason: 'nothing more due');
    });

    test('CLK-13: a failing run is returned failed, with its error', () async {
      TomClock.current = clock;
      clock.set(_t0.add(const Duration(minutes: 30)), frozen: true);
      final scheduler = TomScheduler(
        store: TomMemoryJobStore(),
        dispatcher: const TomInlineJobDispatcher(),
        onAlert: (_) {},
      )..register(hourly([], fail: true));
      addTearDown(scheduler.close);
      await scheduler.runDue();
      clock.advance(const Duration(hours: 1));
      final runs = await scheduler.runDue();
      expect(runs.single.state, TomJobRunState.failed);
      expect(runs.single.lastError, contains('boom'));
    });
  });

  group('two nodes over one clock file', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('tom_clock_nodes_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('CLK-14: a set, freeze and advance through the shared file moves '
        'both nodes, and each due run executes once', () async {
      final clockFile = '${dir.path}/clock.json';
      final ran = <String>[];
      TomScheduler node(String name) {
        final nodeClock = TomControllableClock(
          store: TomFileClockSettingStore(clockFile),
          enabled: true,
          refreshEvery: Duration.zero,
        );
        return TomScheduler(
          store: TomFileJobStore('${dir.path}/jobs.json'),
          lock: TomFileLeaseLock('${dir.path}/leases'),
          dispatcher: const TomInlineJobDispatcher(),
          clock: nodeClock.now,
          ownerId: name,
          onAlert: (_) {},
        )..register(
          TomJobDefinition(
            name: 'hourly',
            schedule: TomIntervalSchedule(const Duration(hours: 1)),
            body: (run) {
              ran.add('$name ${run.scheduledFor.toIso8601String()}');
              return _Ok();
            },
          ),
        );
      }

      final a = node('node-a');
      final b = node('node-b');
      addTearDown(a.close);
      addTearDown(b.close);
      final control = TomControllableClock(
        store: TomFileClockSettingStore(clockFile),
        enabled: true,
      );

      // Set running, then frozen: both nodes read the frozen time.
      control.set(DateTime.utc(2034, 1, 1, 0, 30));
      final frozenAt = control.freeze().at;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(control.now(), frozenAt);
      await Future.wait([a.runDue(), b.runDue()]);
      expect(ran, isEmpty);

      control.advance(const Duration(hours: 1));
      final results = await Future.wait([a.runDue(), b.runDue()]);
      expect(ran, hasLength(1), reason: 'the window runs once: $ran');
      expect(ran.single, endsWith('2034-01-01T01:00:00.000Z'));
      expect(TomFileClockSettingStore(clockFile).read()!.frozen, isTrue);
      expect([for (final r in results) ...r].map((run) => run.state).toSet(), {
        TomJobRunState.succeeded,
      });

      control.advance(const Duration(hours: 1));
      await Future.wait([b.runDue(), a.runDue()]);
      expect(ran, hasLength(2), reason: '$ran');
      expect(ran.last, endsWith('2034-01-01T02:00:00.000Z'));
    });
  });
}
