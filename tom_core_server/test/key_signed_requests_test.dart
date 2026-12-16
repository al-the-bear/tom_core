/// Requests signed with a device's own key, through
/// `tomDefaultAuthenticationMiddleware`: accepted as the key's principal when
/// installed and valid; refused — the request then anonymous — for a replay, a
/// time outside the window, a changed body, path or method, an unknown or
/// revoked key; ignored while not installed.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';

TomPrincipal _device(String id) => TomPrincipal(
  authenticated: true,
  context: {},
  user: TomUser(id: id, username: 'device-$id', attributes: {}),
  aci: TomAccessControlInformation(roles: const ['device']),
);

void main() {
  setUpAll(installTestJwtConfiguration);

  late Uint8List seed;
  late TomMemoryDeviceKeyDirectory directory;
  late Handler handler;
  var nonces = 0;

  setUp(() {
    TomBean.resetBeanContext();
    TomMemoryKeyChallengeStore.shared.clear();
    seed = TomEd25519Signature.generateSeed();
    directory = TomMemoryDeviceKeyDirectory()
      ..add(
        TomDeviceKey(
          keyId: 'phone-1',
          publicKey: TomEd25519Signature.publicKeyOf(seed),
          algorithm: TomSignatures.ed25519,
          principal: _device('phone-1'),
          tenant: 'acme',
        ),
      );
    TomKeySignedRequests.install(TomKeySignedRequests(directory: directory));
    handler = const Pipeline()
        .addMiddleware(tomDefaultAuthenticationMiddleware('auth'))
        .addHandler((request) async {
          final principal = getFromCurrentZone<TomPrincipal>();
          final body = await request.readAsString();
          return Response.ok(
            jsonEncode({
              'user': principal?.username,
              'tenant': principal?.tenant,
              'body': body,
            }),
          );
        });
  });

  tearDown(() {
    TomKeySignedRequests.reset();
    TomBean.resetBeanContext();
  });

  /// A request to [path] with [body], signed for [signedPath], [signedBody]
  /// and [signedMethod] (default: what is sent) at [time] with [nonce].
  Request signed({
    String method = 'POST',
    String path = '/api/items?x=1',
    String body = '{"a":1}',
    String? signedMethod,
    String? signedPath,
    String? signedBody,
    DateTime? time,
    String? nonce,
    String keyId = 'phone-1',
    Uint8List? signingSeed,
  }) {
    final at = (time ?? tomNow()).toUtc().toIso8601String();
    final usedNonce = nonce ?? 'nonce-${nonces++}';
    final message = TomKeySignedRequests.messageOf(
      keyId: keyId,
      method: signedMethod ?? method,
      pathAndQuery: signedPath ?? path,
      time: at,
      nonce: usedNonce,
      body: utf8.encode(signedBody ?? body),
    );
    final signature = TomEd25519Signature.sign(signingSeed ?? seed, message);
    return Request(
      method,
      Uri.parse('http://localhost$path'),
      body: body,
      headers: {
        TomKeySignedRequests.header: TomKeySignedRequests.headerOf(
          keyId: keyId,
          time: at,
          nonce: usedNonce,
          signature: base64Url.encode(signature),
        ),
      },
    );
  }

  Future<Map<String, Object?>> send(Request request) async =>
      jsonDecode(await (await handler(request)).readAsString())
          as Map<String, Object?>;

  test('SR-01: a signed request runs as the key\'s principal, in its tenant, '
      'with its body intact', () async {
    final answer = await send(signed());
    expect(answer['user'], 'device-phone-1');
    expect(answer['tenant'], 'acme');
    expect(answer['body'], '{"a":1}');

    final get = await send(signed(method: 'GET', path: '/api/items', body: ''));
    expect(get['user'], 'device-phone-1');
  });

  test('SR-02: a replay — the same nonce again — runs anonymous', () async {
    final first = signed(nonce: 'once');
    final again = signed(nonce: 'once');
    expect((await send(first))['user'], 'device-phone-1');
    expect((await send(again))['user'], isNull);
  });

  test('SR-03: a time outside the window runs anonymous', () async {
    final late = tomNow().subtract(const Duration(minutes: 6));
    final early = tomNow().add(const Duration(minutes: 6));
    expect((await send(signed(time: late)))['user'], isNull);
    expect((await send(signed(time: early)))['user'], isNull);
    expect(
      (await send(
        signed(time: tomNow().subtract(const Duration(minutes: 4))),
      ))['user'],
      'device-phone-1',
    );
  });

  test('SR-04: a changed body, path, query or method runs anonymous', () async {
    expect((await send(signed(signedBody: '{"a":2}')))['user'], isNull);
    expect((await send(signed(signedPath: '/api/other?x=1')))['user'], isNull);
    expect((await send(signed(signedPath: '/api/items?x=2')))['user'], isNull);
    expect((await send(signed(signedMethod: 'PUT')))['user'], isNull);
  });

  test('SR-05: an unknown key, a revoked key, another key\'s signature and a '
      'malformed header run anonymous', () async {
    expect((await send(signed(keyId: 'stranger')))['user'], isNull);
    expect(
      (await send(
        signed(signingSeed: TomEd25519Signature.generateSeed()),
      ))['user'],
      isNull,
    );
    directory.add(
      TomDeviceKey(
        keyId: 'phone-1',
        publicKey: TomEd25519Signature.publicKeyOf(seed),
        algorithm: TomSignatures.ed25519,
        principal: _device('phone-1'),
        revoked: true,
      ),
    );
    expect((await send(signed()))['user'], isNull);
    final malformed = Request(
      'GET',
      Uri.parse('http://localhost/api/items'),
      headers: {TomKeySignedRequests.header: 'keyId=phone-1;time=now'},
    );
    expect((await send(malformed))['user'], isNull);
  });

  test('SR-06: while not installed the header is ignored', () async {
    TomKeySignedRequests.reset();
    final answer = await send(signed());
    expect(answer['user'], isNull);
    expect(answer['body'], '{"a":1}');
  });

  test('SR-07: the signed text is the domain label and the request, one per '
      'line', () {
    final message = utf8.decode(
      TomKeySignedRequests.messageOf(
        keyId: 'k',
        method: 'post',
        pathAndQuery: '/p?q=1',
        time: '2030-01-01T00:00:00.000Z',
        nonce: 'n',
        body: utf8.encode(''),
      ),
    );
    expect(
      message,
      'tom-key-request-v1\nk\nPOST\n/p?q=1\n2030-01-01T00:00:00.000Z\nn\n'
      '47DEQpj8HBSa-_TImW-5JCeuQeRkm5NMpJWZG3hSuFU',
      reason: 'the last line is the base64url SHA-256 of the empty body',
    );
  });
}
