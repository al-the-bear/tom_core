// The text and configuration providers over a resource hierarchy, the
// hierarchy without a locale chain, and the authorization file read from
// stems.
import 'dart:async';

import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

TomMemoryResourceSource _texts() => TomMemoryResourceSource({
  'tom_default.json': {
    'common': {'ok': 'OK', 'cancel': 'Cancel'},
  },
  'tom_default_de.json': {
    'common': {'ok': 'OK', 'cancel': 'Abbrechen'},
  },
  'app.json': {
    'title': 'Forge',
    'greeting': r'Hello ${name}, @{common.cancel@tom_default}',
    'cancel': '@ref:common.cancel@tom_default',
  },
  'app_de.json': {'title': 'Schmiede', 'greeting': r'Hallo ${name}'},
  'app@EU.json': {'title': 'Forge Europe'},
});

/// Waits until [condition] holds, checking after every pending event.
Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue, reason: 'the condition never held');
}

void main() {
  tearDown(() {
    TomResourceContext.reset();
    TomTextResourceProvider.clearAppResourceProvider();
    TomConfigResourceProvider.clearAppConfigProvider();
  });

  group('the text provider over a hierarchy', () {
    test(
      'PH-TXT-01: lookups read the tree of the context it was built for',
      () async {
        TomResourceContext.setLocale('de');
        final provider = await TomTextResourceProvider.fromHierarchy(
          TomResourceHierarchy(['app'], source: _texts()),
        );
        expect(provider.getText('title'), 'Schmiede');
        expect(provider.hierarchy, isNotNull);
        expect(provider.tree!.language, 'de');
        expect(provider.getTextOrNull('missing'), isNull);
      },
    );

    test('PH-TXT-02: a locale switch loads the new tree and bumps the revision '
        'once it is there', () async {
      final provider = await TomTextResourceProvider.fromHierarchy(
        TomResourceHierarchy(['app'], source: _texts()),
      );
      TomTextResourceProvider.setAppResourceProvider(provider);
      expect(provider.getText('title'), 'Forge');
      final before = ~TomTextResourceProvider.appResourcesRevision;
      TomResourceContext.setLocale('de');
      // Announced at once (the context changed) and again with the new tree.
      await _until(() => provider.getText('title') == 'Schmiede');
      expect(
        ~TomTextResourceProvider.appResourcesRevision,
        greaterThanOrEqualTo(before + 2),
      );
    });

    test('PH-TXT-03: a context change of the application picks its context '
        'stems', () async {
      TomResourceContext.setHierarchy(['region']);
      final provider = await TomTextResourceProvider.fromHierarchy(
        TomResourceHierarchy(['app'], source: _texts()),
      );
      TomTextResourceProvider.setAppResourceProvider(provider);
      TomResourceContext.setApplication({'region': 'EU'});
      await _until(() => provider.getText('title') == 'Forge Europe');
    });

    test('PH-TXT-04: a request under its own context prepares its tree; the '
        'application keeps its own', () async {
      final provider = await TomTextResourceProvider.fromHierarchy(
        TomResourceHierarchy(['app'], source: _texts()),
      );
      final inRequest = await TomResourceContext.run(
        {'language': 'de'},
        () async {
          await provider.prepare();
          return provider.getText('title');
        },
      );
      expect(inRequest, 'Schmiede');
      expect(provider.getText('title'), 'Forge');
      // Before its tree is prepared, a context reads the application's.
      expect(
        TomResourceContext.run({
          'language': 'fr',
        }, () => provider.getText('title')),
        'Forge',
      );
    });

    test('PH-TXT-05: texts render through the engine, named hierarchies '
        'included', () async {
      TomResourceContext.setLocale('de');
      final provider = await TomTextResourceProvider.fromHierarchy(
        TomResourceHierarchy(['app'], source: _texts()),
      );
      TomTextResourceProvider.setAppResourceProvider(provider);
      expect(provider.getText('cancel'), 'Abbrechen');
      expect(provider.getHierarchyTextOrNull('common.ok', 'tom_default'), 'OK');
      TomResourceContext.setLocale('en');
      await _until(() => provider.getText('title') == 'Forge');
      expect(
        TomTextTemplate.renderText(
          provider.getText('greeting'),
          key: 'greeting',
          params: {'name': 'Erin'},
        ),
        'Hello Erin, Cancel',
      );
      expect(
        TomTexts().text('greeting', params: {'name': 'Ada'}),
        'Hello Ada, Cancel',
      );
    });

    test('PH-TXT-06: assigning a map replaces the hierarchy', () async {
      final provider = await TomTextResourceProvider.fromHierarchy(
        TomResourceHierarchy(['app'], source: _texts()),
      );
      provider.resources = {'title': 'Plain'};
      expect(provider.hierarchy, isNull);
      expect(provider.getText('title'), 'Plain');
      expect(await provider.prepare(), isNull);
    });

    test(
      'PH-TXT-07: a context whose tree fails keeps the previous one',
      () async {
        final source = _texts()..put('app_fr.json', {'title': '@ref:nowhere'});
        final provider = await TomTextResourceProvider.fromHierarchy(
          TomResourceHierarchy(['app'], source: source),
        );
        TomTextResourceProvider.setAppResourceProvider(provider);
        TomResourceContext.setLocale('fr');
        await expectLater(
          provider.prepare(),
          throwsA(isA<TomResourceStructureException>()),
        );
        expect(provider.getText('title'), 'Forge');
      },
    );
  });

  group('the configuration provider over a hierarchy', () {
    final source = TomMemoryResourceSource({
      'config.yaml':
          'api:\n  timeout: 30\n  url: "@ref:defaults.url"\n'
          'defaults:\n  url: https://example.com\n'
          r'banner: "Hello ${name}"'
          '\n',
      'config_de.yaml': 'api:\n  timeout: 99\n',
      'config_local.yaml': 'api:\n  timeout: 5\n',
      'config@EU.yaml': 'api:\n  url: https://eu.example.com\n',
    });

    test('PH-CFG-01: stems without a locale chain; directives resolved; '
        'values never rendered', () async {
      TomResourceContext.setLocale('de');
      final config = await TomConfigResourceProvider.fromHierarchy(
        TomResourceHierarchy(
          ['config', 'config_local'],
          source: source,
          localized: false,
        ),
      );
      expect(config.getObjectOrNull('api.timeout'), 5);
      expect(config.getObjectOrNull('api.url'), 'https://example.com');
      expect(config.getObjectOrNull('banner'), r'Hello ${name}');
    });

    test('PH-CFG-02: context stems apply; one tree per context path, '
        'whatever the locale', () async {
      final hierarchy = TomResourceHierarchy(
        ['config'],
        source: source,
        localized: false,
      );
      TomResourceContext.setHierarchy(['region']);
      final config = await TomConfigResourceProvider.fromHierarchy(hierarchy);
      TomConfigResourceProvider.setAppConfigProvider(config);
      TomResourceContext.setApplication({'region': 'EU'});
      await _until(
        () => config.getObjectOrNull('api.url') == 'https://eu.example.com',
      );
      final en = await hierarchy.loadFor(language: 'en', contextPath: ['EU']);
      final de = await hierarchy.loadFor(language: 'de', contextPath: ['EU']);
      expect(identical(en, de), isTrue);
      expect(de.files, ['memory:config.yaml', 'memory:config@EU.yaml']);
    });
  });

  group('authorization from stems', () {
    test('PH-AUTH-01: the package file, the application file and a context '
        'stem merge; @ref (into a named hierarchy) and @remove apply; no '
        'locale chain', () async {
      final source = TomMemoryResourceSource({
        'files_auth.json': {
          'catalogue': {
            'files': {
              'actions': {
                'renameAction': {
                  'tags': ['edit'],
                },
                'deleteAction': {
                  'tags': ['destructive'],
                },
                'oldAction': <String, dynamic>{},
              },
            },
          },
        },
        'app_auth.json': {
          'catalogue': {
            'files': {
              'actions': {'oldAction': '@remove'},
            },
          },
          'policy': {
            'roles': {'viewer': '@ref:roles.viewer@shared_roles'},
          },
        },
        'shared_roles.json': {
          'roles': {
            'viewer': {
              'fallback': 'default',
              'paths': {'files.*': 'read'},
            },
          },
        },
        'app_auth_de.json': {
          'policy': {'roles': '@remove'},
        },
        'app_auth@4711.json': {
          'policy': {
            'roles': {
              // A map replaces the reference below it, so the dealer's
              // role takes the shared one and states its own paths.
              'viewer': {
                '...': '@ref:roles.viewer@shared_roles',
                'paths': {
                  'files.*': 'read',
                  'files.actions.renameAction': 'full',
                },
              },
            },
          },
        },
      });
      TomResourceContext.setLocale('de');
      final plain = await TomCatalogueAuthorization.loadHierarchy([
        'files_auth',
        'app_auth',
      ], source: source);
      expect(plain.declares('files.actions.oldAction'), isFalse);
      expect(
        plain.resolve('files.actions.deleteAction', ['viewer']),
        TomAuthState.read,
      );
      TomResourceContext.setHierarchy(['dealer']);
      final dealer = await TomResourceContext.run(
        {'dealer': '4711'},
        () => TomCatalogueAuthorization.loadHierarchy([
          'files_auth',
          'app_auth',
        ], source: source),
      );
      expect(
        dealer.resolve('files.actions.renameAction', ['viewer']),
        TomAuthState.full,
      );
      expect(
        dealer.resolve('files.actions.deleteAction', ['viewer']),
        TomAuthState.read,
      );
    });

    test(
      'PH-AUTH-02: a tree that is no authorization file names the stems',
      () async {
        final source = TomMemoryResourceSource({
          'app_auth.json': {'unknown': true},
        });
        await expectLater(
          TomCatalogueAuthorization.loadHierarchy(['app_auth'], source: source),
          throwsA(
            isA<TomCatalogueAuthorizationException>().having(
              (e) => e.path,
              'path',
              startsWith('app_auth: '),
            ),
          ),
        );
      },
    );
  });
}
