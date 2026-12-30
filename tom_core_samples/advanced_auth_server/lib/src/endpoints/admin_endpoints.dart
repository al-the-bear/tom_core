/// The auth server's `/admin/*` HTTP surface — account/role/group CRUD,
/// assignments, and the four-state grant matrix.
///
/// Three collaborators, split by responsibility (the same seam philosophy as
/// `AuthUserStore` in `auth/authentication_service.dart` and `AuthTokenService`
/// in `endpoints/auth_endpoints.dart`):
///
/// - [AdminStore] is the data seam the admin operations read and write through.
///   [RepositoryAdminStore] is the production implementation over the `auth_db`
///   repository singletons (plus the framework's `tom_resource_grant` table),
///   wired in `bin/auth_server_start.dart`; [InMemoryAdminStore] is a seeded, database-free
///   store for unit tests.
/// - [AdminService] is the pure logic over an [AdminStore]: it maps the wire
///   DTOs to/from the persistence records, projects the grant rows to/from the
///   [GrantMatrixDto], and materialises a matrix back into [TomResourceGrant]
///   rows via [TomGradedAccessControlInformation.toGrants]. It has no
///   server/zone/reflection dependency, so the CRUD and grant round-trip are
///   unit-tested directly against a seeded store.
/// - [AdvancedAdminApiService] is the thin `@tomComponent` adapter the endpoint
///   pipeline routes to. It binds each [AdminApiService] method to its registry
///   endpoint (`tomRemoteApis['admin'][...]`), which is `admin`-gated by the
///   contract-declared `adminAccess` policy (the centralized `TomRoleAccess`
///   constant set as each `adminApi` endpoint's `TomApiEndpoint.access` in
///   `advanced_todo_contracts`, G-API-3 full form / G-API-4). The pipeline
///   extracts that policy on first call, so no handler restates or annotates the
///   gate inline; it carries the production wiring and is exercised end-to-end by
///   `bin/auth_server_start.dart`.
///
/// A non-admin caller is rejected by the pipeline's access check *before* the
/// method runs, and this sample no longer maps that: `tom_core_server` answers
/// it with a bare `404` itself, which is the closed/safe answer this sample was
/// already giving one level down — an unreachable thing is reported missing,
/// never forbidden, so nothing leaks its existence.
///
/// A malformed id, by contrast, is raised *inside* a method by
/// `persistence/auth_mapping.dart`: the pipeline hands it to the
/// **per-endpoint** handler, which is why [AdminEndpointErrorHandler] is
/// declared on the `@TomApiImplementation` and maps it to `400`. Its default is
/// an opaque 500.
library;

import 'dart:convert';

import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';
import 'package:shelf/shelf.dart';
import 'package:tom_core_server/tom_core_server.dart';

import '../auth/password_hashing.dart';
import '../persistence/auth_mapping.dart';
import '../persistence/auth_persistence_model.dart';
import '../resources/auth_resource_bundles.dart';

/// Repository for the framework's [TomResourceGrant] table (`tom_resource_grant`).
///
/// The grant table is owned by `tom_core_server` (datasource `main`); the
/// auth-server boot (`bin/auth_server_start.dart`) registers `main` against the same `auth_db`
/// connection, so this singleton reads/writes the grant rows alongside the
/// auth records.
class GrantRepository
    extends TomSqlDatasourceRepository<TomResourceGrant, int> {}

/// Process-wide singleton grant repository.
final grantRepository = GrantRepository();

/// The data seam the admin operations read and write through.
///
/// Splitting every admin read/write onto a small interface lets [AdminService]
/// run against the real repositories at boot and a seeded in-memory store under
/// test, with identical logic on both.
abstract class AdminStore {
  /// All user account rows.
  Future<List<UserRecord>> allUsers();

  /// The account row with [id], or `null` when none exists.
  Future<UserRecord?> findUser(int id);

  /// Inserts or updates [record], returning the persisted row (with its id).
  Future<UserRecord> saveUser(UserRecord record);

  /// Deletes the account with [id].
  Future<void> removeUser(int id);

  /// Deletes every role assignment and group membership of the user with
  /// [userId] (`auth_user_roles`, `auth_group_members`). `[000]` declares no
  /// foreign keys, so nothing else removes them when the user goes.
  Future<void> removeUserLinks(int userId);

  /// Deletes every assignment of the role with [roleId] (`auth_user_roles`).
  Future<void> removeRoleAssignments(int roleId);

  /// All role rows.
  Future<List<RoleRecord>> allRoles();

  /// The role row whose [RoleRecord.roleKey] is [key], or `null` when none
  /// exists.
  Future<RoleRecord?> findRoleByKey(String key);

  /// Inserts or updates [record], returning the persisted row.
  Future<RoleRecord> saveRole(RoleRecord record);

  /// Deletes the role whose [RoleRecord.roleKey] is [key]. A no-op when absent.
  Future<void> removeRoleByKey(String key);

  /// All group rows.
  Future<List<GroupRecord>> allGroups();

  /// The group row with [id], or `null` when none exists.
  Future<GroupRecord?> findGroup(int id);

  /// The membership rows of the group with [groupId], in storage order.
  Future<List<GroupMemberRecord>> membersOfGroup(int groupId);

  /// Inserts or updates [record], returning the persisted row.
  Future<GroupRecord> saveGroup(GroupRecord record);

  /// Deletes the group with [id] (membership is cleared separately by the
  /// service via [replaceGroupMembers]).
  Future<void> removeGroup(int id);

  /// Replaces the membership of the group with [groupId] by [members] (deletes
  /// the existing rows, inserts the new ones).
  Future<void> replaceGroupMembers(
    int groupId,
    List<GroupMemberRecord> members,
  );

  /// Records a `(user, role)` assignment. Duplicate assignments are tolerated.
  Future<void> addUserRole(int userId, int roleId);

  /// Records a `(group, user)` membership. Duplicate memberships are tolerated.
  Future<void> addGroupMember(int groupId, int userId);

  /// All grant rows across every role.
  Future<List<TomResourceGrant>> allGrants();

  /// Replaces every grant for [roleName] with [grants] (deletes the role's
  /// existing rows, inserts the new ones).
  Future<void> replaceGrantsForRole(
    String roleName,
    List<TomResourceGrant> grants,
  );
}

/// The query-backed [AdminStore] wired in `bin/auth_server_start.dart`.
///
/// Reads/writes through the process-wide singleton repositories. Requires a live
/// `auth_db` connection and the reflection runtime, so it is exercised
/// end-to-end rather than in the unit tests (which use [InMemoryAdminStore]).
///
/// Every removal `await`s in a block body instead of tail-returning the
/// repository call. [TomRepository.deleteById] completes with an affected-row
/// count, and `Future<void>` does not erase it: an arrow body would forward that
/// `int` to [AdminService] and on to [AdvancedAdminApiService], up a chain whose
/// every static type says there is nothing there. `await` is where the value
/// stops.
class RepositoryAdminStore implements AdminStore {
  /// Creates the repository-backed store (stateless; reads the singletons).
  const RepositoryAdminStore();

  @override
  Future<List<UserRecord>> allUsers() => userRepository.findAll();

  @override
  Future<UserRecord?> findUser(int id) => userRepository.findById(id);

  @override
  Future<UserRecord> saveUser(UserRecord record) => userRepository.save(record);

  @override
  Future<void> removeUser(int id) async {
    await userRepository.deleteById(id);
  }

  @override
  Future<void> removeUserLinks(int userId) async {
    final params = {'userId': userId};
    for (final row in await userRoleRepository.findByQuerySentence(
      'FIND BY user_id = :userId',
      params,
    )) {
      final id = row.id;
      if (id != null) await userRoleRepository.deleteById(id);
    }
    for (final row in await groupMemberRepository.findByQuerySentence(
      'FIND BY user_id = :userId',
      params,
    )) {
      final id = row.id;
      if (id != null) await groupMemberRepository.deleteById(id);
    }
  }

  @override
  Future<void> removeRoleAssignments(int roleId) async {
    for (final row in await userRoleRepository.findByQuerySentence(
      'FIND BY role_id = :roleId',
      {'roleId': roleId},
    )) {
      final id = row.id;
      if (id != null) await userRoleRepository.deleteById(id);
    }
  }

  @override
  Future<List<RoleRecord>> allRoles() => roleRepository.findAll();

  @override
  Future<RoleRecord?> findRoleByKey(String key) async {
    final matches = await roleRepository.findByQuerySentence(
      'FIND BY role_key = :key',
      {'key': key},
    );
    return matches.isEmpty ? null : matches.first;
  }

  @override
  Future<RoleRecord> saveRole(RoleRecord record) => roleRepository.save(record);

  @override
  Future<void> removeRoleByKey(String key) async {
    final role = await findRoleByKey(key);
    final id = role?.id;
    if (id != null) await roleRepository.deleteById(id);
  }

  @override
  Future<List<GroupRecord>> allGroups() => groupRepository.findAll();

  @override
  Future<GroupRecord?> findGroup(int id) => groupRepository.findById(id);

  @override
  Future<List<GroupMemberRecord>> membersOfGroup(int groupId) async {
    final members = await groupMemberRepository.findByQuerySentence(
      'FIND BY group_id = :groupId',
      {'groupId': groupId},
    );
    return members.toList();
  }

  @override
  Future<GroupRecord> saveGroup(GroupRecord record) =>
      groupRepository.save(record);

  @override
  Future<void> removeGroup(int id) async {
    await groupRepository.deleteById(id);
  }

  @override
  Future<void> replaceGroupMembers(
    int groupId,
    List<GroupMemberRecord> members,
  ) async {
    for (final existing in await membersOfGroup(groupId)) {
      final id = existing.id;
      if (id != null) await groupMemberRepository.deleteById(id);
    }
    for (final member in members) {
      await groupMemberRepository.save(member);
    }
  }

  @override
  Future<void> addUserRole(int userId, int roleId) async {
    await userRoleRepository.save(
      UserRoleRecord()
        ..userId = userId
        ..roleId = roleId,
    );
  }

  @override
  Future<void> addGroupMember(int groupId, int userId) async {
    await groupMemberRepository.save(
      GroupMemberRecord()
        ..groupId = groupId
        ..userId = userId,
    );
  }

  @override
  Future<List<TomResourceGrant>> allGrants() => grantRepository.findAll();

  @override
  Future<void> replaceGrantsForRole(
    String roleName,
    List<TomResourceGrant> grants,
  ) async {
    final existing = await grantRepository.findByQuerySentence(
      'FIND BY role_name = :roleName',
      {'roleName': roleName},
    );
    for (final grant in existing) {
      if (grant.id >= 0) await grantRepository.deleteById(grant.id);
    }
    for (final grant in grants) {
      await grantRepository.save(grant);
    }
  }
}

/// A seeded, database-free [AdminStore] for tests (and local scaffolding).
///
/// Holds every row in plain lists and assigns surrogate ids on insert, so a test
/// can exercise the full admin surface — including the grant round-trip — with
/// no connection or reflection.
class InMemoryAdminStore implements AdminStore {
  final List<UserRecord> _users;
  final List<RoleRecord> _roles;
  final List<GroupRecord> _groups;
  final List<GroupMemberRecord> _groupMembers;
  final List<UserRoleRecord> _userRoles;
  final List<TomResourceGrant> _grants;

  int _nextUserId = 1;
  int _nextRoleId = 1;
  int _nextGroupId = 1;
  int _nextMemberId = 1;
  int _nextUserRoleId = 1;

  /// Seeds the store with the given rows (each list defaults to empty). Ids are
  /// taken from the seeded rows where present and the auto-increment counters
  /// advance past them.
  InMemoryAdminStore({
    List<UserRecord>? users,
    List<RoleRecord>? roles,
    List<GroupRecord>? groups,
    List<GroupMemberRecord>? groupMembers,
    List<UserRoleRecord>? userRoles,
    List<TomResourceGrant>? grants,
  }) : _users = [...?users],
       _roles = [...?roles],
       _groups = [...?groups],
       _groupMembers = [...?groupMembers],
       _userRoles = [...?userRoles],
       _grants = [...?grants] {
    _nextUserId = _maxId(_users.map((u) => u.id)) + 1;
    _nextRoleId = _maxId(_roles.map((r) => r.id)) + 1;
    _nextGroupId = _maxId(_groups.map((g) => g.id)) + 1;
    _nextMemberId = _maxId(_groupMembers.map((m) => m.id)) + 1;
    _nextUserRoleId = _maxId(_userRoles.map((a) => a.id)) + 1;
  }

  static int _maxId(Iterable<int?> ids) =>
      ids.fold<int>(0, (max, id) => (id != null && id > max) ? id : max);

  /// The recorded `(user, role)` assignments (test introspection).
  List<UserRoleRecord> get userRoleRows => List.unmodifiable(_userRoles);

  @override
  Future<List<UserRecord>> allUsers() async => List.of(_users);

  @override
  Future<UserRecord?> findUser(int id) async {
    for (final user in _users) {
      if (user.id == id) return user;
    }
    return null;
  }

  @override
  Future<UserRecord> saveUser(UserRecord record) async {
    if (record.id == null) {
      record.id = _nextUserId++;
      _users.add(record);
    } else {
      _replace(_users, record, (u) => u.id == record.id);
    }
    return record;
  }

  @override
  Future<void> removeUser(int id) async =>
      _users.removeWhere((u) => u.id == id);

  @override
  Future<void> removeUserLinks(int userId) async {
    _userRoles.removeWhere((a) => a.userId == userId);
    _groupMembers.removeWhere((m) => m.userId == userId);
  }

  @override
  Future<void> removeRoleAssignments(int roleId) async =>
      _userRoles.removeWhere((a) => a.roleId == roleId);

  @override
  Future<List<RoleRecord>> allRoles() async => List.of(_roles);

  @override
  Future<RoleRecord?> findRoleByKey(String key) async {
    for (final role in _roles) {
      if (role.roleKey == key) return role;
    }
    return null;
  }

  @override
  Future<RoleRecord> saveRole(RoleRecord record) async {
    if (record.id == null) {
      record.id = _nextRoleId++;
      _roles.add(record);
    } else {
      _replace(_roles, record, (r) => r.id == record.id);
    }
    return record;
  }

  @override
  Future<void> removeRoleByKey(String key) async =>
      _roles.removeWhere((r) => r.roleKey == key);

  @override
  Future<List<GroupRecord>> allGroups() async => List.of(_groups);

  @override
  Future<GroupRecord?> findGroup(int id) async {
    for (final group in _groups) {
      if (group.id == id) return group;
    }
    return null;
  }

  @override
  Future<List<GroupMemberRecord>> membersOfGroup(int groupId) async => [
    for (final m in _groupMembers)
      if (m.groupId == groupId) m,
  ];

  @override
  Future<GroupRecord> saveGroup(GroupRecord record) async {
    if (record.id == null) {
      record.id = _nextGroupId++;
      _groups.add(record);
    } else {
      _replace(_groups, record, (g) => g.id == record.id);
    }
    return record;
  }

  @override
  Future<void> removeGroup(int id) async =>
      _groups.removeWhere((g) => g.id == id);

  @override
  Future<void> replaceGroupMembers(
    int groupId,
    List<GroupMemberRecord> members,
  ) async {
    _groupMembers.removeWhere((m) => m.groupId == groupId);
    for (final member in members) {
      member.id ??= _nextMemberId++;
      _groupMembers.add(member);
    }
  }

  @override
  Future<void> addUserRole(int userId, int roleId) async {
    _userRoles.add(
      UserRoleRecord()
        ..id = _nextUserRoleId++
        ..userId = userId
        ..roleId = roleId,
    );
  }

  @override
  Future<void> addGroupMember(int groupId, int userId) async {
    _groupMembers.add(
      GroupMemberRecord()
        ..id = _nextMemberId++
        ..groupId = groupId
        ..userId = userId,
    );
  }

  @override
  Future<List<TomResourceGrant>> allGrants() async => List.of(_grants);

  @override
  Future<void> replaceGrantsForRole(
    String roleName,
    List<TomResourceGrant> grants,
  ) async {
    _grants.removeWhere((g) => g.roleName == roleName);
    _grants.addAll(grants);
  }

  static void _replace<T>(List<T> list, T value, bool Function(T) matches) {
    for (var i = 0; i < list.length; i++) {
      if (matches(list[i])) {
        list[i] = value;
        return;
      }
    }
    list.add(value);
  }
}

/// Pure admin logic over an [AdminStore]: account/role/group CRUD, assignments,
/// and the grant matrix.
///
/// Maps the wire DTOs to/from the `auth_db` records (reusing the
/// `persistence/auth_mapping.dart` conversions and `applyPassword`) and the grant rows
/// to/from the [GrantMatrixDto]. No server/zone/reflection dependency, so every
/// path is unit-testable against a seeded [InMemoryAdminStore].
class AdminService {
  /// The data seam the operations read and write through.
  final AdminStore store;

  /// Builds the service over [store] (a repository-backed store at boot, a
  /// seeded in-memory store under test).
  AdminService(this.store);

  // ----- Users -------------------------------------------------------------

  /// Lists every account as a password-free [UserDto].
  Future<List<UserDto>> listUsers() async => [
    for (final record in await store.allUsers()) userRecordToDto(record),
  ];

  /// Creates an account from [request], hashing the plaintext password into the
  /// server-only credential columns (via `applyPassword`) before persisting.
  Future<UserDto> createUser(CreateUserRequest request) async {
    final record = applyPassword(
      createUserRequestToRecord(request),
      request.password,
    );
    return userRecordToDto(await store.saveUser(record));
  }

  /// Applies the mutable profile/status fields of [user] onto the account with
  /// [id], preserving the stored password. Throws when no such account exists.
  Future<UserDto> updateUser(String id, UserDto user) async {
    final record = await _requireUser(id);
    return userRecordToDto(await store.saveUser(applyUserDto(record, user)));
  }

  /// Deletes the account with [id] together with its role assignments and
  /// group memberships — the schema declares no foreign keys, so a left row
  /// would keep listing the deleted id as a member. The links go first: a
  /// failure in between leaves an account without links, not links to no
  /// account. Throws [MalformedIdException] when [id] is not a database key,
  /// rather than reporting a delete that did not happen.
  Future<void> deleteUser(String id) async {
    final key = persistedId(id, _userPathId);
    await store.removeUserLinks(key);
    await store.removeUser(key);
  }

  /// The account [id] names. A malformed [id] throws [MalformedIdException]
  /// (400 `request.id.malformed`); a well-formed one naming no account is
  /// `admin.user.not_found`. Two answers because they are two mistakes: the
  /// first is a request no row could satisfy, the second names a row that is
  /// not there.
  Future<UserRecord> _requireUser(
    String id, {
    String field = _userPathId,
  }) async {
    final record = await store.findUser(persistedId(id, field));
    if (record == null) {
      throw TomEndpointHandlerException(
        'admin.user.not_found',
        'No user with id $id',
      );
    }
    return record;
  }

  /// The field names a malformed path id is reported under.
  static const _userPathId = 'users/{id}';
  static const _groupPathId = 'groups/{id}';

  // ----- Roles -------------------------------------------------------------

  /// Lists every role as a [RoleDto].
  Future<List<RoleDto>> listRoles() async => [
    for (final record in await store.allRoles()) roleRecordToDto(record),
  ];

  /// Creates a role from [role].
  Future<RoleDto> createRole(RoleDto role) async =>
      roleRecordToDto(await store.saveRole(roleDtoToRecord(role)));

  /// Renames the role with stable [key] to [role]'s name. The key itself is
  /// not editable: it is the role's identity, which the grant matrix
  /// (`tom_resource_grant.role_name`) and the assignments refer to, and the
  /// HTTP adapter looks the role up by the key in the body — so a body with a
  /// changed key names another role (`admin.role.not_found`). The admin
  /// console's form makes the key read-only on edit for the same reason.
  /// Throws when no such role exists.
  Future<RoleDto> updateRole(String key, RoleDto role) async {
    final record = await store.findRoleByKey(key);
    if (record == null) {
      throw TomEndpointHandlerException(
        'admin.role.not_found',
        'No role with key $key',
      );
    }
    record.name = role.name;
    return roleRecordToDto(await store.saveRole(record));
  }

  /// Deletes the role whose stable key is [key] together with its
  /// assignments and its grant rows, which nothing else removes (no foreign
  /// keys). A key naming no role is a no-op.
  Future<void> deleteRole(String key) async {
    final roleId = (await store.findRoleByKey(key))?.id;
    if (roleId == null) return;
    await store.removeRoleAssignments(roleId);
    await store.replaceGrantsForRole(key, const []);
    await store.removeRoleByKey(key);
  }

  // ----- Groups ------------------------------------------------------------

  /// Lists every group with its membership.
  Future<List<GroupDto>> listGroups() async {
    final groups = await store.allGroups();
    return [
      for (final group in groups)
        groupToDto(group, await store.membersOfGroup(group.id ?? -1)),
    ];
  }

  /// Creates a group from [group] and materialises its membership. Throws when
  /// a member id is not a key naming a persisted user. A create always makes a
  /// new group: an id in the body is ignored, as the admin client's in-memory
  /// backend ignores it — saved with it, the create overwrote that group and
  /// replaced its membership.
  Future<GroupDto> createGroup(GroupDto group) async {
    // Checked before the group row is written, because nothing rolls it back:
    // these endpoints declare no transaction, so a membership rejected after
    // `saveGroup` would leave an empty orphan group behind a request the client
    // was told had failed.
    await _requireMembers(group);
    final saved = await store.saveGroup(groupDtoToRecord(group)..id = null);
    final groupId = saved.id!;
    await store.replaceGroupMembers(
      groupId,
      groupMemberRecords(group, groupId: groupId),
    );
    return groupToDto(saved, await store.membersOfGroup(groupId));
  }

  /// Updates the group with [id] (name + membership). Throws when no such group
  /// exists, or when a member id is not a key naming a persisted user.
  Future<GroupDto> updateGroup(String id, GroupDto group) async {
    // Malformed vs absent are answered apart, as in [_requireUser].
    final record = await store.findGroup(persistedId(id, _groupPathId));
    if (record == null) {
      throw TomEndpointHandlerException(
        'admin.group.not_found',
        'No group with id $id',
      );
    }
    // Checked before the rename is saved, for the reason [createGroup] gives:
    // there is no transaction, so a membership rejected further down would
    // leave the rename persisted behind a failed request. Ordered after the
    // lookup so an edit to a group that does not exist is still reported as
    // missing rather than as a bad member id.
    await _requireMembers(group);
    record.name = group.name;
    final saved = await store.saveGroup(record);
    final groupId = saved.id!;
    await store.replaceGroupMembers(
      groupId,
      groupMemberRecords(group, groupId: groupId),
    );
    return groupToDto(saved, await store.membersOfGroup(groupId));
  }

  /// Rejects a group whose membership names a user id that is malformed
  /// ([MalformedIdException], via [checkGroupMembership]) or names no stored
  /// user (`admin.user.not_found`) — before anything is written.
  Future<void> _requireMembers(GroupDto group) async {
    checkGroupMembership(group);
    for (final memberId in group.memberUserIds) {
      await _requireUser(memberId, field: 'GroupDto.memberUserIds');
    }
  }

  /// Deletes the group with [id] together with its membership. Throws
  /// [MalformedIdException] when [id] is not a database key.
  Future<void> deleteGroup(String id) async {
    final key = persistedId(id, _groupPathId);
    await store.replaceGroupMembers(key, const []);
    await store.removeGroup(key);
  }

  // ----- Assignments -------------------------------------------------------

  /// Assigns a role and/or group to the user in [request]. An empty role key /
  /// group id skips that half of the assignment. Everything the request names
  /// is checked before anything is written, so an assignment is never
  /// half-applied nor reported done when it did nothing: a user id or a
  /// non-empty group id that is not a database key throws
  /// [MalformedIdException]; a user, role key or group naming nothing stored
  /// answers `admin.user.not_found` / `admin.role.not_found` /
  /// `admin.group.not_found`.
  Future<void> assign(AssignmentRequest request) async {
    final userId = persistedId(request.userId, 'AssignmentRequest.userId');
    final groupId = request.groupId.isEmpty
        ? null
        : persistedId(request.groupId, 'AssignmentRequest.groupId');
    if (await store.findUser(userId) == null) {
      throw TomEndpointHandlerException(
        'admin.user.not_found',
        'No user with id ${request.userId}',
      );
    }
    int? roleId;
    if (request.roleKey.isNotEmpty) {
      roleId = (await store.findRoleByKey(request.roleKey))?.id;
      if (roleId == null) {
        throw TomEndpointHandlerException(
          'admin.role.not_found',
          'No role with key ${request.roleKey}',
        );
      }
    }
    if (groupId != null && await store.findGroup(groupId) == null) {
      throw TomEndpointHandlerException(
        'admin.group.not_found',
        'No group with id ${request.groupId}',
      );
    }
    if (roleId != null) await store.addUserRole(userId, roleId);
    if (groupId != null) await store.addGroupMember(groupId, userId);
  }

  // ----- Grants ------------------------------------------------------------

  /// Projects every stored grant into the `(roleName, resourceKey) → state`
  /// matrix.
  Future<GrantMatrixDto> getGrants() async {
    final matrix = <String, Map<String, TomAuthState>>{};
    for (final grant in await store.allGrants()) {
      (matrix[grant.roleName] ??= <String, TomAuthState>{})[grant.resourceKey] =
          grant.accessLevel;
    }
    return GrantMatrixDto(matrix);
  }

  /// Replaces the grant matrix: for each role in [matrix], materialises its row
  /// into [TomResourceGrant] rows via [TomGradedAccessControlInformation.toGrants]
  /// and persists them through the store.
  Future<void> putGrants(GrantMatrixDto matrix) async {
    for (final role in matrix.roles) {
      final graded = TomGradedAccessControlInformation(
        grades: matrix.gradeMapFor(role),
      );
      await store.replaceGrantsForRole(role, graded.toGrants(role));
    }
  }
}

/// Maps a [MalformedIdException] raised *inside* an admin method to
/// `400 Bad Request` carrying [malformedIdKey], and returns `null` for anything
/// else.
///
/// The mapping layer (`persistence/auth_mapping.dart`) rejects a display-id
/// that is not a usable database key rather than folding it into `null`, which
/// used to file a duplicate account or drop a group member silently. That throw
/// escapes the service method, and every escaping throw is a 500 by default —
/// so without this translation the fix would only trade a silent bad write for
/// a fault the client is told is the server's.
///
/// It matches the [MalformedIdException] *subtype*, not `FormatException`:
/// loading a malformed resource-bundle asset also raises a `FormatException`
/// and that genuinely is a server fault, so the bare supertype would report it
/// as the caller's mistake.
Response? badRequestOnMalformedId(
  Request request,
  Object error,
  StackTrace stack,
) {
  if (error is! MalformedIdException) return null;
  return Response.badRequest(
    body: jsonEncode({'error': malformedIdKey}),
    headers: {TomHeader.contentType: TomMimeType.json.toHeaderValue()},
  );
}

/// The keys the admin service raises when a well-formed id or key names no
/// row; [notFoundOnMissingSubject] answers them as `404`.
const adminNotFoundKeys = {
  'admin.user.not_found',
  'admin.role.not_found',
  'admin.group.not_found',
};

/// Maps a [TomEndpointHandlerException] carrying one of [adminNotFoundKeys] to
/// `404 Not Found` with `{"error": <key>}`, and returns `null` for anything
/// else.
///
/// The console branches on these keys, but an escaping throw is a 500 with no
/// body the client can read, so without this mapping every one of them reached
/// it as `admin.request.failed`.
Response? notFoundOnMissingSubject(
  Request request,
  Object error,
  StackTrace stack,
) {
  if (error is! TomEndpointHandlerException) return null;
  final key = error.key;
  if (!adminNotFoundKeys.contains(key)) return null;
  return Response.notFound(
    jsonEncode({'error': key}),
    headers: {TomHeader.contentType: TomMimeType.json.toHeaderValue()},
  );
}

/// The per-endpoint [TomErrorHandler] for the `admin` API: a malformed id
/// becomes `400`, an id or key naming nothing `404` with its key, everything
/// else keeps the framework default.
///
/// Declared on [AdvancedAdminApiService]'s `@TomApiImplementation` because the
/// two admin faults surface at *different* layers. The contract-declared access
/// check runs *before* the method, and the framework answers a denial there
/// itself with a bare 404 — no handler in this sample sees it. A throw from
/// *within* a method — here the mapping's id rejection or a `not_found` — is
/// the pipeline's to hand to the endpoint's own handler, which otherwise
/// defaults to [TomDefaultErrorHandler] and answers 500.
class AdminEndpointErrorHandler extends TomErrorHandler {
  /// Const so it can be supplied as the `@TomApiImplementation` annotation's
  /// `errorHandler`.
  const AdminEndpointErrorHandler();

  @override
  Response handleErrorDefault(
    Object error,
    StackTrace stacktrace,
    Request r,
    Object? result,
  ) =>
      badRequestOnMalformedId(r, error, stacktrace) ??
      notFoundOnMissingSubject(r, error, stacktrace) ??
      const TomDefaultErrorHandler().handleErrorDefault(
        error,
        stacktrace,
        r,
        result,
      );
}

/// The `@tomComponent` implementing the registry's `admin` API.
///
/// Bound to the sixteen `adminApi` endpoints (`tomRemoteApis['admin']`); the
/// bean container instantiates it through the no-argument constructor, which
/// wires the production [AdminService] over the repository-backed store. Every
/// endpoint is `admin`-gated by the **contract-declared** policy — the
/// centralized `adminAccess` (`TomRoleAccess(['admin'])`) constant set as each
/// `adminApi` endpoint's `TomApiEndpoint.access` in `advanced_todo_contracts`
/// (G-API-3 / G-API-4). The pipeline extracts that policy on first call and
/// rejects a non-admin caller before the method runs, so these handlers carry
/// **no inline access annotation** (the full form of G-API-3) — the
/// contract is the single source of the gate.
@tomReflector
@tomComponent
@TomApiImplementation(apiId: 'admin', errorHandler: AdminEndpointErrorHandler())
class AdvancedAdminApiService implements AdminApiService {
  /// Production admin logic over the repository-backed store.
  final AdminService _admin = AdminService(const RepositoryAdminStore());

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminListUsers')
  @override
  Future<List<UserDto>> listUsers() => _admin.listUsers();

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminCreateUser')
  @override
  Future<UserDto> createUser(CreateUserRequest request) =>
      _admin.createUser(request);

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminUpdateUser')
  @override
  Future<UserDto> updateUser(UserDto user) => _admin.updateUser(user.id, user);

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminDeleteUser')
  @override
  Future<void> deleteUser(EntityIdRequest request) =>
      _admin.deleteUser(request.id);

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminListRoles')
  @override
  Future<List<RoleDto>> listRoles() => _admin.listRoles();

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminCreateRole')
  @override
  Future<RoleDto> createRole(RoleDto role) => _admin.createRole(role);

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminUpdateRole')
  @override
  Future<RoleDto> updateRole(RoleDto role) => _admin.updateRole(role.key, role);

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminDeleteRole')
  @override
  Future<void> deleteRole(EntityIdRequest request) =>
      _admin.deleteRole(request.id);

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminListGroups')
  @override
  Future<List<GroupDto>> listGroups() => _admin.listGroups();

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminCreateGroup')
  @override
  Future<GroupDto> createGroup(GroupDto group) => _admin.createGroup(group);

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminUpdateGroup')
  @override
  Future<GroupDto> updateGroup(GroupDto group) =>
      _admin.updateGroup(group.id, group);

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminDeleteGroup')
  @override
  Future<void> deleteGroup(EntityIdRequest request) =>
      _admin.deleteGroup(request.id);

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminGetGrants')
  @override
  Future<GrantMatrixDto> getGrants() => _admin.getGrants();

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminPutGrants')
  @override
  Future<void> putGrants(GrantMatrixDto matrix) => _admin.putGrants(matrix);

  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminAssign')
  @override
  Future<void> assign(AssignmentRequest request) => _admin.assign(request);

  // `resources` (`adminResources`, admin-gated `GET /admin/resources`) serves
  // the admin console's full text bundle (the user/role/group editor labels and
  // the grant-matrix screen texts), installed after an admin signs in.
  // Admin-gated because only administrators reach the console.
  @TomApiEndpointImplementation(apiId: 'admin', endpointId: 'adminResources')
  @override
  Future<ResourceBundleDto> resources() async =>
      AuthResourceBundles.adminConsoleBundle();
}
