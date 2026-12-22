/// [TomHttpItemSharingClient] against a recorded transport playing the item
/// authority's result envelopes: every call made with the user's token,
/// `ownLevel` from `listItemAuthorizations`' `callerLevel` and `null` for its
/// `UAM-403-ACCESS-DENIED`, the access list read page by page, and the other
/// error codes surfacing as the kernel client maps them.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tom_core_flutter/tom_core_flutter.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

Map<String, Object?> _ok(Map<String, Object?> value) => {
  'ok': true,
  'value': value,
};

Map<String, Object?> _error(String code) => {
  'ok': false,
  'error': {'code': code, 'messageKey': 'uam.refused'},
};

Map<String, Object?> _authorization(String id, String subject, String level) =>
    {
      'id': id,
      'item': 'document:d1',
      'subjectKind': subject.startsWith('g') ? 'group' : 'user',
      'subjectId': subject,
      'subjectName': 'Name of $subject',
      'level': level,
    };

void main() {
  const item = TomItemRef('document', 'd1');
  late List<Map<String, Object?>> answers;
  late TomRecordingHttpClient transport;
  late TomHttpItemSharingClient client;
  late int tokenAsked;

  setUp(() {
    answers = [];
    tokenAsked = 0;
    transport = TomRecordingHttpClient(
      (request) async =>
          tomJsonResponse(request, jsonEncode(answers.removeAt(0))),
    );
    client = TomHttpItemSharingClient(
      baseUri: Uri.parse('https://uam.example.com'),
      userToken: () {
        tokenAsked++;
        return 'user-token-$tokenAsked';
      },
      client: transport,
    );
  });

  Map<String, Object?> body(int index) =>
      jsonDecode((transport.requests[index] as http.Request).body)
          as Map<String, Object?>;

  test('HS-1: ownLevel is listItemAuthorizations\' callerLevel, asked with '
      'the user\'s current token', () async {
    answers.add(_ok({'items': [], 'callerLevel': 'edit'}));
    expect(await client.ownLevel(item), 'edit');
    final request = transport.lastRequest!;
    expect(request.url.path, '/api/v1/listItemAuthorizations');
    expect(request.headers['authorization'], 'Bearer user-token-1');
    expect(body(0), {
      'itemRef': {'itemType': 'document', 'externalId': 'd1'},
    });
  });

  test('HS-2: UAM-403-ACCESS-DENIED on listItemAuthorizations means "may '
      'not share": ownLevel answers null', () async {
    answers.add(_error(TomItemAuthorityErrorCodes.accessDenied));
    expect(await client.ownLevel(item), isNull);
  });

  test('HS-3: accessTo reads every page', () async {
    answers.addAll([
      _ok({
        'items': [_authorization('a1', 'u2', 'edit')],
        'callerLevel': 'owner',
        'nextPage': 'p2',
      }),
      _ok({
        'items': [_authorization('a2', 'g1', 'view')],
        'callerLevel': 'owner',
      }),
    ]);
    final entries = await client.accessTo(item);
    expect(entries.map((e) => (e.id, e.subject.kind, e.level)), [
      ('a1', TomPrincipalKind.user, 'edit'),
      ('a2', TomPrincipalKind.group, 'view'),
    ]);
    expect(entries.first.subject.displayName, 'Name of u2');
    expect(body(1), {
      'itemRef': {'itemType': 'document', 'externalId': 'd1'},
      'page': 'p2',
    });
  });

  test('HS-4: search, share with notify, change and revoke', () async {
    answers.addAll([
      _ok({
        'subjects': [
          {'id': 'g1', 'displayName': 'Design team', 'kind': 'group'},
        ],
      }),
      _ok({'itemAuthorization': _authorization('a3', 'g1', 'comment')}),
      _ok({'itemAuthorization': _authorization('a3', 'g1', 'edit')}),
      _ok({'state': 'revoked'}),
    ]);
    final subjects = await client.searchSubjects('Des', item: item);
    expect(subjects.single.kind, TomPrincipalKind.group);
    expect(body(0), {
      'query': 'Des',
      'itemRef': {'itemType': 'document', 'externalId': 'd1'},
    });

    final entry = await client.share(
      item,
      subjects.single,
      'comment',
      notify: true,
    );
    expect(entry.id, 'a3');
    expect(body(1), {
      'itemRef': {'itemType': 'document', 'externalId': 'd1'},
      'subjectKind': 'group',
      'subjectId': 'g1',
      'level': 'comment',
      'notify': true,
    });

    final changed = await client.changeLevel(entry, 'edit');
    expect(changed.level, 'edit');
    expect(body(2), {'itemAuthorizationId': 'a3', 'level': 'edit'});

    await client.revoke(changed);
    expect(body(3), {'itemAuthorizationId': 'a3'});
    expect(transport.requests.map((r) => r.url.pathSegments.last), [
      'searchShareSubjects',
      'shareItem',
      'changeItemAuthorization',
      'revokeItemAuthorization',
    ]);
  });

  test('HS-5: a refusal of a share, a missing authorization and a rate '
      'limit beyond the bound surface by their code', () async {
    answers.addAll([
      _error(TomItemAuthorityErrorCodes.accessDenied),
      _error(TomItemAuthorityErrorCodes.notFound),
      {
        'ok': false,
        'error': {
          'code': TomItemAuthorityErrorCodes.rateLimited,
          'retryAfter': 3600,
        },
      },
    ]);
    const subject = TomPrincipalCandidate(id: 'u2', displayName: 'Bea');
    await expectLater(
      client.share(item, subject, 'owner'),
      throwsA(
        isA<TomItemAuthorityRefusedException>().having(
          (e) => e.messageKey,
          'messageKey',
          'uam.refused',
        ),
      ),
    );
    const gone = TomItemAccessEntry(id: 'a9', subject: subject, level: 'view');
    await expectLater(
      client.revoke(gone),
      throwsA(isA<TomItemAuthorityNotFoundException>()),
    );
    await expectLater(
      client.changeLevel(gone, 'edit'),
      throwsA(isA<TomItemAuthorityRateLimitedException>()),
    );
  });
}
