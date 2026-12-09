// ignore_for_file: avoid_print
/// Secret references resolved through a provider, a rotation reaching a
/// watcher, a store of one's own, the configuration a provider reads, and a
/// key-encryption key kind — the secrets port without a server.
///
/// Run with `dart run example/secrets_example.dart`. Every step checks its own
/// result and the run fails when one does not hold.
library;

import 'package:tom_core_secrets/tom_core_secrets.dart';

void check(bool ok, String expectation) {
  if (!ok) throw StateError('example check failed: $expectation');
}

/// A store of one's own: everything a provider is.
class PrefixProvider implements TomSecretsProvider {
  @override
  String get name => 'prefix';

  @override
  Future<TomSecretPayload> fetch(TomSecretReference reference) async =>
      TomSecretPayload('hello ${reference.path}', version: '1');

  @override
  Future<void> close() async {}
}

/// A key-encryption key that only reverses the bytes — enough to show the
/// kind registry, never for use.
class ReversingKey implements TomKeyEncryptionKey {
  ReversingKey(this.id);

  @override
  final String id;

  @override
  Future<List<int>> wrap(List<int> dataKey, {required String keyId}) async =>
      dataKey.reversed.toList();

  @override
  Future<List<int>> unwrap(List<int> wrapped, {required String keyId}) async =>
      wrapped.reversed.toList();
}

Future<void> main() async {
  final vault = TomMapSecretsProvider('vault', {
    'secret/data/billing': {'password': 'pw-1', 'user': 'billing'},
  });
  TomSecrets.register(vault);
  TomSecrets.register(PrefixProvider());

  // 1. Every reference in the values is loaded, each provider path once.
  final values = {
    'dbPassword': 'secret:vault:secret/data/billing#password',
    'dbUser': 'secret:vault:secret/data/billing#user',
    'greeting': 'secret:prefix:world',
    'label': 'plain values pass through',
  };
  await TomSecrets.load(values);
  print('1. loaded ${TomSecrets.references.length} references');
  check(TomSecrets.references.length == 3, 'three references were loaded');

  // 2. Substituted, the values hold the secrets and never the references.
  final resolved = TomSecrets.substitute(values) as Map;
  print('2. dbUser=${resolved['dbUser']}, greeting=${resolved['greeting']}');
  check(resolved['dbPassword'] == 'pw-1', 'a field of a secret is substituted');
  check(resolved['greeting'] == 'hello world', 'a store of one\'s own answers');
  check(resolved['label'] == 'plain values pass through', 'plain values stay');

  // 3. A rotation reaches the watcher of the reference that changed.
  String? rotated;
  final subscription = TomSecrets.watch(
    'secret:vault:secret/data/billing#password',
    (value) => rotated = value,
  );
  vault.secrets['secret/data/billing'] = {'password': 'pw-2', 'user': 'b'};
  final refresh = await TomSecrets.refresh();
  subscription.cancel();
  print('3. changed: ${refresh.changed.join(', ')}');
  check(rotated == 'pw-2', 'the watcher received the rotated value');

  // 4. A provider reads its own settings from the configuration it is given,
  //    or from TomSecretsConfiguration.current — a server installs its own.
  TomSecretsConfiguration.source = () => TomSecretsConfiguration.from({
    'secrets': {
      'vault': {'address': 'https://vault.internal:8200'},
    },
  });
  final address = TomSecretsConfiguration.current.get('secrets.vault.address');
  print('4. secrets.vault.address=$address');
  check(address == 'https://vault.internal:8200', 'the configuration answers');
  TomSecretsConfiguration.source = null;

  // 5. A key-management service's package registers its kind of
  //    key-encryption key; field encryption builds an entry of that kind.
  TomKeyEncryptionKeyKinds.register(
    'reversing',
    (id, settings) async => ReversingKey(id),
  );
  final key = await TomKeyEncryptionKeyKinds.factoryFor('reversing')!(
    'kek-1',
    const {},
  );
  final wrapped = await key.wrap([1, 2, 3], keyId: 'data-1');
  print('5. kinds: ${TomKeyEncryptionKeyKinds.kinds.join(', ')}');
  check(
    (await key.unwrap(wrapped, keyId: 'data-1')).join(',') == '1,2,3',
    'the registered kind wraps and unwraps',
  );

  await TomSecrets.reset();
}
