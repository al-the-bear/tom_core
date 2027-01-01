/// A SCIM store over typed domain objects — users, groups and organizations
/// with fields and indexes, as an application's user tables are — rather than
/// over the JSON documents SCIM sends.
///
/// It implements the query hooks ([TomScimQueryStore]): a query is answered
/// from its indexes where the filter allows, a user's groups from a
/// membership index, and account matching from its e-mail and `externalId`
/// indexes. Every call and every resource it materializes is counted, so a
/// test can show what a query read.
library;

import 'package:tom_core_server/tom_core_server.dart';

const _enterprise = TomScimSchemas.enterpriseUser;

/// An organization a user belongs to — the enterprise extension's
/// `department` names it.
class DomainOrganization {
  DomainOrganization(this.id, this.name);
  final String id;
  final String name;
}

/// A domain user account.
class DomainUser {
  DomainUser(this.id);

  final String id;
  late String userName;
  String? externalId;
  bool frozen = false;
  String? displayName;
  String? givenName;
  String? familyName;
  String? formattedName;
  String? middleName;
  bool hasEmails = false;
  List<Map<String, Object?>> emails = [];
  String? employeeNumber;

  /// The organization the enterprise `department` maps to, when one exists.
  DomainOrganization? organization;

  /// The `department` when no organization matches it.
  String? department;

  /// The attributes the domain has no field for, kept as extension attributes.
  Map<String, Object?> extensions = {};

  /// Other attributes of the enterprise extension.
  Map<String, Object?> enterpriseExtras = {};

  late String origin;
  late DateTime created;
  late DateTime modified;
  int version = 1;
}

/// A domain group with its members.
class DomainGroup {
  DomainGroup(this.id);

  final String id;
  late String displayName;
  String? externalId;
  bool hasMembers = false;
  List<Map<String, Object?>> members = [];
  Map<String, Object?> extensions = {};
  late String origin;
  late DateTime created;
  late DateTime modified;
  int version = 1;
}

/// The counters of a [DomainScimStore].
class DomainStoreCalls {
  int list = 0;
  int read = 0;
  int query = 0;
  int groupsOf = 0;
  int findMatches = 0;

  /// Resources rendered as SCIM resources — what a call read.
  int materialized = 0;

  void reset() {
    list = read = query = groupsOf = findMatches = materialized = 0;
  }
}

/// The SCIM store over [DomainUser]s, [DomainGroup]s and
/// [DomainOrganization]s — see the library documentation.
class DomainScimStore implements TomScimQueryStore {
  DomainScimStore({Iterable<String> organizations = const []}) {
    for (final name in organizations) {
      final org = DomainOrganization('org-${_organizations.length + 1}', name);
      _organizations[name.toLowerCase()] = org;
    }
  }

  final calls = DomainStoreCalls();

  final Map<String, DomainUser> users = {};
  final Map<String, DomainGroup> groups = {};
  final Map<String, DomainOrganization> _organizations = {};

  // Indexes.
  final Map<String, String> _userByName = {};
  final Map<String, String> _userByExternalId = {};
  final Map<String, Set<String>> _usersByEmail = {};
  final Map<String, String> _groupByName = {};
  final Map<String, Set<String>> _groupsOfMember = {};

  int _sequence = 0;

  /// Adds [count] users directly, for a large-store test.
  void seed(int count) {
    for (var i = 1; i <= count; i++) {
      final user = DomainUser('u$i')
        ..userName = 'user$i'
        ..externalId = 'ext-$i'
        ..hasEmails = true
        ..emails = [
          {'value': 'user$i@example.test', 'type': 'work', 'primary': true},
        ]
        ..origin = 'seed'
        ..created = tomNow()
        ..modified = tomNow();
      users[user.id] = user;
      _indexUser(user);
    }
  }

  // ---------------------------------------------------------------------------
  // Mapping
  // ---------------------------------------------------------------------------

  static String? _string(Object? value) => value == null ? null : '$value';

  void _userFrom(DomainUser user, Map<String, Object?> document) {
    final rest = Map<String, Object?>.of(document);
    Object? take(String name) {
      final key = scimKeyOf(rest, name);
      return key == null ? null : rest.remove(key);
    }

    user.userName = '${take('userName')}';
    user.externalId = _string(take('externalId'));
    user.frozen = take('active') == false;
    user.displayName = _string(take('displayName'));
    final name = take('name');
    if (name is Map) {
      final n = name.cast<String, Object?>();
      user.givenName = _string(scimLookup(n, 'givenName'));
      user.familyName = _string(scimLookup(n, 'familyName'));
      user.formattedName = _string(scimLookup(n, 'formatted'));
      user.middleName = _string(scimLookup(n, 'middleName'));
    } else {
      user.givenName = user.familyName = user.formattedName = null;
      user.middleName = null;
    }
    final emails = take('emails');
    user.hasEmails = emails is List;
    user.emails = [
      if (emails is List)
        for (final e in emails)
          if (e is Map) Map<String, Object?>.of(e.cast()),
    ];
    final enterprise = take(_enterprise);
    user.employeeNumber = null;
    user.organization = null;
    user.department = null;
    user.enterpriseExtras = {};
    if (enterprise is Map) {
      final e = Map<String, Object?>.of(enterprise.cast());
      user.employeeNumber = _string(e.remove('employeeNumber'));
      final department = _string(e.remove('department'));
      if (department != null) {
        user.organization = _organizations[department.toLowerCase()];
        if (user.organization == null) user.department = department;
      }
      user.enterpriseExtras = e;
    }
    user.extensions = rest;
  }

  Map<String, Object?> _userDocument(DomainUser user) {
    final enterprise = <String, Object?>{
      'employeeNumber': ?user.employeeNumber,
      'department': ?(user.organization?.name ?? user.department),
      ...user.enterpriseExtras,
    };
    final name = <String, Object?>{
      'formatted': ?user.formattedName,
      'familyName': ?user.familyName,
      'givenName': ?user.givenName,
      'middleName': ?user.middleName,
    };
    return {
      'externalId': ?user.externalId,
      'userName': user.userName,
      'active': !user.frozen,
      'displayName': ?user.displayName,
      if (user.hasEmails)
        'emails': [
          for (final e in user.emails) {...e},
        ],
      if (name.isNotEmpty) 'name': name,
      if (enterprise.isNotEmpty) _enterprise: enterprise,
      ...user.extensions,
    };
  }

  void _groupFrom(DomainGroup group, Map<String, Object?> document) {
    final rest = Map<String, Object?>.of(document);
    Object? take(String name) {
      final key = scimKeyOf(rest, name);
      return key == null ? null : rest.remove(key);
    }

    group.displayName = '${take('displayName')}';
    group.externalId = _string(take('externalId'));
    final members = take('members');
    group.hasMembers = members is List;
    group.members = [
      if (members is List)
        for (final m in members)
          if (m is Map) Map<String, Object?>.of(m.cast()),
    ];
    group.extensions = rest;
  }

  Map<String, Object?> _groupDocument(DomainGroup group) => {
    'displayName': group.displayName,
    'externalId': ?group.externalId,
    if (group.hasMembers)
      'members': [
        for (final m in group.members) {...m},
      ],
    ...group.extensions,
  };

  TomScimResource _userResource(DomainUser user) {
    calls.materialized++;
    return TomScimResource(
      id: user.id,
      type: TomScimResourceType.user,
      document: Map.unmodifiable(_userDocument(user)),
      created: user.created,
      lastModified: user.modified,
      version: user.version,
    );
  }

  TomScimResource _groupResource(DomainGroup group) {
    calls.materialized++;
    return TomScimResource(
      id: group.id,
      type: TomScimResourceType.group,
      document: Map.unmodifiable(_groupDocument(group)),
      created: group.created,
      lastModified: group.modified,
      version: group.version,
    );
  }

  TomScimResource _resource(Object domain) => domain is DomainUser
      ? _userResource(domain)
      : _groupResource(domain as DomainGroup);

  // ---------------------------------------------------------------------------
  // Indexes
  // ---------------------------------------------------------------------------

  static String? _primaryEmail(List<Map<String, Object?>> emails) {
    for (final e in emails) {
      if (e['primary'] == true) return _string(e['value'])?.toLowerCase();
    }
    return emails.isEmpty
        ? null
        : _string(emails.first['value'])?.toLowerCase();
  }

  void _indexUser(DomainUser user) {
    _userByName[user.userName.toLowerCase()] = user.id;
    if (user.externalId != null) _userByExternalId[user.externalId!] = user.id;
    for (final e in user.emails) {
      final value = _string(e['value'])?.toLowerCase();
      if (value != null) (_usersByEmail[value] ??= {}).add(user.id);
    }
  }

  void _unindexUser(DomainUser user) {
    _userByName.remove(user.userName.toLowerCase());
    if (user.externalId != null) _userByExternalId.remove(user.externalId);
    for (final e in user.emails) {
      _usersByEmail[_string(e['value'])?.toLowerCase()]?.remove(user.id);
    }
  }

  void _indexGroup(DomainGroup group) {
    _groupByName[group.displayName.toLowerCase()] = group.id;
    for (final m in group.members) {
      (_groupsOfMember['${m['value']}'] ??= {}).add(group.id);
    }
  }

  void _unindexGroup(DomainGroup group) {
    _groupByName.remove(group.displayName.toLowerCase());
    for (final m in group.members) {
      _groupsOfMember['${m['value']}']?.remove(group.id);
    }
  }

  // ---------------------------------------------------------------------------
  // TomScimStore
  // ---------------------------------------------------------------------------

  @override
  Future<TomScimResource> create(
    TomScimResourceType type,
    Map<String, Object?> document,
  ) async {
    final now = tomNow();
    final origin = TomScimContext.current?.origin ?? 'direct';
    final id = '${++_sequence}';
    if (type == TomScimResourceType.user) {
      final user = DomainUser(id)
        ..origin = origin
        ..created = now
        ..modified = now;
      _userFrom(user, document);
      users[id] = user;
      _indexUser(user);
      return _userResource(user);
    }
    final group = DomainGroup(id)
      ..origin = origin
      ..created = now
      ..modified = now;
    _groupFrom(group, document);
    groups[id] = group;
    _indexGroup(group);
    return _groupResource(group);
  }

  @override
  Future<TomScimResource?> read(TomScimResourceType type, String id) async {
    calls.read++;
    final domain = type == TomScimResourceType.user ? users[id] : groups[id];
    return domain == null ? null : _resource(domain);
  }

  @override
  Future<TomScimResource?> findByName(
    TomScimResourceType type,
    String name,
  ) async {
    final id = type == TomScimResourceType.user
        ? _userByName[name.toLowerCase()]
        : _groupByName[name.toLowerCase()];
    if (id == null) return null;
    final domain = type == TomScimResourceType.user ? users[id] : groups[id];
    return domain == null ? null : _resource(domain);
  }

  @override
  Future<List<TomScimResource>> list(TomScimResourceType type) async {
    calls.list++;
    return [
      for (final domain
          in type == TomScimResourceType.user ? users.values : groups.values)
        _resource(domain),
    ];
  }

  @override
  Future<TomScimResource?> replace(
    TomScimResourceType type,
    String id,
    Map<String, Object?> document,
  ) async {
    if (type == TomScimResourceType.user) {
      final user = users[id];
      if (user == null) return null;
      _unindexUser(user);
      _userFrom(user, document);
      user
        ..modified = tomNow()
        ..version += 1;
      _indexUser(user);
      return _userResource(user);
    }
    final group = groups[id];
    if (group == null) return null;
    _unindexGroup(group);
    _groupFrom(group, document);
    group
      ..modified = tomNow()
      ..version += 1;
    _indexGroup(group);
    return _groupResource(group);
  }

  @override
  Future<bool> delete(TomScimResourceType type, String id) async {
    if (type == TomScimResourceType.user) {
      final user = users.remove(id);
      if (user == null) return false;
      _unindexUser(user);
      return true;
    }
    final group = groups.remove(id);
    if (group == null) return false;
    _unindexGroup(group);
    return true;
  }

  // ---------------------------------------------------------------------------
  // TomScimQueryStore
  // ---------------------------------------------------------------------------

  @override
  Future<List<TomScimResource>> groupsOf(String memberId) async {
    calls.groupsOf++;
    final ids = (_groupsOfMember[memberId] ?? const <String>{}).toList()
      ..sort((a, b) => int.parse(a).compareTo(int.parse(b)));
    return [
      for (final id in ids)
        if (groups[id] != null) _groupResource(groups[id]!),
    ];
  }

  @override
  Future<List<TomScimResource>> findMatches(
    Map<String, Object?> document,
  ) async {
    calls.findMatches++;
    final ids = <String>{};
    final externalId = _string(scimLookup(document, 'externalId'));
    if (externalId != null && _userByExternalId[externalId] != null) {
      ids.add(_userByExternalId[externalId]!);
    }
    final emails = scimLookup(document, 'emails');
    final email = emails is List
        ? _primaryEmail([
            for (final e in emails)
              if (e is Map) e.cast<String, Object?>(),
          ])
        : null;
    if (email != null) ids.addAll(_usersByEmail[email] ?? const {});
    return [
      for (final id in ids)
        if (users[id] != null) _userResource(users[id]!),
    ];
  }

  @override
  Future<TomScimPage> query(
    TomScimResourceType type,
    TomScimQuery query,
  ) async {
    calls.query++;
    final ids = _indexed(type, query.filter);
    final candidates = ids == null
        ? (type == TomScimResourceType.user
                  ? users.keys.toList()
                  : groups.keys.toList())
              .toList()
        : ids.toList();
    candidates.sort((a, b) => _order(a).compareTo(_order(b)));
    final matched = <String>[];
    for (final id in candidates) {
      if (query.filter == null || await _matches(type, id, query.filter!)) {
        matched.add(id);
      }
    }
    final page = matched.skip(query.startIndex - 1).take(query.count);
    return TomScimPage([
      for (final id in page)
        _resource(type == TomScimResourceType.user ? users[id]! : groups[id]!),
    ], totalResults: matched.length);
  }

  static int _order(String id) =>
      int.tryParse(id.startsWith('u') ? id.substring(1) : id) ?? 0;

  /// The ids an index answers [filter] with, or `null` when no index serves
  /// it and every resource is a candidate.
  Set<String>? _indexed(TomScimResourceType type, TomScimFilter? filter) {
    if (filter is TomScimAnd) {
      return _indexed(type, filter.left) ?? _indexed(type, filter.right);
    }
    if (filter is! TomScimComparison ||
        filter.operator != 'eq' ||
        filter.value is! String) {
      return null;
    }
    final value = filter.value! as String;
    final attribute = filter.attribute.toLowerCase();
    if (type == TomScimResourceType.group) {
      if (attribute != 'displayname') return null;
      final id = _groupByName[value.toLowerCase()];
      return {?id};
    }
    switch (attribute) {
      case 'username':
        return {?_userByName[value.toLowerCase()]};
      case 'externalid':
        return {?_userByExternalId[value]};
      case 'emails' || 'emails.value':
        return {...?_usersByEmail[value.toLowerCase()]};
    }
    return null;
  }

  /// Whether domain object [id] matches [filter], evaluated over its fields
  /// rendered as a SCIM representation (not counted as a read: nothing leaves
  /// the store).
  Future<bool> _matches(
    TomScimResourceType type,
    String id,
    TomScimFilter filter,
  ) async {
    final Map<String, Object?> representation;
    if (type == TomScimResourceType.user) {
      representation = {
        'id': id,
        ..._userDocument(users[id]!),
        'groups': [
          for (final g in _groupsOfMember[id] ?? const <String>{})
            {'value': g, 'display': groups[g]?.displayName},
        ],
      };
    } else {
      representation = {'id': id, ..._groupDocument(groups[id]!)};
    }
    return filter.matches(representation);
  }

  /// The organization named [name], or `null`.
  DomainOrganization? organization(String name) =>
      _organizations[name.toLowerCase()];
}
