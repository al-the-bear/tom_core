/// Unit tests for the auth server's `/admin/*` logic.
///
/// The HTTP-routed [AdvancedAdminApiService] is a thin adapter whose production
/// wiring needs a database (the repository-backed store) and the request zone,
/// so it is exercised end-to-end by `bin/auth_server_start.dart`. What matters
/// here — an admin can edit a grant and the edit is persisted,
/// and a non-admin is refused before the method runs — is proven against the
/// pure [AdminService] seeded with an [InMemoryAdminStore] and the role-gate
/// [TomRoleAccess], with no server. What the refused caller *receives* is the
/// framework's to decide, and is asserted as such.
library;

import 'dart:convert';

import 'package:advanced_auth_server/advanced_auth_server.dart';
import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';
import 'package:advanced_todo_domain/advanced_todo_domain.dart';
import 'package:shelf/shelf.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:test/test.dart';

/// A grant of [access] to the `(role, resourceKey)` pair.
TomResourceGrant _grant(String role, String key, TomAuthState access) =>
    TomResourceGrant(roleName: role, resourceKey: key, accessLevel: access);

void main() {
  group('AdminService grants', () {
    test('getGrants projects the stored grants into the matrix', () async {
      final admin = AdminService(
        InMemoryAdminStore(
          grants: [
            _grant('editor', 'item.title', TomAuthState.read),
            _grant('editor', 'item.notes', TomAuthState.full),
            _grant('viewer', 'item.title', TomAuthState.disabled),
          ],
        ),
      );

      final matrix = await admin.getGrants();

      expect(matrix.accessFor('editor', 'item.title'), TomAuthState.read);
      expect(matrix.accessFor('editor', 'item.notes'), TomAuthState.full);
      expect(matrix.accessFor('viewer', 'item.title'), TomAuthState.disabled);
      // An unset cell is closed-safe.
      expect(matrix.accessFor('viewer', 'item.notes'), TomAuthState.none);
    });

    test('an admin can edit a grant and the edit is persisted', () async {
      final store = InMemoryAdminStore(
        grants: [_grant('editor', 'item.title', TomAuthState.read)],
      );
      final admin = AdminService(store);

      // Read the matrix, raise the cell to full, and write it back — the exact
      // get/edit/put round-trip the admin client's grant editor performs.
      final before = await admin.getGrants();
      expect(before.accessFor('editor', 'item.title'), TomAuthState.read);

      await admin.putGrants(
        before.withAccess('editor', 'item.title', TomAuthState.full),
      );

      // The reloaded matrix shows the edit ...
      final after = await admin.getGrants();
      expect(after.accessFor('editor', 'item.title'), TomAuthState.full);

      // ... and it is materialised as a persisted TomResourceGrant row.
      final rows = await store.allGrants();
      expect(
        rows.any(
          (g) =>
              g.roleName == 'editor' &&
              g.resourceKey == 'item.title' &&
              g.accessLevel == TomAuthState.full,
        ),
        isTrue,
      );
    });

    test('putGrants replaces only the roles present in the matrix', () async {
      final store = InMemoryAdminStore(
        grants: [
          _grant('editor', 'item.title', TomAuthState.read),
          _grant('viewer', 'item.title', TomAuthState.read),
        ],
      );
      final admin = AdminService(store);

      // A matrix carrying only the editor row leaves the viewer grant intact.
      await admin.putGrants(
        GrantMatrixDto({
          'editor': {'item.title': TomAuthState.full},
        }),
      );

      final after = await admin.getGrants();
      expect(after.accessFor('editor', 'item.title'), TomAuthState.full);
      expect(after.accessFor('viewer', 'item.title'), TomAuthState.read);
    });
  });

  group('AdminService user CRUD', () {
    test('createUser hashes the password and persists the account', () async {
      final store = InMemoryAdminStore();
      final admin = AdminService(store);

      final created = await admin.createUser(
        CreateUserRequest(
          username: 'ada',
          password: 's3cret',
          displayName: 'Ada Lovelace',
          email: 'ada@example.com',
        ),
      );

      expect(created.username, 'ada');
      expect(created.id, isNotEmpty);
      expect(created.statusValue, UserStatus.active);

      final stored = await store.allUsers();
      expect(stored, hasLength(1));
      // The plaintext never lands on a column; only its salted hash does.
      expect(stored.first.passwordHash, isNotNull);
      expect(verifyUserPassword(stored.first, 's3cret'), isTrue);
    });

    test(
      'updateUser edits the profile but preserves the stored password',
      () async {
        final seeded = applyPassword(
          UserRecord()
            ..id = 1
            ..username = 'ada'
            ..displayName = 'Ada'
            ..email = 'ada@old.example'
            ..status = UserStatus.active.name,
          's3cret',
        );
        final store = InMemoryAdminStore(users: [seeded]);
        final admin = AdminService(store);

        final updated = await admin.updateUser(
          '1',
          UserDto(
            id: '1',
            username: 'ada',
            displayName: 'Ada Lovelace',
            email: 'ada@new.example',
            status: UserStatus.active.name,
          ),
        );

        expect(updated.displayName, 'Ada Lovelace');
        expect(updated.email, 'ada@new.example');
        final stored = await store.findUser(1);
        expect(verifyUserPassword(stored!, 's3cret'), isTrue);
      },
    );

    test('updateUser sets and clears the account\'s language', () async {
      final store = InMemoryAdminStore(
        users: [
          UserRecord()
            ..id = 1
            ..username = 'ada'
            ..status = UserStatus.active.name,
        ],
      );
      final admin = AdminService(store);

      final set = await admin.updateUser(
        '1',
        UserDto(id: '1', username: 'ada', language: 'de', country: 'AT'),
      );
      expect(set.language, 'de');
      expect(set.country, 'AT');
      expect((await store.findUser(1))!.language, 'de');
      expect((await admin.listUsers()).single.language, 'de');

      final cleared = await admin.updateUser(
        '1',
        UserDto(id: '1', username: 'ada'),
      );
      expect(cleared.language, '');
      expect((await store.findUser(1))!.language, isNull);
      expect((await store.findUser(1))!.country, isNull);
    });

    test('updateUser rejects an unknown id', () {
      final admin = AdminService(InMemoryAdminStore());
      expect(
        admin.updateUser('99', UserDto(id: '99', username: 'ghost')),
        throwsA(
          isA<TomEndpointHandlerException>().having(
            (e) => e.key,
            'key',
            'admin.user.not_found',
          ),
        ),
      );
    });

    test('deleteUser removes the account', () async {
      final store = InMemoryAdminStore(users: [UserRecord()..id = 1]);
      final admin = AdminService(store);

      await admin.deleteUser('1');

      expect(await store.allUsers(), isEmpty);
    });

    test('deleteUser removes its role assignments and group memberships, so no '
        'group lists the deleted id', () async {
      final store = InMemoryAdminStore(
        users: [UserRecord()..id = 1, UserRecord()..id = 2],
        roles: [
          RoleRecord()
            ..id = 5
            ..roleKey = 'editor'
            ..name = 'Editor',
        ],
        groups: [
          GroupRecord()
            ..id = 9
            ..name = 'Engineering',
        ],
      );
      final admin = AdminService(store);
      for (final user in ['1', '2']) {
        await admin.assign(
          AssignmentRequest(userId: user, roleKey: 'editor', groupId: '9'),
        );
      }

      await admin.deleteUser('1');

      expect(store.userRoleRows.map((a) => a.userId), [2]);
      expect((await admin.listGroups()).single.memberUserIds, ['2']);
    });
  });

  group('AdminService role CRUD', () {
    test('create, rename and delete a role by its stable key', () async {
      final admin = AdminService(InMemoryAdminStore());

      await admin.createRole(RoleDto(key: 'editor', name: 'Editor'));
      expect((await admin.listRoles()).map((r) => r.key), contains('editor'));

      final renamed = await admin.updateRole(
        'editor',
        RoleDto(key: 'editor', name: 'Content Editor'),
      );
      expect(renamed.name, 'Content Editor');

      await admin.deleteRole('editor');
      expect(await admin.listRoles(), isEmpty);
    });

    test('updateRole renames only: the stored key stays, whatever the body '
        'carries', () async {
      final store = InMemoryAdminStore(
        roles: [
          RoleRecord()
            ..id = 5
            ..roleKey = 'editor'
            ..name = 'Editor',
        ],
      );
      final admin = AdminService(store);

      final renamed = await admin.updateRole(
        'editor',
        RoleDto(key: 'author', name: 'Author'),
      );

      expect(renamed.key, 'editor');
      expect(renamed.name, 'Author');
      expect((await admin.listRoles()).map((r) => r.key), ['editor']);
    });

    test('deleteRole removes its assignments and its grant rows', () async {
      final store = InMemoryAdminStore(
        users: [UserRecord()..id = 1],
        roles: [
          RoleRecord()
            ..id = 5
            ..roleKey = 'editor'
            ..name = 'Editor',
          RoleRecord()
            ..id = 6
            ..roleKey = 'viewer'
            ..name = 'Viewer',
        ],
        grants: [
          _grant('editor', 'todo.item.title', TomAuthState.full),
          _grant('viewer', 'todo.item.title', TomAuthState.read),
        ],
      );
      final admin = AdminService(store);
      await admin.assign(AssignmentRequest(userId: '1', roleKey: 'editor'));
      await admin.assign(AssignmentRequest(userId: '1', roleKey: 'viewer'));

      await admin.deleteRole('editor');

      expect((await admin.listRoles()).map((r) => r.key), ['viewer']);
      expect(store.userRoleRows.map((a) => a.roleId), [6]);
      expect((await store.allGrants()).map((g) => g.roleName), ['viewer']);
    });

    test('updateRole rejects an unknown key as admin.role.not_found', () {
      final admin = AdminService(InMemoryAdminStore());
      expect(
        admin.updateRole('ghost', RoleDto(key: 'ghost', name: 'Ghost')),
        throwsA(
          isA<TomEndpointHandlerException>().having(
            (e) => e.key,
            'key',
            'admin.role.not_found',
          ),
        ),
      );
    });
  });

  group('AdminService group CRUD', () {
    test(
      'createGroup persists the group with its ordered membership',
      () async {
        final store = InMemoryAdminStore(
          users: [UserRecord()..id = 1, UserRecord()..id = 2],
        );
        final admin = AdminService(store);

        final created = await admin.createGroup(
          GroupDto(name: 'Engineering', memberUserIds: ['1', '2']),
        );

        expect(created.name, 'Engineering');
        expect(created.memberUserIds, ['1', '2']);
        final groups = await admin.listGroups();
        expect(groups.single.memberUserIds, ['1', '2']);
      },
    );

    // The membership check runs *before* the group row is written, and this is
    // the test that pins why: these endpoints declare no transaction, so a
    // membership rejected after `saveGroup` would leave an empty group behind a
    // request the client was told had failed.
    test('createGroup rejects a malformed member id without leaving an orphan '
        'group behind', () async {
      final store = InMemoryAdminStore(users: [UserRecord()..id = 1]);
      final admin = AdminService(store);

      await expectLater(
        () => admin.createGroup(
          GroupDto(name: 'Engineering', memberUserIds: ['1', 'not-an-id']),
        ),
        throwsA(isA<MalformedIdException>()),
      );

      expect(await admin.listGroups(), isEmpty);
    });

    test(
      'createGroup ignores an id in the body: it creates, never overwrites',
      () async {
        final store = InMemoryAdminStore(
          users: [UserRecord()..id = 1, UserRecord()..id = 2],
          groups: [
            GroupRecord()
              ..id = 9
              ..name = 'Engineering',
          ],
          groupMembers: [
            GroupMemberRecord()
              ..id = 1
              ..groupId = 9
              ..userId = 1,
          ],
        );
        final admin = AdminService(store);

        final created = await admin.createGroup(
          GroupDto(id: '9', name: 'Design', memberUserIds: ['2']),
        );

        expect(created.id, isNot('9'));
        final groups = {for (final g in await admin.listGroups()) g.id: g};
        expect(groups['9']!.name, 'Engineering', reason: 'left as it was');
        expect(groups['9']!.memberUserIds, ['1']);
        expect(groups[created.id]!.name, 'Design');
      },
    );

    test('a member id naming no user is admin.user.not_found, and nothing is '
        'written', () async {
      final store = InMemoryAdminStore(
        users: [UserRecord()..id = 1],
        groups: [
          GroupRecord()
            ..id = 9
            ..name = 'Engineering',
        ],
      );
      final admin = AdminService(store);
      Matcher userNotFound() => throwsA(
        isA<TomEndpointHandlerException>().having(
          (e) => e.key,
          'key',
          'admin.user.not_found',
        ),
      );

      await expectLater(
        admin.createGroup(
          GroupDto(name: 'Design', memberUserIds: ['1', '999']),
        ),
        userNotFound(),
      );
      await expectLater(
        admin.updateGroup(
          '9',
          GroupDto(id: '9', name: 'Renamed', memberUserIds: ['999']),
        ),
        userNotFound(),
      );
      final groups = await admin.listGroups();
      expect(groups.map((g) => g.name), ['Engineering']);
      expect(groups.single.memberUserIds, isEmpty);
    });

    test(
      'updateGroup rejects a malformed member id without persisting the rename',
      () async {
        final store = InMemoryAdminStore(
          users: [UserRecord()..id = 1],
          groups: [
            GroupRecord()
              ..id = 9
              ..name = 'Engineering',
          ],
        );
        final admin = AdminService(store);

        await expectLater(
          () => admin.updateGroup(
            '9',
            GroupDto(id: '9', name: 'Renamed', memberUserIds: ['not-an-id']),
          ),
          throwsA(isA<MalformedIdException>()),
        );

        final groups = await admin.listGroups();
        expect(groups.single.name, 'Engineering');
      },
    );

    test(
      'editing a group that does not exist is still reported as missing, not '
      'as a bad member id',
      () async {
        final admin = AdminService(InMemoryAdminStore());
        await expectLater(
          () => admin.updateGroup(
            '404',
            GroupDto(name: 'Ghost', memberUserIds: ['not-an-id']),
          ),
          throwsA(
            isA<TomEndpointHandlerException>().having(
              (e) => e.key,
              'key',
              'admin.group.not_found',
            ),
          ),
        );
      },
    );
  });

  group('AdminService assignments', () {
    test('assign records both the role and the group membership', () async {
      final store = InMemoryAdminStore(
        users: [UserRecord()..id = 1],
        roles: [
          RoleRecord()
            ..id = 5
            ..roleKey = 'admin'
            ..name = 'Admin',
        ],
        groups: [
          GroupRecord()
            ..id = 9
            ..name = 'Engineering',
        ],
      );
      final admin = AdminService(store);

      await admin.assign(
        AssignmentRequest(userId: '1', roleKey: 'admin', groupId: '9'),
      );

      expect(
        store.userRoleRows.any((a) => a.userId == 1 && a.roleId == 5),
        isTrue,
      );
      expect((await store.membersOfGroup(9)).any((m) => m.userId == 1), isTrue);
    });

    /// A store with user 1, role `admin` and group 9.
    InMemoryAdminStore seeded() => InMemoryAdminStore(
      users: [UserRecord()..id = 1],
      roles: [
        RoleRecord()
          ..id = 5
          ..roleKey = 'admin'
          ..name = 'Admin',
      ],
      groups: [
        GroupRecord()
          ..id = 9
          ..name = 'Engineering',
      ],
    );

    Matcher notFound(String key) => throwsA(
      isA<TomEndpointHandlerException>().having((e) => e.key, 'key', key),
    );

    for (final (label, request, key) in [
      (
        'an unknown role key',
        AssignmentRequest(userId: '1', roleKey: 'ghost', groupId: '9'),
        'admin.role.not_found',
      ),
      (
        'a group naming nothing',
        AssignmentRequest(userId: '1', roleKey: 'admin', groupId: '404'),
        'admin.group.not_found',
      ),
      (
        'a user naming nothing',
        AssignmentRequest(userId: '999', roleKey: 'admin', groupId: '9'),
        'admin.user.not_found',
      ),
    ]) {
      test('assign refuses $label and writes neither half', () async {
        final store = seeded();
        final admin = AdminService(store);
        await expectLater(admin.assign(request), notFound(key));
        expect(store.userRoleRows, isEmpty, reason: 'no role assigned');
        expect(
          await store.membersOfGroup(9),
          isEmpty,
          reason: 'no member added',
        );
      });
    }
  });

  group('a malformed path id is a 400, not a silent no-op', () {
    // An id taken from the URL path is a client's claim about which row it
    // means. One that is not a database key is a malformed request: rejecting
    // it with MalformedIdException (which AdminEndpointErrorHandler maps to
    // 400 `request.id.malformed`) is the same answer the body-id path gives.
    // Swallowing it reported a delete or an assignment as done when nothing
    // happened. Each case is paired with the well-formed call, so the group
    // cannot pass by rejecting everything.
    final malformed = throwsA(isA<MalformedIdException>());

    InMemoryAdminStore seeded() => InMemoryAdminStore(
      users: [
        UserRecord()
          ..id = 1
          ..username = 'ada',
      ],
      roles: [
        RoleRecord()
          ..id = 5
          ..roleKey = 'admin'
          ..name = 'Admin',
      ],
      groups: [
        GroupRecord()
          ..id = 9
          ..name = 'Engineering',
      ],
    );

    test('deleteUser rejects a malformed id and leaves the account', () async {
      final store = seeded();
      final admin = AdminService(store);

      await expectLater(admin.deleteUser('one'), malformed);
      expect(await store.findUser(1), isNotNull);

      await admin.deleteUser('1');
      expect(await store.findUser(1), isNull);
    });

    test('deleteGroup rejects a malformed id and leaves the group', () async {
      final store = seeded();
      final admin = AdminService(store);

      await expectLater(admin.deleteGroup('nine'), malformed);
      expect(await store.findGroup(9), isNotNull);

      await admin.deleteGroup('9');
      expect(await store.findGroup(9), isNull);
    });

    test('assign rejects a malformed user id and assigns nothing', () async {
      final store = seeded();
      final admin = AdminService(store);

      await expectLater(
        admin.assign(AssignmentRequest(userId: 'ada', roleKey: 'admin')),
        malformed,
      );
      expect(store.userRoleRows, isEmpty);

      await admin.assign(AssignmentRequest(userId: '1', roleKey: 'admin'));
      expect(store.userRoleRows.single.userId, 1);
    });

    test(
      'assign rejects a malformed group id, before assigning the role',
      () async {
        final store = seeded();
        final admin = AdminService(store);

        await expectLater(
          admin.assign(
            AssignmentRequest(userId: '1', roleKey: 'admin', groupId: 'eng'),
          ),
          malformed,
        );
        expect(store.userRoleRows, isEmpty, reason: 'nothing half-applied');
        expect(await store.membersOfGroup(9), isEmpty);
      },
    );

    test('an empty group id still means "no group"', () async {
      final store = seeded();
      final admin = AdminService(store);

      await admin.assign(AssignmentRequest(userId: '1', roleKey: 'admin'));
      expect(store.userRoleRows.single.roleId, 5);
      expect(await store.membersOfGroup(9), isEmpty);
    });

    test('updateUser answers malformed and absent differently', () async {
      final admin = AdminService(seeded());

      await expectLater(admin.updateUser('x', UserDto(id: 'x')), malformed);
      await expectLater(
        admin.updateUser('99', UserDto(id: '99')),
        throwsA(
          isA<TomEndpointHandlerException>().having(
            (e) => e.key,
            'key',
            'admin.user.not_found',
          ),
        ),
      );
      final updated = await admin.updateUser(
        '1',
        UserDto(id: '1', username: 'ada', displayName: 'Ada'),
      );
      expect(updated.displayName, 'Ada');
    });

    test('updateGroup answers malformed and absent differently', () async {
      final admin = AdminService(seeded());

      await expectLater(
        admin.updateGroup('x', GroupDto(id: 'x', name: 'n')),
        malformed,
      );
      await expectLater(
        admin.updateGroup('99', GroupDto(id: '99', name: 'n')),
        throwsA(
          isA<TomEndpointHandlerException>().having(
            (e) => e.key,
            'key',
            'admin.group.not_found',
          ),
        ),
      );
      final renamed = await admin.updateGroup(
        '9',
        GroupDto(id: '9', name: 'Platform'),
      );
      expect(renamed.name, 'Platform');
    });

    test('the endpoint error handler answers it with 400', () {
      final response = badRequestOnMalformedId(
        Request('DELETE', Uri.parse('http://x/admin/users/one')),
        MalformedIdException.persisted('users/{id}', 'one'),
        StackTrace.current,
      );
      expect(response?.statusCode, 400);
    });
  });

  group('a well-formed id naming nothing', () {
    test('is answered 404 with its key, which the console reads', () async {
      for (final key in adminNotFoundKeys) {
        final response = notFoundOnMissingSubject(
          Request('PUT', Uri.parse('http://x/admin/roles')),
          TomEndpointHandlerException(key, 'missing'),
          StackTrace.current,
        );
        expect(response?.statusCode, 404, reason: key);
        expect(jsonDecode(await response!.readAsString()), {'error': key});
      }
    });

    test('leaves every other error to the default handler', () {
      expect(
        notFoundOnMissingSubject(
          Request('PUT', Uri.parse('http://x/admin/roles')),
          TomEndpointHandlerException('admin.other', 'other'),
          StackTrace.current,
        ),
        isNull,
      );
      expect(
        notFoundOnMissingSubject(
          Request('PUT', Uri.parse('http://x/admin/roles')),
          StateError('admin.role.not_found'),
          StackTrace.current,
        ),
        isNull,
      );
    });
  });

  group('admin role gate (the 403 contract)', () {
    const gate = TomRoleAccess(['admin']);

    TomPrincipal principalWithRoles(List<String> roles) => TomPrincipal(
      authenticated: true,
      aci: TomAccessControlInformation(roles: roles),
    );

    test('an admin principal passes the gate', () {
      expect(gate.checkAccessibility(principalWithRoles(['admin'])), isTrue);
    });

    test('a non-admin principal is rejected by the gate', () {
      expect(gate.checkAccessibility(principalWithRoles(['editor'])), isFalse);
    });

    test('an absent principal is rejected by the gate', () {
      expect(gate.checkAccessibility(null), isFalse);
    });
  });

  group('a pre-invocation denial is the framework to answer', () {
    test('the pipeline answers it, and says nothing', () async {
      // The denial is `tom_core_server`'s to answer and it answers it here: a
      // bare 404, no envelope, no key. Nothing in this sample maps it, which
      // is why nothing in this sample names the key. The status is the same
      // closed/safe answer this sample's own services give for an unreachable
      // row, and for the same reason: a status that distinguishes "forbidden"
      // from "absent" is an oracle for the existence the caller was refused.
      final response = TomEndpointHandler.accessDeniedResponse();
      expect(response.statusCode, 404);
      expect(
        await response.readAsString(),
        isNot(contains(tomEndpointAccessDeniedErrorKey)),
      );
    });
  });
}
