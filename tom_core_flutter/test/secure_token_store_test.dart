/// `TomSecureTokenStore`: the session's refresh token kept in a secret store,
/// in memory only where none answers, and the session client resuming,
/// renewing and signing out through it.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_flutter/tom_core_flutter.dart';
// The in-memory store stands in for a keychain.
// ignore: invalid_use_of_visible_for_testing_member
import 'package:tom_core_storage/settings.dart' show TomInMemorySecretStore;

/// A keychain that does not answer (a Linux machine without a Secret
/// Service).
class _Unavailable implements TomSecretStore, TomSecretStoreAvailability {
  int calls = 0;

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<String?> read(String handle) async {
    calls++;
    return null;
  }

  @override
  Future<void> write(String handle, String secret) async => calls++;

  @override
  Future<void> delete(String handle) async => calls++;
}

void main() {
  test(
    'STS-1: the token is kept under its handle, replaced and deleted',
    () async {
      // ignore: invalid_use_of_visible_for_testing_member
      final secrets = TomInMemorySecretStore();
      final store = TomSecureTokenStore(secrets);
      expect(store.persists, isTrue);
      expect(await store.read(), isNull);
      await store.write('r1');
      expect(await secrets.read(TomSecureTokenStore.defaultHandle), 'r1');
      await store.write('r2');
      expect(await store.read(), 'r2');
      await store.delete();
      expect(await secrets.read(TomSecureTokenStore.defaultHandle), isNull);
    },
  );

  test('STS-2: a store that does not answer makes it memory only; the store '
      'is not used', () async {
    final unavailable = _Unavailable();
    final store = await TomSecureTokenStore.open(
      service: 'tom-core-flutter-test',
      secrets: unavailable,
    );
    expect(store.persists, isFalse);
    await store.write('r1');
    expect(await store.read(), 'r1');
    await store.delete();
    expect(await store.read(), isNull);
    expect(unavailable.calls, 0);
  });

  test('STS-3: a store that answers is used as it is', () async {
    // ignore: invalid_use_of_visible_for_testing_member
    final secrets = TomInMemorySecretStore();
    final store = await TomSecureTokenStore.open(
      service: 'tom-core-flutter-test',
      secrets: secrets,
      handle: 'acme.refresh',
    );
    expect(store.persists, isTrue);
    await store.write('r1');
    expect(await secrets.read('acme.refresh'), 'r1');
  });

  test('STS-4: memory only keeps nothing beyond the store object', () async {
    final first = TomSecureTokenStore.memory();
    await first.write('r1');
    expect(await TomSecureTokenStore.memory().read(), isNull);
  });
}
