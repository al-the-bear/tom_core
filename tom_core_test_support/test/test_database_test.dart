import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

import 'reflection_root.reflection.dart';

/// A port nothing listens on: bound and released again.
Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

final _db = TomTestDatabase(datasourceName: 'tom_core_test_support_test');

Future<void> main() async {
  initializeReflection();

  group('TomTestDatabase without a server', () {
    test('TD-01: the coordinates default to the package\'s compose file', () {
      final db = TomTestDatabase(
        datasourceName: 'x',
        envPrefix: 'TOM_CORE_TEST_SUPPORT_UNSET',
      );
      expect(db.engine, 'mariadb');
      expect(db.host, '127.0.0.1');
      expect(db.port, 3309);
      expect(db.username, 'root');
      expect(db.password, 'password');
      expect(db.baseDatabaseName, 'x');
    });

    test('TD-02: each instance names a database of its own, in the shape a '
        'later run sweeps', () {
      final a = TomTestDatabase(datasourceName: 'suite');
      final b = TomTestDatabase(datasourceName: 'suite');
      expect(a.databaseName, matches(RegExp(r'^suite_\d+_[0-9a-f]{6}$')));
      expect(a.databaseName, isNot(b.databaseName));
      expect(a.databaseName, a.databaseName, reason: 'stable');
      expect(
        a.datasourceConfig['suite'],
        containsPair('databaseName', a.databaseName),
      );
    });

    test(
      'TD-03: no server answering is a skip reason naming where it looked',
      () async {
        final port = await _freePort();
        final db = TomTestDatabase(
          datasourceName: 'x',
          envPrefix: 'TOM_CORE_TEST_SUPPORT_UNSET',
          defaultMariaDbPort: port,
        );
        expect(await db.isReachable(), isFalse);
        final reason = await db.skipReason();
        expect(reason, contains('127.0.0.1:$port'));
        expect(reason, contains('docker-compose.test.yaml'));
        expect(reason, contains('TOM_CORE_TEST_SUPPORT_UNSET_HOST'));
      },
    );

    test('TD-04: tenant schema names follow the layout, and refuse what '
        'is no identifier', () {
      final db = TomTestDatabase(datasourceName: 'suite');
      expect(db.tenantSchemaName('acme'), '${db.databaseName}_t_acme');
      expect(() => db.tenantSchemaName('a-b'), throwsArgumentError);
    });

    test('TD-07: on SQLite the suite database is a file of its own, always '
        'there, removed when the group ends; it has one schema', () async {
      final db = TomTestDatabase(
        datasourceName: 'lite',
        envPrefix: 'TOM_CORE_TEST_SUPPORT_UNSET',
        defaultEngine: 'sqlite',
      );
      expect(db.isSqlite, isTrue);
      expect(db.sqliteFile, endsWith('${db.databaseName}.sqlite'));
      expect(db.datasourceConfig['lite'], {
        'type': 'sqlite',
        'databaseName': db.sqliteFile,
      });
      expect(await db.isReachable(), isTrue);
      expect(await db.skipReason(), isNull);
      expect(await db.twoPhaseSkipReason(), isNotNull);
      expect(() => db.tenantSchemaName('acme'), throwsUnsupportedError);
    });
  });

  group('TomTestDatabase on a server', tags: 'db', () {
    late TomDataSource datasource;
    final created = <String>[];

    group('a suite', () {
      setUpAll(() async {
        final info = await _db.register();
        datasource = info.datasource;
      });

      test(
        'TD-05: has its own database, and tenant schemas beside it',
        () async {
          for (final tenant in ['acme', 'globex']) {
            final schema = await _db.createTenantSchema(datasource, tenant);
            created.add(schema);
            await TomTestDatabase.execute(
              datasource,
              'CREATE TABLE ${_db.isPostgres ? '"$schema".' : '`$schema`.'}'
              'note (id INT PRIMARY KEY)',
            );
          }
          expect(created, hasLength(2));
        },
      );
    });

    test(
      'TD-06: everything the suite created is gone when its group ended',
      () async {
        final probe = TomTestDatabase(datasourceName: 'tom_core_test_probe');
        final info = await probe.register();
        Future<int> count(String sql, String name) async =>
            (await info.datasource.executeQuery<TomCountResult>(sql, {
              'name': name,
            })).single.count;
        final databases = _db.isPostgres
            ? 'SELECT COUNT(*) AS count FROM pg_database WHERE datname = :name'
            : 'SELECT COUNT(*) AS count FROM information_schema.schemata '
                  'WHERE schema_name = :name';
        expect(await count(databases, _db.databaseName), 0);
        for (final schema in created) {
          // On PostgreSQL a tenant schema lives inside the suite's database,
          // which is gone; on MariaDB it is a database of its own.
          if (!_db.isPostgres) expect(await count(databases, schema), 0);
        }
      },
    );
  }, skip: await _db.skipReason());
}
