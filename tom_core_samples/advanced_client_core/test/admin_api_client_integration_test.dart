/// Live integration smoke test for [AdminApiClient]: logs in as the
/// seeded `admin` against `advanced_auth_server` (`localhost:8081`) and pulls the
/// user list through the authorized transport.
///
/// `adminListUsers` serializes over the live wire as a bare JSON array of
/// reflected `UserDto` maps (the framework's `result is List<Object>` pipeline
/// branch); single-DTO admin responses also round-trip now that the DTOs are
/// reflection-first and the pipeline serializes them via the reflection encoder.
/// Because the parsers construct reflection-first DTOs, the combined
/// domain+contracts seed must be installed once (`initializeReflection`).
///
/// This needs the auth server *and* its database up. Because neither is
/// guaranteed in a headless CI/dev box, the test **skips itself at runtime when
/// the server is unreachable** (a connection refusal calls [markTestSkipped]
/// instead of failing) — the socket-free unit suite (`admin_api_client_test.dart`)
/// carries the always-on coverage; this proves the wire path end-to-end when an
/// operator brings the stack up.
library;

import 'dart:io';

import 'package:advanced_client_core/advanced_client_core.dart';
import 'package:advanced_client_core/reflection_seed.dart';
import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:test/test.dart';

const _authBaseUri = 'http://localhost:8081';

void main() {
  setUpAll(initializeReflection);

  group('AdminApiClient (live auth server)', () {
    setUp(
      () => TomBearerAuthentication.bearerAuthentication =
          TomBearerAuthentication(),
    );
    tearDown(
      () => TomBearerAuthentication.bearerAuthentication =
          TomBearerAuthentication(),
    );

    test('TC-25-14: admin logs in, then lists users', () async {
      // One live transport, shared by AuthClient and AdminApiClient (the
      // runtime wiring), closed regardless of outcome.
      final transport = HttpJsonTransport();
      final authBase = Uri.parse(_authBaseUri);
      final auth = AuthClient(authBase, transport: transport);
      final client = AdminApiClient(authBase, AuthorizedHttp(transport, auth));

      try {
        await auth.login(
          LoginRequest(username: 'admin', password: 'admin-pass'),
        );
        final users = await client.listUsers();
        // The seed always contains at least the `admin` and `alice` principals.
        expect(users, isNotEmpty);
      } on SocketException catch (e) {
        markTestSkipped(
          'auth server not reachable on $_authBaseUri — start '
          'advanced_auth_server to run this integration test ($e)',
        );
        return;
      } finally {
        transport.close();
      }
    });

    // A malformed id is raised *inside* an endpoint method by the server's
    // persistence mapping, which the framework pipeline would otherwise turn
    // into an opaque 500 — the auth server's per-endpoint
    // `AdminEndpointErrorHandler` is what makes it the 400 it is. Reading the
    // pipeline is not enough to know that: the mapping only holds because the
    // handler is declared on the `@TomApiImplementation` *and* survives
    // reflection generation, so this asserts it over a real socket.
    test('TC-25-15: a malformed member id is a 400, not a 500', () async {
      final transport = HttpJsonTransport();
      final authBase = Uri.parse(_authBaseUri);
      final auth = AuthClient(authBase, transport: transport);
      final client = AdminApiClient(authBase, AuthorizedHttp(transport, auth));

      try {
        await auth.login(
          LoginRequest(username: 'admin', password: 'admin-pass'),
        );

        final before = await client.listGroups();

        await expectLater(
          () => client.createGroup(
            GroupDto(
              name: 'Rejected by a bad member id',
              memberUserIds: const ['not-an-id'],
            ),
          ),
          throwsA(
            isA<AdminApiException>()
                .having((e) => e.statusCode, 'statusCode', 400)
                .having((e) => e.key, 'key', malformedIdKey),
          ),
        );

        // The membership is checked before the group row is written, and there
        // is no transaction to undo it — so a rejected create must leave no
        // orphan group behind on the live database either.
        expect(await client.listGroups(), hasLength(before.length));
      } on SocketException catch (e) {
        markTestSkipped(
          'auth server not reachable on $_authBaseUri — start '
          'advanced_auth_server to run this integration test ($e)',
        );
        return;
      } finally {
        transport.close();
      }
    });

    // `auth_db` declares no foreign keys, so the join and grant rows go only
    // because `AdminService` removes them — asserted here against the real
    // repositories, whose query sentences the in-memory store does not run.
    test('TC-25-16: a role is renamed by its key; deleting a user or a role '
        'removes its memberships and grant rows', () async {
      final transport = HttpJsonTransport();
      final authBase = Uri.parse(_authBaseUri);
      final auth = AuthClient(authBase, transport: transport);
      final client = AdminApiClient(authBase, AuthorizedHttp(transport, auth));
      final suffix = DateTime.now().microsecondsSinceEpoch;
      final roleKey = 'tc25_16_$suffix';

      try {
        await auth.login(
          LoginRequest(username: 'admin', password: 'admin-pass'),
        );

        final user = await client.createUser(
          CreateUserRequest(
            username: 'tc25-16-$suffix',
            password: 'tc25-16-pass',
            displayName: 'TC-25-16',
            email: 'tc25-16-$suffix@todo.example',
          ),
        );
        await client.createRole(RoleDto(key: roleKey, name: 'TC-25-16'));
        final group = await client.createGroup(
          GroupDto(name: 'TC-25-16 $suffix'),
        );
        await client.assign(
          AssignmentRequest(
            userId: user.id,
            roleKey: roleKey,
            groupId: group.id,
          ),
        );
        await client.putGrants(
          GrantMatrixDto({
            roleKey: {'todo.item.title': TomAuthState.read},
          }),
        );

        // Only the name is editable: a body with another key names no role,
        // answered 404 with the key the console reads.
        final renamed = await client.updateRole(
          RoleDto(key: roleKey, name: 'TC-25-16 renamed'),
        );
        expect(renamed.key, roleKey);
        expect(renamed.name, 'TC-25-16 renamed');
        await expectLater(
          () => client.updateRole(RoleDto(key: '${roleKey}_x', name: 'x')),
          throwsA(
            isA<AdminApiException>()
                .having((e) => e.statusCode, 'statusCode', 404)
                .having((e) => e.key, 'key', 'admin.role.not_found'),
          ),
        );

        await client.deleteUser(EntityIdRequest(id: user.id));
        final groupAfter = (await client.listGroups()).firstWhere(
          (g) => g.id == group.id,
        );
        expect(groupAfter.memberUserIds, isNot(contains(user.id)));

        await client.deleteRole(EntityIdRequest(id: roleKey));
        expect(
          (await client.listRoles()).map((r) => r.key),
          isNot(contains(roleKey)),
        );
        expect((await client.getGrants()).roles, isNot(contains(roleKey)));

        await client.deleteGroup(EntityIdRequest(id: group.id));
      } on SocketException catch (e) {
        markTestSkipped(
          'auth server not reachable on $_authBaseUri — start '
          'advanced_auth_server to run this integration test ($e)',
        );
        return;
      } finally {
        transport.close();
      }
    });
  });
}
