/// The item-authority API and its client, against a recorded transport that
/// plays the authority's result envelopes: one `POST /api/v1/<operation>` per
/// call with the bearer token, the success arm's value read into the typed
/// answers, and the error arm mapped by its code — never by the HTTP status.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

Map<String, Object?> _ok(Map<String, Object?> value) => {
  'ok': true,
  'value': value,
};

Map<String, Object?> _error(String code, {Object? retryAfter}) => {
  'ok': false,
  'error': {
    'code': code,
    'messageKey': 'uam.error.${code.toLowerCase()}',
    'params': {'item': 'document:d1'},
    'requestId': 'req-1',
    'retryAfter': ?retryAfter,
  },
};

void main() {
  late List<Object?> answers;
  late TomRecordingHttpClient http_;
  late List<Duration> waited;
  late TomItemAuthorityApiClient client;

  setUp(() {
    answers = [];
    waited = [];
    http_ = TomRecordingHttpClient((request) async {
      final answer = answers.removeAt(0);
      if (answer is http.StreamedResponse) return answer;
      return tomJsonResponse(request, jsonEncode(answer));
    });
    client = TomItemAuthorityApiClient(
      baseUri: Uri.parse('https://uam.example.com/'),
      token: () => 'app-token',
      client: http_,
      delay: (wait) async => waited.add(wait),
    );
  });

  Map<String, Object?> sentBody([int index = 0]) =>
      jsonDecode((http_.requests[index] as http.Request).body)
          as Map<String, Object?>;

  test('IA-1: the API declares eleven POST operations under /api/v1', () {
    registerTomItemAuthorityApi();
    expect(tomItemAuthorityApi.endpoints, hasLength(11));
    for (final operation in TomItemAuthorityOperations.all) {
      final endpoint = tomItemAuthorityApi[operation];
      expect(endpoint.method, TomHttpMethod.post);
      expect(endpoint.path, '/api/v1/$operation');
    }
    expect(tomRemoteApis[tomItemAuthorityApiId], same(tomItemAuthorityApi));
  });

  test('IA-2: a call posts JSON to its operation with the bearer token and '
      'answers the envelope\'s value', () async {
    answers.add(
      _ok({
        'levels': ['edit', 'none'],
      }),
    );
    final levels = await client.checkItemPermission('u1', [
      'document:d1',
      'document:d2',
    ], actingFor: 'u9');
    expect(levels, ['edit', null]);
    final request = http_.lastRequest!;
    expect(request.method, 'POST');
    expect(
      request.url.toString(),
      'https://uam.example.com/api/v1/checkItemPermission',
    );
    expect(request.headers['authorization'], 'Bearer app-token');
    expect(sentBody(), {
      'principalId': 'u1',
      'itemRef': [
        {'itemType': 'document', 'externalId': 'd1'},
        {'itemType': 'document', 'externalId': 'd2'},
      ],
      'actingFor': 'u9',
    });
  });

  test('IA-3: queryAccessibleItems answers its page as items with '
      'nextPage', () async {
    answers.add(
      _ok({
        'items': ['d1', 'd2'],
        'nextPage': 'p2',
      }),
    );
    final page = await client.queryAccessibleItems(
      'u1',
      'document',
      minimumLevel: 'view',
      page: 'p1',
    );
    expect(page.items, ['d1', 'd2']);
    expect(page.nextPage, 'p2');
    expect(sentBody(), {
      'principalId': 'u1',
      'itemType': 'document',
      'minimumLevel': 'view',
      'page': 'p1',
    });
  });

  test('IA-4: the change feed, the user\'s acts and the listings read their '
      'values', () async {
    final authorization = {
      'id': 'a1',
      'item': 'document:d1',
      'subjectKind': 'user',
      'subjectId': 'u2',
      'subjectName': 'Bea',
      'level': 'edit',
      'validTo': '2027-01-01T00:00:00.000Z',
    };
    answers.addAll([
      _ok({
        'changes': [
          {'item': 'document:d1', 'subject': 'u2', 'subjectKind': 'user'},
          {'item': 'document:d2'},
        ],
        'nextCursor': 'c2',
        'hasMore': true,
      }),
      _ok({'itemAuthorization': authorization}),
      _ok({'itemAuthorization': authorization}),
      _ok({'state': 'revoked'}),
      _ok({
        'items': [authorization],
        'callerLevel': 'owner',
        'nextPage': null,
      }),
      _ok({
        'subjects': [
          {'id': 'g1', 'displayName': 'Team', 'kind': 'group'},
        ],
      }),
      _ok({}),
      _ok({'removedCount': 1}),
    ]);

    final changes = await client.readItemAuthorizationChanges('c1');
    expect(changes.changes.map((c) => (c.item, c.subject)), [
      ('document:d1', 'u2'),
      ('document:d2', null),
    ]);
    expect(changes.nextCursor, 'c2');
    expect(changes.hasMore, isTrue);

    final shared = await client.shareItem(
      'document:d1',
      subjectKind: 'user',
      subjectId: 'u2',
      level: 'edit',
      notify: false,
    );
    expect(shared.id, 'a1');
    expect(shared.subjectName, 'Bea');
    expect(shared.validTo, DateTime.utc(2027));
    expect(sentBody(1), {
      'itemRef': {'itemType': 'document', 'externalId': 'd1'},
      'subjectKind': 'user',
      'subjectId': 'u2',
      'level': 'edit',
      'notify': false,
    });

    await client.changeItemAuthorization('a1', level: 'view');
    expect(sentBody(2), {'itemAuthorizationId': 'a1', 'level': 'view'});
    expect(await client.revokeItemAuthorization('a1'), 'revoked');

    final listing = await client.listItemAuthorizations('document:d1');
    expect(listing.callerLevel, 'owner');
    expect(listing.items.single.level, 'edit');
    expect(listing.nextPage, isNull);

    final subjects = await client.searchShareSubjects(
      'Te',
      item: 'document:d1',
    );
    expect(subjects.single.kind, 'group');

    await client.registerItem(
      'document',
      'd1',
      ownerId: 'u1',
      link: Uri.parse('https://app.example.com/d/d1'),
    );
    expect(sentBody(6), {
      'itemType': 'document',
      'externalId': 'd1',
      'ownerId': 'u1',
      'link': 'https://app.example.com/d/d1',
    });
    await client.removeItem('document', 'd1');
    expect(http_.requests.map((r) => r.url.pathSegments.last), [
      'readItemAuthorizationChanges',
      'shareItem',
      'changeItemAuthorization',
      'revokeItemAuthorization',
      'listItemAuthorizations',
      'searchShareSubjects',
      'registerItem',
      'removeItem',
    ]);
  });

  group('the error arm, mapped by its code inside a 200', () {
    test('IA-5: UAM-403-ACCESS-DENIED is a refusal carrying the error key', () {
      answers.add(_error(TomItemAuthorityErrorCodes.accessDenied));
      expect(
        client.listItemAuthorizations('document:d1'),
        throwsA(
          isA<TomItemAuthorityRefusedException>()
              .having((e) => e.code, 'code', 'UAM-403-ACCESS-DENIED')
              .having(
                (e) => e.messageKey,
                'messageKey',
                'uam.error.uam-403-access-denied',
              )
              .having((e) => e.requestId, 'requestId', 'req-1')
              .having((e) => e.key, 'key', 'item_authority.access_denied'),
        ),
      );
    });

    test('IA-6: UAM-404-NOT-FOUND and UAM-409-CONFLICT have their own '
        'exceptions; another code is the general one', () async {
      answers.addAll([
        _error(TomItemAuthorityErrorCodes.notFound),
        _error(TomItemAuthorityErrorCodes.conflict),
        _error('UAM-422-VALIDATION'),
      ]);
      await expectLater(
        client.revokeItemAuthorization('a9'),
        throwsA(isA<TomItemAuthorityNotFoundException>()),
      );
      await expectLater(
        client.readItemAuthorizationChanges('old'),
        throwsA(isA<TomItemAuthorityConflictException>()),
      );
      await expectLater(
        client.removeItem('document', 'd1'),
        throwsA(
          isA<TomItemAuthorityException>()
              .having((e) => e.code, 'code', 'UAM-422-VALIDATION')
              .having(
                (e) => e,
                'kind',
                isNot(isA<TomItemAuthorityRefusedException>()),
              ),
        ),
      );
    });

    test('IA-7: UAM-429-RATE-LIMITED waits for retryAfter within the bound '
        'and retries', () async {
      answers.addAll([
        _error(TomItemAuthorityErrorCodes.rateLimited, retryAfter: 2),
        _error(TomItemAuthorityErrorCodes.rateLimited, retryAfter: '1.5'),
        _ok({'state': 'revoked'}),
      ]);
      expect(await client.revokeItemAuthorization('a1'), 'revoked');
      expect(waited, [
        const Duration(seconds: 2),
        const Duration(milliseconds: 1500),
      ]);
      expect(http_.requests, hasLength(3));
    });

    test('IA-8: a retryAfter past the bound, a missing one, or one retry too '
        'many surfaces the rate limit', () async {
      answers.add(
        _error(TomItemAuthorityErrorCodes.rateLimited, retryAfter: 60),
      );
      await expectLater(
        client.revokeItemAuthorization('a1'),
        throwsA(
          isA<TomItemAuthorityRateLimitedException>().having(
            (e) => e.retryAfter,
            'retryAfter',
            const Duration(seconds: 60),
          ),
        ),
      );
      answers.add(_error(TomItemAuthorityErrorCodes.rateLimited));
      await expectLater(
        client.revokeItemAuthorization('a1'),
        throwsA(isA<TomItemAuthorityRateLimitedException>()),
      );
      answers.addAll([
        for (var i = 0; i < 3; i++)
          _error(TomItemAuthorityErrorCodes.rateLimited, retryAfter: 1),
      ]);
      await expectLater(
        client.revokeItemAuthorization('a1'),
        throwsA(isA<TomItemAuthorityRateLimitedException>()),
      );
      expect(waited, hasLength(2));
    });

    test('IA-9: retryAfter reads seconds or an instant', () {
      expect(
        TomItemAuthorityApiClient.retryAfterOf(3),
        const Duration(seconds: 3),
      );
      expect(TomItemAuthorityApiClient.retryAfterOf('x'), isNull);
      final soon = TomItemAuthorityApiClient.retryAfterOf(
        tomNow().toUtc().add(const Duration(minutes: 1)).toIso8601String(),
      )!;
      expect(soon.inSeconds, inInclusiveRange(55, 60));
      expect(
        TomItemAuthorityApiClient.retryAfterOf('2000-01-01T00:00:00Z'),
        Duration.zero,
      );
    });
  });

  test('IA-10: a non-2xx status or a body that is no envelope is a transport '
      'failure, never mapped by its status', () async {
    answers.addAll([
      http.StreamedResponse(
        Stream.value(utf8.encode('{"errorKey":"gateway.down"}')),
        503,
      ),
      http.StreamedResponse(Stream.value(utf8.encode('{"ok":true}')), 403),
      {'levels': []},
    ]);
    await expectLater(
      client.checkItemPermission('u1', ['document:d1']),
      throwsA(
        isA<TomItemAuthorityTransportException>()
            .having((e) => e.status, 'status', 503)
            .having((e) => e.errorKey, 'errorKey', 'gateway.down'),
      ),
    );
    await expectLater(
      client.checkItemPermission('u1', ['document:d1']),
      throwsA(
        isA<TomItemAuthorityTransportException>().having(
          (e) => e.status,
          'status',
          403,
        ),
      ),
    );
    await expectLater(
      client.checkItemPermission('u1', ['document:d1']),
      throwsA(isA<TomItemAuthorityTransportException>()),
    );
  });

  test('IA-11: the token is asked per request; none sends no '
      'Authorization', () async {
    var calls = 0;
    final anonymous = TomItemAuthorityApiClient(
      baseUri: Uri.parse('https://uam.example.com'),
      token: () async {
        calls++;
        return null;
      },
      client: http_,
    );
    answers.addAll([_ok({}), _ok({})]);
    await anonymous.removeItem('document', 'd1');
    await anonymous.removeItem('document', 'd2');
    expect(calls, 2);
    expect(http_.lastRequest!.headers.containsKey('authorization'), isFalse);
  });
}
