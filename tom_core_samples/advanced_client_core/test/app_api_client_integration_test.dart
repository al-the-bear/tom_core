/// Live integration smoke test for [AppApiClient]: hits the public
/// `GET /status` on a running `advanced_app_server` (`localhost:8080`), then —
/// once logged in against `advanced_auth_server` (`localhost:8081`) — pulls the
/// seeded `alice`'s workspaces through the authorized transport.
///
/// This needs both servers *and* their databases up (see the servers'
/// READMEs). Because neither is guaranteed in a headless CI/dev box, the test
/// **skips itself at runtime when a server is unreachable** (a connection
/// refusal calls [markTestSkipped] instead of failing) — the socket-free unit
/// suite (`app_api_client_test.dart`) carries the always-on coverage; this
/// proves the wire path end-to-end when an operator brings the stack up.
library;

import 'dart:io';

import 'package:advanced_client_core/advanced_client_core.dart';
import 'package:advanced_client_core/reflection_seed.dart';
import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';
import 'package:advanced_todo_domain/advanced_todo_domain.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:test/test.dart';

const _appBaseUri = 'http://localhost:8080';
const _authBaseUri = 'http://localhost:8081';

void main() {
  setUpAll(initializeReflection);

  group('AppApiClient (live app server)', () {
    setUp(
      () => TomBearerAuthentication.bearerAuthentication =
          TomBearerAuthentication(),
    );
    tearDown(
      () => TomBearerAuthentication.bearerAuthentication =
          TomBearerAuthentication(),
    );

    test('TC-24-14: health is ok, then alice lists her workspaces', () async {
      // One live transport, shared by AuthClient and AppApiClient (the
      // runtime wiring), closed regardless of outcome.
      final transport = HttpJsonTransport();
      final auth = AuthClient(Uri.parse(_authBaseUri), transport: transport);
      final client = AppApiClient(
        Uri.parse(_appBaseUri),
        AuthorizedHttp(transport, auth),
      );

      try {
        final health = await client.health();
        expect(health['status'], equals('ok'));

        await auth.login(
          LoginRequest(username: 'alice', password: 'alice-pass'),
        );
        final workspaces = await client.listWorkspaces();
        // alice owns at least the seeded starter workspace.
        expect(workspaces, isNotEmpty);
      } on SocketException catch (e) {
        markTestSkipped(
          'app/auth server not reachable on $_appBaseUri/$_authBaseUri — '
          'start advanced_app_server + advanced_auth_server to run this '
          'integration test ($e)',
        );
        return;
      } finally {
        transport.close();
      }
    });

    // The grants and shares a delete leaves behind would live in `auth_db`,
    // where the unit tests' in-memory stores do not reach: this runs the
    // repository writer's revocation against the real tables.
    test(
      'TC-24-23: a deleted item and workspace leave no resource role behind, '
      'for the owner or for a grantee',
      () async {
        final transport = HttpJsonTransport();
        final auth = AuthClient(Uri.parse(_authBaseUri), transport: transport);
        final client = AppApiClient(
          Uri.parse(_appBaseUri),
          AuthorizedHttp(transport, auth),
        );
        final suffix = DateTime.now().microsecondsSinceEpoch;

        try {
          final bob = await auth.login(
            LoginRequest(username: 'bob', password: 'bob-pass'),
          );
          await auth.login(
            LoginRequest(username: 'alice', password: 'alice-pass'),
          );

          // An item in alice's seeded tree, shared with bob on its own key.
          final starter = (await client.listWorkspaces()).first;
          final project = (await client.listProjects(starter.id.get())).first;
          final list = (await client.listLists(project.id.get())).first;
          final item = await client.createItem(
            TodoItem()
              ..listId.set(list.id.get())
              ..title.set('TC-24-23 $suffix'),
          );
          final itemKey = ResourceRoleKeys.item(item.id.get());
          await client.share(
            ShareRequest(
              resourceType: ResourceRoleKeys.itemType,
              resourceId: item.id.get(),
              granteeUserId: bob.user.id,
              projectRole: ProjectRole.editor,
            ),
          );

          // A workspace of her own with a project in it.
          final workspace = await client.createWorkspace(
            Workspace()..name.set('TC-24-23 $suffix'),
          );
          final ownProject = await client.createProject(
            Project()
              ..workspaceId.set(workspace.id.get())
              ..name.set('TC-24-23 $suffix'),
          );
          final workspaceKey = ResourceRoleKeys.workspace(workspace.id.get());
          final projectKey = ResourceRoleKeys.project(ownProject.id.get());

          final before = await client.resourceRoles();
          expect(before[itemKey], 'owner');
          expect(before[workspaceKey], 'owner');
          expect(before[projectKey], 'owner');

          await client.deleteItem(EntityIdRequest(id: item.id.get()));
          await client.deleteWorkspace(EntityIdRequest(id: workspace.id.get()));

          final after = await client.resourceRoles();
          expect(after.keys, isNot(contains(itemKey)));
          expect(after.keys, isNot(contains(workspaceKey)));
          expect(after.keys, isNot(contains(projectKey)));

          await auth.login(LoginRequest(username: 'bob', password: 'bob-pass'));
          expect((await client.resourceRoles()).keys, isNot(contains(itemKey)));
        } on SocketException catch (e) {
          markTestSkipped(
            'app/auth server not reachable on $_appBaseUri/$_authBaseUri — '
            'start advanced_app_server + advanced_auth_server to run this '
            'integration test ($e)',
          );
          return;
        } finally {
          transport.close();
        }
      },
    );
  });
}
