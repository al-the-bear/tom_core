/// The identity export's SQL source against a real MariaDB: tom_core's five
/// tables read directly, the second-factor enrolments without their
/// `secret_data` — no field-encryption key is installed, and the export still
/// runs.
///
/// `@Tags(['db'])`; skips itself when no MariaDB is reachable —
/// `testkit :test --profile db` starts one.
@Tags(['db'])
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

class _Accounts implements TomIdentityExportAccounts {
  @override
  Future<TomExportedAccountPage> accounts({
    required String? tenant,
    required int offset,
    required int limit,
  }) async => TomExportedAccountPage(
    offset > 0
        ? const []
        : const [
            TomExportedAccount(principalId: 'u1', username: 'alice'),
            TomExportedAccount(principalId: 'u2', username: 'bob'),
          ],
    hasMore: false,
  );
}

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = !reachable
      ? 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db'
      : TestDatabase.onlyOnMariaDb(
          'the tables are created from their MariaDB DDL',
        );

  group('the SQL source', () {
    late TomDataSourceInfo main;

    setUpAll(() async {
      initializeReflection();
      await TestDatabase.register();
      await TomDataSourceInfo.initializeDatasourceInfo(<String, dynamic>{
        'main': TestDatabase.datasourceConfig[TestDatabase.datasourceName],
      });
      main = TomDataSourceInfo.getDataSourceInfo('main')!;
      for (final ddl in [
        TomPrincipalResourceGrant.createTableSql,
        TomPrincipalDelegation.createTableSql,
        TomExternalIdentityLink.createTableSql,
        TomUserTwoFactorEnrolment.createTableSql,
        TomUserPreference.createTableSql,
      ]) {
        await TestDatabase.execute(main.datasource, ddl);
      }
      for (final table in [
        'tom_principal_resource_grant',
        'tom_principal_delegation',
        'tom_external_identity',
        'tom_user_two_factor_enrolment',
        'tom_user_preference',
      ]) {
        await main.datasource.executeCommand('DELETE FROM $table');
      }
      final ds = main.datasource;
      await ds.executeCommand(
        "INSERT INTO tom_principal_resource_grant (tenant_id, principal_id, "
        "resource_key, role) VALUES ('default', 'u1', 'todo.item.1', 'editor')",
      );
      await ds.executeCommand(
        "INSERT INTO tom_principal_delegation (tenant_id, delegator_id, "
        "delegate_id, mode, resource_key, role, revoked) VALUES "
        "('default', 'u1', 'u2', 'share', 'todo.project.7', 'viewer', 0)",
      );
      await ds.executeCommand(
        "INSERT INTO tom_external_identity (tenant_id, issuer, subject, "
        "local_username, display_name) VALUES "
        "('default', 'https://idp.example.test', 'sub-bob', 'bob', 'Bob')",
      );
      // Not valid ciphertext: reading the column through the entity would
      // need a key and fail; the export must never read it.
      await ds.executeCommand(
        "INSERT INTO tom_user_two_factor_enrolment (tenant_id, principal_id, "
        "enrolment_id, mechanism, hint, is_primary, secret_data) VALUES "
        "('default', 'u1', 'e1', 'totp', 'phone', 1, 'SECRET-NOT-DECRYPTED')",
      );
      await ds.executeCommand(
        "INSERT INTO tom_user_preference (tenant_id, principal_id, "
        "preference_key, value_type, value_json) VALUES "
        "('default', 'u1', 'ui.theme', 'string', '\"dark\"')",
      );
      TomResourceRoleRegistry.registerAll({
        'editor': TomAuthState.full,
        'viewer': TomAuthState.read,
      });
    });

    tearDownAll(TestDatabase.reset);

    test(
      'IDXDB-01: every table is read, the enrolment without its secret',
      () async {
        final result = await TomIdentityExport(
          application: 'todo',
          accounts: _Accounts(),
          source: TomSqlIdentityExportSource(),
        ).render();
        expect(result.json, isNot(contains('SECRET-NOT-DECRYPTED')));
        final doc = jsonDecode(result.json) as Map;
        final alice = (doc['users'] as List).first as Map;
        expect(alice['secondFactorKinds'], ['totp']);
        final resources = [
          for (final g in doc['grants'] as List)
            if ((g as Map)['kind'] == 'resource') g,
        ];
        expect(resources.map((g) => g['resourceKey']), [
          'todo.item.1',
          'todo.project.7',
        ]);
        expect(
          (doc['externalIdentities'] as List).single['subject'],
          'sub-bob',
        );
        expect((doc['preferences'] as List).single['value'], 'dark');
      },
    );

    test(
      'IDXDB-02: an unregistered enrolment data source is refused',
      () async {
        await expectLater(
          TomSqlIdentityExportSource(
            datasource: 'no-such-datasource',
          ).twoFactorMechanisms(),
          throwsA(
            isA<TomIdentityExportException>().having(
              (e) => e.key,
              'key',
              'identity_export.source.unknown_datasource',
            ),
          ),
        );
      },
    );
  }, skip: skipReason);
}
