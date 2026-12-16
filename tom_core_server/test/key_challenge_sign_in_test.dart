/// Sign-in with a device's own key: a single-use challenge for the key id,
/// signed by the device and verified against the key the application's
/// directory holds, through [TomAuthenticationServer.authenticateKeyChallenge]
/// — and the refusals: a reused, expired or foreign challenge, an unknown or
/// revoked key, a wrong signature, an unregistered algorithm, another tenant.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';

TomPrincipal _principal(
  String username, {
  String? tenant,
  bool requires2FA = false,
}) => TomPrincipal(
  authenticated: !requires2FA,
  requires2FA: requires2FA,
  twoFactorType: requires2FA ? TomTotp2FAService.mechanismType : null,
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
  tenant: tenant,
  user: TomUser(
    id: username,
    username: username,
    firstname: username,
    lastname: 'Device',
    attributes: {},
    timezone: 'utc',
  ),
  aci: TomAccessControlInformation(roles: const ['device']),
);

TomAuthenticationMessage _message({String password = '', String user = ''}) =>
    TomAuthenticationMessage()
      ..client = 'device'
      ..userName = user
      ..password = password
      ..organization = 'acme'
      ..application = 'console'
      ..process = 'login'
      ..clientLanguage = 'en'
      ..clientCountry = 'US'
      ..clientTimezone = 'UTC';

/// A device: its key id and Ed25519 seed.
class _Device {
  _Device(this.keyId) : seed = TomEd25519Signature.generateSeed();

  final String keyId;
  final Uint8List seed;

  Uint8List get publicKey => TomEd25519Signature.publicKeyOf(seed);

  TomDeviceKey key({
    String? tenant = 'acme',
    bool revoked = false,
    String algorithm = TomSignatures.ed25519,
  }) => TomDeviceKey(
    keyId: keyId,
    publicKey: publicKey,
    algorithm: algorithm,
    principal: _principal('device-$keyId'),
    tenant: tenant,
    revoked: revoked,
  );

  /// The answer to [challenge], signed by this device for [forKey].
  String answer(TomKeyChallenge challenge, {String? forKey}) {
    final keyId = forKey ?? this.keyId;
    final signature = TomEd25519Signature.sign(
      seed,
      TomKeyChallengeAuthentication.messageOf(keyId, challenge.challenge),
    );
    return TomKeyChallengeCredential(
      keyId: keyId,
      challenge: challenge.challenge,
      signature: base64Url.encode(signature),
    ).toSubmission();
  }
}

/// An algorithm of the application's own, registered by name: a "signature"
/// is the message reversed, accepted when the public key is `[1]`.
class _Reversed implements TomSignatureAlgorithm {
  @override
  String get name => 'test-reversed';

  @override
  Future<bool> verify(Uint8List publicKey, Uint8List message, Uint8List sig) =>
      Future.value(
        publicKey.length == 1 &&
            publicKey[0] == 1 &&
            listEquals(sig, message.reversed.toList()),
      );
}

bool listEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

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

void main() {
  setUpAll(installTestJwtConfiguration);

  final server = TomAuthenticationServer();
  late TomMemoryDeviceKeyDirectory directory;
  late _Passwords passwords;
  late TomAuthenticationService savedService;
  late bool savedProtection;
  late _Device phone;
  late _Device laptop;

  setUp(() {
    TomBean.resetBeanContext();
    TomMemoryKeyChallengeStore.shared.clear();
    TomKeyChallengeAuthentication.globalSettingChallengeValidity =
        const Duration(minutes: 2);
    phone = _Device('phone-1');
    laptop = _Device('laptop-1');
    directory = TomMemoryDeviceKeyDirectory()
      ..add(phone.key())
      ..add(laptop.key(tenant: 'globex'));
    passwords = _Passwords();
    savedService =
        TomAuthenticationServer.globalSettingUserAuthenticationService;
    savedProtection = TomResourceKeyProtection.globalSettingProtectionDefault;
    TomResourceKeyProtection.globalSettingProtectionDefault = false;
    TomAuthenticationServer.globalSettingUserAuthenticationService =
        TomKeyChallengeAuthenticationService(
          directory: directory,
          delegate: passwords,
        );
  });

  tearDown(() {
    TomBean.resetBeanContext();
    TomSignatures.reset();
    TomAuthenticationServer.globalSettingUserAuthenticationService =
        savedService;
    TomResourceKeyProtection.globalSettingProtectionDefault = savedProtection;
  });

  Future<TomAuthenticationResult> signIn(
    _Device device, {
    TomKeyChallenge? challenge,
  }) async {
    final issued = challenge ?? await server.beginKeyChallenge(device.keyId);
    return server.authenticateKeyChallenge(
      _message(password: device.answer(issued)),
    );
  }

  TomPrincipal principalOf(TomAuthenticationResult result) =>
      TomBearerAuthentication.convertTokenPayloadToPrincipal(
        TomClientJwtToken(result.authorizationToken),
      );

  group('the challenge', () {
    test('KC-01: is fresh, short-lived and names its key', () async {
      final a = await server.beginKeyChallenge('phone-1');
      final b = await server.beginKeyChallenge('phone-1');
      expect(a.challenge, isNot(b.challenge));
      expect(a.challenge, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
      expect(a.keyId, 'phone-1');
      expect(
        a.expiresAt.difference(tomNow()).inSeconds,
        inInclusiveRange(110, 120),
      );
      expect(a.toJson()['challenge'], a.challenge);
      expect(
        utf8.decode(a.message),
        'tom-key-challenge-v1\nphone-1\n${a.challenge}',
      );
    });

    test('KC-02: is issued for any key id, and refused for an empty or '
        'overlong one', () async {
      expect(
        (await server.beginKeyChallenge('nobody')).keyId,
        'nobody',
        reason: 'asking tells nobody which keys exist',
      );
      for (final bad in ['', 'k' * 192]) {
        await expectLater(
          server.beginKeyChallenge(bad),
          throwsA(
            isA<TomLoginException>().having(
              (e) => e.key,
              'key',
              'login.error.device-key.invalid-key-id',
            ),
          ),
        );
      }
    });
  });

  group('signing in', () {
    test(
      'KC-03: an Ed25519 key signs in as its principal, in its tenant',
      () async {
        final result = await signIn(phone);
        expect(result.error, isEmpty);
        expect(result.requires2FA, isFalse);
        final principal = principalOf(result);
        expect(principal.username, 'device-phone-1');
        expect(principal.authenticated, isTrue);
        expect(principal.tenant, 'acme');
        expect(
          TomClientJwtToken(result.authenticationToken).payload?['tenant'],
          'acme',
          reason: 'the tenant claim tenancy resolution reads',
        );
        expect(passwords.calls, 0);
      },
    );

    test(
      'KC-04: a key of an algorithm the application registered signs in',
      () async {
        TomSignatures.register(_Reversed());
        directory.add(
          TomDeviceKey(
            keyId: 'custom',
            publicKey: Uint8List.fromList([1]),
            algorithm: 'test-reversed',
            principal: _principal('custom-device'),
          ),
        );
        final challenge = await server.beginKeyChallenge('custom');
        final result = await server.authenticateKeyChallenge(
          _message(
            password: TomKeyChallengeCredential(
              keyId: 'custom',
              challenge: challenge.challenge,
              signature: base64Url.encode(challenge.message.reversed.toList()),
            ).toSubmission(),
          ),
        );
        expect(result.error, isEmpty);
        expect(principalOf(result).username, 'custom-device');
      },
    );

    test('KC-05: a principal owing a second factor completes only when the '
        'service says the key satisfies it', () async {
      void owe() => directory.add(
        TomDeviceKey(
          keyId: phone.keyId,
          publicKey: phone.publicKey,
          algorithm: TomSignatures.ed25519,
          principal: _principal('device-owed', requires2FA: true),
        ),
      );
      owe();
      final challenged = await signIn(phone);
      expect(
        challenged.error.isNotEmpty || challenged.requires2FA,
        isTrue,
        reason: 'by default the 2FA policy decides, as for a password',
      );

      TomAuthenticationServer.globalSettingUserAuthenticationService =
          TomKeyChallengeAuthenticationService(
            directory: directory,
            satisfiesSecondFactor: true,
          );
      owe();
      final result = await signIn(phone);
      expect(result.error, isEmpty);
      expect(result.requires2FA, isFalse);
      expect(principalOf(result).requires2FA, isFalse);
    });

    test('KC-06: any other credential goes to the delegate; without one it '
        'is refused', () async {
      final password = await server.authenticatePass1(
        _message(user: 'alice', password: 'secret'),
      );
      expect(password.error, isEmpty);
      expect(passwords.calls, 1);

      TomAuthenticationServer.globalSettingUserAuthenticationService =
          TomKeyChallengeAuthenticationService(directory: directory);
      final refused = await server.authenticatePass1(
        _message(user: 'alice', password: 'secret'),
      );
      expect(refused.error, 'login.error.device-key.credential-not-supported');
    });
  });

  group('what is refused', () {
    const invalid = 'login.error.device-key.invalid';

    test('KC-07: a reused challenge', () async {
      final challenge = await server.beginKeyChallenge(phone.keyId);
      final answer = phone.answer(challenge);
      expect(
        (await server.authenticateKeyChallenge(
          _message(password: answer),
        )).error,
        isEmpty,
      );
      expect(
        (await server.authenticateKeyChallenge(
          _message(password: answer),
        )).error,
        invalid,
      );
    });

    test('KC-08: an expired challenge', () async {
      TomKeyChallengeAuthentication.globalSettingChallengeValidity =
          Duration.zero;
      expect((await signIn(phone)).error, invalid);
    });

    test('KC-09: a foreign challenge — another key\'s, or one this server '
        'never issued', () async {
      // laptop's challenge, answered by phone's key under phone's id.
      final forLaptop = await server.beginKeyChallenge(laptop.keyId);
      expect(
        (await server.authenticateKeyChallenge(
          _message(password: phone.answer(forLaptop)),
        )).error,
        invalid,
      );
      final invented = TomKeyChallenge(
        keyId: phone.keyId,
        challenge: 'never-issued-by-this-server',
        expiresAt: tomNow().add(const Duration(minutes: 1)),
      );
      expect((await signIn(phone, challenge: invented)).error, invalid);
    });

    test('KC-10: an unknown key, and a revoked one', () async {
      final stranger = _Device('stranger');
      expect((await signIn(stranger)).error, invalid);
      directory.add(phone.key(revoked: true));
      expect((await signIn(phone)).error, invalid);
    });

    test(
      'KC-11: a signature by another key, or over another message',
      () async {
        // laptop signs phone's challenge under phone's key id.
        final challenge = await server.beginKeyChallenge(phone.keyId);
        expect(
          (await server.authenticateKeyChallenge(
            _message(password: laptop.answer(challenge, forKey: phone.keyId)),
          )).error,
          invalid,
        );
        final other = await server.beginKeyChallenge(phone.keyId);
        final signature = TomEd25519Signature.sign(
          phone.seed,
          Uint8List.fromList(utf8.encode(other.challenge)),
        );
        expect(
          (await server.authenticateKeyChallenge(
            _message(
              password: TomKeyChallengeCredential(
                keyId: phone.keyId,
                challenge: other.challenge,
                signature: base64Url.encode(signature),
              ).toSubmission(),
            ),
          )).error,
          invalid,
          reason: 'the bare challenge, without the domain label and key id',
        );
      },
    );

    test('KC-12: a key whose algorithm is not registered', () async {
      directory.add(phone.key(algorithm: TomSignatures.mlDsa65));
      expect((await signIn(phone)).error, invalid);
    });

    test('KC-13: a malformed answer', () async {
      for (final bad in ['', 'not json', '{"keyId":"phone-1"}', '[1]']) {
        expect(
          (await server.authenticateKeyChallenge(
            _message(password: bad),
          )).error,
          invalid,
          reason: bad,
        );
      }
      final challenge = await server.beginKeyChallenge(phone.keyId);
      expect(
        (await server.authenticateKeyChallenge(
          _message(
            password: TomKeyChallengeCredential(
              keyId: phone.keyId,
              challenge: challenge.challenge,
              signature: '%%% not base64 %%%',
            ).toSubmission(),
          ),
        )).error,
        invalid,
      );
    });

    test('KC-14: a key of another tenant than the one signed in to', () async {
      final result = await TomTenantContext.run('globex', () => signIn(phone));
      expect(result.error, 'login.error.tenant-mismatch');
      final own = await TomTenantContext.run('globex', () => signIn(laptop));
      expect(own.error, isEmpty);
      expect(principalOf(own).tenant, 'globex');
    });
  });
}
