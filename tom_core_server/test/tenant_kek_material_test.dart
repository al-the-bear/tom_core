/// A tenant's key material, without a database or a key service: the
/// credential of an HSM key kind, kept for the tenant and handed to the key
/// only when it is built; and the emergency temporary key, which stands in
/// while the tenant's own key cannot be used and gives way to it once it has
/// answered for the stability period.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

/// An HSM key the test controls: it unwraps only for its PIN, and can be
/// revoked.
class _HsmKey implements TomKeyEncryptionKey {
  _HsmKey(this.id, this.pin)
    : _key = TomAesKeyEncryptionKey(id, List.filled(32, 7));

  @override
  final String id;
  final String? pin;
  final TomAesKeyEncryptionKey _key;

  static String expectedPin = '1234';
  static bool revoked = false;

  void _login() {
    if (revoked) {
      throw TomSecretsException(
        'secrets.kek.failed',
        'CKR_KEY_HANDLE_INVALID',
        parameters: {'status': 404},
      );
    }
    if (pin != expectedPin) {
      throw TomSecretsException(
        'secrets.kek.failed',
        'CKR_PIN_INCORRECT',
        parameters: {'status': 401},
      );
    }
  }

  @override
  Future<List<int>> wrap(List<int> dataKey, {required String keyId}) async {
    _login();
    return _key.wrap(dataKey, keyId: keyId);
  }

  @override
  Future<List<int>> unwrap(List<int> wrapped, {required String keyId}) async {
    _login();
    return _key.unwrap(wrapped, keyId: keyId);
  }
}

/// A key the tenant holds in a KMS reached with the workload identity, which
/// can be revoked and restored.
class _KmsKey implements TomKeyEncryptionKey {
  _KmsKey(this.id) : _key = TomAesKeyEncryptionKey(id, List.filled(32, 3));

  @override
  final String id;
  final TomAesKeyEncryptionKey _key;
  bool revoked = false;

  void _call() {
    if (revoked) {
      throw TomSecretsException(
        'secrets.kek.failed',
        'KMS refused: 400 DisabledException',
        parameters: {'status': 400},
      );
    }
  }

  @override
  Future<List<int>> wrap(List<int> dataKey, {required String keyId}) async {
    _call();
    return _key.wrap(dataKey, keyId: keyId);
  }

  @override
  Future<List<int>> unwrap(List<int> wrapped, {required String keyId}) async {
    _call();
    return _key.unwrap(wrapped, keyId: keyId);
  }
}

TomProtectedValue _secret(String text) =>
    TomProtectedValue.fromBytes(Uint8List.fromList(utf8.encode(text)));

void main() {
  late TomMemoryTenantKekStore store;
  late TomMemoryTenantKekMaterialStore materials;

  setUp(() {
    store = TomMemoryTenantKekStore();
    materials = TomMemoryTenantKekMaterialStore();
    _HsmKey.expectedPin = '1234';
    _HsmKey.revoked = false;
    TomKeyEncryptionKeyKinds.register('test-hsm', (id, settings) async {
      final credential =
          settings[TomKeyEncryptionKeyKinds.credentialSetting]
              as TomProtectedValue?;
      return _HsmKey(id, credential?.withRevealed(utf8.decode));
    }, takesCredential: true);
  });

  group('the credential of an HSM key', () {
    final hsm = TomTenantKekReference(
      kind: 'test-hsm',
      id: 'acme-hsm',
      settings: {'tokenLabel': 'acme', 'keyLabel': 'kek'},
    );

    test('KM-1: is kept for the tenant and reaches the key; the reference '
        'carries none', () async {
      final encryption = TomTenantKeyEncryption(
        store: store,
        materials: materials,
      );
      await encryption.enable('acme', hsm, credential: _secret('1234'));
      final kept = await materials.read(
        'acme',
        TomTenantKekMaterialKind.hsmCredential,
      );
      expect(kept!.value.reveal(), '1234');
      expect(kept.toString(), isNot(contains('1234')));
      expect(
        jsonEncode((await store.read('acme'))!.reference.toJson()),
        isNot(contains('1234')),
      );
      final sealed = await encryption.seal('acme', 'kid', 'private key');
      encryption.forget();
      expect(await encryption.open('acme', 'kid', sealed), 'private key');
      expect(
        (await encryption.check('acme')).status,
        TomTenantKekStatus.available,
      );
    });

    test(
      'KM-2: a wrong credential, or a revoked HSM key, stops the tenant',
      () async {
        final encryption = TomTenantKeyEncryption(
          store: store,
          materials: materials,
        );
        await expectLater(
          encryption.enable('acme', hsm, credential: _secret('0000')),
          _throwsKey('tenant_kek.revoked'),
        );
        await encryption.enable('acme', hsm, credential: _secret('1234'));
        final sealed = await encryption.seal('acme', 'kid', 'k');
        _HsmKey.revoked = true;
        encryption.forget();
        await expectLater(
          encryption.open('acme', 'kid', sealed),
          _throwsKey('tenant_kek.revoked'),
        );
        expect(
          (await encryption.check('acme')).status,
          TomTenantKekStatus.revoked,
        );
      },
    );

    test('KM-3: a kind reached with the workload identity refuses one; '
        'moving to it deletes the credential kept', () async {
      final kms = _KmsKey('acme-kms');
      final encryption = TomTenantKeyEncryption(
        store: store,
        materials: materials,
        keyFor: (reference) async => reference.kind == 'test-kms'
            ? kms
            : TomKeyEncryptionKeyKinds.factoryFor(
                reference.kind,
              )!(reference.id, {
                ...reference.settings,
                TomKeyEncryptionKeyKinds.credentialSetting:
                    ?reference.credential,
              }),
      );
      final kmsReference = TomTenantKekReference(kind: 'test-kms', id: 'k');
      await expectLater(
        encryption.enable('acme', kmsReference, credential: _secret('x')),
        _throwsKey('tenant_kek.credential_not_accepted'),
      );
      await encryption.enable('acme', hsm, credential: _secret('1234'));
      await encryption.rewrap('acme', to: kmsReference);
      expect(
        await materials.read('acme', TomTenantKekMaterialKind.hsmCredential),
        isNull,
      );
      await encryption.rewrap('acme', to: hsm, credential: _secret('1234'));
      expect((await store.read('acme'))!.reference.kind, 'test-hsm');
    });

    test('KM-5: a move to another HSM key with another credential unwraps '
        'with the old one and keeps the new one', () async {
      final encryption = TomTenantKeyEncryption(
        store: store,
        materials: materials,
      );
      await encryption.enable('acme', hsm, credential: _secret('1234'));
      final sealed = await encryption.seal('acme', 'kid', 'k');
      final next = TomTenantKekReference(
        kind: 'test-hsm',
        id: 'acme-hsm-2',
        settings: {'tokenLabel': 'acme-2', 'keyLabel': 'kek'},
      );
      // The second HSM takes another PIN; the first refuses it.
      final rewrap = encryption.rewrap(
        'acme',
        to: next,
        credential: _secret('5678'),
      );
      _HsmKey.expectedPin = '1234';
      await expectLater(rewrap, _throwsKey('tenant_kek.revoked'));
      expect(
        (await materials.read(
          'acme',
          TomTenantKekMaterialKind.hsmCredential,
        ))!.value.reveal(),
        '1234',
        reason: 'a failed move keeps the credential of the key in use',
      );
      expect((await store.read('acme'))!.reference.id, 'acme-hsm');
      encryption.forget();
      expect(await encryption.open('acme', 'kid', sealed), 'k');
    });

    test('KM-4: without a material store a credential is refused', () async {
      final encryption = TomTenantKeyEncryption(store: store);
      await expectLater(
        encryption.enable('acme', hsm, credential: _secret('1234')),
        _throwsKey('tenant_kek.no_material_store'),
      );
    });
  });

  group('the emergency temporary key', () {
    late _KmsKey own;
    late DateTime now;
    late TomTenantKeyEncryption encryption;
    final ownReference = TomTenantKekReference(kind: 'test-kms', id: 'own');

    setUp(() {
      own = _KmsKey('own');
      now = DateTime.utc(2026, 12, 21, 12);
      encryption = TomTenantKeyEncryption(
        store: store,
        materials: materials,
        keyFor: (reference) async => own,
        clock: () => now,
      );
    });

    test('EK-1: is refused while the own key answers, and for a tenant '
        'without one', () async {
      await expectLater(
        encryption.setTemporaryKey('acme'),
        _throwsKey('tenant_kek.not_enabled'),
      );
      await encryption.enable('acme', ownReference);
      await expectLater(
        encryption.setTemporaryKey('acme'),
        _throwsKey('tenant_kek.own_key_available'),
      );
    });

    test('EK-2: stands in while the own key is revoked: new values seal and '
        'open, the old ones stay unreadable', () async {
      await encryption.enable('acme', ownReference);
      final before = await encryption.seal('acme', 'old', 'old key');
      own.revoked = true;
      encryption.forget();
      final fingerprint = await encryption.setTemporaryKey(
        'acme',
        setBy: 'admin-1',
      );
      final kept = await materials.read(
        'acme',
        TomTenantKekMaterialKind.temporaryKey,
      );
      expect(kept!.fingerprint, fingerprint);
      expect(kept.setBy, 'admin-1');
      final record = await store.read('acme');
      expect(record!.isTemporary, isTrue);
      expect(record.reference.kind, TomTenantKeyEncryption.temporaryKind);
      expect(record.standsInFor!.id, 'own');
      final sealed = await encryption.seal('acme', 'new', 'new key');
      encryption.forget();
      expect(await encryption.open('acme', 'new', sealed), 'new key');
      await expectLater(
        encryption.open('acme', 'old', before),
        _throwsKey('tenant_kek.unreadable'),
      );
      final check = await encryption.check('acme');
      expect(check.status, TomTenantKekStatus.available);
      expect(check.isTemporary, isTrue);
      expect(check.temporarySince, isNotNull);
    });

    test('EK-3: an emergency key given replaces the one before and keeps the '
        'data key', () async {
      await encryption.enable('acme', ownReference);
      own.revoked = true;
      await encryption.setTemporaryKey('acme');
      final sealed = await encryption.seal('acme', 'kid', 'k');
      final given = TomProtectedValue.fromBytes(
        Uint8List.fromList(List.filled(32, 9)),
      );
      final fingerprint = await encryption.setTemporaryKey('acme', key: given);
      expect(fingerprint, given.digest);
      encryption.forget();
      expect(await encryption.open('acme', 'kid', sealed), 'k');
      await expectLater(
        encryption.setTemporaryKey(
          'acme',
          key: TomProtectedValue.fromBytes(Uint8List(16)),
        ),
        _throwsKey('tenant_kek.unreadable'),
      );
    });

    test('EK-4: gives way to the own key once it answered for the stability '
        'period without interruption', () async {
      await encryption.enable('acme', ownReference);
      own.revoked = true;
      await encryption.setTemporaryKey('acme');
      final sealed = await encryption.seal('acme', 'kid', 'k');
      const stability = Duration(hours: 24);

      expect(
        await encryption.tryReturn('acme', stability: stability),
        TomTenantKekReturn.ownKeyFailing,
      );
      own.revoked = false;
      expect(
        await encryption.tryReturn('acme', stability: stability),
        TomTenantKekReturn.waiting,
      );
      now = now.add(const Duration(hours: 12));
      own.revoked = true;
      expect(
        await encryption.tryReturn('acme', stability: stability),
        TomTenantKekReturn.ownKeyFailing,
      );
      own.revoked = false;
      expect(
        await encryption.tryReturn('acme', stability: stability),
        TomTenantKekReturn.waiting,
      );
      now = now.add(const Duration(hours: 23));
      expect(
        await encryption.tryReturn('acme', stability: stability),
        TomTenantKekReturn.waiting,
      );
      now = now.add(const Duration(hours: 1));
      expect(
        await encryption.tryReturn('acme', stability: stability),
        TomTenantKekReturn.returned,
      );

      final record = await store.read('acme');
      expect(record!.isTemporary, isFalse);
      expect(record.reference.id, 'own');
      expect(
        await materials.read('acme', TomTenantKekMaterialKind.temporaryKey),
        isNull,
      );
      encryption.forget();
      expect(await encryption.open('acme', 'kid', sealed), 'k');
      expect(
        await encryption.tryReturn('acme', stability: stability),
        TomTenantKekReturn.notTemporary,
      );
    });

    test('EK-5: a key of the tenant\'s own set meanwhile ends the emergency '
        'key at once', () async {
      await encryption.enable('acme', ownReference);
      own.revoked = true;
      await encryption.setTemporaryKey('acme');
      final sealed = await encryption.seal('acme', 'kid', 'k');
      final other = _KmsKey('other');
      final moving = TomTenantKeyEncryption(
        store: store,
        materials: materials,
        keyFor: (reference) async => reference.id == 'other' ? other : own,
        clock: () => now,
      );
      await moving.rewrap(
        'acme',
        to: TomTenantKekReference(kind: 'test-kms', id: 'other'),
      );
      expect((await store.read('acme'))!.isTemporary, isFalse);
      expect(
        await materials.read('acme', TomTenantKekMaterialKind.temporaryKey),
        isNull,
      );
      moving.forget();
      expect(await moving.open('acme', 'kid', sealed), 'k');
    });

    test('EK-6: the return job is planned once per tenant', () {
      final job = encryption.returnJob(
        schedule: TomCronSchedule('*/15 * * * *'),
        stabilityFor: (_) => const Duration(hours: 24),
      );
      expect(job.name, TomTenantKeyEncryption.returnJobName);
      expect(job.tenants, isNotNull);
    });

    test(
      'EK-7: disabling the tenant\'s key deletes its key material',
      () async {
        await encryption.enable('acme', ownReference);
        own.revoked = true;
        await encryption.setTemporaryKey('acme');
        await encryption.disable('acme');
        expect(
          await materials.read('acme', TomTenantKekMaterialKind.temporaryKey),
          isNull,
        );
      },
    );
  });
}
