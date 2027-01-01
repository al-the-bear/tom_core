/// The SCIM server's hooks for a domain user store: query pushdown over a
/// large store, account matching, freezing on DELETE, origin and
/// organizations, the authenticator chain (a static secret and a service
/// account's OAuth token), `If-Match`, and the audit hook with its actor.
///
/// The interoperability suite itself (the requests Entra ID and Okta send)
/// runs over the same domain store in `scim_test.dart`.
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';
import 'fixtures/reflection_fixture.dart' show registerFixtureAccessApi;
import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/scim_domain_store.dart';

const _secret = 'scim-secret-for-tests';
const _role = 'uam.provisioning';
const _enterprise = TomScimSchemas.enterpriseUser;
const _base = 'https://app.example.test/scim/v2';

typedef _Answer = ({
  int status,
  Map<String, Object?> body,
  Map<String, String> headers,
});

Map<String, Object?> _user(
  String userName, {
  String? externalId,
  String? email,
  String? department,
}) => {
  'schemas': [TomScimSchemas.user, _enterprise],
  'externalId': externalId ?? 'ext-$userName',
  'userName': userName,
  'active': true,
  'emails': [
    {
      'primary': true,
      'type': 'work',
      'value': email ?? '$userName@example.test',
    },
  ],
  _enterprise: {'employeeNumber': '7', 'department': ?department},
};

/// A service account's access token, as the client-credentials grant issues
/// it: public claims and the encrypted part carrying its roles.
String _serviceAccountToken(String username, List<String> roles) =>
    TomServerJwtToken(
      {'userId': username, 'username': username},
      encryptedData: {'roles': roles},
    ).getJWT(TomJwtSigning.current.issuer);

void main() {
  setUpAll(installTestJwtConfiguration);
  setUpAll(() {
    initializeReflection();
    registerFixtureAccessApi();
  });

  group('query pushdown over 100,000 users', () {
    late DomainScimStore store;
    late TomScimService service;

    setUpAll(() {
      store = DomainScimStore()..seed(100000);
      service = TomScimService(store, revoke: (_) async {});
    });

    setUp(() => store.calls.reset());

    test('SDH-01: an indexed filter reads only what it answers', () async {
      final page = await service.list(
        TomScimResourceType.user,
        _base,
        filter: 'externalId eq "ext-73021"',
      );
      expect(page['totalResults'], 1);
      expect(
        ((page['Resources']! as List).single as Map)['userName'],
        'user73021',
      );
      expect(store.calls.list, 0, reason: 'no resource type was listed');
      expect(store.calls.query, 1);
      expect(store.calls.materialized, 1);
      expect(store.calls.groupsOf, 1, reason: "the user's groups, looked up");
    });

    test(
      'SDH-02: a compound filter and an e-mail filter use the index too',
      () async {
        final both = await service.list(
          TomScimResourceType.user,
          _base,
          filter: 'userName eq "USER5" and active eq true',
        );
        expect(both['totalResults'], 1);
        final email = await service.list(
          TomScimResourceType.user,
          _base,
          filter: 'emails.value eq "user99999@example.test"',
        );
        expect(email['totalResults'], 1);
        expect(store.calls.list, 0);
        expect(store.calls.materialized, 2);
      },
    );

    test(
      'SDH-03: an unfiltered page materializes the page, not the store',
      () async {
        final page = await service.list(
          TomScimResourceType.user,
          _base,
          startIndex: 50001,
          count: 20,
        );
        expect(page['totalResults'], 100000);
        expect(page['itemsPerPage'], 20);
        expect(
          ((page['Resources']! as List).first as Map)['userName'],
          'user50001',
        );
        expect(store.calls.list, 0);
        expect(store.calls.materialized, 20);
      },
    );
  });

  group('mapping onto domain accounts', () {
    late DomainScimStore store;
    late List<TomScimAuditEvent> events;

    TomScimService serviceWith({
      TomScimUserDeletion deletion = TomScimUserDeletion.delete,
      bool match = false,
    }) => TomScimService(
      store,
      revoke: (_) async {},
      userDeletion: deletion,
      matchExisting: match,
      audit: (event) async => events.add(event),
    );

    setUp(() {
      store = DomainScimStore(organizations: const ['Engineering']);
      events = [];
    });

    test('SDH-10: a SCIM user gets origin scim and its organization', () async {
      final service = serviceWith();
      final created = await service.create(
        TomScimResourceType.user,
        _user('alice', department: 'engineering'),
        _base,
      );
      final user = store.users[created['id']]!;
      expect(user.origin, 'scim');
      expect(user.organization, same(store.organization('Engineering')));
      expect((created[_enterprise]! as Map)['department'], 'Engineering');
      // A department without an organization is kept as it came.
      final bob = await service.create(
        TomScimResourceType.user,
        _user('bob', department: 'Night shift'),
        _base,
      );
      expect(store.users[bob['id']]!.organization, isNull);
      expect((bob[_enterprise]! as Map)['department'], 'Night shift');
    });

    test(
      'SDH-11: DELETE freezes the account when the service says so',
      () async {
        final revoked = <String>[];
        final service = TomScimService(
          store,
          revoke: (name) async => revoked.add(name),
          userDeletion: TomScimUserDeletion.freeze,
          audit: (event) async => events.add(event),
        );
        final created = await service.create(
          TomScimResourceType.user,
          _user('alice'),
          _base,
        );
        final id = created['id']! as String;
        await service.delete(TomScimResourceType.user, id);
        expect(store.users[id]!.frozen, isTrue, reason: 'kept, frozen');
        expect(revoked, ['alice']);
        expect(events.last.operation, 'freeze');
        final read = await service.get(TomScimResourceType.user, id, _base);
        expect(read['active'], isFalse);
      },
    );

    test('SDH-12: an existing account is matched by e-mail or externalId, '
        'not duplicated', () async {
      final service = serviceWith(match: true);
      final first = await service.create(
        TomScimResourceType.user,
        _user('alice', externalId: 'hr-1', email: 'alice@corp.test'),
        _base,
      );
      // The same person, by e-mail, under a new userName.
      final byEmail = await service.create(
        TomScimResourceType.user,
        _user('alice.s', externalId: 'hr-1b', email: 'ALICE@corp.test'),
        _base,
      );
      expect(byEmail['id'], first['id']);
      expect(byEmail['userName'], 'alice.s');
      // By externalId.
      final byExternalId = await service.create(
        TomScimResourceType.user,
        _user('alice.t', externalId: 'hr-1b', email: 'other@corp.test'),
        _base,
      );
      expect(byExternalId['id'], first['id']);
      expect(store.users, hasLength(1));
      expect(events.map((e) => e.operation), ['create', 'link', 'link']);
    });

    test('SDH-13: two candidate accounts hold the match: 409 uniqueness, '
        'nothing created', () async {
      final service = serviceWith(match: true);
      await service.create(
        TomScimResourceType.user,
        _user('a', externalId: 'x-1', email: 'a@corp.test'),
        _base,
      );
      await service.create(
        TomScimResourceType.user,
        _user('b', externalId: 'x-2', email: 'b@corp.test'),
        _base,
      );
      await expectLater(
        service.create(
          TomScimResourceType.user,
          _user('c', externalId: 'x-1', email: 'b@corp.test'),
          _base,
        ),
        throwsA(
          isA<TomScimException>()
              .having((e) => e.key, 'key', 'scim.match_ambiguous')
              .having((e) => e.status, 'status', 409)
              .having((e) => e.scimType, 'scimType', 'uniqueness'),
        ),
      );
      expect(store.users, hasLength(2));
    });

    test(
      'SDH-14: without matching a duplicate name is still a conflict',
      () async {
        final service = serviceWith();
        await service.create(TomScimResourceType.user, _user('alice'), _base);
        await expectLater(
          service.create(TomScimResourceType.user, _user('ALICE'), _base),
          throwsA(
            isA<TomScimException>().having(
              (e) => e.scimType,
              'scimType',
              'uniqueness',
            ),
          ),
        );
      },
    );

    test('SDH-15: deleting a user takes it out of its groups through the '
        'membership index', () async {
      final service = serviceWith();
      final alice = await service.create(
        TomScimResourceType.user,
        _user('alice'),
        _base,
      );
      final group = await service.create(TomScimResourceType.group, {
        'displayName': 'Admins',
        'members': [
          {'value': alice['id']},
        ],
      }, _base);
      store.calls.reset();
      await service.delete(TomScimResourceType.user, alice['id']! as String);
      expect(store.calls.list, 0);
      expect(store.groups[group['id']]!.members, isEmpty);
    });
  });

  group('over HTTP', () {
    late Router router;
    late DomainScimStore store;
    late TomMemoryAuditSink sink;

    setUp(() {
      store = DomainScimStore();
      sink = TomMemoryAuditSink();
      TomAuditTrail.install(sink);
      TomBean.resetBeanContext();
      TomBean.withType<TomScimServer>(const TomScimServer());
      TomScimProvisioning.install(
        TomScimProvisioning(
          service: TomScimService(store, revoke: (_) async {}),
          bearerTokens: const [_secret],
          authenticators: [TomScimServiceAccountAuthenticator.withRole(_role)],
        ),
      );
      router = TomEndpointRouting().initializeRouter();
    });

    tearDown(() {
      TomScimProvisioning.reset();
      TomBean.resetBeanContext();
      TomAuditTrail.uninstall();
    });

    Future<_Answer> call(
      String method,
      String path, {
      Object? body,
      String token = _secret,
      String? ifMatch,
    }) async {
      final response = await router.call(
        Request(
          method,
          Uri.parse('http://localhost/scim/v2$path'),
          body: body == null ? null : jsonEncode(body),
          headers: {
            'content-type': 'application/scim+json',
            'authorization': 'Bearer $token',
            'if-match': ?ifMatch,
          },
          context: {TomRequestLogInfo.contextName: TomRequestLogInfo()},
        ),
      );
      final text = await response.readAsString();
      return (
        status: response.statusCode,
        body: text.isEmpty
            ? const <String, Object?>{}
            : (jsonDecode(text) as Map).cast<String, Object?>(),
        headers: response.headers,
      );
    }

    test('SDH-20: a service account\'s token is accepted, and the static '
        'secret still works', () async {
      final token = _serviceAccountToken('svc-hr', const [_role]);
      final created = await call(
        'POST',
        '/Users',
        body: _user('alice'),
        token: token,
      );
      expect(created.status, 201);
      expect((await call('GET', '/Users')).status, 200, reason: 'the secret');
      expect(
        (await call('GET', '/Users', token: token)).body['totalResults'],
        1,
      );
    });

    test('SDH-21: a service account without the right is refused 403, a '
        'foreign token 401', () async {
      final weak = _serviceAccountToken('svc-other', const ['reader']);
      final refused = await call('GET', '/Users', token: weak);
      expect(refused.status, 403);
      expect(refused.body['detail'], contains('svc-other'));
      final forged = await call('GET', '/Users', token: 'a.b.c');
      expect(forged.status, 401);
      expect((await call('GET', '/Users', token: 'guess')).status, 401);
    });

    test('SDH-22: audit records carry the actor', () async {
      final token = _serviceAccountToken('svc-hr', const [_role]);
      final created = await call(
        'POST',
        '/Users',
        body: _user('alice'),
        token: token,
      );
      await call('DELETE', '/Users/${created.body['id']}');
      final scim = [
        for (final r in sink.records)
          if (r.target == 'scim.User') r,
      ];
      expect(scim, hasLength(2));
      expect(scim[0].action, TomAuditAction.create);
      expect(scim[0].actor.username, 'svc-hr');
      expect(scim[0].actor.authenticated, isTrue);
      expect(scim[0].targetKey, created.body['id']);
      expect(scim[1].action, TomAuditAction.delete);
      expect(scim[1].actor.username, 'scim');
    });

    test('SDH-23: a stale If-Match answers 412 and changes nothing; the '
        'current one, or *, is applied', () async {
      final created = await call('POST', '/Users', body: _user('alice'));
      final id = created.body['id'];
      expect(created.headers['etag'], 'W/"1"');
      final read = await call('GET', '/Users/$id');
      expect(read.headers['etag'], 'W/"1"');

      final patch = {
        'Operations': [
          {'op': 'replace', 'path': 'displayName', 'value': 'A'},
        ],
      };
      final applied = await call(
        'PATCH',
        '/Users/$id',
        body: patch,
        ifMatch: 'W/"1"',
      );
      expect(applied.status, 200);
      expect(applied.headers['etag'], 'W/"2"');

      final stale = await call(
        'PATCH',
        '/Users/$id',
        body: patch,
        ifMatch: 'W/"1"',
      );
      expect(stale.status, 412);
      expect(stale.body['schemas'], [TomScimSchemas.error]);
      expect(store.users[id]!.version, 2, reason: 'nothing changed');

      final put = await call(
        'PUT',
        '/Users/$id',
        body: _user('alice'),
        ifMatch: '"1"',
      );
      expect(put.status, 412);
      expect(
        (await call('DELETE', '/Users/$id', ifMatch: 'W/"1"')).status,
        412,
      );
      expect(
        (await call(
          'PUT',
          '/Users/$id',
          body: _user('alice'),
          ifMatch: '*',
        )).status,
        200,
      );
      expect(
        (await call('DELETE', '/Users/$id', ifMatch: 'W/"3"')).status,
        204,
      );
    });

    test(
      'SDH-24: the configuration announces ETags and both credentials',
      () async {
        final config = await call('GET', '/ServiceProviderConfig');
        expect((config.body['etag']! as Map)['supported'], isTrue);
        final scheme =
            (config.body['authenticationSchemes']! as List).single as Map;
        expect(scheme['description'], contains('service account'));
      },
    );
  });

  test('SDH-31: the refusals carry their keys', () async {
    final service = TomScimService(DomainScimStore(), revoke: (_) async {});
    final created = await service.create(TomScimResourceType.user, {
      'userName': 'alice',
    }, _base);
    await expectLater(
      service.replace(
        TomScimResourceType.user,
        created['id']! as String,
        {'userName': 'alice'},
        _base,
        ifMatch: 'W/"7"',
      ),
      throwsA(
        isA<TomScimException>()
            .having((e) => e.key, 'key', 'scim.precondition_failed')
            .having((e) => e.status, 'status', 412),
      ),
    );
    final authenticator = TomScimServiceAccountAuthenticator.withRole(_role);
    await expectLater(
      authenticator.authenticate(
        'Bearer ${_serviceAccountToken('svc-x', const ['reader'])}',
      ),
      throwsA(
        isA<TomScimException>()
            .having((e) => e.key, 'key', 'scim.forbidden')
            .having((e) => e.status, 'status', 403),
      ),
    );
  });

  test(
    'SDH-30: an authenticator alone enables provisioning; nobody admitted refuses',
    () {
      final provisioning = TomScimProvisioning(
        service: TomScimService(DomainScimStore()),
        authenticators: [TomScimServiceAccountAuthenticator.withRole(_role)],
      );
      expect(provisioning.authenticators, hasLength(1));
      expect(
        () => TomScimProvisioning(service: TomScimService(DomainScimStore())),
        throwsA(
          isA<TomScimException>().having(
            (e) => e.key,
            'key',
            'scim.not_enabled',
          ),
        ),
      );
    },
  );
}
