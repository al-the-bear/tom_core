/// The kinds of key-encryption key provider packages register.
library;

import 'package:test/test.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

class _FixedKey implements TomKeyEncryptionKey {
  _FixedKey(this.id);

  @override
  final String id;

  @override
  Future<List<int>> wrap(List<int> dataKey, {required String keyId}) async =>
      dataKey.reversed.toList();

  @override
  Future<List<int>> unwrap(List<int> wrapped, {required String keyId}) async =>
      wrapped.reversed.toList();
}

void main() {
  test('a registered kind builds its key from the entry; registering it '
      'again replaces the factory', () async {
    TomKeyEncryptionKeyKinds.register(
      'test-kms',
      (id, settings) async => _FixedKey('$id-first'),
    );
    TomKeyEncryptionKeyKinds.register(
      'test-kms',
      (id, settings) async => _FixedKey('$id/${settings['keyName']}'),
    );
    expect(TomKeyEncryptionKeyKinds.kinds, contains('test-kms'));
    final key = await TomKeyEncryptionKeyKinds.factoryFor('test-kms')!(
      'kms-1',
      {'keyName': 'orders'},
    );
    expect(key.id, 'kms-1/orders');
    final wrapped = await key.wrap([1, 2, 3], keyId: 'd1');
    expect(await key.unwrap(wrapped, keyId: 'd1'), [1, 2, 3]);
  });

  test('a kind registered as taking a credential says so; registering it '
      'again without the flag takes it back', () {
    expect(TomKeyEncryptionKeyKinds.credentialSetting, 'credential');
    TomKeyEncryptionKeyKinds.register(
      'test-hsm',
      (id, settings) async => _FixedKey(id),
      takesCredential: true,
    );
    expect(TomKeyEncryptionKeyKinds.takesCredential('test-hsm'), isTrue);
    TomKeyEncryptionKeyKinds.register(
      'test-hsm',
      (id, settings) async => _FixedKey(id),
    );
    expect(TomKeyEncryptionKeyKinds.takesCredential('test-hsm'), isFalse);
    expect(TomKeyEncryptionKeyKinds.takesCredential('no-such-kms'), isFalse);
  });

  test('an unregistered kind has no factory', () {
    expect(TomKeyEncryptionKeyKinds.factoryFor('no-such-kms'), isNull);
  });

  test('the application key kind and an empty kind cannot be registered', () {
    for (final kind in [TomKeyEncryptionKeyKinds.applicationKeyKind, '']) {
      expect(
        () => TomKeyEncryptionKeyKinds.register(
          kind,
          (id, settings) async => _FixedKey(id),
        ),
        throwsA(
          isA<TomSecretsException>().having(
            (e) => e.key,
            'key',
            'secrets.kek.kind_reserved',
          ),
        ),
      );
    }
    expect(
      TomKeyEncryptionKeyKinds.kinds,
      isNot(contains(TomKeyEncryptionKeyKinds.applicationKeyKind)),
    );
  });
}
