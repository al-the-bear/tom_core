/// Executable example: wiring [TomHttpItemAuthority] — the item authority over
/// HTTP — with an address and credentials per tenant, and nothing else.
///
/// A stand-in for Tom UAM answers on `package:http`'s `MockClient` in the
/// authority's own format: a token endpoint for the client-credentials grant,
/// and the item interface, one `POST /api/v1/<operation>` each, answering the
/// result envelope inside a `200` — `{"ok": true, "value": ...}` or
/// `{"ok": false, "error": {"code": ...}}`. The example registers a document
/// as the application, checks it for two tenants, shares it as a user, reads
/// the change feed, and shows the error arm mapped by its code.
///
/// Run with `dart run example/item_authorization/http_item_authority_example.dart`.
/// Every step checks its own result and the run fails when one does not hold.
///
/// The behaviour shown here is pinned by `test/http_item_authority_test.dart`.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tom_core_server/tom_core_server.dart';

import '../_support/check.dart';

/// The stand-in authority: who owns what, per host, and every token it saw.
final Map<String, Map<String, String>> _owners = {};
final List<String> _tokensSeen = [];
var _grants = 0;

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);

Map<String, Object?> _ok(Map<String, Object?> value) => {
  'ok': true,
  'value': value,
};

Future<http.Response> _authority(http.Request request) async {
  if (request.url.path == '/token') {
    _grants++;
    return _json({
      'access_token': 'app-${request.url.host}',
      'expires_in': 3600,
    });
  }
  _tokensSeen.add(request.headers['authorization'] ?? '');
  final owners = _owners.putIfAbsent(request.url.host, () => {});
  final body = jsonDecode(request.body) as Map<String, Object?>;
  switch (request.url.pathSegments.last) {
    case 'registerItem':
      owners['${body['itemType']}:${body['externalId']}'] =
          body['ownerId']! as String;
      return _json(_ok({}));
    case 'checkItemPermission':
      return _json(
        _ok({
          'levels': [
            for (final ref in body['itemRef']! as List)
              owners[_keyOf(ref)] == body['principalId'] ? 'manage' : 'none',
          ],
        }),
      );
    case 'shareItem':
      return _json(
        _ok({
          'itemAuthorization': {
            'id': 'a1',
            'item': _keyOf(body['itemRef']),
            'subjectKind': body['subjectKind'],
            'subjectId': body['subjectId'],
            'level': body['level'],
          },
        }),
      );
    case 'readItemAuthorizationChanges':
      if (body['cursor'] == 'expired') {
        return _json({
          'ok': false,
          'error': {'code': 'UAM-409-CONFLICT', 'messageKey': 'feed.expired'},
        });
      }
      return _json(
        _ok({
          'changes': [
            {'item': 'document:plan', 'subject': 'bob', 'subjectKind': 'user'},
          ],
          'nextCursor': 'c2',
        }),
      );
    default:
      return _json({
        'ok': false,
        'error': {
          'code': 'UAM-403-ACCESS-DENIED',
          'messageKey': 'item.remove.not_owner',
        },
      });
  }
}

/// The item key an `itemRef` names, `<itemType>:<externalId>`.
String _keyOf(Object? ref) {
  final map = ref! as Map;
  return '${map['itemType']}:${map['externalId']}';
}

TomItemAuthorityConnection _connection(String tenant) =>
    TomItemAuthorityConnection(
      baseUri: Uri.parse('https://uam.$tenant.example'),
      tokenUri: Uri.parse('https://login.$tenant.example/token'),
      clientId: 'documents-app',
      clientSecret: 'secret-of-$tenant',
    );

Future<void> main() async {
  // The whole wiring: an address and credentials per tenant.
  final authority = TomHttpItemAuthority(
    connectionFor: (tenant) => switch (tenant) {
      'acme' || 'globex' => _connection(tenant!),
      _ => null,
    },
    client: MockClient(_authority),
  );

  // 1. Registering a document is the application's call, with the token of
  //    the tenant's client-credentials grant.
  await TomTenantContext.run(
    'acme',
    () => authority.registerItem('document:plan', 'alice'),
  );
  print('1. registered at acme         => ${_owners['uam.acme.example']}');
  check(
    _tokensSeen.last == 'Bearer app-login.acme.example' && _grants == 1,
    'the registration carries the application token of acme',
  );

  // 2. Each tenant's check goes to its own authority.
  final atAcme = await TomTenantContext.run(
    'acme',
    () => authority.checkItemPermission('alice', ['document:plan']),
  );
  final atGlobex = await TomTenantContext.run(
    'globex',
    () => authority.checkItemPermission('alice', ['document:plan']),
  );
  print('2. alice at acme / globex     => $atAcme / $atGlobex');
  check(
    atAcme.single == 'manage' && atGlobex.single == null && _grants == 2,
    'acme knows the document, globex does not; one grant per tenant',
  );

  // 3. A share is the user's act, made with the user's token.
  final share = await TomTenantContext.run(
    'acme',
    () => authority.shareItem(
      'alice-token',
      const TomItemShareRequest(
        item: 'document:plan',
        subjectKind: TomShareSubjectKind.user,
        subjectId: 'bob',
        level: 'edit',
      ),
    ),
  );
  print('3. shared                     => $share');
  check(
    _tokensSeen.last == 'Bearer alice-token' && share.level == 'edit',
    'the share carries alice\'s token',
  );

  // 4. The change feed; a cursor it no longer holds is UAM-409-CONFLICT,
  //    which the adapter turns into the feed-expired exception.
  final page = await TomTenantContext.run(
    'acme',
    () => authority.readItemAuthorizationChanges('c1'),
  );
  Object? expired;
  try {
    await TomTenantContext.run(
      'acme',
      () => authority.readItemAuthorizationChanges('expired'),
    );
  } on TomItemAuthorizationFeedExpiredException catch (error) {
    expired = error;
  }
  print(
    '4. feed / expired cursor      => ${page.nextCursor} / ${expired.runtimeType}',
  );
  check(
    page.changes.single.subject == 'bob' && expired != null,
    'the feed reads its page, an expired cursor is reported as such',
  );

  // 5. A refusal is read from the envelope's code, inside a 200.
  Object? refused;
  try {
    await TomTenantContext.run(
      'acme',
      () => authority.removeItem('document:plan'),
    );
  } on TomItemAuthorityRefusedException catch (error) {
    refused = error.messageKey;
  }
  print('5. removal refused            => $refused');
  check(
    refused == 'item.remove.not_owner',
    'UAM-403-ACCESS-DENIED is a refusal carrying the error key',
  );
}
