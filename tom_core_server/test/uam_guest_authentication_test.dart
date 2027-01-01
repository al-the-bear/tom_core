/// The guest login backed by Tom UAM: a guest preset's rights reach the guest
/// token; no preset, or no Tom UAM, gives a guest token without rights; a
/// preset change reaches the next guest login.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';

/// A Tom UAM double: answers [rights] per tenant, or throws [failure].
class _Authority implements TomGuestRightsAuthority {
  final Map<String?, List<TomGuestRight>> rights = {};
  Object? failure;
  final List<(String?, String)> calls = [];

  @override
  Future<List<TomGuestRight>> guestRights(String application) async {
    final tenant = TomTenantContext.currentId;
    calls.add((tenant, application));
    if (failure case final error?) throw error;
    return rights[tenant] ?? const [];
  }
}

TomAuthenticationMessage _guest() => TomAuthenticationMessage()
  ..client = 'web'
  ..userName = 'GUEST'
  ..password = ''
  ..organization = 'acme'
  ..application = 'todo'
  ..process = 'login'
  ..clientLanguage = 'en'
  ..clientCountry = 'US'
  ..clientTimezone = 'UTC';

/// Signs a guest in and answers the principal its tokens carry.
Future<TomPrincipal> _signInGuest() async {
  final result = await TomAuthenticationServer().authenticateGuest(_guest());
  expect(result.error, isEmpty);
  return TomBearerAuthentication.convertTokenPayloadToPrincipal(
    TomClientJwtToken(result.authenticationToken, decrypt: false),
    TomClientJwtToken(result.authorizationToken),
  );
}

TomAuthState _state(TomPrincipal principal, String key) =>
    TomResourceKeyProtection.resourceStateFor(principal, key);

const _preset = [
  TomGuestRight('todo.list.*', 'full'),
  TomGuestRight('todo.archive', 'read'),
];

void main() {
  setUpAll(installTestJwtConfiguration);

  late _Authority authority;
  late TomUamGuestAuthenticationService service;
  late TomAuthenticationService savedGuestService;
  late bool savedProtection;

  setUp(() async {
    await TomCacheEpochs.reset();
    authority = _Authority();
    service = TomUamGuestAuthenticationService(authority);
    savedGuestService =
        TomAuthenticationServer.globalSettingGuestAuthenticationService;
    TomAuthenticationServer.globalSettingGuestAuthenticationService = service;
    savedProtection = TomResourceKeyProtection.globalSettingProtectionDefault;
    TomResourceKeyProtection.globalSettingProtectionDefault = true;
  });

  tearDown(() {
    TomAuthenticationServer.globalSettingGuestAuthenticationService =
        savedGuestService;
    TomResourceKeyProtection.globalSettingProtectionDefault = savedProtection;
  });

  group('the guest token', () {
    test("UG-01: carries the guest preset's rights and nothing else", () async {
      authority.rights[null] = _preset;

      final guest = await _signInGuest();

      expect(guest.username, TomUser.guestUsername);
      expect(guest.authenticated, isFalse);
      expect(guest.aci.roles, [TomUamGuestAuthenticationService.guestRole]);
      expect(guest.aci.resourceKeys, ['todo.list.*']);
      expect(guest.aci.resourceRoles, {'todo.archive': 'read'});
      expect(_state(guest, 'todo.list.open'), TomAuthState.full);
      expect(_state(guest, 'todo.archive'), TomAuthState.read);
      expect(_state(guest, 'todo.admin'), TomAuthState.none);
      expect(authority.calls, [(null, 'todo')]);
    });

    test('UG-02: without a guest preset holds no right', () async {
      final guest = await _signInGuest();

      expect(guest.username, TomUser.guestUsername);
      expect(guest.aci.roles, isEmpty);
      expect(guest.aci.resourceKeys, isEmpty);
      expect(guest.aci.resourceRoles, isEmpty);
      expect(_state(guest, 'todo.list.open'), TomAuthState.none);
    });

    test('UG-03: without Tom UAM holds no right, and the next login asks '
        'again', () async {
      authority.rights[null] = _preset;
      authority.failure = TomGuestRightsException(
        'authentication.guest_rights.unreachable',
        'down',
      );

      final guest = await _signInGuest();
      expect(guest.aci.resourceKeys, isEmpty);
      expect(guest.aci.resourceRoles, isEmpty);
      expect(_state(guest, 'todo.list.open'), TomAuthState.none);

      authority.failure = null;
      final later = await _signInGuest();
      expect(_state(later, 'todo.list.open'), TomAuthState.full);
      expect(authority.calls, hasLength(2));
    });

    test('UG-04: a level that is no access level is left out', () async {
      authority.rights[null] = const [
        TomGuestRight('todo.list', 'owner'),
        TomGuestRight('todo.help', 'none'),
        TomGuestRight('todo.menu', 'disabled'),
      ];

      final guest = await _signInGuest();

      expect(guest.aci.resourceKeys, isEmpty);
      expect(guest.aci.resourceRoles, {'todo.menu': 'disabled'});
      expect(_state(guest, 'todo.list'), TomAuthState.none);
      expect(_state(guest, 'todo.menu'), TomAuthState.disabled);
    });
  });

  group('a preset change', () {
    test(
      'UG-05: the answer is cached until the rights epoch is raised',
      () async {
        authority.rights[null] = _preset;
        await _signInGuest();
        await _signInGuest();
        expect(authority.calls, hasLength(1));

        authority.rights[null] = const [TomGuestRight('todo.*', 'read')];
        await TomCacheEpochs.installed.raise(
          TomUamGuestAuthenticationService.rightsEpochNamespace,
          'default',
        );

        final guest = await _signInGuest();
        expect(authority.calls, hasLength(2));
        expect(guest.aci.resourceKeys, isEmpty);
        expect(guest.aci.resourceRoles, {'todo.*': 'read'});
      },
    );

    test('UG-06: invalidate drops the cached answer', () async {
      authority.rights[null] = _preset;
      await _signInGuest();

      authority.rights[null] = const [];
      service.invalidate(tenant: 'default', application: 'todo');

      final guest = await _signInGuest();
      expect(authority.calls, hasLength(2));
      expect(_state(guest, 'todo.list.open'), TomAuthState.none);
    });

    test('UG-07: an answer older than maximumAge is asked again', () async {
      TomAuthenticationServer.globalSettingGuestAuthenticationService =
          TomUamGuestAuthenticationService(
            authority,
            maximumAge: Duration.zero,
          );
      await _signInGuest();
      await _signInGuest();
      expect(authority.calls, hasLength(2));
    });

    test("UG-08: is each tenant's own", () async {
      authority.rights['north'] = _preset;
      authority.rights['south'] = const [TomGuestRight('todo.*', 'read')];

      Future<List<TomGuestRight>> rightsIn(String tenant) =>
          TomTenantContext.run(tenant, () => service.rightsOf('todo'));

      expect(await rightsIn('north'), _preset);
      expect(await rightsIn('south'), const [TomGuestRight('todo.*', 'read')]);

      authority.rights['north'] = const [];
      await TomCacheEpochs.installed.raise(
        TomUamGuestAuthenticationService.rightsEpochNamespace,
        'north',
      );
      expect(await rightsIn('north'), isEmpty);
      expect(await rightsIn('south'), hasLength(1));
      expect(authority.calls, hasLength(3));

      service.invalidate(tenant: 'south');
      await rightsIn('south');
      expect(authority.calls, hasLength(4));
    });
  });

  group('TomHttpGuestRightsAuthority', () {
    final connection = TomGuestRightsConnection(
      baseUri: _base,
      tokenUri: _tokenUri,
      clientId: 'todo-server',
      clientSecret: 's3cret',
      applicationId: '7d6c2b2e-0000-4000-8000-000000000001',
    );

    test(
      'UG-09: asks effectiveRights for the guest as the service account',
      () async {
        final requests = <http.Request>[];
        final authority = TomHttpGuestRightsAuthority.single(
          connection,
          client: MockClient((request) async {
            requests.add(request);
            if (request.url == _tokenUri) return _token('t1');
            return _envelope({
              'ok': true,
              'value': {
                'rights': [
                  {'resourceKeyPattern': 'todo.list.*', 'accessLevel': 'full'},
                  {'resourceKeyPattern': 'todo.archive', 'accessLevel': 'read'},
                  {'unexpected': true},
                ],
              },
            });
          }),
        );

        expect(await authority.guestRights('todo'), _preset);
        final call = requests.last;
        expect(
          call.url.toString(),
          'https://uam.example.test/t/acme/api/v1/effectiveRights',
        );
        expect(call.headers['authorization'], 'Bearer t1');
        expect(jsonDecode(call.body), {
          'guest': true,
          'applicationId': connection.applicationId,
        });
      },
    );

    test('UG-10: asks for a new token once after a 401', () async {
      var tokens = 0;
      var calls = 0;
      final authority = TomHttpGuestRightsAuthority.single(
        connection,
        client: MockClient((request) async {
          if (request.url == _tokenUri) return _token('t${++tokens}');
          calls++;
          if (request.headers['authorization'] == 'Bearer t1') {
            return http.Response('', 401);
          }
          return _envelope({
            'ok': true,
            'value': {'rights': <Object?>[]},
          });
        }),
      );

      expect(await authority.guestRights('todo'), isEmpty);
      expect(tokens, 2);
      expect(calls, 2);
    });

    Future<void> expectRefusal(
      TomHttpGuestRightsAuthority authority,
      String key,
    ) => expectLater(
      authority.guestRights('todo'),
      throwsA(isA<TomGuestRightsException>().having((e) => e.key, 'key', key)),
    );

    TomHttpGuestRightsAuthority answering(http.Response answer) =>
        TomHttpGuestRightsAuthority.single(
          connection,
          client: MockClient(
            (request) async => request.url == _tokenUri ? _token('t') : answer,
          ),
        );

    test('UG-11: the error arm is a refusal', () async {
      await expectRefusal(
        answering(
          _envelope({
            'ok': false,
            'error': {'code': 'UAM-429-RATE-LIMITED'},
          }),
        ),
        'authentication.guest_rights.refused',
      );
    });

    test(
      'UG-12: a failed status, no JSON or no rights is unreachable',
      () async {
        for (final answer in [
          http.Response('', 503),
          http.Response('<html>', 200),
          _envelope({'ok': true, 'value': <String, Object?>{}}),
        ]) {
          await expectRefusal(
            answering(answer),
            'authentication.guest_rights.unreachable',
          );
        }
        final down = TomHttpGuestRightsAuthority.single(
          connection,
          client: MockClient((request) async {
            if (request.url == _tokenUri) return _token('t');
            throw http.ClientException('connection refused');
          }),
        );
        await expectRefusal(down, 'authentication.guest_rights.unreachable');
      },
    );

    test('UG-13: a tenant without a connection is refused', () async {
      final authority = TomHttpGuestRightsAuthority(
        connectionFor: (tenant, application) =>
            tenant == 'north' ? connection : null,
      );
      await TomTenantContext.run(
        'south',
        () => expectRefusal(
          authority,
          'authentication.guest_rights.no_connection',
        ),
      );
    });

    test(
      'UG-14: behind the service, an unreachable Tom UAM gives no rights',
      () async {
        final guests = TomUamGuestAuthenticationService(
          answering(http.Response('', 503)),
        );
        expect(await guests.rightsOf('todo'), isEmpty);
      },
    );
  });
}

final _base = Uri.parse('https://uam.example.test/t/acme');
final _tokenUri = Uri.parse('https://uam.example.test/t/acme/oauth/token');

http.Response _token(String token) => http.Response(
  jsonEncode({
    'access_token': token,
    'token_type': 'Bearer',
    'expires_in': 3600,
  }),
  200,
  headers: {'content-type': 'application/json'},
);

http.Response _envelope(Map<String, Object?> body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);
