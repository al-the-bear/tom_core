/// A tenant's own key-encryption key without a database or a key service:
/// sealing, the bounded cache and its background renewal, the check, the
/// reports of a revoked or unreachable key, and the re-wrap.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

/// What the tenant's key service does on the next call.
enum _Service { answers, refuses, down, failing }

/// A tenant's key in a key service the test controls: it counts the unwraps
/// and can be revoked, taken down or made to fail.
class _TenantKey implements TomKeyEncryptionKey {
  _TenantKey(this.id, int seed)
    : _key = TomAesKeyEncryptionKey(id, List.filled(32, seed));

  @override
  final String id;
  final TomAesKeyEncryptionKey _key;
  _Service service = _Service.answers;
  int wraps = 0, unwraps = 0;

  void _call() {
    switch (service) {
      case _Service.answers:
        return;
      case _Service.refuses:
        throw TomSecretsException(
          'secrets.kek.failed',
          'KMS refused Decrypt: 400 DisabledException',
          parameters: {'status': 400},
        );
      case _Service.down:
        throw const SocketException('connection refused');
      case _Service.failing:
        throw TomSecretsException(
          'secrets.kek.failed',
          'KMS answered 503',
          parameters: {'status': 503},
        );
    }
  }

  @override
  Future<List<int>> wrap(List<int> dataKey, {required String keyId}) async {
    _call();
    wraps++;
    return _key.wrap(dataKey, keyId: keyId);
  }

  @override
  Future<List<int>> unwrap(List<int> wrapped, {required String keyId}) async {
    _call();
    unwraps++;
    return _key.unwrap(wrapped, keyId: keyId);
  }
}

void main() {
  late Map<String, _TenantKey> keys;
  late DateTime now;
  late List<TomTenantKekUnavailable> reports;
  late TomTenantKeyEncryption encryption;

  TomTenantKekReference reference(String id) => TomTenantKekReference(
    kind: 'test-kms',
    id: id,
    settings: {'keyName': id},
  );

  setUp(() {
    keys = {
      'acme-1': _TenantKey('acme-1', 1),
      'acme-2': _TenantKey('acme-2', 2),
    };
    now = DateTime.utc(2026, 12, 21, 12);
    reports = [];
    encryption = TomTenantKeyEncryption(
      store: TomMemoryTenantKekStore(),
      keyFor: (reference) async => keys[reference.id]!,
      clock: () => now,
    );
    encryption.onUnavailable(reports.add);
  });

  group('TomTenantKekReference', () {
    test('a credential in the settings is refused', () {
      for (final setting in [
        'secretAccessKey',
        'clientSecret',
        'token',
        'sessionToken',
        'userPin',
      ]) {
        expect(
          () => TomTenantKekReference(
            kind: 'aws-kms',
            id: 'k',
            settings: {setting: 'x'},
          ),
          _throwsKey('tenant_kek.credential_in_reference'),
        );
      }
      expect(
        TomTenantKekReference(
          kind: 'aws-kms',
          id: 'k',
          settings: {'kmsKeyId': 'alias/acme', 'region': 'eu-central-1'},
        ).settings,
        {'kmsKeyId': 'alias/acme', 'region': 'eu-central-1'},
      );
      // A PKCS #11 token's label names where the key is, not a credential.
      expect(
        TomTenantKekReference(
          kind: 'pkcs11',
          id: 'k',
          settings: {'tokenLabel': 'acme', 'keyLabel': 'kek'},
        ).settings,
        {'tokenLabel': 'acme', 'keyLabel': 'kek'},
      );
    });

    test('an unregistered kind is refused', () async {
      final registered = TomTenantKeyEncryption(
        store: TomMemoryTenantKekStore(),
      );
      await expectLater(
        registered.enable('acme', reference('acme-1')),
        _throwsKey('tenant_kek.unknown_kind'),
      );
    });
  });

  group('sealing', () {
    test('what is sealed for a tenant opens for it alone', () async {
      await encryption.enable('acme', reference('acme-1'));
      await encryption.enable('globex', reference('acme-2'));
      final sealed = await encryption.seal('acme', 'kid-1', 'private key');
      expect(TomTenantKeyEncryption.isSealed(sealed), isTrue);
      expect(sealed, isNot(contains('private key')));
      expect(await encryption.open('acme', 'kid-1', sealed), 'private key');
      await expectLater(
        encryption.open('acme', 'kid-2', sealed),
        _throwsKey('tenant_kek.unreadable'),
      );
      await expectLater(
        encryption.open('globex', 'kid-1', sealed),
        _throwsKey('tenant_kek.unreadable'),
      );
      await expectLater(
        encryption.open('initech', 'kid-1', sealed),
        _throwsKey('tenant_kek.not_enabled'),
      );
    });

    test('enabling a key the installation cannot reach fails, and records '
        'nothing', () async {
      keys['acme-1']!.service = _Service.refuses;
      await expectLater(
        encryption.enable('acme', reference('acme-1')),
        _throwsKey('tenant_kek.revoked'),
      );
      expect(await encryption.isEnabled('acme'), isFalse);
    });
  });

  group('the cache', () {
    test('a use within the cache time calls no key service', () async {
      await encryption.enable('acme', reference('acme-1'));
      final sealed = await encryption.seal('acme', 'kid', 'k');
      encryption.forget();
      await encryption.open('acme', 'kid', sealed);
      expect(keys['acme-1']!.unwraps, 2, reason: 'enable proves, then loads');
      now = now.add(const Duration(minutes: 14));
      await encryption.open('acme', 'kid', sealed);
      expect(keys['acme-1']!.unwraps, 2);
    });

    test('renews in the background before the time ends, so a sign-in does '
        'not wait', () async {
      await encryption.enable('acme', reference('acme-1'));
      final sealed = await encryption.seal('acme', 'kid', 'k');
      final key = keys['acme-1']!;
      final before = key.unwraps;
      now = now.add(const Duration(minutes: 12));
      await encryption.renewDue();
      expect(key.unwraps, before, reason: 'not yet due');
      now = now.add(const Duration(minutes: 1, seconds: 30));
      await encryption.renewDue();
      expect(key.unwraps, before + 1, reason: 'renewed in the background');
      now = now.add(const Duration(minutes: 10));
      await encryption.open('acme', 'kid', sealed);
      expect(key.unwraps, before + 1, reason: 'the use found a fresh key');
      expect(reports, isEmpty);
    });

    test('a tenant not in use is not renewed, and its key expires', () async {
      await encryption.enable('acme', reference('acme-1'));
      final key = keys['acme-1']!;
      final before = key.unwraps;
      now = now.add(const Duration(minutes: 14));
      encryption.forget();
      await encryption.enable('globex', reference('acme-2'));
      await encryption.renewDue();
      expect(key.unwraps, before);
    });

    test('a failed renewal keeps the key until its time ends, is reported, '
        'and the key is refused after', () async {
      await encryption.enable('acme', reference('acme-1'));
      final sealed = await encryption.seal('acme', 'kid', 'k');
      keys['acme-1']!.service = _Service.refuses;
      now = now.add(const Duration(minutes: 13, seconds: 30));
      await encryption.renewDue();
      expect(reports.single.status, TomTenantKekStatus.revoked);
      expect(reports.single.duringRenewal, isTrue);
      expect(await encryption.open('acme', 'kid', sealed), 'k');
      now = now.add(const Duration(minutes: 2));
      await expectLater(
        encryption.open('acme', 'kid', sealed),
        _throwsKey('tenant_kek.revoked'),
      );
      expect(reports.last.duringRenewal, isFalse);
      keys['acme-1']!.service = _Service.answers;
      expect(
        await encryption.open('acme', 'kid', sealed),
        'k',
        reason: 'a key is not lost: access granted again, it opens again',
      );
    });
  });

  group('the check', () {
    test('reports each state', () async {
      expect(
        (await encryption.check('acme')).status,
        TomTenantKekStatus.notEnabled,
      );
      await encryption.enable('acme', reference('acme-1'));
      expect((await encryption.check('acme')).ok, isTrue);
      final key = keys['acme-1']!;
      for (final (service, status) in [
        (_Service.refuses, TomTenantKekStatus.revoked),
        (_Service.down, TomTenantKekStatus.unreachable),
        (_Service.failing, TomTenantKekStatus.unreachable),
      ]) {
        key.service = service;
        final check = await encryption.check('acme');
        expect(check.status, status, reason: '$service');
        expect(check.ok, isFalse);
        expect(reports.last.status, status);
      }
    });
  });

  group('the re-wrap', () {
    test('after the tenant rotates, the same key wraps again', () async {
      final store = TomMemoryTenantKekStore();
      final rewrapping = TomTenantKeyEncryption(
        store: store,
        keyFor: (reference) async => keys[reference.id]!,
        clock: () => now,
      );
      await rewrapping.enable('acme', reference('acme-1'));
      final sealed = await rewrapping.seal('acme', 'kid', 'k');
      final before = (await store.read('acme'))!.wrappedDataKey;
      await rewrapping.rewrap('acme');
      final after = await store.read('acme');
      expect(after!.wrappedDataKey, isNot(before));
      expect(after.rewrappedAt, isNotNull);
      rewrapping.forget();
      expect(await rewrapping.open('acme', 'kid', sealed), 'k');
    });

    test('to a new key, after which the old one is not needed', () async {
      await encryption.enable('acme', reference('acme-1'));
      final sealed = await encryption.seal('acme', 'kid', 'k');
      await encryption.rewrap('acme', to: reference('acme-2'));
      keys['acme-1']!.service = _Service.refuses;
      encryption.forget();
      expect(await encryption.open('acme', 'kid', sealed), 'k');
      expect((await encryption.check('acme')).reference!.id, 'acme-2');
      await expectLater(
        encryption.rewrap('initech'),
        _throwsKey('tenant_kek.not_enabled'),
      );
    });

    test('the installation\'s job is planned once per tenant', () {
      final job = encryption.rewrapJob(schedule: TomCronSchedule('0 3 * * *'));
      expect(job.name, TomTenantKeyEncryption.rewrapJobName);
      expect(job.tenants, isNotNull);
      expect(job.tenants!.system, isFalse);
    });
  });
}
