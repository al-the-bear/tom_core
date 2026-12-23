/// `TomEndpointCredentials`: a path whose callers present a bearer token of
/// another issuer — an OIDC identity token the endpoint verifies itself, or a
/// static secret — reaches its handler through the default authentication
/// middleware without the server reading the token and without a warning per
/// request; every other path keeps the framework's bearer check.
library;

import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';

/// A [TomLogOutput] keeping every message, so the test sees what was logged.
class _CapturingLogOutput extends TomLogOutput {
  final List<String> messages = [];
  @override
  void output(
    TomLogLevel loggerLevel,
    TomLogLevel logLevel,
    String level,
    Object message,
    String isolateName,
    DateTime timeStamp, [
    String? origin,
  ]) => messages.add('$level ${convertToString(message)}');
}

/// An identity token of another issuer: a well-formed JWT this deployment
/// holds no key for.
String _foreignToken() => jwt
    .JWT({
      'sub': 'system:serviceaccount:tsm:gateway',
      'aud': 'tsm.example',
    }, issuer: 'https://oidc.cluster.example.com')
    .sign(jwt.SecretKey('theirs'));

void main() {
  setUpAll(installTestJwtConfiguration);

  late _CapturingLogOutput captured;
  late TomLogOutput installed;
  late Handler handler;

  setUp(() {
    installed = tomLog.logOutput;
    captured = _CapturingLogOutput();
    tomLog.logOutput = captured;
    TomEndpointCredentials.claim('/v1/keys');
    handler = const Pipeline()
        .addMiddleware(tomDefaultAuthenticationMiddleware('endpoint creds'))
        .addHandler((request) {
          // What a public handler answers: the header as it arrived, and the
          // principal the framework derived (none on a claimed path).
          final principal = getFromCurrentZone<TomPrincipal>();
          return Response.ok(
            jsonEncode({
              'authorization': request.headers['authorization'],
              'user': principal?.username,
            }),
          );
        });
  });

  tearDown(() {
    TomEndpointCredentials.release('/v1/keys');
    tomLog.logOutput = installed;
  });

  Future<Map<String, Object?>> call(String path, String token) async {
    final response = await handler(
      Request(
        'POST',
        Uri.parse('http://localhost$path'),
        headers: {'authorization': 'Bearer $token'},
      ),
    );
    expect(response.statusCode, 200);
    return jsonDecode(await response.readAsString()) as Map<String, Object?>;
  }

  List<String> warnings() =>
      captured.messages.where((m) => m.contains('WARN')).toList();

  test('EC-1: a foreign bearer token on a claimed path reaches the handler '
      'unread, with no principal and no warning', () async {
    final token = _foreignToken();
    for (var i = 0; i < 3; i++) {
      final answer = await call('/v1/keys', token);
      expect(answer['authorization'], 'Bearer $token');
      expect(answer['user'], isNull);
    }
    expect(warnings(), isEmpty, reason: captured.messages.join('\n'));
    expect(
      extractAuthentication(
        Request(
          'POST',
          Uri.parse('http://localhost/v1/keys'),
          headers: {'authorization': 'Bearer $token'},
        ),
      ).$3,
      TomCredentialOutcome.endpointCredential,
    );
  });

  test('EC-2: the same token on a path nobody claimed keeps the bearer '
      'check: refused, logged without the token, no principal', () async {
    final token = _foreignToken();
    final answer = await call('/v1/other', token);
    expect(answer['user'], isNull);
    expect(warnings(), hasLength(1));
    expect(warnings().single, contains('Rejected'));
    expect(warnings().single, isNot(contains(token)));
  });

  test('EC-3: a token this deployment signed still authenticates on an '
      'unclaimed path, and is left unread on a claimed one', () async {
    final own = TomServerJwtToken({
      'userId': 'u',
      'username': 'alice',
    }).getJWT(TomJwtSigning.current.issuer);
    expect((await call('/v1/other', own))['user'], 'alice');
    expect(
      (await call('/v1/keys', own))['user'],
      isNull,
      reason: 'a claimed path is unauthenticated as far as the framework knows',
    );
  });
}
