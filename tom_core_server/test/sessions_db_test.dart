/// Server-side sessions in `tom_session` — a shared and a schema tenant,
/// against MariaDB or PostgreSQL — and a logout on one node that the other
/// node, a second isolate sharing only the database, refuses within the
/// invalidation channel's bound.
@Tags(['db'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

const _pollInterval = Duration(milliseconds: 200);

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

TomClientJwtToken _token(String sid) {
  String segment(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
  return TomClientJwtToken(
    '${segment({'alg': 'HS256', 'typ': 'JWT'})}.'
    '${segment({'username': 'alice', 'sid': sid, 'iat': now, 'exp': now + 3600})}'
    '.sig',
    decrypt: false,
  );
}

/// Node B: joins the cluster through the invalidation table, serves the
/// session's token, reports ready, then reports how many milliseconds after
/// node A's signal it began refusing it (`-1` if not within ten seconds).
Future<void> _nodeB(List<Object> args) async {
  final config = (args[0] as Map).cast<String, dynamic>();
  final sid = args[1] as String;
  final ready = args[2] as SendPort;
  final result = args[3] as SendPort;
  final go = ReceivePort();
  ready.send(go.sendPort);

  initializeReflection();
  await TomDataSourceInfo.initializeDatasourceInfo(config);
  await TomCacheInvalidator.install(
    TomSqlInvalidationChannel.named(
      TestDatabase.datasourceName,
      pollInterval: _pollInterval,
    ),
  );
  final token = _token(sid);
  await TomAuthorizationCache.storePrincipal(
    token,
    TomPrincipal(user: TomUser(username: 'alice'), authenticated: true),
  );
  final before = await TomAuthorizationCache.getPrincipal(token);
  ready.send(before?.username ?? 'miss');

  await go.first;
  final clock = Stopwatch()..start();
  var refusedAfter = -1;
  while (clock.elapsed < const Duration(seconds: 10)) {
    try {
      await TomAuthorizationCache.getPrincipal(token);
    } on TomAuthorizationCacheException {
      refusedAfter = clock.elapsedMilliseconds;
      break;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  await TomCacheInvalidator.reset();
  result.send(refusedAfter);
}

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db or --profile db-postgres';

  group('TomSqlSessionStore (DB-backed)', () {
    late TomDataSourceInfo base;
    late TomTenancy tenancy;
    late Directory root;
    late TomSessions sessions;
    var now = DateTime.utc(2026, 12, 22, 9);
    final database = TestDatabase.databaseName;
    final schemas = ['${database}_ssglobex', '${database}_ssacme'];

    Future<T> inTenant<T>(String tenant, Future<T> Function() body) =>
        tenancy.runFor(tenant, body);

    setUpAll(() async {
      if (!reachable) return;
      initializeReflection();
      base = await TestDatabase.register();
      for (final schema in schemas) {
        await TestDatabase.dropSchema(base.datasource, schema);
      }
      await TomDataSourceInfo.initializeDatasourceInfo(<String, dynamic>{
        'main': TestDatabase.datasourceConfig[TestDatabase.datasourceName],
      });
      final dialect = (base.datasource as TomSqlDatasource).sqlDialect;
      await base.datasource.executeCommand('DROP TABLE IF EXISTS tom_session');
      root = Directory.systemTemp.createTempSync('tom_sessions_');
      File(p.join(root.path, 'tenant', 'default', 'main', '[1]-session.sql'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '-- tom:expand\n'
          '${dialect.translateCanonicalScript(TomSessionRow.createTableSql)};',
        );
      File(
          p.join(
            root.path,
            'tenant',
            'default',
            'main',
            '[2]-sign_in_state.sql',
          ),
        )
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '-- tom:expand\n'
          '${dialect.translateCanonicalScript(TomSessionRow.addSignInStateSql)}',
        );
      tenancy = TomTenancy(
        types: [
          TomTenantType(
            'default',
            migrations: p.join(root.path, 'tenant', 'default'),
          ),
        ],
        tenants: [
          TomTenant('ssacme'),
          TomTenant('ssglobex', isolation: TomTenantIsolation.schema),
        ],
        datasources: {'main'},
        createSchemas: true,
        registry: TomMemoryTenantRegistry(),
      );
      await TomTenancy.install(tenancy);
      for (final tenant in ['ssacme', 'ssglobex']) {
        await tenancy.migrateTenant(tenant);
      }
      sessions = TomSessions(store: TomSqlSessionStore(), clock: () => now);
    });

    setUp(() {
      TomAuthorizationCache.instance.dispose();
    });

    tearDownAll(() async {
      if (!reachable) return;
      await TomTenancy.reset();
      root.deleteSync(recursive: true);
      // Drops the test database, the tenants' schemas and tables with it.
      await TestDatabase.reset();
    });

    test('SD-1: a session is stored with its secrets as hashes, found by '
        'them, and kept to its tenant', () async {
      for (final tenant in ['ssacme', 'ssglobex']) {
        final opened = await inTenant(
          tenant,
          () => sessions.open(username: 'alice', client: tenant),
        );
        final found = await inTenant(
          tenant,
          () => sessions.bySecret(opened.secret),
        );
        expect(found.id, opened.session.id);
        expect(found.client, tenant);
        expect(found.secretHash, TomSessions.hashOf(opened.secret));
        final listed = await inTenant(tenant, () => sessions.listFor('alice'));
        expect([for (final s in listed) s.client], [tenant]);
      }
    }, skip: skipReason);

    test(
      'SD-6: the sign-in address and the callout claims are stored with '
      'the session, updated, and taken by its application sessions',
      () async {
        final opened = await inTenant(
          'ssglobex',
          () => sessions.open(
            username: 'alice',
            address: '203.0.113.5',
            calloutClaims: const {
              'https://callout.example.test/tier': 'gold',
              'https://callout.example.test/groups': ['a', 'b'],
            },
          ),
        );
        var stored = (await inTenant(
          'ssglobex',
          () => sessions.store.read('ssglobex', opened.session.id),
        ))!;
        expect(stored.address, '203.0.113.5');
        expect(stored.calloutClaims, {
          'https://callout.example.test/tier': 'gold',
          'https://callout.example.test/groups': ['a', 'b'],
        });
        await inTenant('ssglobex', () async {
          await sessions.noteAddress(opened.session.id, '198.51.100.7');
          await sessions.setCalloutClaims(opened.session.id, const {
            'https://callout.example.test/tier': 'silver',
          });
        });
        stored = (await inTenant(
          'ssglobex',
          () => sessions.store.read('ssglobex', opened.session.id),
        ))!;
        expect(stored.address, '198.51.100.7');
        expect(stored.calloutClaims, {
          'https://callout.example.test/tier': 'silver',
        });
        final application = await inTenant(
          'ssglobex',
          () => sessions.openApplicationSession(
            parent: opened.session.id,
            application: 'console',
            calloutClaims: const {'https://callout.example.test/app': true},
          ),
        );
        final refreshed = await inTenant(
          'ssglobex',
          () => sessions.refresh(application.refreshToken!),
        );
        expect(refreshed.session.address, '198.51.100.7');
        expect(refreshed.session.calloutClaims, {
          'https://callout.example.test/app': true,
        });
      },
      skip: skipReason,
    );

    test('SD-2: the refresh token rotates; a reuse ends the session with its '
        'cause, and two presentations of one token rotate it once', () async {
      final opened = await inTenant(
        'ssglobex',
        () => sessions.open(username: 'bob', refreshKeyThumbprint: 'jkt'),
      );
      final next = await inTenant(
        'ssglobex',
        () => sessions.refresh(opened.refreshToken!, keyThumbprint: 'jkt'),
      );
      expect(next.session.refreshKeyThumbprint, 'jkt');
      final racing = await Future.wait([
        for (var i = 0; i < 2; i++)
          inTenant(
            'ssglobex',
            () => sessions
                .refresh(next.refreshToken, keyThumbprint: 'jkt')
                .then<String>((_) => 'rotated')
                .catchError(
                  (Object e) => e is TomServerException ? e.key : '$e',
                ),
          ),
      ]);
      expect(racing.where((r) => r == 'rotated').length, lessThanOrEqualTo(1));
      final stale = await inTenant(
        'ssglobex',
        () => sessions
            .refresh(opened.refreshToken!)
            .then<String>((_) => 'rotated')
            .catchError((Object e) => e is TomServerException ? e.key : '$e'),
      );
      // A reuse ends the session; once ended, the answer is that it ended.
      expect(stale, isIn(['session.refresh.reused', 'session.ended']));
      final ended = await inTenant(
        'ssglobex',
        () => sessions.listFor('bob', includeEnded: true),
      );
      expect(ended.single.endCause, TomSessionEndCause.refreshReuse);
    }, skip: skipReason);

    test('SD-3: ending a tenant ends its sessions with the cause recorded, '
        'the other tenant\'s stay', () async {
      await inTenant('ssacme', () => sessions.open(username: 'carol'));
      await inTenant('ssglobex', () => sessions.open(username: 'carol'));
      await sessions.endAllForTenant(
        'ssacme',
        TomSessionEndCause.tenantKeyChanged,
      );
      final acme = await inTenant(
        'ssacme',
        () => sessions.listFor('carol', includeEnded: true),
      );
      expect(acme.single.endCause, TomSessionEndCause.tenantKeyChanged);
      expect(
        await inTenant('ssglobex', () => sessions.listFor('carol')),
        hasLength(1),
      );
    }, skip: skipReason);

    test('SD-4: the idle limit ends a stored session', () async {
      final opened = await inTenant(
        'ssacme',
        () => sessions.open(username: 'dave'),
      );
      now = now.add(const Duration(hours: 1));
      await expectLater(
        inTenant('ssacme', () => sessions.requireLive(opened.session.id)),
        _throwsKey('session.ended'),
      );
      final ended = await inTenant(
        'ssacme',
        () => sessions.listFor('dave', includeEnded: true),
      );
      expect(ended.single.endCause, TomSessionEndCause.idleTimeout);
    }, skip: skipReason);
  });

  group('logout across two nodes (DB-backed)', () {
    late TomDataSource ds;

    setUpAll(() async {
      if (!reachable) return;
      initializeReflection();
      ds = (await TestDatabase.register()).datasource;
    });

    setUp(() async {
      if (!reachable) return;
      await TestDatabase.execute(
        ds,
        invalidationTableDdl(defaultInvalidationTable),
      );
      await ds.executeCommand('DELETE FROM $defaultInvalidationTable');
      TomAuthorizationCache.instance.dispose();
    });

    tearDown(() async {
      await TomCacheInvalidator.reset();
      TomSessions.reset();
      TomAuthorizationCache.instance.dispose();
    });

    test('SD-5: logout on node A ends the session on node B within the '
        'channel\'s bound', () async {
      TomSessions.install(TomSessions(store: TomMemorySessionStore()));
      final opened = await TomSessions.current!.open(username: 'alice');
      final sid = opened.session.id;

      final readyPort = ReceivePort();
      final resultPort = ReceivePort();
      await Isolate.spawn(_nodeB, <Object>[
        TestDatabase.datasourceConfig,
        sid,
        readyPort.sendPort,
        resultPort.sendPort,
      ]);
      final ready = StreamIterator(readyPort);
      await ready.moveNext();
      final go = ready.current as SendPort;
      await ready.moveNext();
      expect(ready.current, 'alice', reason: 'node B served the session');

      // Node A: this isolate signs the user out.
      final channel = TomSqlInvalidationChannel(
        ds,
        pollInterval: _pollInterval,
      );
      await TomCacheInvalidator.install(channel);
      go.send(true);
      expect(
        await TomAuthenticationServer().logout(token: _token(sid)),
        isTrue,
      );
      expect(TomAuthorizationCache.isRevoked(_token(sid)), isTrue);

      final refusedAfter = await resultPort.first as int;
      readyPort.close();
      expect(refusedAfter, isNot(-1), reason: 'node B never refused it');
      // The bound is the poll interval; the loop polls every 20 ms on top.
      expect(
        refusedAfter,
        lessThan(channel.stalenessBound.inMilliseconds + 1000),
      );
    }, skip: skipReason);
  });
}
