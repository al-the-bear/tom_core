/// Rate limits by operation class: Tom UAM's class registry (administration,
/// authorization, task, public, authentication, test-support, local) read
/// from configuration, the scopes per tenant, client, account and target,
/// rules selected by operation, class and call state, fail-open and
/// fail-closed per rule, the refusals counted per rule and tenant, and the
/// counters an operation keeps of what it sends.
library;

import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';

/// A connection seen from [address], as shelf's adapter records it.
class _Connection implements HttpConnectionInfo {
  _Connection(String address) : remoteAddress = InternetAddress(address);

  @override
  final InternetAddress remoteAddress;

  @override
  int get remotePort => 40000;

  @override
  int get localPort => 8080;
}

Request _from(String address) => Request(
  'POST',
  Uri.parse('http://localhost/operation'),
  context: {TomClientAddress.connectionInfoKey: _Connection(address)},
);

/// A limiter whose store is down.
class _DownLimiter implements TomRateLimiter {
  @override
  Future<TomRateLimitDecision> hit(String bucket, TomRateLimitRule rule) =>
      Future.error(StateError('the counter store does not answer'));
}

/// The arguments of a sign-in: the account it names.
class _SignIn {
  _SignIn(this.username);
  final String username;
}

/// The class registry of Tom UAM's IFM (RLCLS-CLAS-LST), as an installation
/// writes it, with the operations of this suite.
TomServerConfigResourceProvider _uamConfiguration() =>
    TomServerConfigResourceProvider.from({
      'rateLimits': {
        'classes': {
          'administration': {
            'per': ['principal', 'tenant'],
            'limit': 120,
            'windowSeconds': 60,
            'failOpen': true,
          },
          'authorization': {
            'per': ['client', 'tenant'],
            'limit': 600,
            'windowSeconds': 60,
            'failOpen': true,
          },
          'task': {'per': 'tenant', 'limit': 10, 'windowSeconds': 60},
          'public': {'per': 'address', 'limit': 20, 'windowSeconds': 60},
          'authentication': {
            'per': ['account', 'address'],
            'limit': 10,
            'windowSeconds': 60,
          },
          'test-support': <String, Object?>{},
          'local': <String, Object?>{},
        },
        'operations': {
          'signIn': 'authentication',
          'listUsers': 'administration',
          'checkAccess': 'authorization',
          'startImport': 'task',
          'confirmSecurityRecipient': 'public',
          'unsubscribeSecurityRecipient': 'public',
          'resetTestTenant': 'test-support',
          'runLocalMaintenance': 'local',
          'enrolSecondFactor': {
            'class': 'administration',
            'pendingSignIn': 'authentication',
          },
        },
      },
    });

T _signedIn<T>(
  T Function() body, {
  String user = 'alice',
  String tenant = 'acme',
  String application = 'console',
}) => runZoned(
  () => TomTenantContext.run(tenant, body),
  zoneValues: {
    TomPrincipal: TomPrincipal(
      user: TomUser(id: user, username: user),
      authenticated: true,
      tenant: tenant,
      application: application,
    ),
  },
);

T _pendingSignIn<T>(T Function() body, {String user = 'alice'}) => runZoned(
  body,
  zoneValues: {
    TomPrincipal: TomPrincipal(
      user: TomUser(id: user, username: user),
      requires2FA: true,
    ),
  },
);

Future<int> _metric(String series) async {
  final text = tomPrometheusText(await TomMetrics.registry.collect());
  final line = text
      .split('\n')
      .where((l) => l.startsWith('$series '))
      .firstOrNull;
  return line == null ? 0 : int.parse(line.split(' ').last);
}

void main() {
  setUpAll(initializeReflection);
  tearDown(TomRateLimits.reset);

  group("Tom UAM's class registry", () {
    test('RC-1: the seven classes are read, five counted, two counting '
        'nothing', () {
      final limits = TomRateLimits.fromConfiguration(_uamConfiguration())!;
      expect(limits.classes.map((c) => c.name), [
        'administration',
        'authorization',
        'task',
        'public',
        'authentication',
        'test-support',
        'local',
      ]);
      expect(
        {for (final r in limits.allRules) r.name: r.scopes},
        {
          'administration': [
            TomRateLimitScope.principal,
            TomRateLimitScope.tenant,
          ],
          'authorization': [TomRateLimitScope.client, TomRateLimitScope.tenant],
          'task': [TomRateLimitScope.tenant],
          'public': [TomRateLimitScope.address],
          'authentication': [
            TomRateLimitScope.account,
            TomRateLimitScope.address,
          ],
        },
      );
      final authentication = limits.allRules.singleWhere(
        (r) => r.name == 'authentication',
      );
      expect(authentication.limit, 10);
      expect(authentication.window, const Duration(minutes: 1));
      expect(authentication.failOpen, isFalse);
      expect(
        limits.allRules.singleWhere((r) => r.name == 'administration').failOpen,
        isTrue,
      );
    });

    test('RC-2: an operation naming a class the registry does not declare is '
        'refused', () {
      expect(
        () => TomRateLimits(
          classes: const [TomRateLimitClass('public')],
          operations: TomRateLimitOperations([
            const TomRateLimitOperation('signIn', rateLimitClass: 'login'),
          ]),
        ),
        throwsA(
          isA<TomRateLimitException>().having(
            (e) => e.key,
            'key',
            'rate_limit.config.unknown_class',
          ),
        ),
      );
    });

    test('RC-2b: a registry of the wrong shape is refused by name', () {
      Matcher refused(String key) => throwsA(
        isA<TomRateLimitException>().having((e) => e.key, 'key', key),
      );
      expect(
        () => TomRateLimitClass.fromSettings(['administration']),
        refused('rate_limit.config.invalid_class'),
      );
      expect(
        () => TomRateLimitClass.fromSettings({
          'task': {'per': 'tenant', 'limit': 'ten', 'windowSeconds': 60},
        }),
        refused('rate_limit.config.invalid_class'),
      );
      expect(
        () => const TomRateLimitClass('task', limit: 10).toRule(),
        refused('rate_limit.config.invalid_class'),
      );
      expect(
        () => TomRateLimitOperations.fromSettings(['signIn']),
        refused('rate_limit.config.invalid_operations'),
      );
      expect(
        () => TomRateLimitOperations.fromSettings({
          'enrolSecondFactor': {'class': 'administration', 'halfway': 'x'},
        }),
        refused('rate_limit.config.unknown_state'),
      );
      expect(
        TomRateLimitCallState.parse('pending-sign-in'),
        TomRateLimitCallState.pendingSignIn,
      );
    });

    test('RC-3: the classes test-support and local count nothing', () async {
      final limits = TomRateLimits.fromConfiguration(_uamConfiguration())!;
      for (var i = 0; i < 50; i++) {
        expect(
          await limits.checkCall(
            limits.callOf('resetTestTenant', request: _from('203.0.113.1')),
          ),
          isNull,
        );
        expect(
          await limits.checkCall(limits.callOf('runLocalMaintenance')),
          isNull,
        );
      }
    });

    test(
      'RC-4: sign-in counts in authentication per account and address',
      () async {
        final limits = TomRateLimits.fromConfiguration(_uamConfiguration())!
          ..operations.register(
            TomRateLimitOperation(
              'signIn',
              rateLimitClass: 'authentication',
              keysOf: (arguments) => {
                TomRateLimitScope.account:
                    (arguments.first! as _SignIn).username,
              },
            ),
          );
        Future<TomRateLimitRefusal?> signIn(String user, String address) =>
            limits.checkCall(
              limits.callOf(
                'signIn',
                arguments: [_SignIn(user)],
                request: _from(address),
              ),
            );
        for (var i = 0; i < 10; i++) {
          expect(await signIn('alice', '203.0.113.1'), isNull);
        }
        final refused = await signIn('alice', '203.0.113.1');
        expect(refused!.rule.name, 'authentication');
        // Another account from the address, and the account from another
        // address, are counted on their own.
        expect(await signIn('bob', '203.0.113.1'), isNull);
        expect(await signIn('alice', '198.51.100.7'), isNull);
      },
    );
  });

  group('the scopes', () {
    test('RC-5: per tenant: each tenant has its own count', () async {
      final limits = TomRateLimits.fromConfiguration(_uamConfiguration())!;
      Future<TomRateLimitRefusal?> start(String tenant) => _signedIn(
        () => limits.checkCall(limits.callOf('startImport')),
        tenant: tenant,
      );
      for (var i = 0; i < 10; i++) {
        expect(await start('acme'), isNull);
      }
      expect((await start('acme'))!.rule.name, 'task');
      expect(await start('globex'), isNull);
    });

    test('RC-6: per client and tenant: each calling application has its own '
        'count', () async {
      final limits = TomRateLimits(
        classes: const [
          TomRateLimitClass(
            'authorization',
            scope: TomRateLimitScope.client,
            alsoPer: [TomRateLimitScope.tenant],
            limit: 2,
            window: Duration(minutes: 1),
          ),
        ],
        operations: TomRateLimitOperations([
          const TomRateLimitOperation(
            'checkAccess',
            rateLimitClass: 'authorization',
          ),
        ]),
      );
      Future<TomRateLimitRefusal?> check(String client) => _signedIn(
        () => limits.checkCall(limits.callOf('checkAccess')),
        application: client,
      );
      expect(await check('crm'), isNull);
      expect(await check('crm'), isNull);
      expect(await check('crm'), isNotNull);
      expect(await check('billing'), isNull);
      // A client the caller names wins over the principal's application.
      final named = await _signedIn(
        () => limits.checkCall(
          limits.callOf(
            'checkAccess',
            keys: {TomRateLimitScope.client: 'billing'},
          ),
        ),
        application: 'crm',
      );
      expect(named, isNull);
    });

    test('RC-7: per target address: the codes sent to one SMS number and to '
        'one tenant', () async {
      final limits = TomRateLimits(
        rules: [
          TomRateLimitRule(
            name: 'codes-per-target',
            scope: TomRateLimitScope.target,
            limit: 3,
            window: const Duration(hours: 1),
            operations: ['sendSecondFactorCode'],
          ),
          TomRateLimitRule(
            name: 'codes-per-tenant',
            scope: TomRateLimitScope.tenant,
            limit: 4,
            window: const Duration(hours: 1),
            operations: ['sendSecondFactorCode'],
          ),
        ],
      );
      Future<void> send(String target) => TomTenantContext.run(
        'acme',
        () => limits.enforce(
          'sendSecondFactorCode',
          keys: {TomRateLimitScope.target: target},
        ),
      );
      for (var i = 0; i < 3; i++) {
        await send('+49 170 0000001');
      }
      // The same number, spelt with other case and spacing around it, is the
      // same target.
      await expectLater(
        send(' +49 170 0000001 '),
        throwsA(
          isA<TomRateLimitedException>()
              .having((e) => e.refusal.rule.name, 'rule', 'codes-per-target')
              .having((e) => e.retryAfter, 'retryAfter', greaterThan(0))
              .having((e) => e.key, 'key', 'rate_limit.exceeded'),
        ),
      );
      // The refused send is not counted under the rules after the one that
      // refused it: the tenant has three sends, and its fourth is admitted.
      await send('alice@example.test');
      await expectLater(
        send('bob@example.test'),
        throwsA(
          isA<TomRateLimitedException>().having(
            (e) => e.refusal.rule.name,
            'rule',
            'codes-per-tenant',
          ),
        ),
      );
    });

    test(
      'RC-8: the tenant-discovery e-mails per entered address, and the '
      'confirmations to a security-event recipient per address and tenant',
      () async {
        final limits = TomRateLimits(
          rules: [
            TomRateLimitRule(
              name: 'discovery',
              scope: TomRateLimitScope.target,
              limit: 2,
              window: const Duration(hours: 1),
              operations: ['sendTenantDiscoveryEmail'],
            ),
            TomRateLimitRule(
              name: 'recipient-confirmations',
              scope: TomRateLimitScope.target,
              alsoPer: [TomRateLimitScope.tenant],
              limit: 1,
              window: const Duration(days: 1),
              operations: ['sendSecurityRecipientConfirmation'],
            ),
          ],
        );
        Future<void> discover(String address) => limits.enforce(
          'sendTenantDiscoveryEmail',
          keys: {TomRateLimitScope.target: address},
        );
        await discover('carol@example.test');
        await discover('carol@example.test');
        await expectLater(
          discover('carol@example.test'),
          throwsA(isA<TomRateLimitedException>()),
        );
        await discover('dave@example.test');

        Future<void> confirm(String tenant, String address) =>
            TomTenantContext.run(
              tenant,
              () => limits.enforce(
                'sendSecurityRecipientConfirmation',
                keys: {TomRateLimitScope.target: address},
              ),
            );
        await confirm('acme', 'soc@example.test');
        await expectLater(
          confirm('acme', 'soc@example.test'),
          throwsA(isA<TomRateLimitedException>()),
        );
        await confirm('globex', 'soc@example.test');
      },
    );

    test(
      'RC-9: the two public link operations count in public per address',
      () async {
        final limits = TomRateLimits(
          classes: const [
            TomRateLimitClass(
              'public',
              scope: TomRateLimitScope.address,
              limit: 3,
              window: Duration(minutes: 1),
            ),
          ],
          operations: TomRateLimitOperations([
            const TomRateLimitOperation(
              'confirmSecurityRecipient',
              rateLimitClass: 'public',
            ),
            const TomRateLimitOperation(
              'unsubscribeSecurityRecipient',
              rateLimitClass: 'public',
            ),
          ]),
        );
        Future<TomRateLimitRefusal?> call(String operation, String address) =>
            limits.checkCall(limits.callOf(operation, request: _from(address)));
        expect(await call('confirmSecurityRecipient', '203.0.113.9'), isNull);
        expect(
          await call('unsubscribeSecurityRecipient', '203.0.113.9'),
          isNull,
        );
        expect(await call('confirmSecurityRecipient', '203.0.113.9'), isNull);
        // One class, one count: the fourth link from the address is refused,
        // whichever of the two it is.
        expect(
          (await call(
            'unsubscribeSecurityRecipient',
            '203.0.113.9',
          ))!.rule.name,
          'public',
        );
        expect(await call('confirmSecurityRecipient', '198.51.100.2'), isNull);
      },
    );
  });

  group('the state a call runs in', () {
    test('RC-10: enrolSecondFactor counts in authentication per account and '
        'address in a pending sign-in, in administration per principal and '
        'tenant in a session', () async {
      final limits = TomRateLimits(
        classes: const [
          TomRateLimitClass(
            'authentication',
            scope: TomRateLimitScope.account,
            alsoPer: [TomRateLimitScope.address],
            limit: 1,
            window: Duration(minutes: 1),
          ),
          TomRateLimitClass(
            'administration',
            scope: TomRateLimitScope.principal,
            alsoPer: [TomRateLimitScope.tenant],
            limit: 2,
            window: Duration(minutes: 1),
          ),
        ],
        operations: TomRateLimitOperations([
          TomRateLimitOperation(
            'enrolSecondFactor',
            rateLimitClass: 'administration',
            classByState: const {
              TomRateLimitCallState.pendingSignIn: 'authentication',
            },
            keysOf: (_) => {TomRateLimitScope.account: 'alice'},
          ),
        ]),
      );
      TomRateLimitCall pending() => _pendingSignIn(
        () => limits.callOf('enrolSecondFactor', request: _from('203.0.113.4')),
      );
      final first = pending();
      expect(first.state, TomRateLimitCallState.pendingSignIn);
      expect(first.rateLimitClass, 'authentication');
      expect(await limits.checkCall(first), isNull);
      expect((await limits.checkCall(pending()))!.rule.name, 'authentication');

      Future<TomRateLimitRefusal?> inSession() => _signedIn(() {
        final call = limits.callOf('enrolSecondFactor');
        expect(call.state, TomRateLimitCallState.session);
        expect(call.rateLimitClass, 'administration');
        return limits.checkCall(call);
      });
      expect(await inSession(), isNull);
      expect(await inSession(), isNull);
      expect((await inSession())!.rule.name, 'administration');
    });

    test('RC-11: a rule may select the states it counts in', () async {
      final limits = TomRateLimits(
        rules: [
          TomRateLimitRule(
            name: 'anonymous-lookups',
            scope: TomRateLimitScope.address,
            limit: 1,
            window: const Duration(minutes: 1),
            operations: ['lookupTenant'],
            states: [TomRateLimitCallState.anonymous],
            anonymousOnly: false,
          ),
        ],
      );
      Future<TomRateLimitRefusal?> anonymous() => limits.checkCall(
        limits.callOf('lookupTenant', request: _from('203.0.113.5')),
      );
      expect(await anonymous(), isNull);
      expect(await anonymous(), isNotNull);
      final signedIn = await _signedIn(
        () => limits.checkCall(
          limits.callOf('lookupTenant', request: _from('203.0.113.5')),
        ),
      );
      expect(signedIn, isNull);
    });
  });

  group('when the store fails', () {
    test('RC-12: a store outage refuses authentication and admits '
        'administration', () async {
      final configured = TomRateLimits.fromConfiguration(_uamConfiguration())!;
      final limits = TomRateLimits(
        limiter: _DownLimiter(),
        classes: configured.classes,
        operations: configured.operations,
      );
      final signIn = await limits.checkCall(
        limits.callOf(
          'signIn',
          keys: {TomRateLimitScope.account: 'alice'},
          request: _from('203.0.113.1'),
        ),
      );
      expect(signIn, isNotNull);
      expect(signIn!.rule.name, 'authentication');
      expect(signIn.unavailable, isTrue);
      expect(signIn.decision.retryAfterSeconds, 60);
      final admin = await _signedIn(
        () => limits.checkCall(limits.callOf('listUsers')),
      );
      expect(admin, isNull);
      expect(
        await _metric(
          'tom_rate_limit_store_failures_total'
          '{outcome="refused",rule="authentication"}',
        ),
        greaterThan(0),
      );
      expect(
        await _metric(
          'tom_rate_limit_store_failures_total'
          '{outcome="admitted",rule="administration"}',
        ),
        greaterThan(0),
      );
    });

    test('RC-13: failOpen is read per rule; the path middleware honours it '
        'too', () async {
      final configured = TomRateLimits.fromConfiguration(
        TomServerConfigResourceProvider.from({
          'rateLimits': {
            'rules': [
              {
                'name': 'open',
                'per': 'address',
                'limit': 5,
                'windowSeconds': 60,
                'paths': ['/open/'],
                'failOpen': true,
              },
              {
                'name': 'closed',
                'per': 'address',
                'limit': 5,
                'windowSeconds': 60,
                'paths': ['/closed/'],
              },
            ],
          },
        }),
      )!;
      expect(configured.rules.map((r) => r.failOpen), [true, false]);
      final limits = TomRateLimits(
        rules: configured.rules,
        limiter: _DownLimiter(),
      );
      Request at(String path) => Request(
        'GET',
        Uri.parse('http://localhost$path'),
        context: {
          TomClientAddress.connectionInfoKey: _Connection('203.0.113.3'),
        },
      );
      final (open, _) = await limits.check(at('/open/x'));
      expect(open, isNull);
      final (closed, rule) = await limits.check(at('/closed/x'));
      expect(closed!.allowed, isFalse);
      expect(rule!.name, 'closed');
    });
  });

  test('RC-14: a class refusal is counted per rule and tenant', () async {
    final limits = TomRateLimits(
      classes: const [
        TomRateLimitClass(
          'task',
          scope: TomRateLimitScope.tenant,
          limit: 1,
          window: Duration(minutes: 1),
        ),
      ],
      operations: TomRateLimitOperations([
        const TomRateLimitOperation('startExport', rateLimitClass: 'task'),
      ]),
    );
    final series =
        'tom_rate_limit_refusals_total{rule="task",tenant="initech"}';
    final before = await _metric(series);
    await _signedIn(
      () => limits.checkCall(limits.callOf('startExport')),
      tenant: 'initech',
    );
    await _signedIn(
      () => limits.checkCall(limits.callOf('startExport')),
      tenant: 'initech',
    );
    expect(await _metric(series), before + 1);
  });

  test('RC-15: a path rule is not counted again as an operation, nor an '
      'operation rule by the path middleware', () async {
    final limits = TomRateLimits(
      rules: [
        TomRateLimitRule(
          name: 'path',
          scope: TomRateLimitScope.address,
          limit: 1,
          window: const Duration(minutes: 1),
        ),
        TomRateLimitRule(
          name: 'operation',
          scope: TomRateLimitScope.address,
          limit: 1,
          window: const Duration(minutes: 1),
          operations: ['op'],
        ),
      ],
    );
    final request = _from('203.0.113.8');
    expect(
      await limits.checkCall(limits.callOf('op', request: request)),
      isNull,
    );
    final (decision, rule) = await limits.check(request);
    expect(decision!.allowed, isTrue);
    expect(rule!.name, 'path');
  });
}
