/// The authentication server over server-side sessions: the claims a sign-in
/// mints (`sid`, `auth_time`, `acr`, `amr`), renewal by refresh token with
/// reuse detection, logout, a step-up into the same session, the end of a
/// tenant's sessions when its keys change, and the key-recovery sign-in with
/// its restricted session.
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';
import 'fixtures/reflection_fixture.reflection.dart';

TomAuthenticationMessage _message({
  String userName = 'alice',
  String password = 's3cret',
}) => TomAuthenticationMessage()
  ..client = 'web'
  ..userName = userName
  ..password = password
  ..organization = 'acme'
  ..application = 'console'
  ..process = 'login'
  ..clientLanguage = 'en'
  ..clientCountry = 'US'
  ..clientTimezone = 'UTC';

TomPrincipal _principal(TomAuthenticationData a) => TomPrincipal(
  authenticated: true,
  context: {},
  clientId: 0,
  organization: a.organization,
  organizationId: 0,
  application: a.application,
  applicationId: 0,
  process: a.process,
  processId: 0,
  language: a.language,
  country: a.country,
  clientCountry: a.country,
  clientLanguage: a.language,
  clientTimezone: a.timezone,
  user: TomUser(
    id: '1',
    username: a.username,
    firstname: 'Test',
    lastname: 'User',
    attributes: {},
    timezone: 'utc',
  ),
  aci: TomAccessControlInformation(roles: const ['admin']),
);

/// Accepts the password `s3cret` only.
class _Service implements TomAuthenticationService {
  @override
  Future<TomAuthenticationInfo> authenticateUser(
    TomAuthenticationData a,
  ) async {
    if (a.key != 's3cret') {
      throw TomLoginException(
        'login.error.credentials',
        'wrong password',
        reason: TomLoginFailure.accountProblem,
      );
    }
    return TomAuthenticationInfo(_principal(a), TomAccessControlDefinition());
  }
}

/// A second factor whose code is `424242`.
class _Totp implements Tom2FAService {
  @override
  Tom2FAMethodDescriptor get descriptor =>
      Tom2FAMethodDescriptor.scoped('fake');

  @override
  Future<Tom2FAChallengeSpec> issueChallenge(Tom2FAContext context) async =>
      const Tom2FAChallengeSpec();

  @override
  Future<bool> verifySubmission(
    Tom2FAContext context,
    Tom2FASubmission submission,
  ) async => submission.submitted == '424242';
}

/// The server's session endpoints, called in-process: the request's token is
/// the one the client stores.
class _ServerTransport implements TomSessionTransport {
  _ServerTransport(this.server);

  final TomAuthenticationServer server;

  TomClientJwtToken? get _token {
    final raw = TomBearerAuthentication.authorizationToken;
    return raw == null ? null : TomClientJwtToken(raw);
  }

  @override
  Future<TomAuthenticationResult> refresh(String refreshToken) =>
      server.refresh(
        TomAuthenticationMessage()..password = refreshToken,
        token: _token,
      );

  @override
  Future<void> logout() => server.logout(token: _token);
}

Matcher _failedWith(String key) =>
    isA<TomAuthenticationResult>().having((r) => r.error, 'error', key);

void main() {
  final server = TomAuthenticationServer();
  late TomAuthenticationService savedService;
  late TomMemorySessionStore store;

  setUpAll(() {
    initializeReflection();
    installTestJwtConfiguration();
  });

  setUp(() async {
    savedService =
        TomAuthenticationServer.globalSettingUserAuthenticationService;
    TomAuthenticationServer.globalSettingUserAuthenticationService = _Service();
    store = TomMemorySessionStore();
    TomSessions.install(TomSessions(store: store));
    TomAuthorizationCache.instance.dispose();
    await TomCacheInvalidator.reset();
    TomBean.resetBeanContext();
    Tom2FARegistry.reset();
  });

  tearDown(() {
    TomAuthenticationServer.globalSettingUserAuthenticationService =
        savedService;
    TomSessions.reset();
    TomSessionKinds.reset();
    TomSessionSigningKeys.current.clear();
    TomKeyRecoverySignIn.globalSettingHoldsKeyRight = null;
    TomKeyRecoverySignIn.globalSettingKeyUnusable = null;
    TomKeyRecoverySignIn.globalSettingWrongCode = null;
    TomKeyRecoverySignIn.globalSettingSignInPolicy = null;
    TomBean.resetBeanContext();
    Tom2FARegistry.reset();
    TomAuthorizationCache.instance.dispose();
  });

  Future<TomAuthenticationResult> signIn() async {
    final result = await server.authenticatePass1(_message());
    expect(result.error, isEmpty);
    return result;
  }

  test('AS-1: a sign-in opens a session; its tokens carry sid, auth_time, '
      'acr and amr; the result carries the refresh token', () async {
    final before = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final result = await signIn();
    final claims = TomClientJwtToken(result.authorizationToken).payload!;
    final session = (await store.list(null)).single;
    expect(claims['sid'], session.id);
    expect(claims['auth_time'], greaterThanOrEqualTo(before - 1));
    expect(claims['acr'], TomAcr.singleFactor);
    expect(claims['amr'], [TomAmr.password]);
    expect(result.refreshToken, isNotEmpty);
    expect(TomAuthenticationServer.sessionSecretOf(result), isNotNull);
    expect(session.client, 'web');
    expect(verifyBearerToken(result.authorizationToken), isNotNull);
  });

  test(
    'AS-2: without sessions a token still carries auth_time and acr',
    () async {
      TomSessions.reset();
      final result = await signIn();
      final claims = TomClientJwtToken(result.authenticationToken).payload!;
      expect(claims['auth_time'], isA<int>());
      expect(claims['acr'], TomAcr.singleFactor);
      expect(claims.containsKey('sid'), isFalse);
      expect(result.refreshToken, isEmpty);
    },
  );

  test(
    'AS-3: a refresh renews the pair and rotates the token; a reused '
    'refresh token revokes the family and the next request is refused',
    () async {
      final first = await signIn();
      final token = TomClientJwtToken(first.authorizationToken);
      final renewed = await server.refresh(
        _message(password: first.refreshToken),
        token: token,
      );
      expect(renewed.error, isEmpty);
      expect(renewed.refreshToken, isNot(first.refreshToken));
      final renewedToken = TomClientJwtToken(renewed.authorizationToken);
      expect(renewedToken.payload!['sid'], token.payload!['sid']);

      final reused = await server.refresh(
        _message(password: first.refreshToken),
        token: token,
      );
      expect(reused, _failedWith('login.error.session.refresh.reused'));
      expect(
        (await store.list(null, includeEnded: true)).single.endCause,
        TomSessionEndCause.refreshReuse,
      );
      // The next request presents the renewed token: refused.
      await expectLater(
        TomAuthorizationCache.getPrincipal(renewedToken),
        throwsA(isA<TomAuthorizationCacheException>()),
      );
      expect(
        await server.refresh(
          _message(password: renewed.refreshToken),
          token: renewedToken,
        ),
        _failedWith('login.error.session.ended'),
      );
    },
  );

  test(
    'AS-4: logout ends the session on the server; its tokens are refused',
    () async {
      final result = await signIn();
      final token = TomClientJwtToken(result.authorizationToken);
      expect(await server.logout(token: token), isTrue);
      expect(
        (await store.list(null, includeEnded: true)).single.endCause,
        TomSessionEndCause.signOut,
      );
      expect(TomAuthorizationCache.isRevoked(token), isTrue);
      await signIn();
      await signIn();
      expect(await server.logoutEverywhere(token: token), 2);
    },
  );

  test('AS-5: a step-up answers its challenge into the same session: acr '
      'and auth_time renewed, the method recorded', () async {
    final store2fa = TomMemory2FAEnrolmentStore();
    TomBean.withType<Tom2FAEnrolmentStore>(store2fa);
    Tom2FARegistry.register('fake', _Totp());
    final result = await signIn();
    final token = TomClientJwtToken(result.authorizationToken);
    // The user has a second factor, but the sign-in policy asked for none.
    await store2fa.store(
      Tom2FAContext(
        principal: TomBearerAuthentication.convertTokenPayloadToPrincipal(
          token,
        ),
        client: 'web',
        organization: 'acme',
        application: 'console',
        process: 'login',
        language: 'en',
        country: 'US',
      ),
      Tom2FAEnrolment(type: 'fake', enrolmentId: 'device-1'),
    );

    final challenge = await server.beginStepUp(_message(), token: token);
    expect(challenge.error, isEmpty);
    expect(challenge.requires2FA, isTrue);
    final stepped = await server.authenticatePass2(
      _message(password: '424242'),
      challengeToken: TomClientJwtToken(challenge.authorizationToken),
    );
    expect(stepped.error, isEmpty);
    final claims = TomClientJwtToken(stepped.authorizationToken).payload!;
    expect(claims['sid'], token.payload!['sid']);
    expect(claims['acr'], TomAcr.multiFactor);
    expect(claims['amr'], [TomAmr.password, TomAmr.oneTimePassword]);
    final session = (await store.list(null)).single;
    expect(session.stepUpMethod, 'fake');
    expect(
      TomAuthenticationServer.sessionSecretOf(stepped),
      isNot(TomAuthenticationServer.sessionSecretOf(result)),
    );
    // A plain sign-in demands no step-up below the class it shows.
    TomStepUp.require(
      token: TomClientJwtToken(stepped.authorizationToken),
      acr: TomAcr.multiFactor,
    );
  });

  test('AS-6: a change of the tenant\'s own key ends its sessions with the '
      'cause recorded and revokes its tokens', () async {
    final keys = {
      'k1': TomAesKeyEncryptionKey('k1', List.filled(32, 1)),
      'k2': TomAesKeyEncryptionKey('k2', List.filled(32, 2)),
    };
    final encryption = TomTenantKeyEncryption(
      store: TomMemoryTenantKekStore(),
      keyFor: (reference) async => keys[reference.id]!,
    );
    TomTenantKekReference reference(String id) =>
        TomTenantKekReference(kind: 'test-kms', id: id);
    await encryption.enable('acme', reference('k1'));
    // Setting the key revoked every token of the tenant issued until that
    // second; the sign-in below comes after it.
    await Future<void>.delayed(const Duration(milliseconds: 1100));

    final result = await TomTenantContext.run('acme', signIn);
    final token = TomClientJwtToken(result.authorizationToken);
    expect(TomAuthorizationCache.isRevoked(token), isFalse);

    // Following the same key's rotation ends nothing...
    await encryption.rewrap('acme');
    expect(await store.list('acme'), hasLength(1));
    // ...a new key ends everything.
    await encryption.rewrap('acme', to: reference('k2'));
    final ended = (await store.list('acme', includeEnded: true)).single;
    expect(ended.endCause, TomSessionEndCause.tenantKeyChanged);
    expect(TomAuthorizationCache.isRevoked(token), isTrue);
  });

  test('AS-11: renewals and step-ups refused with their keys', () async {
    final first = await signIn();
    final token = TomClientJwtToken(first.authorizationToken);
    // A token that is no live refresh token of this server.
    expect(
      await server.refresh(_message(password: 'x.0.y'), token: token),
      _failedWith('login.error.session.refresh.invalid'),
    );
    // A renewal with no token of the session.
    expect(
      await server.refresh(_message(password: first.refreshToken)),
      _failedWith('login.error.session.reauthorize'),
    );
    // A step-up for a user without a second factor, and without a session.
    expect(
      await server.beginStepUp(_message(), token: token),
      _failedWith('login.error.step_up.no_factor'),
    );
    expect(
      await server.beginStepUp(_message()),
      _failedWith('login.error.step_up.no_session'),
    );
    // A key-recovery code step-up of an interactive session.
    expect(
      await server.stepUpWithKeyRecoveryCode(_message(), token: token),
      _failedWith('login.error.step_up.refused'),
    );
    // Without sessions there is nothing to renew.
    TomSessions.reset();
    expect(
      await server.refresh(_message(password: first.refreshToken)),
      _failedWith('login.error.session.none'),
    );
  });

  test(
    'AS-12: a DPoP-bound family renewed with another key is refused',
    () async {
      final opened = await TomSessions.current!.open(
        username: 'alice',
        refreshKeyThumbprint: 'jkt-1',
      );
      expect(
        await server.refresh(
          _message(password: opened.refreshToken!),
          keyThumbprint: 'jkt-2',
        ),
        _failedWith('login.error.session.refresh.key_mismatch'),
      );
    },
  );

  test('AS-13: a kernel session client renews by refresh token without '
      'signing in again, drops the session on a reuse, and logs out on the '
      'server', () async {
    final client = TomSessionClient(_ServerTransport(server));
    await client.store(await signIn());
    final first = TomBearerAuthentication.refreshToken!;
    expect(await client.renew(), TomSessionRenewal.renewed);
    expect(TomBearerAuthentication.refreshToken, isNot(first));
    final sid = TomClientJwtToken(
      TomBearerAuthentication.authorizationToken!,
      decrypt: false,
    ).payload!['sid'];
    expect((await store.list(null)).single.id, sid);

    // Signed out on the server: the session ends, the client forgets it.
    await client.logout();
    expect(
      (await store.list(null, includeEnded: true)).single.endCause,
      TomSessionEndCause.signOut,
    );
    expect(TomBearerAuthentication.refreshToken, isNull);

    // A reused token: the server ends the session, the client drops it.
    await client.store(await signIn());
    final spent = TomBearerAuthentication.refreshToken!;
    await client.renew();
    TomBearerAuthentication.setRefreshToken(spent);
    expect(await client.renew(), TomSessionRenewal.sessionEnded);
    expect(TomBearerAuthentication.authorizationToken, isNull);
  });

  test('AS-14: the step-up demand answers 403 with its class and age, read '
      'back by the kernel as a typed demand', () async {
    final response = const TomDefaultErrorHandler().handleErrorDefault(
      TomStepUpRequiredException(
        acr: TomAcr.multiFactor,
        maxAge: const Duration(minutes: 5),
      ),
      StackTrace.current,
      Request('GET', Uri.parse('http://localhost/secure')),
      null,
    );
    expect(response.statusCode, 403);
    final demand = TomStepUpDemand.fromResponseBody(
      await response.readAsString(),
    )!;
    expect(demand.acr, TomAcr.multiFactor);
    expect(demand.maxAge, const Duration(minutes: 5));
  });

  group('key recovery', () {
    late TomMemory2FAEnrolmentStore enrolments;
    late List<String> codes;
    final wrongCodes = <String>[];

    Tom2FAContext contextOf(String username) => Tom2FAContext(
      principal: _principal(
        TomAuthenticationData(
          username: username,
          organization: 'acme',
          application: 'console',
          process: 'login',
          language: 'en',
          country: 'US',
          timezone: 'UTC',
          client: 'web',
        ),
      )..tenant = 'acme',
      client: 'web',
      organization: 'acme',
      application: 'console',
      process: 'login',
      language: 'en',
      country: 'US',
    );

    TomAuthenticationMessage recovery(String code, {String pw = 's3cret'}) =>
        _message(
          password: TomKeyRecoveryCredential(
            password: pw,
            code: code,
          ).toSubmission(),
        );

    setUp(() async {
      enrolments = TomMemory2FAEnrolmentStore();
      TomBean.withType<Tom2FAEnrolmentStore>(enrolments);
      wrongCodes.clear();
      TomKeyRecoverySignIn.globalSettingKeyUnusable = (_) async => true;
      TomKeyRecoverySignIn.globalSettingHoldsKeyRight = (p) async =>
          p.username == 'alice';
      TomKeyRecoverySignIn.globalSettingWrongCode = (p) async =>
          wrongCodes.add(p.username);
      codes = await TomTenantContext.run(
        'acme',
        () => TomKeyRecoveryCodes.regenerate(contextOf('alice')),
      );
    });

    Future<TomAuthenticationResult> recover(TomAuthenticationMessage m) =>
        TomTenantContext.run('acme', () => server.authenticateKeyRecovery(m));

    test('AS-7: a key-recovery session: its own key, no refresh token, its '
        'token refused outside its allow-list and by an application', () async {
      final result = await recover(recovery(codes.first));
      expect(result.error, isEmpty);
      expect(result.refreshToken, isEmpty);
      final token = TomClientJwtToken(result.authorizationToken);
      expect(token.payload!['skind'], 'keyRecovery');
      final session = (await store.list('acme')).single;
      expect(session.kind, TomSessionKind.keyRecovery);
      expect(session.administrator, isTrue);

      // Signed by a key of the session's own: verified here...
      expect(verifyBearerToken(result.authorizationToken), isNotNull);
      final header = result.authorizationToken.split('.').first;
      final kid =
          (jsonDecode(
                utf8.decode(base64Url.decode(base64Url.normalize(header))),
              )
              as Map)['kid'];
      expect(kid, isNotNull);
      // ...published in no key set an application could read...
      final published = TomJwtSigning.current.jwks?['keys'] as List? ?? [];
      expect([
        for (final key in published) (key as Map)['kid'],
      ], isNot(contains(kid)));
      // ...and every operation outside the allow-list refuses it.
      expect(TomSessionKinds.allows(token, 'GET', '/users'), isFalse);
      TomSessionKinds.allow(TomSessionKind.keyRecovery, ['* /tenant-keys/*']);
      expect(TomSessionKinds.allows(token, 'POST', '/tenant-keys/new'), isTrue);
      expect(TomSessionKinds.allows(token, 'GET', '/users'), isFalse);

      // Signing out ends the key: nothing verifies its tokens any more.
      await TomTenantContext.run('acme', () => server.logout(token: token));
      expect(verifyBearerToken(result.authorizationToken), isNull);
    });

    test('AS-8: a used or wrong code is refused and counted; without the '
        'right the holder\'s set is revoked; with the key usable it does not '
        'open', () async {
      expect((await recover(recovery(codes.first))).error, isEmpty);
      expect(
        await recover(recovery(codes.first)),
        _failedWith('login.error.key_recovery.code_invalid'),
      );
      expect(wrongCodes, ['alice']);
      expect(
        await recover(recovery(codes[1], pw: 'wrong')),
        _failedWith('login.error.credentials'),
      );

      TomKeyRecoverySignIn.globalSettingHoldsKeyRight = (_) async => false;
      expect(
        await recover(recovery(codes[1])),
        _failedWith('login.error.key_recovery.no_right'),
      );
      expect(
        await TomTenantContext.run(
          'acme',
          () => TomKeyRecoveryCodes.remaining(contextOf('alice')),
        ),
        0,
      );

      TomKeyRecoverySignIn.globalSettingHoldsKeyRight = (_) async => true;
      TomKeyRecoverySignIn.globalSettingKeyUnusable = (_) async => false;
      expect(
        await recover(recovery(codes[2])),
        _failedWith('login.error.key_recovery.not_needed'),
      );
    });

    test('AS-9: a sign-in policy blocks it with its own key', () async {
      TomKeyRecoverySignIn.globalSettingSignInPolicy = (_) async =>
          'login.error.policy.blocked';
      expect(
        await recover(recovery(codes.first)),
        _failedWith('login.error.key_recovery.blocked'),
      );
    });

    test('AS-10: a holder without a second factor steps up with another '
        'code; the session records the method that met it', () async {
      final result = await recover(recovery(codes.first));
      final token = TomClientJwtToken(result.authorizationToken);
      final stepped = await TomTenantContext.run(
        'acme',
        () => server.stepUpWithKeyRecoveryCode(
          _message(password: codes[1]),
          token: token,
        ),
      );
      expect(stepped.error, isEmpty);
      final session = (await store.list('acme')).single;
      expect(session.stepUpMethod, TomKeyRecoveryCodes.mechanismType);
      final steppedToken = TomClientJwtToken(stepped.authorizationToken);
      expect(steppedToken.payload!['sid'], session.id);
      expect(steppedToken.payload!['skind'], 'keyRecovery');
      // The step-up made the session a new key: the old token is dead.
      expect(verifyBearerToken(result.authorizationToken), isNull);
      expect(verifyBearerToken(stepped.authorizationToken), isNotNull);

      // A holder with an enrolled second factor steps up with it instead.
      Tom2FARegistry.register('fake', _Totp());
      await TomTenantContext.run(
        'acme',
        () => enrolments.store(
          contextOf('alice'),
          Tom2FAEnrolment(type: 'fake', enrolmentId: 'device-1'),
        ),
      );
      expect(
        await TomTenantContext.run(
          'acme',
          () => server.stepUpWithKeyRecoveryCode(
            _message(password: codes[2]),
            token: steppedToken,
          ),
        ),
        _failedWith('login.error.step_up.factor_required'),
      );
    });
  });
}
