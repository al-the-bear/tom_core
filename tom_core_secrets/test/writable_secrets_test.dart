/// The write side of the secrets port, on the map provider: a put makes a
/// new version with the writer's label, a reference reads it back (a map of
/// fields by `#field`), listing filters by labels and prefix, a delete says
/// whether there was a secret, a value of another type is refused; bytes
/// are a value too, kept as bytes and read back as UTF-8 text.
library;

import 'package:test/test.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

void main() {
  test('WR-01: put, read back, version, writer label', () async {
    final store = TomMapSecretsProvider('map', {}, writer: 'tsm-host1');
    final first = await store.putSecret(
      'prod/db',
      {'user': 'u', 'password': 'p1'},
      labels: {'app': 'billing', TomWritableSecretsProvider.writerLabel: 'x'},
    );
    expect(first.version, '1');
    final second = await store.putSecret(
      'prod/db',
      {'user': 'u', 'password': 'p2'},
      labels: {'app': 'billing'},
    );
    expect(second.version, '2');
    final payload = await store.fetch(
      const TomSecretReference('map', 'prod/db'),
    );
    expect(payload.version, '2');
    expect(
      payload.valueOf(const TomSecretReference('map', 'prod/db', 'password')),
      'p2',
    );
    expect(store.labels['prod/db'], {
      'app': 'billing',
      'tom-writer': 'tsm-host1',
    });
  });

  test('WR-02: list by labels and prefix; delete', () async {
    final store = TomMapSecretsProvider('map', {
      'other/x': 'foreign',
    }, writer: 'w');
    await store.putSecret('prod/a', 'A', labels: {'app': 'one'});
    await store.putSecret('prod/b', 'B', labels: {'app': 'two'});
    expect(
      (await store.listSecrets(labels: {'tom-writer': 'w'})).map((l) => l.path),
      ['prod/a', 'prod/b'],
    );
    final one = await store.listSecrets(labels: {'app': 'one'});
    expect(one.single.path, 'prod/a');
    expect(one.single.writer, 'w');
    expect((await store.listSecrets(prefix: 'other/')).single.labels, isEmpty);
    expect(await store.deleteSecret('prod/a'), isTrue);
    expect(await store.deleteSecret('prod/a'), isFalse);
    await expectLater(
      store.fetch(const TomSecretReference('map', 'prod/a')),
      throwsA(
        isA<TomSecretsException>().having(
          (e) => e.key,
          'key',
          'secrets.fetch.not_found',
        ),
      ),
    );
  });

  test('WR-03: a value of another type is invalid', () async {
    final store = TomMapSecretsProvider('map', {});
    await expectLater(
      store.putSecret('x', 42),
      throwsA(
        isA<TomSecretsException>().having(
          (e) => e.key,
          'key',
          'secrets.write.invalid',
        ),
      ),
    );
    expect(tomWriterLabels({'a': 'b'}, 'me'), {'a': 'b', 'tom-writer': 'me'});
    expect(tomLabelsMatch({'a': 'b', 'c': 'd'}, {'a': 'b'}), isTrue);
    expect(tomLabelsMatch({'a': 'b'}, {'a': 'c'}), isFalse);
  });

  group('a value that is bytes', () {
    test('WR-04: the forms a put takes, and none other', () {
      expect(tomSecretValueForm('x'), TomSecretValueForm.text);
      expect(tomSecretValueForm({'a': 'b'}), TomSecretValueForm.fields);
      expect(tomSecretValueForm([0, 255]), TomSecretValueForm.bytes);
      expect(
        tomSecretValueForm({
          'a': [1],
        }),
        TomSecretValueForm.byteFields,
      );
      expect(tomSecretValueForm([256]), isNull, reason: 'a byte is 0 to 255');
      expect(tomSecretValueForm([-1]), isNull);
      expect(tomSecretValueForm(<String, Object>{'a': 'b'}), isNull);
      expect(tomSecretValueForm(42), isNull);
    });

    test('WR-05: bytes are kept as written, and read back as text when they '
        'are UTF-8', () async {
      final store = TomMapSecretsProvider('map', {});
      final keystore = [0x30, 0x82, 0xff, 0x00];
      await store.putSecret('tls/keystore', keystore);
      expect(store.secrets['tls/keystore'], keystore);
      keystore[0] = 0;
      expect(
        (store.secrets['tls/keystore']! as List<int>).first,
        0x30,
        reason: 'a copy is kept',
      );
      await expectLater(
        store.fetch(TomSecretReference.parse('secret:map:tls/keystore')),
        throwsA(
          isA<TomSecretsException>().having(
            (e) => e.key,
            'key',
            'secrets.fetch.binary_not_text',
          ),
        ),
      );

      await store.putSecret('tls/pair', {
        'cert': [0x68, 0x69],
      });
      final payload = await store.fetch(
        TomSecretReference.parse('secret:map:tls/pair#cert'),
      );
      expect(
        payload.valueOf(TomSecretReference.parse('secret:map:tls/pair#cert')),
        'hi',
      );
    });

    test('WR-06: a store that cannot hold a form says which it takes', () {
      final refused = tomSecretValueRefused('ssm', 'p', [1, 2]);
      expect(refused.key, 'secrets.write.invalid');
      expect(refused.parameters!['form'], 'bytes');
      expect(
        refused.defaultUserMessage,
        contains('as a String, a Map<String, String>'),
      );
      expect(refused.defaultUserMessage, isNot(contains('1, 2')));
      final unknown = tomSecretValueRefused('ssm', 'p', [300]);
      expect(unknown.parameters!.containsKey('form'), isFalse);
      expect(unknown.defaultUserMessage, contains('List<int>'));
    });
  });
}
