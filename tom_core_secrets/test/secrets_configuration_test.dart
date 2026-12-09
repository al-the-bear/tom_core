/// The configuration a secrets provider reads its own settings from.
library;

import 'package:test/test.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

void main() {
  tearDown(() => TomSecretsConfiguration.source = null);

  group('TomSecretsConfiguration.from', () {
    final config = TomSecretsConfiguration.from({
      'secrets': {
        'vault': {'address': 'https://vault:8200'},
      },
      'flat.key': 'flat',
      'cleared': null,
    });

    test('a dotted key reads a path into nested maps', () {
      expect(config.exists('secrets.vault'), isTrue);
      expect(config.get('secrets.vault'), {'address': 'https://vault:8200'});
      expect(config.get('secrets.vault.address'), 'https://vault:8200');
    });

    test('a key the path does not reach is read as a top-level key', () {
      expect(config.exists('flat.key'), isTrue);
      expect(config.get('flat.key'), 'flat');
    });

    test('a key configured as null exists; an unknown key does not', () {
      expect(config.exists('cleared'), isTrue);
      expect(config.get('cleared'), isNull);
      expect(config.exists('secrets.aws'), isFalse);
      expect(config.exists('missing'), isFalse);
    });
  });

  group('TomSecretsConfiguration.current', () {
    test('is empty while no source is installed', () {
      expect(TomSecretsConfiguration.current.exists('secrets'), isFalse);
    });

    test('answers from the installed source, asked on every read', () {
      var values = <String, Object?>{'secrets': 'first'};
      TomSecretsConfiguration.source = () =>
          TomSecretsConfiguration.from(values);
      expect(TomSecretsConfiguration.current.get('secrets'), 'first');
      values = {'secrets': 'second'};
      expect(TomSecretsConfiguration.current.get('secrets'), 'second');
    });
  });
}
