/// The write side of the secrets port, on the map provider: a put makes a
/// new version with the writer's label, a reference reads it back (a map of
/// fields by `#field`), listing filters by labels and prefix, a delete says
/// whether there was a secret, a value of another type is refused.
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
}
