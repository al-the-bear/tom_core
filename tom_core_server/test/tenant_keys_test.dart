/// Tenant key material, the key check and the in-memory compromised list —
/// everything of the tenant keys that needs no database.
library;

import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

TomTenantKeyInfo _info(String kid, TomTenantKeyState state) => TomTenantKeyInfo(
  keyId: kid,
  purpose: TomTenantKeyPurpose.tokenSigning,
  algorithm: TomJwtAlgorithm.rs256,
  state: state,
  publicJwk: const {},
);

void main() {
  group('TomTenantKeyMaterial', () {
    for (final algorithm in [
      TomJwtAlgorithm.rs256,
      TomJwtAlgorithm.es256,
      TomJwtAlgorithm.eddsa,
    ]) {
      test('a generated ${algorithm.jwtName} key survives its stored JSON '
          'and signs what its public half verifies', () {
        final generated = TomTenantKeyMaterial.generate(algorithm);
        final stored = TomTenantKeyMaterial.fromJson(generated.toJson());
        expect(stored.algorithm, algorithm);
        final signing = stored.toSigningKey();
        expect(
          signing.publicKey.keyId,
          generated.toSigningKey().publicKey.keyId,
          reason: 'the key id is the thumbprint of the same public key',
        );
        final token = jwt
            .JWT({'sub': 'alice'})
            .sign(signing.signingKey, algorithm: algorithm.algorithm);
        final verified = jwt.JWT.verify(
          token,
          signing.publicKey.verificationKey,
        );
        expect(verified.payload['sub'], 'alice');
      });
    }

    test('two generated keys differ', () {
      final a = TomTenantKeyMaterial.generate(TomJwtAlgorithm.eddsa);
      final b = TomTenantKeyMaterial.generate(TomJwtAlgorithm.eddsa);
      expect(
        a.toSigningKey().publicKey.keyId,
        isNot(b.toSigningKey().publicKey.keyId),
      );
    });

    for (final (file, algorithm) in [
      ('rsa_a_private.pem', TomJwtAlgorithm.rs256),
      ('ec_private.pem', TomJwtAlgorithm.es256),
      ('ed25519_private.pem', TomJwtAlgorithm.eddsa),
    ]) {
      test('a ${algorithm.jwtName} key imported from a PEM is the same key '
          'after its stored JSON', () {
        final pem = File('test/fixtures/jwt/$file').readAsStringSync();
        final imported = TomTenantKeyMaterial.fromPem(pem, algorithm);
        final stored = TomTenantKeyMaterial.fromJson(imported.toJson());
        expect(
          stored.toSigningKey().publicKey.keyId,
          TomJwtSigningKey.privatePem(pem, algorithm).publicKey.keyId,
        );
      });
    }

    test('HS256 has no key pair, and a key that is no PEM is refused', () {
      expect(
        () => TomTenantKeyMaterial.generate(TomJwtAlgorithm.hs256),
        _throwsKey('tenant_keys.unsupported_algorithm'),
      );
      expect(
        () => TomTenantKeyMaterial.fromPem('not a key', TomJwtAlgorithm.es256),
        _throwsKey('tenant_keys.unreadable_key'),
      );
      expect(
        () => TomTenantKeyMaterial.fromJson('{"alg":'),
        _throwsKey('tenant_keys.unreadable_key'),
      );
    });
  });

  group('TomTenantKeyCheck', () {
    test('a tenant without an active key cannot sign', () {
      final check = TomTenantKeyCheck(
        purpose: TomTenantKeyPurpose.tokenSigning,
        active: null,
        next: _info('n', TomTenantKeyState.next),
        retired: const [],
        compromised: const [],
      );
      expect(check.problems, ['noActiveKey']);
      expect(check.ok, isFalse);
    });

    test('a compromised active or next key is named', () {
      final check = TomTenantKeyCheck(
        purpose: TomTenantKeyPurpose.tokenSigning,
        active: _info('a', TomTenantKeyState.active),
        next: _info('n', TomTenantKeyState.next),
        retired: const [],
        compromised: const ['a', 'n'],
      );
      expect(check.problems, ['activeCompromised', 'nextCompromised']);
    });

    test('an active key not listed is ok', () {
      final check = TomTenantKeyCheck(
        purpose: TomTenantKeyPurpose.tokenSigning,
        active: _info('a', TomTenantKeyState.active),
        next: null,
        retired: [_info('r', TomTenantKeyState.retired)],
        compromised: const ['r'],
      );
      expect(check.ok, isTrue);
    });
  });

  group('TomMemoryCompromisedKeys', () {
    test('lists a key once, by id', () async {
      final keys = TomMemoryCompromisedKeys();
      expect(await keys.isCompromised('kid'), isFalse);
      await keys.mark('kid', reason: 'leaked');
      await keys.mark('kid', reason: 'again');
      expect(await keys.isCompromised('kid'), isTrue);
      expect(await keys.all(), {'kid'});
    });
  });

  test('every purpose round-trips its stored name', () {
    for (final purpose in TomTenantKeyPurpose.values) {
      expect(TomTenantKeyPurpose.parse(purpose.wireName), purpose);
    }
  });
}
