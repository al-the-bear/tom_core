/// The client side of a server-side session: the refresh token kept beside
/// the pair, renewal (also as the auth retry's refresher), the session
/// dropped when the server refuses a renewal for good, the sign-out on the
/// server, and the step-up demand read from an error response.
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

import 'security_test.reflection.dart';

String _jwt(String user, Duration expiresIn, [String generation = '']) =>
    TomServerJwtToken({
      'username': user,
      'userId': '7',
      'generation': generation,
    }, expiresIn: expiresIn).getJWT('tom');

TomAuthenticationResult _pair(
  String refresh, {
  Duration expiresIn = const Duration(minutes: 15),
}) => TomAuthenticationResult()
  ..authenticationToken = _jwt('ada', expiresIn, refresh)
  ..authorizationToken = _jwt('ada', expiresIn, refresh)
  ..refreshToken = refresh;

/// A server that rotates `r<n>` to `r<n+1>` and ends the session when a
/// spent token comes back.
class _Server implements TomSessionTransport {
  int generation = 0;
  bool ended = false;
  int logouts = 0;
  final presented = <String>[];

  @override
  Future<TomAuthenticationResult> refresh(String refreshToken) async {
    presented.add(refreshToken);
    if (ended) {
      return TomAuthenticationResult('login.error.session.ended');
    }
    if (refreshToken != 'r$generation') {
      ended = true;
      return TomAuthenticationResult('login.error.session.refresh.reused');
    }
    generation++;
    return _pair('r$generation');
  }

  @override
  Future<void> logout() async {
    logouts++;
    ended = true;
  }
}

void main() {
  // Tokens signed with the default configuration in development use the
  // development keys: generated into a temporary folder, never into the
  // user's ~/.tom/dev_keys.
  TomTestKeys.useTemporaryDevelopmentKeys();
  late _Server server;
  late TomSessionClient client;

  setUpAll(() {
    initializeReflection();
    TomDevMode.enabled = true;
  });
  tearDownAll(() => TomDevMode.enabled = null);

  setUp(() async {
    TomBearerAuthentication.clearTokens();
    server = _Server();
    client = TomSessionClient(server);
    await client.store(_pair('r0'));
  });

  test('SC-1: a sign-in stores the refresh token beside the pair; '
      'clearTokens removes it, setTokens keeps it', () {
    expect(TomBearerAuthentication.refreshToken, 'r0');
    TomBearerAuthentication.setTokens(
      _jwt('ada', const Duration(minutes: 5)),
      _jwt('ada', const Duration(minutes: 5)),
      false,
    );
    expect(TomBearerAuthentication.refreshToken, 'r0');
    TomBearerAuthentication.clearTokens();
    expect(TomBearerAuthentication.refreshToken, isNull);
  });

  test('SC-2: renewal presents the refresh token and stores the next one '
      'with the new pair — no sign-in again', () async {
    final before = TomBearerAuthentication.authorizationToken;
    expect(await client.renew(), TomSessionRenewal.renewed);
    expect(server.presented, ['r0']);
    expect(TomBearerAuthentication.refreshToken, 'r1');
    expect(TomBearerAuthentication.authorizationToken, isNot(before));
    expect(await client.refresh(), isTrue);
    expect(TomBearerAuthentication.refreshToken, 'r2');
  });

  test(
    'SC-3: a reused token\'s refusal drops the session on the client',
    () async {
      await client.renew();
      // Another copy of the client presents the spent token.
      TomBearerAuthentication.setRefreshToken('r0');
      expect(await client.renew(), TomSessionRenewal.sessionEnded);
      expect(TomBearerAuthentication.authorizationToken, isNull);
      expect(TomBearerAuthentication.refreshToken, isNull);
      expect(await client.renew(), TomSessionRenewal.noRefreshToken);
      expect(await client.refresh(), isFalse);
    },
  );

  test('SC-4: a refusal that does not end the session throws its key and '
      'keeps the tokens', () async {
    final failing = TomSessionClient(_Failing());
    await expectLater(
      failing.renew(),
      throwsA(
        isA<TomSessionClientException>().having(
          (e) => e.key,
          'key',
          'login.error.unknown',
        ),
      ),
    );
    expect(TomBearerAuthentication.refreshToken, 'r0');
  });

  test(
    'SC-5: renewIfDue renews only when the access token expires soon',
    () async {
      expect(await client.renewIfDue(), isNull);
      await client.store(_pair('r0', expiresIn: const Duration(seconds: 30)));
      expect(await client.renewIfDue(), TomSessionRenewal.renewed);
    },
  );

  test('SC-6: the auth retry renews once on an expiry and replays', () async {
    var calls = 0;
    final status = await tomRunWithAuthRetry<int>(
      send: () async => ++calls == 1 ? 401 : 200,
      statusOf: (s) => s,
      refresher: client,
    );
    expect(status, 200);
    expect(TomBearerAuthentication.refreshToken, 'r1');
  });

  test('SC-7: logout ends the session on the server, then forgets the '
      'tokens', () async {
    await client.logout();
    expect(server.logouts, 1);
    expect(server.ended, isTrue);
    expect(TomBearerAuthentication.authorizationToken, isNull);
    expect(TomBearerAuthentication.refreshToken, isNull);
  });

  group('a refresh token store', () {
    late _KeptToken kept;
    late TomSessionClient keeping;

    setUp(() async {
      TomBearerAuthentication.clearTokens();
      server = _Server();
      kept = _KeptToken();
      keeping = TomSessionClient(server, tokenStore: kept);
      await keeping.store(_pair('r0'));
    });

    test('SC-9: every refresh token stored is kept, the renewed one in place '
        'of the spent one', () async {
      expect(kept.token, 'r0');
      await keeping.renew();
      expect(kept.token, 'r1');
    });

    test('SC-10: the next run resumes the session from the kept token, no '
        'sign-in again', () async {
      TomBearerAuthentication.clearTokens();
      final nextRun = TomSessionClient(server, tokenStore: kept);
      expect(await nextRun.resume(), TomSessionRenewal.renewed);
      expect(server.presented, ['r0']);
      expect(TomBearerAuthentication.authorizationToken, isNotNull);
      expect(kept.token, 'r1');
    });

    test('SC-11: signing out deletes the kept token', () async {
      await keeping.logout();
      expect(kept.token, isNull);
      expect(
        await TomSessionClient(server, tokenStore: kept).resume(),
        TomSessionRenewal.noRefreshToken,
      );
    });

    test('SC-12: a session the server ended deletes the kept token', () async {
      server.ended = true;
      expect(await keeping.renew(), TomSessionRenewal.sessionEnded);
      expect(kept.token, isNull);
    });

    test('SC-13: a store that fails does not fail the sign-in; the token '
        'stays in memory', () async {
      TomBearerAuthentication.clearTokens();
      final failing = TomSessionClient(server, tokenStore: _BrokenStore());
      await failing.store(_pair('r0'));
      expect(TomBearerAuthentication.refreshToken, 'r0');
      expect(await failing.restore(), isFalse);
      await failing.logout();
      expect(TomBearerAuthentication.refreshToken, isNull);
    });

    test('SC-14: without a store nothing is kept and resume has nothing to '
        'renew by', () async {
      expect(await client.restore(), isFalse);
      TomBearerAuthentication.clearTokens();
      expect(await client.resume(), TomSessionRenewal.noRefreshToken);
    });
  });

  test('SC-8: the step-up demand is read from the error envelope as a typed '
      'signal', () {
    final demand = TomStepUpDemand.fromResponseBody(
      jsonEncode({
        'errorKey': 'authentication.step_up.required',
        'details': {'acr': 'urn:tom:acr:2fa', 'maxAge': 300},
      }),
    )!;
    expect(demand.acr, 'urn:tom:acr:2fa');
    expect(demand.maxAge, const Duration(minutes: 5));
    expect(TomStepUpRequiredError(demand).key, TomStepUpDemand.errorKey);
    expect(
      TomStepUpDemand.fromResponseBody(jsonEncode({'errorKey': 'other'})),
      isNull,
    );
    expect(TomStepUpDemand.fromResponseBody('not json'), isNull);
  });
}

class _Failing implements TomSessionTransport {
  @override
  Future<TomAuthenticationResult> refresh(String refreshToken) async =>
      TomAuthenticationResult('login.error.unknown');

  @override
  Future<void> logout() async {}
}

/// A store keeping the token in a field.
class _KeptToken implements TomRefreshTokenStore {
  String? token;

  @override
  Future<String?> read() async => token;

  @override
  Future<void> write(String refreshToken) async => token = refreshToken;

  @override
  Future<void> delete() async => token = null;
}

/// A store whose keychain is locked.
class _BrokenStore implements TomRefreshTokenStore {
  @override
  Future<String?> read() => Future.error(StateError('keychain locked'));

  @override
  Future<void> write(String refreshToken) =>
      Future.error(StateError('keychain locked'));

  @override
  Future<void> delete() => Future.error(StateError('keychain locked'));
}
