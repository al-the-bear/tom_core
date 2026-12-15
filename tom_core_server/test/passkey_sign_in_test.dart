/// Passkey sign-in without a username: a discoverable passkey, registered with
/// a required resident key and user verification, signs in with nothing typed,
/// through [TomAuthenticationServer.authenticatePasskey], and completes the
/// login without a second-factor challenge.
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';

const String _rpId = 'example.com';
const String _origin = 'https://example.com';

TomPrincipal _principal(
  String username, {
  String id = '1',
  bool requires2FA = false,
  String? twoFactorType,
}) => TomPrincipal(
  authenticated: !requires2FA,
  requires2FA: requires2FA,
  twoFactorType: twoFactorType,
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
    id: id,
    username: username,
    firstname: 'Alice',
    lastname: 'Smith',
    attributes: {},
    timezone: 'utc',
  ),
  aci: TomAccessControlInformation(roles: const ['user']),
);

/// The deployment's accounts: alice, who owes a second factor by her flags.
class _Accounts extends TomExternalIdentityDirectory {
  /// The user id alice's account answers with; changed to model the username
  /// given to someone else.
  String aliceId = '1';

  final List<String> asked = [];

  @override
  Future<TomAuthenticationInfo?> authenticatedPrincipalFor(
    String username,
    TomAuthenticationData authData,
  ) async {
    asked.add(username);
    if (username != 'alice') return null;
    return TomAuthenticationInfo(
      _principal(
        'alice',
        id: aliceId,
        requires2FA: true,
        twoFactorType: TomTotp2FAService.mechanismType,
      ),
      TomAccessControlDefinition(),
    );
  }
}

/// The deployment's password service, reached for every other credential.
class _Passwords implements TomAuthenticationService {
  int calls = 0;

  @override
  Future<TomAuthenticationInfo> authenticateUser(
    TomAuthenticationData authData,
  ) async {
    calls++;
    return TomAuthenticationInfo(
      _principal(authData.username),
      TomAccessControlDefinition(),
    );
  }
}

TomAuthenticationMessage _message({String password = ''}) =>
    TomAuthenticationMessage()
      ..client = 'web'
      ..password = password
      ..organization = 'acme'
      ..application = 'console'
      ..process = 'login'
      ..clientLanguage = 'en'
      ..clientCountry = 'US'
      ..clientTimezone = 'UTC';

Tom2FAContext _alice() => Tom2FAContext(
  principal: _principal('alice'),
  organization: 'acme',
  application: 'console',
);

void main() {
  setUpAll(installTestJwtConfiguration);

  late TomMemory2FAEnrolmentStore store;
  late _Accounts accounts;
  late _Passwords passwords;
  late TomAuthenticationService savedService;
  late bool savedProtection;
  final server = TomAuthenticationServer();

  setUp(() {
    TomBean.resetBeanContext();
    store = TomMemory2FAEnrolmentStore();
    TomBean.withType<Tom2FAEnrolmentStore>(store);
    TomMemoryPasskeyChallengeStore.shared.clear();
    TomWebAuthn2FAService.globalSettingRelyingPartyId = _rpId;
    TomWebAuthn2FAService.globalSettingAllowedOrigins = {_origin};
    accounts = _Accounts();
    passwords = _Passwords();
    savedService =
        TomAuthenticationServer.globalSettingUserAuthenticationService;
    savedProtection = TomResourceKeyProtection.globalSettingProtectionDefault;
    TomResourceKeyProtection.globalSettingProtectionDefault = false;
    TomAuthenticationServer.globalSettingUserAuthenticationService =
        TomPasskeyAuthenticationService(
          directory: accounts,
          delegate: passwords,
        );
  });

  tearDown(() {
    TomBean.resetBeanContext();
    TomWebAuthn2FAService.globalSettingRelyingPartyId = '';
    TomWebAuthn2FAService.globalSettingAllowedOrigins = {};
    TomAuthenticationServer.globalSettingUserAuthenticationService =
        savedService;
    TomResourceKeyProtection.globalSettingProtectionDefault = savedProtection;
  });

  /// Registers [authenticator] as alice's sign-in passkey.
  Future<Tom2FAEnrolment> register(
    TomWebAuthnSoftwareAuthenticator authenticator,
  ) async {
    final offer = await TomPasskeySignIn.beginRegistration(_alice());
    final options = TomWebAuthnCreationOptions.fromJson(
      offer.clientData[TomWebAuthn2FAService.optionsKey],
    )!;
    return TomPasskeySignIn.confirmRegistration(
      _alice(),
      offer,
      authenticator.create(options).toSubmission(),
    );
  }

  /// Runs a sign-in without a username: the options, the authenticator's
  /// answer, and the login.
  Future<TomAuthenticationResult> signIn(
    TomWebAuthnSoftwareAuthenticator authenticator, {
    String? userHandle,
  }) async {
    final options = await server.beginPasskeySignIn();
    final answer = authenticator.get(options, userHandle: userHandle);
    return server.authenticatePasskey(
      _message(password: answer.toSubmission()),
    );
  }

  group('registration', () {
    test('asks for a discoverable passkey with user verification', () async {
      final offer = await TomPasskeySignIn.beginRegistration(_alice());
      final json =
          offer.clientData[TomWebAuthn2FAService.optionsKey]!
              as Map<String, Object?>;
      final selection = json['authenticatorSelection']! as Map;
      expect(selection['residentKey'], 'required');
      expect(selection['requireResidentKey'], isTrue);
      expect(selection['userVerification'], 'required');
    });

    test('stores the passkey, marked for sign-in, with its account', () async {
      final authenticator = TomWebAuthnSoftwareAuthenticator(origin: _origin);
      final enrolment = await register(authenticator);
      expect(authenticator.discoverable, isTrue);

      final located = await store.findByEnrolmentId(enrolment.enrolmentId);
      expect(located!.principalKey, _alice().principal.qualifiedId);
      expect(
        located.enrolment.secretData[TomWebAuthn2FAService.signInKey],
        isTrue,
      );
      expect(
        located.enrolment.secretData[TomWebAuthn2FAService.usernameKey],
        'alice',
      );
    });

    test('refuses a passkey made without user verification', () async {
      await expectLater(
        register(
          TomWebAuthnSoftwareAuthenticator(
            origin: _origin,
            userVerified: false,
          ),
        ),
        throwsA(
          isA<TomLoginException>().having(
            (e) => e.key,
            'key',
            'login.error.2fa.webauthn-registration-invalid',
          ),
        ),
      );
      expect(await store.enrolmentsFor(_alice()), isEmpty);
    });
  });

  group('the request options', () {
    test('name no credential, require user verification and ask for '
        'conditional mediation', () async {
      final options = await server.beginPasskeySignIn();
      expect(options.allowCredentialIds, isEmpty);
      expect(options.userVerification, TomWebAuthnUserVerification.required);
      expect(options.mediation, TomWebAuthnMediation.conditional);
      expect(options.rpId, _rpId);
      expect(
        options.toJson()[TomWebAuthnRequestOptions.mediationKey],
        'conditional',
      );
    });

    test('are refused while no relying party is configured', () async {
      TomWebAuthn2FAService.globalSettingRelyingPartyId = '';
      await expectLater(
        TomPasskeySignIn.beginSignIn(),
        throwsA(
          isA<TomLoginException>().having(
            (e) => e.key,
            'key',
            'login.error.passkey.not-configured',
          ),
        ),
      );
    });
  });

  group('signing in without a username', () {
    test(
      'a discoverable passkey signs in, with no second-factor challenge',
      () async {
        final authenticator = TomWebAuthnSoftwareAuthenticator(origin: _origin);
        await register(authenticator);

        final result = await signIn(authenticator);

        expect(result.error, isEmpty);
        // alice's account owes a second factor, and is not challenged: the
        // passkey verified with user verification is two factors.
        expect(result.requires2FA, isFalse);
        expect(result.authenticationToken, isNotEmpty);
        final principal =
            TomBearerAuthentication.convertTokenPayloadToPrincipal(
              TomClientJwtToken(result.authorizationToken),
            );
        expect(principal.username, 'alice');
        expect(principal.authenticated, isTrue);
        expect(accounts.asked, ['alice']);
        expect(passwords.calls, 0);
      },
    );

    test('moves the signature counter', () async {
      final authenticator = TomWebAuthnSoftwareAuthenticator(origin: _origin);
      final enrolment = await register(authenticator);
      await signIn(authenticator);
      final located = await store.findByEnrolmentId(enrolment.enrolmentId);
      expect(TomWebAuthn2FAService.signCountOf(located!.enrolment), 1);
    });

    test('an answer is used once: the replay is refused', () async {
      final authenticator = TomWebAuthnSoftwareAuthenticator(origin: _origin);
      await register(authenticator);
      final options = await server.beginPasskeySignIn();
      final answer = authenticator.get(options).toSubmission();

      final first = await server.authenticatePasskey(
        _message(password: answer),
      );
      final again = await server.authenticatePasskey(
        _message(password: answer),
      );
      expect(first.error, isEmpty);
      expect(again.error, 'login.error.passkey.invalid');
    });

    test(
      'an answer to a challenge this server did not issue is refused',
      () async {
        final authenticator = TomWebAuthnSoftwareAuthenticator(origin: _origin);
        await register(authenticator);
        final answer = authenticator.get(
          TomWebAuthnRequestOptions(
            challenge: TomWebAuthn2FAService.newChallenge(),
            rpId: _rpId,
          ),
        );
        final result = await server.authenticatePasskey(
          _message(password: answer.toSubmission()),
        );
        expect(result.error, 'login.error.passkey.invalid');
        expect(accounts.asked, isEmpty);
      },
    );

    test('an answer without user verification is refused', () async {
      final authenticator = TomWebAuthnSoftwareAuthenticator(origin: _origin);
      await register(authenticator);
      authenticator.userVerified = false;
      expect(
        (await signIn(authenticator)).error,
        'login.error.passkey.invalid',
      );
    });

    test(
      'a passkey enrolled only as a second factor cannot sign in alone',
      () async {
        final authenticator = TomWebAuthnSoftwareAuthenticator(origin: _origin);
        final service = TomWebAuthn2FAService();
        final offer = await service.beginEnrolment(_alice());
        await store.store(
          _alice(),
          await service.confirmEnrolment(
            _alice(),
            offer,
            authenticator
                .create(
                  TomWebAuthnCreationOptions.fromJson(
                    offer.clientData[TomWebAuthn2FAService.optionsKey],
                  )!,
                )
                .toSubmission(),
          ),
        );
        expect(
          (await signIn(authenticator)).error,
          'login.error.passkey.invalid',
        );
        expect(accounts.asked, isEmpty);
      },
    );

    test('an answer naming another user handle is refused', () async {
      final authenticator = TomWebAuthnSoftwareAuthenticator(origin: _origin);
      await register(authenticator);
      final other = TomBase64Url.encode(utf8.encode('someone else'));
      expect(
        (await signIn(authenticator, userHandle: other)).error,
        'login.error.passkey.invalid',
      );
    });

    test('a passkey nobody registered is refused', () async {
      await register(TomWebAuthnSoftwareAuthenticator(origin: _origin));
      final stranger = TomWebAuthnSoftwareAuthenticator(origin: _origin)
        ..userHandle = TomWebAuthn2FAService.userHandleOf(_alice());
      expect((await signIn(stranger)).error, 'login.error.passkey.invalid');
    });

    test(
      'a passkey whose username now belongs to another account is refused',
      () async {
        final authenticator = TomWebAuthnSoftwareAuthenticator(origin: _origin);
        await register(authenticator);
        accounts.aliceId = '2';
        expect(
          (await signIn(authenticator)).error,
          'login.error.passkey.invalid',
        );
      },
    );

    test('the sign-in passkey also answers a passkey second factor', () async {
      final authenticator = TomWebAuthnSoftwareAuthenticator(origin: _origin);
      await register(authenticator);
      final service = TomWebAuthn2FAService();
      final spec = await service.issueChallenge(_alice());
      final options = TomWebAuthnRequestOptions.fromJson(
        spec.clientData[TomWebAuthn2FAService.optionsKey],
      )!;
      expect(
        await service.verifySubmission(
          _alice(),
          Tom2FASubmission(
            submitted: authenticator.get(options).toSubmission(),
            challenge: Tom2FAChallenge(
              type: TomWebAuthn2FAService.mechanismType,
              expiresAt: DateTime.now().add(const Duration(minutes: 5)),
            ),
            verificationData: spec.verificationData,
          ),
        ),
        isTrue,
      );
    });

    test('without a delegate, every other credential is refused', () async {
      TomAuthenticationServer.globalSettingUserAuthenticationService =
          TomPasskeyAuthenticationService(directory: accounts);
      final result = await server.authenticatePass1(
        _message(password: 's3cret')..userName = 'bob',
      );
      expect(result.error, 'login.error.passkey.credential-not-supported');
    });

    test('a store that cannot look an enrolment up is refused', () async {
      final authenticator = TomWebAuthnSoftwareAuthenticator(origin: _origin);
      await register(authenticator);
      TomBean.resetBeanContext();
      TomBean.withType<Tom2FAEnrolmentStore>(_NoLookupStore(store));
      expect(
        (await signIn(authenticator)).error,
        'login.error.passkey.no-lookup',
      );
    });

    test('every other credential goes to the delegate', () async {
      final result = await server.authenticatePass1(
        _message(password: 's3cret')..userName = 'bob',
      );
      expect(result.error, isEmpty);
      expect(passwords.calls, 1);
    });
  });

  group('TomMemoryPasskeyChallengeStore', () {
    test('spends a challenge once', () async {
      final challenges = TomMemoryPasskeyChallengeStore();
      final later = DateTime.now().add(const Duration(minutes: 1));
      await challenges.issue('c1', later);
      expect(await challenges.spend('c1'), isTrue);
      expect(await challenges.spend('c1'), isFalse);
      expect(await challenges.spend('never issued'), isFalse);
    });

    test('a lapsed challenge cannot be spent', () async {
      final challenges = TomMemoryPasskeyChallengeStore();
      await challenges.issue(
        'c1',
        DateTime.now().subtract(const Duration(seconds: 1)),
      );
      expect(await challenges.spend('c1'), isFalse);
      expect(challenges.size, 0);
    });
  });
}

/// An enrolment store without [Tom2FAEnrolmentLookup].
class _NoLookupStore implements Tom2FAEnrolmentStore {
  _NoLookupStore(this.inner);

  final TomMemory2FAEnrolmentStore inner;

  @override
  Future<List<Tom2FAEnrolment>> enrolmentsFor(Tom2FAContext context) =>
      inner.enrolmentsFor(context);

  @override
  Future<void> store(Tom2FAContext context, Tom2FAEnrolment enrolment) =>
      inner.store(context, enrolment);

  @override
  Future<void> remove(Tom2FAContext context, String enrolmentId) =>
      inner.remove(context, enrolmentId);
}
