/// [TomHttpItemAuthority] and the client-credentials grant against a recorded
/// transport playing the authority and its token endpoint: per tenant the
/// authority's address and the application's own token, the user's acts with
/// the token the caller passes, and the result envelope's error arm mapped by
/// its code — `UAM-409-CONFLICT` on the change feed the feed-expired
/// exception, `UAM-403-ACCESS-DENIED` a refusal, `UAM-404-NOT-FOUND` not
/// found, `UAM-429-RATE-LIMITED` waited out within the bound.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

const _authorization = {
  'id': 'a1',
  'item': 'document:d1',
  'subjectKind': 'group',
  'subjectId': 'g1',
  'level': 'edit',
};

Map<String, Object?> _ok(Map<String, Object?> value) => {
  'ok': true,
  'value': value,
};

Map<String, Object?> _error(String code, {Object? retryAfter}) => {
  'ok': false,
  'error': {
    'code': code,
    'messageKey': 'uam.refused',
    'retryAfter': ?retryAfter,
  },
};

TomItemAuthorityConnection _connection(String host) =>
    TomItemAuthorityConnection(
      baseUri: Uri.parse('https://$host'),
      tokenUri: Uri.parse('https://login.$host/token'),
      clientId: 'app-$host',
      clientSecret: 's3cret',
      scope: 'items',
    );

void main() {
  late TomRecordingHttpClient transport;
  late List<Object?> answers;
  late int tokensIssued;
  late List<Duration> waited;

  setUp(() {
    answers = [];
    tokensIssued = 0;
    waited = [];
    transport = TomRecordingHttpClient((request) async {
      if (request.url.path == '/token') {
        tokensIssued++;
        return tomJsonResponse(
          request,
          jsonEncode({
            'access_token': 'app-${request.url.host}-$tokensIssued',
            'expires_in': 3600,
          }),
        );
      }
      final answer = answers.removeAt(0);
      if (answer is int)
        return tomJsonResponse(request, '{}', statusCode: answer);
      return tomJsonResponse(request, jsonEncode(answer));
    });
  });

  TomHttpItemAuthority authority() => TomHttpItemAuthority(
    connectionFor: (tenant) => switch (tenant) {
      'acme' => _connection('uam.acme.test'),
      'globex' => _connection('uam.globex.test'),
      _ => null,
    },
    client: transport,
    delay: (wait) async => waited.add(wait),
  );

  List<http.Request> calls() => [
    for (final request in transport.requests)
      if (request.url.path != '/token') request as http.Request,
  ];

  group('the client-credentials grant', () {
    test('HA-1: posts grant_type client_credentials with HTTP Basic and '
        'caches the token until shortly before it expires', () async {
      final clock = TomTestClock(DateTime.utc(2030)).install();
      final grant = TomClientCredentialsGrant(
        tokenUri: Uri.parse('https://login.example.com/token'),
        clientId: 'app',
        clientSecret: 's3cret',
        scope: 'items',
        client: transport,
      );
      expect(await grant.token(), 'app-login.example.com-1');
      final request = transport.lastRequest! as http.Request;
      expect(request.bodyFields, {
        'grant_type': 'client_credentials',
        'scope': 'items',
      });
      expect(
        request.headers['authorization'],
        'Basic ${base64Encode(utf8.encode('app:s3cret'))}',
      );
      expect(await grant.token(), 'app-login.example.com-1');
      clock.advance(const Duration(minutes: 58, seconds: 59));
      expect(await grant.token(), 'app-login.example.com-1');
      clock.advance(const Duration(seconds: 2));
      expect(await grant.token(), 'app-login.example.com-2');
      grant.invalidate();
      expect(await grant.token(), 'app-login.example.com-3');
    });

    test('HA-2: a refused grant is an OAuth exception', () async {
      final grant = TomClientCredentialsGrant(
        tokenUri: Uri.parse('https://login.example.com/refuse'),
        clientId: 'app',
        clientSecret: 'wrong',
        client: TomRecordingHttpClient(
          (request) async => tomJsonResponse(
            request,
            '{"error":"invalid_client"}',
            statusCode: 401,
          ),
        ),
      );
      await expectLater(
        grant.token(),
        throwsA(
          isA<TomOAuthException>().having(
            (e) => e.key,
            'key',
            'authentication.client_credentials.failed',
          ),
        ),
      );
    });
  });

  group('per tenant', () {
    test('HA-3: each tenant\'s calls go to its authority with its own '
        'application token; a tenant without one is refused', () async {
      final items = authority();
      answers.addAll([
        _ok({
          'levels': ['edit'],
        }),
        _ok({
          'levels': [null],
        }),
        _ok({
          'levels': ['view'],
        }),
      ]);
      expect(
        await TomTenantContext.run(
          'acme',
          () => items.checkItemPermission('u1', ['document:d1']),
        ),
        ['edit'],
      );
      expect(
        await TomTenantContext.run(
          'globex',
          () => items.checkItemPermission('u1', ['document:d1']),
        ),
        [null],
      );
      await TomTenantContext.run(
        'acme',
        () => items.checkItemPermission('u1', ['document:d1']),
      );
      final sent = calls();
      expect(sent.map((r) => r.url.host), [
        'uam.acme.test',
        'uam.globex.test',
        'uam.acme.test',
      ]);
      expect(sent.map((r) => r.headers['authorization']), [
        'Bearer app-login.uam.acme.test-1',
        'Bearer app-login.uam.globex.test-2',
        'Bearer app-login.uam.acme.test-1',
      ]);
      expect(tokensIssued, 2, reason: 'one grant per tenant, cached');
      await expectLater(
        TomTenantContext.run(
          'initech',
          () => items.checkItemPermission('u1', ['document:d1']),
        ),
        throwsA(
          isA<TomHttpItemAuthorityException>().having(
            (e) => e.key,
            'key',
            'item_authorization.http.no_connection',
          ),
        ),
      );
    });

    test(
      'HA-4: a 401 for the application token asks the grant again once',
      () async {
        final items = authority();
        answers.addAll([401, _ok({})]);
        await TomTenantContext.run(
          'acme',
          () => items.removeItem('document:d1'),
        );
        expect(tokensIssued, 2);
        expect(
          calls().last.headers['authorization'],
          'Bearer app-login.uam.acme.test-2',
        );
      },
    );
  });

  test('HA-5: registration, the accessible-item page and the change feed '
      'with the application token', () async {
    final items = authority();
    answers.addAll([
      _ok({}),
      _ok({
        'items': ['d1', 'd2'],
        'nextPage': 'p2',
      }),
      _ok({
        'changes': [
          {'item': 'document:d1', 'subject': 'u2', 'subjectKind': 'user'},
          {'item': 'document:d2', 'subject': 'g1', 'subjectKind': 'group'},
        ],
        'nextCursor': 'c2',
      }),
    ]);
    await TomTenantContext.run('acme', () async {
      await items.registerItem(
        'document:d1',
        'u1',
        parentKey: 'folder:f1',
        label: 'Plan',
        link: Uri.parse('https://app.acme.test/d/d1'),
      );
      final page = await items.queryAccessibleItems(
        'u1',
        'document',
        minimumLevel: 'view',
      );
      expect(page.itemIds, ['d1', 'd2']);
      expect(page.nextPage, 'p2');
      final changes = await items.readItemAuthorizationChanges('c1');
      expect(changes.nextCursor, 'c2');
      expect(changes.changes.map((c) => (c.item, c.subject)), [
        ('document:d1', 'u2'),
        ('document:d2', null),
      ]);
    });
    expect(jsonDecode(calls().first.body), {
      'itemType': 'document',
      'externalId': 'd1',
      'ownerId': 'u1',
      'parentExternalId': 'f1',
      'label': 'Plan',
      'link': 'https://app.acme.test/d/d1',
    });
    expect(calls().map((r) => r.url.path), [
      '/api/v1/registerItem',
      '/api/v1/queryAccessibleItems',
      '/api/v1/readItemAuthorizationChanges',
    ]);
  });

  test('HA-6: the user\'s acts carry the token the caller passes', () async {
    final items = authority();
    answers.addAll([
      _ok({'itemAuthorization': _authorization}),
      _ok({
        'itemAuthorization': {..._authorization, 'level': 'view'},
      }),
      _ok({'state': 'revoked'}),
      _ok({
        'items': [_authorization],
        'nextPage': null,
      }),
    ]);
    await TomTenantContext.run('acme', () async {
      final record = await items.shareItem(
        'user-token',
        const TomItemShareRequest(
          item: 'document:d1',
          subjectKind: TomShareSubjectKind.group,
          subjectId: 'g1',
          level: 'edit',
          notify: true,
        ),
      );
      expect(record.subjectKind, TomShareSubjectKind.group);
      expect(record.level, 'edit');
      final changed = await items.changeItemAuthorization(
        'user-token',
        'a1',
        level: 'view',
      );
      expect(changed.level, 'view');
      await items.revokeItemAuthorization('user-token', 'a1');
      final shared = await items.listItemsSharedWithMe('user-token');
      expect(shared.authorizations.single.id, 'a1');
    });
    expect(calls().map((r) => r.headers['authorization']).toSet(), {
      'Bearer user-token',
    });
    expect(tokensIssued, 0, reason: 'the user\'s acts need no grant');
    expect(jsonDecode(calls().first.body), {
      'itemRef': {'itemType': 'document', 'externalId': 'd1'},
      'subjectKind': 'group',
      'subjectId': 'g1',
      'level': 'edit',
      'notify': true,
    });
  });

  group('the error arm', () {
    test('HA-7: UAM-409-CONFLICT on the change feed is the feed-expired '
        'exception', () async {
      final items = authority();
      answers.add(_error(TomItemAuthorityErrorCodes.conflict));
      await expectLater(
        TomTenantContext.run(
          'acme',
          () => items.readItemAuthorizationChanges('old'),
        ),
        throwsA(
          isA<TomItemAuthorizationFeedExpiredException>().having(
            (e) => e.parameters?['cursor'],
            'cursor',
            'old',
          ),
        ),
      );
    });

    test('HA-8: refused, not found and a long rate limit surface as the '
        'kernel client maps them; a short one is waited out', () async {
      final items = authority();
      answers.addAll([
        _error(TomItemAuthorityErrorCodes.accessDenied),
        _error(TomItemAuthorityErrorCodes.notFound),
        _error(TomItemAuthorityErrorCodes.rateLimited, retryAfter: 1),
        _ok({}),
        _error(TomItemAuthorityErrorCodes.rateLimited, retryAfter: 600),
      ]);
      await TomTenantContext.run('acme', () async {
        await expectLater(
          items.shareItem(
            'user-token',
            const TomItemShareRequest(
              item: 'document:d1',
              subjectKind: TomShareSubjectKind.user,
              subjectId: 'u2',
              level: 'owner',
            ),
          ),
          throwsA(
            isA<TomItemAuthorityRefusedException>().having(
              (e) => e.messageKey,
              'messageKey',
              'uam.refused',
            ),
          ),
        );
        await expectLater(
          items.revokeItemAuthorization('user-token', 'gone'),
          throwsA(isA<TomItemAuthorityNotFoundException>()),
        );
        await items.removeItem('document:d1');
        expect(waited, [const Duration(seconds: 1)]);
        await expectLater(
          items.removeItem('document:d1'),
          throwsA(isA<TomItemAuthorityRateLimitedException>()),
        );
      });
    });
  });

  test('HA-9: an item key that is not <type>:<id> is refused before any '
      'call', () {
    expect(
      () => authority().removeItem('nocolon'),
      throwsA(
        isA<TomHttpItemAuthorityException>().having(
          (e) => e.key,
          'key',
          'item_authorization.http.item_key',
        ),
      ),
    );
    expect(transport.requests, isEmpty);
  });
}
