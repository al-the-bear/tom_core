/// The sign-in decision point and the sign-in callouts in
/// `TomAuthenticationServer`: allow, block and a required (phishing-
/// resistant) factor after the credential check; a remembered device; the
/// policy asked again at a refresh; the callouts after the second factor, at
/// an organization switch, and never for break-glass, account-recovery or
/// setup sessions; a refresh carrying the session's callout claims with no
/// callout.
library;

import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';
import 'fixtures/reflection_fixture.reflection.dart';

TomAuthenticationMessage _message({
  String password = 's3cret',
  String organization = 'acme',
}) => TomAuthenticationMessage()
  ..client = 'web'
  ..userName = 'alice'
  ..password = password
  ..organization = organization
  ..application = 'console'
  ..process = 'login'
  ..clientLanguage = 'en'
  ..clientCountry = 'US'
  ..clientTimezone = 'UTC';

TomPrincipal _principal(String organization) => TomPrincipal(
  authenticated: true,
  organization: organization,
  application: 'console',
  user: TomUser(id: '1', username: 'alice'),
  aci: TomAccessControlInformation(roles: ['member-of-$organization']),
);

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
    return TomAuthenticationInfo(
      _principal(a.organization),
      TomAccessControlDefinition(),
    );
  }
}

/// A second factor answered by `424242`, under [type].
class _Factor implements Tom2FAService {
  _Factor(this.type);

  final String type;

  @override
  Tom2FAMethodDescriptor get descriptor => Tom2FAMethodDescriptor.scoped(type);

  @override
  Future<Tom2FAChallengeSpec> issueChallenge(Tom2FAContext context) async =>
      const Tom2FAChallengeSpec();

  @override
  Future<bool> verifySubmission(
    Tom2FAContext context,
    Tom2FASubmission submission,
  ) async => submission.submitted == '424242';
}

/// The settings' second-factor policy: [requirement], with `fake` and the
/// phishing-resistant `fakekey` permitted.
class _Settings implements Tom2FAPolicy {
  Tom2FARequirement requirement = Tom2FARequirement.disabled;

  @override
  Future<Tom2FADecision> decideFor(Tom2FAContext context) async =>
      Tom2FADecision(
        requirement: requirement,
        allowedMechanisms: const ['fake', 'fakekey'],
      );
}

class _Policy implements TomSignInPolicy {
  TomSignInDecision Function(TomSignInAttempt attempt) answer = (_) =>
      const TomSignInAllowed();
  final List<TomSignInAttempt> attempts = [];

  @override
  Future<TomSignInDecision> decide(TomSignInAttempt attempt) async {
    attempts.add(attempt);
    return answer(attempt);
  }
}

class _Callouts implements TomSignInCallouts {
  TomCalloutAnswer Function(TomCalloutRequest request) answer = (request) =>
      TomCalloutAllowed({
        'https://callout.example.test/tier': 'gold',
        'https://callout.example.test/stage': request.stage.name,
        'https://callout.example.test/organization': request.organization,
        // A claim the server sets itself is never replaced.
        'sid': 'forged',
        'username': 'mallory',
      });
  final List<TomCalloutRequest> requests = [];

  @override
  Future<TomCalloutAnswer> ask(TomCalloutRequest request) async {
    requests.add(request);
    return answer(request);
  }
}

class _Directory implements TomSignInOrganizationDirectory {
  @override
  Future<TomSignInOrganizations> organizationsFor(
    TomPrincipal principal,
  ) async => TomSignInOrganizations(const [
    TomSignInOrganization('acme'),
    TomSignInOrganization('acme-hq'),
  ], choiceOffered: true);

  @override
  Future<TomAuthenticationInfo> signInFor(
    TomPrincipal principal,
    String organization,
  ) async => TomAuthenticationInfo(
    _principal(organization),
    TomAccessControlDefinition(),
  );
}

class _Connection implements HttpConnectionInfo {
  _Connection(this.address);

  final String address;

  @override
  InternetAddress get remoteAddress => InternetAddress(address);

  @override
  int get remotePort => 40000;

  @override
  int get localPort => 443;
}

/// Runs [body] inside a request from [address].
Future<T> _from<T>(String address, Future<T> Function() body) => runZoned(
  body,
  zoneValues: {
    Request: Request(
      'POST',
      Uri.parse('https://id.example.test/login'),
      context: {TomClientAddress.connectionInfoKey: _Connection(address)},
    ),
  },
);

const _tier = 'https://callout.example.test/tier';
const _stageClaim = 'https://callout.example.test/stage';
const _organizationClaim = 'https://callout.example.test/organization';

Map<String, dynamic> _claims(String token) =>
    TomClientJwtToken(token, decrypt: false).payload!;

void main() {
  final server = TomAuthenticationServer();
  late TomAuthenticationService savedService;
  late Set<String> savedResistant;
  late TomMemorySessionStore store;
  late _Settings settings;
  late _Policy policy;
  late _Callouts callouts;
  late TomMemoryAuditSink audit;

  setUpAll(() {
    initializeReflection();
    installTestJwtConfiguration();
  });

  setUp(() async {
    savedService =
        TomAuthenticationServer.globalSettingUserAuthenticationService;
    savedResistant = TomAmr.phishingResistantMechanisms;
    TomAuthenticationServer.globalSettingUserAuthenticationService = _Service();
    store = TomMemorySessionStore();
    TomSessions.install(TomSessions(store: store));
    TomAuthorizationCache.instance.dispose();
    await TomCacheInvalidator.reset();
    TomBean.resetBeanContext();
    Tom2FARegistry.reset();
    Tom2FARegistry.register('fake', _Factor('fake'));
    Tom2FARegistry.register('fakekey', _Factor('fakekey'));
    TomAmr.phishingResistantMechanisms = const {'fakekey'};
    settings = _Settings();
    policy = _Policy();
    callouts = _Callouts();
    TomBean.withType<Tom2FAPolicy>(settings);
    TomBean.withType<TomSignInPolicy>(policy);
    TomBean.withType<TomSignInCallouts>(callouts);
    audit = TomMemoryAuditSink();
    TomAuditTrail.install(audit);
  });

  tearDown(() {
    TomAuthenticationServer.globalSettingUserAuthenticationService =
        savedService;
    TomAmr.phishingResistantMechanisms = savedResistant;
    TomSessions.reset();
    TomSessionKinds.reset();
    TomBean.resetBeanContext();
    Tom2FARegistry.reset();
    TomAuditTrail.uninstall();
    TomAuthorizationCache.instance.dispose();
  });

  Future<TomAuthenticationResult> signIn({
    TomSessionKind kind = TomSessionKind.interactive,
    String address = '203.0.113.5',
  }) => _from(address, () => server.authenticatePass1(_message(), kind: kind));

  Future<TomAuthenticationResult> answer(
    TomAuthenticationResult pending, {
    String code = '424242',
  }) => _from(
    '203.0.113.5',
    () => server.authenticatePass2(
      _message(password: code),
      challengeToken: TomClientJwtToken(pending.authorizationToken),
    ),
  );

  Future<TomAuthenticationResult> refresh(
    TomAuthenticationResult signedIn, {
    String address = '203.0.113.5',
  }) => _from(
    address,
    () => server.refresh(
      _message(password: signedIn.refreshToken),
      token: TomClientJwtToken(signedIn.authorizationToken),
    ),
  );

  group('the decision point', () {
    test(
      'SD-01: it is asked after the credential check with the address, '
      'the request and the account; allowed, the session opens there',
      () async {
        expect(
          (await _from(
            '203.0.113.5',
            () => server.authenticatePass1(_message(password: 'wrong')),
          )).error,
          'login.error.credentials',
        );
        expect(policy.attempts, isEmpty, reason: 'not before the credentials');

        final result = await signIn();
        expect(result.error, isEmpty);
        expect(result.requires2FA, isFalse);
        final attempt = policy.attempts.single;
        expect(attempt.stage, TomSignInStage.signIn);
        expect(attempt.username, 'alice');
        expect(attempt.principal?.organization, 'acme');
        expect(attempt.address, '203.0.113.5');
        expect(
          attempt.request,
          isNotNull,
          reason: 'the device is read from it',
        );
        expect(attempt.client, 'web');
        expect(attempt.application, 'console');
        expect((await store.list(null)).single.address, '203.0.113.5');
      },
    );

    test('SD-02: a block refuses the sign-in with its key, opens no session '
        'and is audited', () async {
      policy.answer = (_) => const TomSignInBlocked('country-rule');
      final result = await signIn();
      expect(result.error, 'login.error.signin.blocked');
      expect(result.authorizationToken, isEmpty);
      expect(await store.list(null), isEmpty);
      expect(callouts.requests, isEmpty);
      final record = audit.records.singleWhere(
        (r) => r.target == TomSignInPolicies.blockedAuditTarget,
      );
      expect(record.targetKey, 'alice');
      expect(record.outcome, TomAuditOutcome.denied);
    });

    test('SD-03: a required factor is challenged though the settings ask for '
        'none; answered, the session is multi-factor', () async {
      policy.answer = (_) => const TomSignInSecondFactorRequired();
      final pending = await signIn();
      expect(pending.requires2FA, isTrue);
      expect(pending.twoFactorType, 'fake');
      expect(await store.list(null), isEmpty);
      final done = await answer(pending);
      expect(done.error, isEmpty);
      expect(_claims(done.authorizationToken)['acr'], TomAcr.multiFactor);
      expect((await store.list(null)).single.secondFactorAt, isNotNull);
    });

    test('SD-04: a phishing-resistant requirement offers only such a factor '
        'and no recovery code meets it', () async {
      policy.answer = (_) =>
          const TomSignInSecondFactorRequired(phishingResistant: true);
      final pending = await signIn();
      expect(pending.twoFactorType, 'fakekey');
      final recovery = await _from(
        '203.0.113.5',
        () => server.authenticateRecoveryCode(
          _message(password: 'abcd-efgh'),
          challengeToken: TomClientJwtToken(pending.authorizationToken),
        ),
      );
      expect(recovery.error, 'login.error.2fa.phishing-resistant-required');
      final done = await answer(pending);
      expect(done.error, isEmpty);
      final session = (await store.list(null)).single;
      expect(session.methods, contains(TomAmr.hardwareKey));
    });

    test('SD-05: a remembered device leaves out the factor the settings '
        'require, never one the policy requires', () async {
      settings.requirement = Tom2FARequirement.required;
      expect((await signIn()).requires2FA, isTrue, reason: 'the settings');

      policy.answer = (_) => const TomSignInAllowed(rememberedDevice: true);
      final remembered = await signIn();
      expect(remembered.requires2FA, isFalse);
      expect(remembered.error, isEmpty);

      policy.answer = (_) => const TomSignInSecondFactorRequired();
      expect((await signIn()).requires2FA, isTrue, reason: 'the policy');
    });

    test('SD-06: it is asked again at a refresh: a block or a factor the '
        'session lacks refuses without spending the token', () async {
      final signedIn = await signIn();
      policy.answer = (attempt) => attempt.stage == TomSignInStage.refresh
          ? const TomSignInBlocked('impossible-travel')
          : const TomSignInAllowed();
      final blocked = await refresh(signedIn, address: '198.51.100.7');
      expect(blocked.error, 'login.error.signin.blocked');
      final asked = policy.attempts.last;
      expect(asked.stage, TomSignInStage.refresh);
      expect(asked.session?.id, _claims(signedIn.authorizationToken)['sid']);
      expect(asked.address, '198.51.100.7');

      policy.answer = (attempt) => attempt.stage == TomSignInStage.refresh
          ? const TomSignInSecondFactorRequired()
          : const TomSignInAllowed();
      expect(
        (await refresh(signedIn)).error,
        'login.error.signin.second-factor-required',
      );

      policy.answer = (_) => const TomSignInAllowed();
      final renewed = await refresh(signedIn, address: '198.51.100.7');
      expect(renewed.error, isEmpty, reason: 'the token was not spent');
      expect((await store.list(null)).single.address, '198.51.100.7');
    });

    test('SD-07: a refresh of a multi-factor session meets a required factor; '
        'a phishing-resistant one only when it proved such a factor', () async {
      policy.answer = (attempt) => attempt.stage == TomSignInStage.signIn
          ? const TomSignInSecondFactorRequired()
          : const TomSignInSecondFactorRequired(phishingResistant: true);
      final otp = await answer(await signIn());
      expect(
        (await refresh(otp)).error,
        'login.error.signin.second-factor-required',
      );
      policy.answer = (_) =>
          const TomSignInSecondFactorRequired(phishingResistant: true);
      final key = await answer(await signIn());
      expect((await refresh(key)).error, isEmpty);
    });
  });

  group('the callouts', () {
    test(
      'SC-01: asked after the second factor and before the session '
      'opens; their claims are in the tokens and kept on the session',
      () async {
        policy.answer = (_) => const TomSignInSecondFactorRequired();
        final pending = await signIn();
        expect(callouts.requests, isEmpty, reason: 'not before the factor');
        final done = await answer(pending);
        final request = callouts.requests.single;
        expect(request.stage, TomCalloutStage.signIn);
        expect(request.username, 'alice');
        expect(request.organization, 'acme');
        expect(request.address, '203.0.113.5');
        expect(request.kind, TomSessionKind.interactive);
        final claims = _claims(done.authorizationToken);
        expect(claims[_tier], 'gold');
        expect(claims['username'], 'alice');
        expect(claims['sid'], (await store.list(null)).single.id);
        expect((await store.list(null)).single.calloutClaims?[_tier], 'gold');
      },
    );

    test('SC-02: a denial refuses the sign-in, opens no session and is '
        'audited', () async {
      callouts.answer = (_) => const TomCalloutDenied('risk-engine');
      final result = await signIn();
      expect(result.error, 'login.error.signin.callout-denied');
      expect(await store.list(null), isEmpty);
      expect(
        audit.records
            .singleWhere((r) => r.target == TomSignInCallouts.deniedAuditTarget)
            .outcome,
        TomAuditOutcome.denied,
      );
    });

    test('SC-03: a refresh carries the session\'s callout claims with no '
        'callout', () async {
      final signedIn = await signIn();
      expect(callouts.requests, hasLength(1));
      final renewed = await refresh(signedIn);
      expect(renewed.error, isEmpty);
      expect(callouts.requests, hasLength(1), reason: 'no new callout');
      final claims = _claims(renewed.authorizationToken);
      expect(claims[_tier], 'gold');
      expect(claims[_stageClaim], 'signIn');
    });

    test('SC-04: a switch of the sign-in organization asks them again; the '
        'new answer replaces the session\'s and refreshes carry it', () async {
      TomBean.withType<TomSignInOrganizationDirectory>(_Directory());
      final signedIn = await signIn();
      final token = TomClientJwtToken(signedIn.authorizationToken);
      final switched = await runZoned(
        () => _from(
          '203.0.113.5',
          () => server.switchOrganization(
            _message(organization: 'acme-hq'),
            principal: _principal('acme'),
          ),
        ),
        zoneValues: {TomClientJwtToken: token},
      );
      expect(switched.error, isEmpty);
      final request = callouts.requests.last;
      expect(request.stage, TomCalloutStage.organizationSwitch);
      expect(request.organization, 'acme-hq');
      expect(request.session?.id, token.payload!['sid']);
      expect(
        _claims(switched.authorizationToken)[_organizationClaim],
        'acme-hq',
      );
      final session = (await store.list(null)).single;
      expect(session.calloutClaims?[_stageClaim], 'organizationSwitch');

      final renewed = await refresh(
        TomAuthenticationResult()
          ..refreshToken = signedIn.refreshToken
          ..authorizationToken = switched.authorizationToken,
      );
      expect(renewed.error, isEmpty);
      expect(
        _claims(renewed.authorizationToken)[_organizationClaim],
        'acme-hq',
      );
      expect(callouts.requests, hasLength(2));

      callouts.answer = (_) => const TomCalloutDenied('not-here');
      final denied = await runZoned(
        () => server.switchOrganization(
          _message(organization: 'acme'),
          principal: _principal('acme-hq'),
        ),
        zoneValues: {TomClientJwtToken: token},
      );
      expect(denied.error, 'login.error.signin.callout-denied');
    });

    test('SC-05: break-glass, account-recovery and setup sessions ask none — '
        'also through a second factor — and keep their kind', () async {
      for (final kind in [
        TomSessionKind.breakGlass,
        TomSessionKind.accountRecovery,
        TomSessionKind.setup,
      ]) {
        final result = await signIn(kind: kind);
        expect(result.error, isEmpty, reason: kind.name);
        expect(_claims(result.authorizationToken)['skind'], kind.name);
      }
      policy.answer = (_) => const TomSignInSecondFactorRequired();
      final done = await answer(await signIn(kind: TomSessionKind.breakGlass));
      expect(done.error, isEmpty);
      expect(_claims(done.authorizationToken)['skind'], 'breakGlass');
      expect(callouts.requests, isEmpty);
      expect((await store.list(null)).map((s) => s.kind).toSet(), {
        TomSessionKind.breakGlass,
        TomSessionKind.accountRecovery,
        TomSessionKind.setup,
      });
      for (final kind in TomSessionKind.values) {
        expect(
          TomSignInCallouts.asksFor(kind),
          kind == TomSessionKind.interactive,
          reason: kind.name,
        );
      }
    });
  });

  group('without hooks', () {
    test('SN-01: a sign-in is allowed and asks no callout', () async {
      TomBean.resetBeanContext();
      final result = await signIn();
      expect(result.error, isEmpty);
      expect(_claims(result.authorizationToken).containsKey(_tier), isFalse);
      expect((await store.list(null)).single.calloutClaims, isNull);
    });
  });
}
