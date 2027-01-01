/// The one-time protocol state in memory: taken once, expiring after its
/// lifetime plus the skew, accepted once, each tenant's and each kind's apart.
/// The shared store across nodes, tenants and a restore:
/// `oidc_protocol_state_db_test.dart`.
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';

void main() {
  setUpAll(initializeReflection);

  var now = DateTime.utc(2027, 1, 1, 12);
  late TomMemoryProtocolStateStore store;
  const code = TomProtocolStateKind.authorizationCode;
  const minute = Duration(minutes: 1);

  setUp(() {
    now = DateTime.utc(2027, 1, 1, 12);
    store = TomMemoryProtocolStateStore(
      skew: const Duration(seconds: 30),
      clock: () => now,
    );
  });

  test('PS-01: a put entry is taken once', () async {
    expect(
      await store.put(code, 'c1', const {'client': 'app'}, lifetime: minute),
      isTrue,
    );
    expect(await store.take(code, 'c1'), {'client': 'app'});
    expect(await store.take(code, 'c1'), isNull);
    expect(await store.take(code, 'never-put'), isNull);
  });

  test('PS-02: a held key is not put again until it expired', () async {
    await store.put(code, 'c1', const {'n': 1}, lifetime: minute);
    expect(
      await store.put(code, 'c1', const {'n': 2}, lifetime: minute),
      isFalse,
    );
    now = now.add(const Duration(seconds: 90));
    expect(
      await store.put(code, 'c1', const {'n': 3}, lifetime: minute),
      isTrue,
    );
    expect(await store.take(code, 'c1'), {'n': 3});
  });

  test('PS-03: an entry lives its lifetime plus the skew, no longer', () async {
    await store.put(code, 'in-time', const {}, lifetime: minute);
    await store.put(code, 'late', const {}, lifetime: minute);
    now = now.add(const Duration(seconds: 89));
    expect(await store.take(code, 'in-time'), isNotNull);
    now = now.add(const Duration(seconds: 1));
    expect(await store.take(code, 'late'), isNull, reason: '60 s + 30 s');
  });

  test('PS-04: an id is accepted once within its lifetime', () async {
    const jti = TomProtocolStateKind.dpopProof;
    expect(await store.acceptOnce(jti, 'j1', lifetime: minute), isTrue);
    expect(await store.acceptOnce(jti, 'j1', lifetime: minute), isFalse);
    now = now.add(const Duration(seconds: 91));
    expect(await store.acceptOnce(jti, 'j1', lifetime: minute), isTrue);
  });

  test("PS-05: two tenants' entries never meet", () async {
    await TomTenantContext.run(
      'acme',
      () => store.put(code, 'shared', const {'t': 'acme'}, lifetime: minute),
    );
    expect(
      await TomTenantContext.run('globex', () => store.take(code, 'shared')),
      isNull,
    );
    expect(await store.take(code, 'shared'), isNull, reason: 'no tenant');
    expect(
      await TomTenantContext.run(
        'globex',
        () => store.acceptOnce(
          TomProtocolStateKind.clientAssertion,
          'shared',
          lifetime: minute,
        ),
      ),
      isTrue,
    );
    expect(
      await TomTenantContext.run('acme', () => store.take(code, 'shared')),
      {'t': 'acme'},
    );
  });

  test('PS-06: each kind has its own keys', () async {
    await store.put(code, 'k', const {'kind': 'code'}, lifetime: minute);
    expect(
      await store.put(TomProtocolStateKind.parRequestUri, 'k', const {
        'kind': 'par',
      }, lifetime: minute),
      isTrue,
    );
    expect(await store.take(TomProtocolStateKind.parRequestUri, 'k'), {
      'kind': 'par',
    });
    expect(await store.take(code, 'k'), {'kind': 'code'});
    expect(
      TomProtocolStateKind.values.map((k) => k.wireName).toSet(),
      hasLength(TomProtocolStateKind.values.length),
    );
  });

  test("PS-07: expire removes the tenant's expired entries only", () async {
    await store.put(code, 'a', const {}, lifetime: minute);
    await store.put(code, 'b', const {}, lifetime: const Duration(hours: 1));
    await TomTenantContext.run(
      'acme',
      () => store.put(code, 'c', const {}, lifetime: minute),
    );
    now = now.add(const Duration(minutes: 2));
    expect(await store.expire(), 1);
    expect(await store.take(code, 'b'), isNotNull);
    expect(await TomTenantContext.run('acme', store.expire), 1);
  });

  test('PS-08: a key is stored as its SHA-256, never in clear', () {
    final hash = protocolStateKeyHash('the-code');
    expect(hash, hasLength(43));
    expect(hash, isNot(contains('the-code')));
    expect(protocolStateKeyHash('the-code'), hash);
    expect(protocolStateKeyHash('the-code2'), isNot(hash));
  });

  test(
    'PS-09: the shared store names a data source that is not registered',
    () async {
      await expectLater(
        TomSqlProtocolStateStore('no-such-datasource').take(code, 'c'),
        throwsA(
          isA<TomProtocolStateException>().having(
            (e) => e.key,
            'key',
            'protocol_state.store.unknown_datasource',
          ),
        ),
      );
    },
  );

  test('PS-10: the table is a tenant table left out of every backup', () {
    final table = protocolStateTable(defaultProtocolStateTable);
    expect(table.kind, TomTableKind.tenant);
    expect(table.primaryKey, ['tenant', 'kind', 'state_key']);
    expect(TomTenancy.leftOutOfBackups, contains(defaultProtocolStateTable));
    expect(
      frameworkTenantTables().map((t) => t.name),
      contains(defaultProtocolStateTable),
    );
  });

  test(
    'PS-11: read answers an entry without taking it, until it expires',
    () async {
      const grant = TomProtocolStateKind.refreshGrant;
      await store.put(grant, 'family', const {
        'client_id': 'app',
      }, lifetime: minute);
      expect(await store.read(grant, 'family'), {'client_id': 'app'});
      expect(await store.read(grant, 'family'), {'client_id': 'app'});
      expect(await store.read(code, 'family'), isNull, reason: 'another kind');
      now = now.add(const Duration(seconds: 90));
      expect(await store.read(grant, 'family'), isNull);
    },
  );
}
