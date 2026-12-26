/// The server's reads of the time follow the framework's clock: a token
/// expires, a second-factor attempt is pruned and a rate-limit window lapses
/// when a test installation moves its clock. `TomServerClock` honours the
/// clock file only where test support is enabled, and anywhere else answers
/// the actual time and raises an alert and an audit entry for the file.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

class _Config extends TomBaseServerConfiguration {
  _Config() : super([]);
  @override
  void setValues(Map<String, Object?> values) {}
}

final _t0 = DateTime.utc(2030, 5, 1, 12);

void main() {
  // A development fallback generates keys: into a temporary folder, never
  // into the user's ~/.tom/dev_keys.
  TomTestKeys.useTemporaryDevelopmentKeys();
  late TomControllableClock clock;

  setUp(() {
    clock = TomControllableClock(enabled: true);
    TomClock.current = clock;
    clock.set(_t0, frozen: true);
  });
  tearDown(TomClock.reset);

  test('SCLK-01: a token minted at the clock\'s time expires when the clock '
      'passes its expiry', () {
    TomDevMode.enabled = true;
    addTearDown(() => TomDevMode.enabled = null);
    final token = TomClientJwtToken(
      TomServerJwtToken({
        'username': 'alice',
      }, expiresIn: const Duration(minutes: 15)).getJWT('issuer'),
      decrypt: false,
    );
    expect(
      DateTime.parse(token.payload!['validUntil'] as String),
      _t0.add(const Duration(minutes: 15)),
    );
    TomBearerAuthentication.checkTokenLifetime(token);
    clock.advance(const Duration(minutes: 14, seconds: 59));
    TomBearerAuthentication.checkTokenLifetime(token);
    clock.advance(const Duration(seconds: 1));
    expect(
      () => TomBearerAuthentication.checkTokenLifetime(token),
      throwsA(
        isA<TomTokenLifetimeException>().having(
          (e) => e.key,
          'key',
          'security.token.expired',
        ),
      ),
    );
  });

  test('SCLK-02: a spent second-factor attempt is pruned once the clock '
      'passes its notAfter', () async {
    final store = Tom2FAMemoryAttemptStore();
    Tom2FAAttempt attempt(String fingerprint) => Tom2FAAttempt(
      fingerprint: fingerprint,
      username: 'alice',
      challengeType: 'totp',
      notAfter: _t0.add(const Duration(minutes: 5)),
    );
    expect(await store.spend(attempt('a')), isTrue);
    expect(await store.spend(attempt('a')), isFalse, reason: 'replayed');
    expect(store.size, 1);
    clock.advance(const Duration(minutes: 5));
    expect(await store.spend(attempt('b')), isTrue);
    expect(store.size, 0, reason: 'both lapsed at the clock\'s time');
  });

  test('SCLK-03: a rate-limit lockout lapses as the clock moves', () async {
    final limiter = TomMemoryRateLimiter();
    final rule = TomRateLimitRule(
      name: 'sign-in',
      scope: TomRateLimitScope.principal,
      limit: 2,
      window: const Duration(minutes: 15),
    );
    expect((await limiter.hit('alice', rule)).allowed, isTrue);
    expect((await limiter.hit('alice', rule)).allowed, isTrue);
    final locked = await limiter.hit('alice', rule);
    expect(locked.allowed, isFalse);
    clock.advance(const Duration(minutes: 14));
    expect((await limiter.hit('alice', rule)).allowed, isFalse);
    // A sliding window: the refused hits still weigh on the next window, so
    // the lockout has lapsed once two windows have passed on the clock.
    clock.advance(const Duration(minutes: 17));
    expect((await limiter.hit('alice', rule)).allowed, isTrue);
  });

  group('TomServerClock', () {
    late Directory dir;
    late String clockFile;
    late TomMemoryAuditSink audit;

    setUp(() {
      TomClock.reset();
      dir = Directory.systemTemp.createTempSync('tom_server_clock_');
      clockFile = '${dir.path}/clock.json';
      audit = TomMemoryAuditSink();
      TomAuditTrail.install(audit);
    });
    tearDown(() {
      TomAuditTrail.uninstall();
      dir.deleteSync(recursive: true);
    });

    test('SCLK-04: with test support the clock follows the clock file', () {
      final installed = TomServerClock.install(
        _Config()
          ..testSupport = true
          ..testClockFile = clockFile,
      );
      expect(TomClock.current, same(installed));
      installed.set(DateTime.utc(2040), frozen: true);
      expect(File(clockFile).existsSync(), isTrue);
      expect(tomNow(), DateTime.utc(2040));
      installed.advance(const Duration(days: 1));
      expect(tomNow(), DateTime.utc(2040, 1, 2));
    });

    test('SCLK-05: a production installation ignores a clock file, answers '
        'the actual time, and raises an alert and an audit entry', () async {
      TomFileClockSettingStore(clockFile).update(
        (_) => TomClockSetting(
          at: DateTime.utc(2040),
          setAt: DateTime.now().toUtc(),
          frozen: true,
        ),
      );
      final installed = TomServerClock.install(
        _Config()..testClockFile = clockFile,
      );
      expect(installed.enabled, isFalse);
      final now = tomNow();
      expect(now.year, isNot(2040));
      expect(
        now.difference(DateTime.now().toUtc()).abs(),
        lessThan(const Duration(seconds: 5)),
      );
      tomNow();
      await pumpEventQueue();
      final entries = audit.records
          .where((r) => r.target == TomServerClock.auditTarget)
          .toList();
      expect(entries, hasLength(1), reason: 'once per file, not per read');
      expect(entries.single.targetKey, clockFile);
      expect(entries.single.outcome, TomAuditOutcome.failed);
      expect(entries.single.actor.username, TomAuditActor.systemUsername);
      expect(entries.single.detail, contains('does not enable test support'));
      expect(
        tomPrometheusText(await TomMetrics.registry.collect()),
        contains('tom_test_clock_ignored_total 1'),
      );
      expect(
        () => installed.advance(const Duration(hours: 1)),
        throwsA(
          isA<TomClockException>().having(
            (e) => e.key,
            'key',
            'clock.error.not_enabled',
          ),
        ),
      );
    });
  });
}
