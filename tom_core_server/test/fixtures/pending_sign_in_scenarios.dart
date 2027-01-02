/// The pending sign-in scenarios, run over two "nodes" — two
/// [TomPendingSignInStore] instances a sign-in moves between.
///
/// `pending_sign_in_test.dart` runs them over one in-memory store (one
/// process); `pending_sign_in_db_test.dart` over two SQL stores on one
/// database, which is what two nodes of a cluster are. Either way a step begun
/// on one node is answered on the other, by swapping the store the server
/// resolves ([TomBean.overrideWithType]) between the passes.
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

import 'jwt_test_keys.dart';

// =============================================================================
// FIXTURES
// =============================================================================

TomLocalizedTextResources _texts() => TomLocalizedTextResources(
  defaultLocale: TomTextLocale('en'),
  bundles: {
    'en': {
      'email': {
        'two_factor_code': {
          'subject': r'Your ${application} sign-in code',
          'text': r'Hello ${firstname}, your code is ${code}.',
        },
        'two_factor_enrolment': {
          'subject': 'Confirm this address',
          'text': r'Enter ${code} to confirm this address.',
        },
      },
    },
  },
);

TomPrincipal _alice() => TomPrincipal(
  authenticated: true,
  context: {},
  clientId: 0,
  organization: 'acme',
  organizationId: 0,
  application: 'console',
  applicationId: 0,
  process: 'login',
  processId: 0,
  language: 'en',
  country: 'US',
  clientCountry: 'US',
  clientLanguage: 'en',
  clientTimezone: 'UTC',
  user: TomUser(
    id: '1',
    username: 'alice',
    firstname: 'Alice',
    lastname: 'Smith',
    email: 'alice.smith@example.com',
    attributes: {},
    timezone: 'utc',
  ),
  aci: TomAccessControlInformation(roles: const ['user']),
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
    return TomAuthenticationInfo(_alice(), TomAccessControlDefinition());
  }
}

/// The hook answering the second factors an imported user's source required.
class _Source implements TomSourceSecondFactors {
  _Source(this.factors);

  final List<String> factors;

  @override
  Future<List<String>> secondFactorsOf(TomPrincipal principal) async =>
      principal.user.username == 'alice' ? factors : const [];
}

TomAuthenticationMessage _message({String password = 's3cret'}) =>
    TomAuthenticationMessage()
      ..client = 'web'
      ..userName = 'alice'
      ..password = password
      ..organization = 'acme'
      ..application = 'console'
      ..process = 'login'
      ..clientLanguage = 'en'
      ..clientCountry = 'US'
      ..clientTimezone = 'UTC';

Tom2FAContext _context(TomPrincipal principal) => Tom2FAContext(
  principal: principal,
  client: 'web',
  organization: 'acme',
  application: 'console',
  process: 'login',
  language: 'en',
  country: 'US',
);

String _code(TomMemoryMessageTransport mail) {
  final match = RegExp(r'\d{6}').firstMatch(mail.last!.textBody!.content);
  expect(match, isNotNull, reason: 'the mail should carry a code');
  return match!.group(0)!;
}

String _pendingId(TomAuthenticationResult result) =>
    TomClientJwtToken(
          result.authorizationToken,
        ).payload![TomPendingSignIns.idClaim]
        as String;

TomClientJwtToken _token(TomAuthenticationResult result) =>
    TomClientJwtToken(result.authorizationToken);

bool _signedIn(TomAuthenticationResult result) =>
    result.error.isEmpty &&
    !result.requires2FA &&
    !result.requires2FAEnrolment &&
    TomBearerAuthentication.convertTokenPayloadToPrincipal(
      _token(result),
    ).authenticated;

// =============================================================================
// SCENARIOS
// =============================================================================

/// Registers the scenarios. [nodeA] and [nodeB] answer the two nodes' stores;
/// they are called in each test's `setUp`, after [prepare] (which a DB suite
/// uses to empty its table).
void pendingSignInScenarios({
  required TomPendingSignInStore Function() nodeA,
  required TomPendingSignInStore Function() nodeB,
  Future<void> Function()? prepare,
}) {
  final server = TomAuthenticationServer();
  late TomAuthenticationService savedService;
  late TomMemoryMessageTransport mail;
  late TomMemory2FAEnrolmentStore enrolments;
  late TomMemorySessionStore sessions;
  late TomPendingSignInStore a;
  late TomPendingSignInStore b;

  void onNode(TomPendingSignInStore store) =>
      TomBean.overrideWithType<TomPendingSignInStore>(store);

  /// Which node's store the server resolves now.
  TomPendingSignInStore current() => TomPendingSignInStore.resolve();

  void policy(Tom2FARequirement requirement) =>
      TomBean.overrideWithType<Tom2FAPolicy>(
        TomRole2FAPolicy(
          defaultRequirement: requirement,
          mechanisms: requirement == Tom2FARequirement.disabled
              ? null
              : const ['email'],
        ),
      );

  setUpAll(() {
    installTestJwtConfiguration();
  });

  setUp(() async {
    await prepare?.call();
    savedService =
        TomAuthenticationServer.globalSettingUserAuthenticationService;
    TomAuthenticationServer.globalSettingUserAuthenticationService = _Service();
    TomBean.resetBeanContext();
    Tom2FARegistry.reset();
    // A suite with reflection finds the annotated adaptors, e-mail among
    // them; one without registers it by hand.
    if (!Tom2FARegistry.registeredTypes.contains('email')) {
      Tom2FARegistry.register('email', TomEmailCode2FAService());
    }
    Tom2FAMemorySendLimiter.shared.clear();
    Tom2FAMemoryAttemptStore.shared.clear();
    sessions = TomMemorySessionStore();
    TomSessions.install(TomSessions(store: sessions));

    mail = TomMemoryMessageTransport(channel: TomMessageChannel.email);
    final outbox = TomMessageOutbox(router: TomMessageRouter([mail]));
    addTearDown(outbox.close);
    TomBean.withType<TomEmailService>(
      TomEmailService(outbox: outbox, texts: _texts()),
    );
    enrolments = TomMemory2FAEnrolmentStore();
    TomBean.withType<Tom2FAEnrolmentStore>(enrolments);
    a = nodeA();
    b = nodeB();
    onNode(a);
  });

  tearDown(() {
    TomAuthenticationServer.globalSettingUserAuthenticationService =
        savedService;
    TomSessions.reset();
    Tom2FARegistry.reset();
    Tom2FAMemorySendLimiter.shared.clear();
    TomBean.resetBeanContext();
  });

  /// Gives alice an e-mail factor, so a sign-in challenges it.
  Future<void> enrolEmail() async {
    final principal = _alice();
    await enrolments.store(
      _context(principal),
      Tom2FAEnrolment(
        type: 'email',
        enrolmentId: 'mail-1',
        secretData: {
          TomDeliveredCode2FAService.destinationKey: 'alice.smith@example.com',
        },
      ),
    );
  }

  group('a challenge', () {
    setUp(() async {
      policy(Tom2FARequirement.required);
      await enrolEmail();
    });

    test('PS-1: begun on one node is answered on the other, and the '
        'wrong-code count holds across both', () async {
      final pass1 = await server.authenticatePass1(_message());
      expect(pass1.requires2FA, isTrue);
      final code = _code(mail);
      final id = _pendingId(pass1);

      onNode(b);
      final wrong1 = await server.authenticatePass2(
        _message(password: '000000'),
        challengeToken: _token(pass1),
      );
      expect(wrong1.error, 'login.error.2fa.invalid-code');
      expect((await current().read(null, id))!.attempts, 1);

      onNode(a);
      final wrong2 = await server.authenticatePass2(
        _message(password: '000001'),
        challengeToken: _token(wrong1),
      );
      expect(wrong2.error, 'login.error.2fa.invalid-code');
      expect(
        (await b.read(null, id))!.attempts,
        2,
        reason: 'the count is the shared record\'s, whichever node spent it',
      );

      onNode(b);
      final done = await server.authenticatePass2(
        _message(password: code),
        challengeToken: _token(wrong2),
      );
      expect(_signedIn(done), isTrue, reason: done.error);
      expect(await a.read(null, id), isNull, reason: 'the answer took it');
    });

    test('PS-2: the attempts run out across nodes, not per node', () async {
      final pass1 = await server.authenticatePass1(_message());
      final id = _pendingId(pass1);
      final allowed = (await a.read(null, id))!.attemptsAllowed;
      expect(allowed, greaterThan(1));

      var token = _token(pass1);
      TomAuthenticationResult? last;
      for (var i = 0; i < allowed; i++) {
        onNode(i.isEven ? a : b);
        last = await server.authenticatePass2(
          _message(password: '00000$i'),
          challengeToken: token,
        );
        if (last.authorizationToken.isNotEmpty) token = _token(last);
      }
      expect(last!.error, 'login.error.2fa.attempts-exhausted');
      expect(await a.read(null, id), isNull);
      // The code itself is no use any more, on either node.
      onNode(a);
      final late = await server.authenticatePass2(
        _message(password: _code(mail)),
        challengeToken: token,
      );
      expect(_signedIn(late), isFalse);
    });

    test('PS-3: the sent code is kept only as a hash, used once, and '
        'expires', () async {
      final pass1 = await server.authenticatePass1(_message());
      final code = _code(mail);
      final id = _pendingId(pass1);

      final record = (await b.read(null, id))!;
      expect(record.challengeType, 'email');
      expect(
        record.verificationData.keys,
        containsAll([
          TomDeliveredCode2FAService.saltKey,
          TomDeliveredCode2FAService.hashKey,
        ]),
      );
      expect(record.verificationData.toString(), isNot(contains(code)));
      expect(record.toData().toString(), isNot(contains(code)));
      expect(_token(pass1).secretData?.toString() ?? '', isNot(contains(code)));

      onNode(b);
      final done = await server.authenticatePass2(
        _message(password: code),
        challengeToken: _token(pass1),
      );
      expect(_signedIn(done), isTrue, reason: done.error);
      onNode(a);
      final again = await server.authenticatePass2(
        _message(password: code),
        challengeToken: _token(pass1),
      );
      expect(_signedIn(again), isFalse, reason: 'a code is used once');

      // A second sign-in, answered after the code lapsed.
      final clock = TomTestClock().install();
      final pass1b = await server.authenticatePass1(_message());
      final codeB = _code(mail);
      clock.advance(
        TomEmailCode2FAService().challengeValidity + const Duration(seconds: 1),
      );
      onNode(b);
      final lapsed = await server.authenticatePass2(
        _message(password: codeB),
        challengeToken: _token(pass1b),
      );
      expect(lapsed.error, 'login.error.2fa.expired');
      expect(_signedIn(lapsed), isFalse);
    });

    test('PS-4: a step-up challenge is a pending sign-in of the same form, '
        'answered on another node into the same session', () async {
      policy(Tom2FARequirement.disabled);
      final signIn = await server.authenticatePass1(_message());
      expect(_signedIn(signIn), isTrue, reason: signIn.error);
      final sid = _token(signIn).payload!['sid'] as String;

      final begun = await server.beginStepUp(_message(), token: _token(signIn));
      expect(begun.requires2FA, isTrue, reason: begun.error);
      final code = _code(mail);
      final record = (await b.read(null, _pendingId(begun)))!;
      expect(record.stepUpSession, sid);
      expect(record.challengeType, 'email');
      expect(
        record.verificationData.keys,
        contains(TomDeliveredCode2FAService.hashKey),
      );
      expect(record.verificationData.toString(), isNot(contains(code)));

      onNode(b);
      final wrong = await server.authenticatePass2(
        _message(password: '000000'),
        challengeToken: _token(begun),
      );
      expect(wrong.error, 'login.error.2fa.invalid-code');
      onNode(a);
      final stepped = await server.authenticatePass2(
        _message(password: code),
        challengeToken: _token(wrong),
      );
      expect(stepped.error, isEmpty);
      final claims = _token(stepped).payload!;
      expect(claims['sid'], sid);
      expect(claims['acr'], TomAcr.multiFactor);
    });
  });

  group('an enrolment inside the pending sign-in', () {
    Future<TomAuthenticationResult> enrolAcrossNodes(
      TomAuthenticationResult offered,
    ) async {
      final begun = await server.beginTwoFactorEnrolment(
        _message(password: 'email'),
        enrolmentToken: _token(offered),
      );
      expect(begun.error, isEmpty);
      final code = _code(mail);
      final record = (await b.read(null, _pendingId(begun)))!;
      expect(record.step, TomPendingStep.enrolment);
      expect(record.offer!.type, 'email');
      expect(
        record.offer!.enrolmentData.keys,
        containsAll([
          TomDeliveredCode2FAService.hashKey,
          TomDeliveredCode2FAService.destinationKey,
        ]),
      );
      expect(record.toData().toString(), isNot(contains(code)));

      onNode(b);
      return server.completeTwoFactorEnrolment(
        _message(password: code),
        enrolmentToken: _token(begun),
      );
    }

    test('PS-5: an SMS or e-mail enrolment keeps its code as a hash and '
        'proves the address, across nodes', () async {
      policy(Tom2FARequirement.required);
      final offered = await server.authenticatePass1(_message());
      expect(offered.requires2FAEnrolment, isTrue);

      final done = await enrolAcrossNodes(offered);

      expect(_signedIn(done), isTrue, reason: done.error);
      final stored = await enrolments.enrolmentsFor(_context(_alice()));
      expect(stored.single.type, 'email');
    });

    test('PS-6: an imported user whose source required a second factor '
        'enrols before any session opens, then gets one', () async {
      policy(Tom2FARequirement.disabled);
      TomBean.overrideWithType<TomSourceSecondFactors>(_Source(['email']));

      final offered = await server.authenticatePass1(_message());
      expect(offered.requires2FAEnrolment, isTrue, reason: offered.error);
      expect(
        TomBearerAuthentication.convertTokenPayloadToPrincipal(
          _token(offered),
        ).authenticated,
        isFalse,
        reason: 'no session before the enrolment',
      );
      expect(await sessions.list(null), isEmpty);
      final skip = await server.skipTwoFactorEnrolment(
        _message(),
        enrolmentToken: _token(offered),
      );
      expect(skip.error, isNotEmpty, reason: 'the source made it required');

      final offeredAgain = await server.authenticatePass1(_message());
      onNode(b);
      final done = await enrolAcrossNodes(offeredAgain);
      expect(_signedIn(done), isTrue, reason: done.error);
      expect(await sessions.list(null), hasLength(1));
    });

    test('PS-7: a user whose factors are all of disabled methods enrols a '
        'permitted one, then gets a session', () async {
      // The settings permit e-mail only, and make no factor required.
      policy(Tom2FARequirement.optional);
      await enrolments.store(
        _context(_alice()),
        Tom2FAEnrolment(type: 'retired-sms', enrolmentId: 'old-1'),
      );

      final offered = await server.authenticatePass1(_message());
      expect(offered.requires2FAEnrolment, isTrue, reason: offered.error);
      expect(offered.availableTwoFactorMethods.map((m) => m.type), ['email']);

      final done = await enrolAcrossNodes(offered);
      expect(_signedIn(done), isTrue, reason: done.error);
    });

    test('PS-8: the enrolment window bounds the pending sign-in', () async {
      policy(Tom2FARequirement.disabled);
      TomBean.overrideWithType<TomSourceSecondFactors>(_Source(['email']));
      final clock = TomTestClock().install();

      final offered = await server.authenticatePass1(_message());
      final id = _pendingId(offered);
      final record = (await a.read(null, id))!;
      expect(
        record.expiresAt.difference(record.createdAt),
        TomPendingSignIns.enrolmentWindow,
      );

      clock.advance(
        TomPendingSignIns.enrolmentWindow + const Duration(seconds: 1),
      );
      onNode(b);
      final late = await server.beginTwoFactorEnrolment(
        _message(password: 'email'),
        enrolmentToken: _token(offered),
      );
      expect(late.error, 'login.error.2fa.enrolment-expired');
      expect(await a.read(null, id), isNull, reason: 'a lapsed one is taken');
      expect(await sessions.list(null), isEmpty);
    });
  });
}
