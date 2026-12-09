/// Secret references in a server's configuration: a reference takes the
/// precedence of the source it was written in, a reference never loaded is
/// refused, and the server's configuration provider is what a secrets
/// provider reads its own settings from.
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.dart' show FixtureRequiredConfig;
import 'fixtures/reflection_fixture.reflection.dart';

Matcher _refused(String key) =>
    throwsA(isA<TomSecretsException>().having((e) => e.key, 'key', key));

void _resources(Map<String, dynamic> resources) =>
    TomServerConfigResourceProvider.setServerConfigProvider(
      TomServerConfigResourceProvider.from(resources),
    );

void main() {
  setUpAll(initializeReflection);
  tearDown(TomSecrets.reset);

  group('resolving configuration', () {
    setUp(() {
      TomSecrets.register(
        TomMapSecretsProvider('vault', {
          'secret/data/billing': {'jwt': 'jwt-from-vault', 'db': 'db-pass'},
          'secret/data/other': 'plain-secret',
        }),
      );
    });

    test('a reference in a resource becomes the secret', () async {
      _resources({
        'dbUrl': 'secret:vault:secret/data/billing#db',
        'label': 'plain',
      });
      await TomSecrets.load(TomBaseServerConfiguration.collectSources([]));
      final config = FixtureRequiredConfig([]);
      expect(config.dbUrl, 'db-pass');
      expect(config.label, 'plain');
    });

    test(
      'a secret keeps the precedence of the source it was written in',
      () async {
        // The resource names a secret; the command line, which outranks
        // resources, names a plain value — and wins.
        _resources({'dbUrl': 'secret:vault:secret/data/billing#db'});
        final args = ['dbUrl=from-the-command-line'];
        await TomSecrets.load(TomBaseServerConfiguration.collectSources(args));
        expect(FixtureRequiredConfig(args).dbUrl, 'from-the-command-line');
        // And the reverse: a reference on the command line outranks a plain
        // resource value.
        _resources({'dbUrl': 'from-the-resource'});
        final secretArgs = ['dbUrl=secret:vault:secret/data/other'];
        await TomSecrets.load(
          TomBaseServerConfiguration.collectSources(secretArgs),
        );
        expect(FixtureRequiredConfig(secretArgs).dbUrl, 'plain-secret');
      },
    );

    test('a reference that was never loaded is refused, never passed on', () {
      _resources({'dbUrl': 'secret:vault:secret/data/billing#db'});
      expect(
        () => FixtureRequiredConfig([]),
        _refused('secrets.reference.unresolved'),
      );
    });
  });

  group('the configuration a secrets provider reads', () {
    tearDown(() {
      TomServerConfigResourceProvider.loader = null;
      _resources({});
    });

    test('an installed provider is what TomSecretsConfiguration.current '
        'answers from', () {
      _resources({
        'secrets': {
          'vault': {'address': 'https://vault:8200'},
        },
      });
      final current = TomSecretsConfiguration.current;
      expect(current, same(TomServerConfigResourceProvider.getServerConfig()));
      expect(current.exists('secrets.vault.address'), isTrue);
      expect(current.get('secrets.vault.address'), 'https://vault:8200');
      // A provider installed later is read from then on.
      _resources({'secrets': 'replaced'});
      expect(TomSecretsConfiguration.current.get('secrets'), 'replaced');
    });

    test(
      'setting a loader installs the server configuration as the source',
      () {
        TomSecretsConfiguration.source = null;
        TomServerConfigResourceProvider.loader = () => {'seeded': 'yes'};
        expect(
          TomSecretsConfiguration.current,
          same(TomServerConfigResourceProvider.getServerConfig()),
        );
      },
    );
  });
}
