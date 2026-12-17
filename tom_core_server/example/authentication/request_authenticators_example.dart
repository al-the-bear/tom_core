/// Executable example: an application's own credentials resolved before the
/// handler by request authenticators.
///
/// The application's devices send `Authorization: App <session token>` (its
/// own session tokens, no JWT). An authenticator reads that scheme: a known
/// token runs the request as the device, an unknown one is refused with the
/// protocol's own error body before any handler; a request without the
/// scheme goes on unauthenticated.
///
/// Run from the package folder:
///
///   dart run example/authentication/request_authenticators_example.dart
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:tom_core_server/tom_core_server.dart';

/// The application's session tokens: token → device.
final class AppSessions extends TomRequestAuthenticator {
  const AppSessions(this.sessions);

  final Map<String, String> sessions;

  @override
  bool readsAuthorizationScheme(String scheme) => scheme == 'app';

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    final header = request.headers['authorization'];
    if (header == null || !header.startsWith('App ')) return null;
    final device = sessions[header.substring(4)];
    if (device == null) {
      return const TomRequestAuthenticationRefused(
        errorKey: 'app.session_unknown',
        message: 'Sign in again.',
        body: {'op': 'error', 'kind': 'auth', 'reason': 'session_unknown'},
      );
    }
    return TomRequestAuthenticated(
      TomPrincipal(
        authenticated: true,
        user: TomUser(id: device, username: device),
        aci: TomAccessControlInformation(roles: const ['device']),
      )..tenant = 'acme',
    );
  }
}

void _check(bool ok, String what) {
  if (!ok) throw StateError('example failed: $what');
}

Future<void> main() async {
  TomRequestAuthenticators.install(const [
    AppSessions({'s-123': 'laptop'}),
  ]);
  final handler = const Pipeline()
      .addMiddleware(tomDefaultAuthenticationMiddleware('auth'))
      .addHandler((request) async {
        final principal = getFromCurrentZone<TomPrincipal>();
        return Response.ok(
          jsonEncode({
            'device': principal?.username,
            'roles': principal?.aci.roles,
          }),
        );
      });

  Future<(int, String)> get(String? authorization) async {
    final response = await handler(
      Request(
        'GET',
        Uri.parse('http://localhost/api/vault'),
        headers: {'authorization': ?authorization},
      ),
    );
    return (response.statusCode, await response.readAsString());
  }

  final (okStatus, ok) = await get('App s-123');
  print('known session      : $okStatus $ok');
  // 200 {"device":"laptop","roles":["device"]}
  _check(okStatus == 200 && ok.contains('laptop'), 'known session');

  final (refusedStatus, refused) = await get('App s-999');
  print('unknown session    : $refusedStatus $refused');
  // 401 {"op":"error","kind":"auth","reason":"session_unknown"}
  _check(
    refusedStatus == 401 && refused.contains('session_unknown'),
    'refused',
  );

  final (anonStatus, anon) = await get(null);
  print('no credential      : $anonStatus $anon');
  // 200 {"device":null,"roles":null}
  _check(anonStatus == 200 && anon.contains('"device":null'), 'anonymous');

  TomRequestAuthenticators.reset();
}
