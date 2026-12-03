// The key directive `<name>@<path>@<stem>` (its modes and options) and the
// deferred `@ref:` references, resolved at a read with its parameters and
// context, in texts, configuration and authorization files.
import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

Future<Map<String, dynamic>> _tree(
  Map<String, Object> files, {
  List<String> stems = const ['app'],
  bool localized = true,
}) async => (await TomResourceHierarchy(
  stems,
  source: TomMemoryResourceSource(files),
  localized: localized,
).loadFor(language: 'en')).values;

Future<Map<String, dynamic>> _app(Map<String, Object?> app) =>
    _tree({'app.json': app});

Matcher _structureError(String kind, {Object? detail, Object? key}) => throwsA(
  isA<TomResourceStructureException>()
      .having((e) => e.kind, 'kind', kind)
      .having((e) => e.detail, 'detail', detail ?? anything)
      .having((e) => e.resourceKey, 'resourceKey', key ?? anything),
);

const _buttons = {'ok': 'OK', 'cancel': 'Cancel', 'help': 'Help'};

void main() {
  tearDown(() {
    TomResourceContext.reset();
    TomTextResourceProvider.clearAppResourceProvider();
    TomConfigResourceProvider.clearAppConfigProvider();
  });

  group('the key directive: short forms', () {
    test('KD-01: "..." spreads the subtree into the holding map; a key the '
        'map has stays', () async {
      final tree = await _app({
        'common': {'buttons': _buttons},
        'dialog': {'ok': 'Fine', 'buttons@common.buttons@.': '...'},
      });
      expect(tree['dialog'], {
        'ok': 'Fine',
        'cancel': 'Cancel',
        'help': 'Help',
      });
    });

    test('KD-02: "...!" spreads with the source winning', () async {
      final tree = await _app({
        'common': {'buttons': _buttons},
        'dialog': {'ok': 'Fine', 'buttons@common.buttons@.': '...!'},
      });
      expect((tree['dialog'] as Map)['ok'], 'OK');
    });

    test(
      'KD-03: "@" takes the entry <name>; a missing entry is an error',
      () async {
        final tree = await _app({
          'common': {'buttons': _buttons},
          'dialog': {'ok@common.buttons@.': '@'},
        });
        expect(tree['dialog'], {'ok': 'OK'});
        await expectLater(
          _app({
            'common': {'buttons': _buttons},
            'dialog': {'apply@common.buttons@.': '@'},
          }),
          _structureError(
            'missing_target',
            key: 'dialog.apply@common.buttons@.',
          ),
        );
      },
    );

    test('KD-04: "=" takes the whole subtree as a copy', () async {
      final tree = await _app({
        'common': {'buttons': _buttons},
        'dialog': {'actions@common.buttons@.': '='},
      });
      expect((tree['dialog'] as Map)['actions'], _buttons);
      ((tree['dialog'] as Map)['actions'] as Map)['ok'] = 'changed';
      expect((tree['common'] as Map)['buttons'], _buttons);
    });

    test('KD-05: "<<" merges deeply under <name>, local wins', () async {
      final tree = await _app({
        'defaults': {
          'mail': {
            'from': 'noreply@x',
            'footer': {'line1': 'A', 'line2': 'B'},
          },
        },
        'mail': {
          'footer': {'line2': 'Mine'},
        },
        'mail@defaults.mail@.': '<<',
      });
      expect(tree['mail'], {
        'from': 'noreply@x',
        'footer': {'line1': 'A', 'line2': 'Mine'},
      });
    });

    test('KD-06: "<<!" merges with the source winning', () async {
      final tree = await _app({
        'defaults': {
          'settings': {
            'a': 1,
            'nested': {'b': 2, 'c': 3},
          },
        },
        'app': {
          'settings': {
            'a': 9,
            'nested': {'b': 9},
            'own': true,
          },
          'settings@defaults.settings@.': '<<!',
        },
      });
      expect((tree['app'] as Map)['settings'], {
        'a': 1,
        'nested': {'b': 2, 'c': 3},
        'own': true,
      });
    });

    test(
      'KD-07: "..<<" merges the subtree deeply into the holding map',
      () async {
        final tree = await _app({
          'base': {
            'mail': {'from': 'x', 'to': 'y'},
            'title': 'Base',
          },
          'screen': {
            'mail': {'to': 'mine'},
            'base@base@.': '..<<',
          },
        });
        expect(tree['screen'], {
          'mail': {'from': 'x', 'to': 'mine'},
          'title': 'Base',
        });
      },
    );

    test('KD-08: the directive key is gone from the built tree; ordinary keys '
        'with "@" stay', () async {
      final tree = await _app({
        'common': {'buttons': _buttons},
        'dialog': {
          'buttons@common.buttons@.': '...',
          'support@example.com': 'mail',
          '@D@2026-01-01': 'zoned',
          '@scope/name@1.0': 'npm',
        },
      });
      final dialog = tree['dialog'] as Map;
      expect(dialog.keys, isNot(contains('buttons@common.buttons@.')));
      expect(dialog['support@example.com'], 'mail');
      expect(dialog['@D@2026-01-01'], 'zoned');
      expect(dialog['@scope/name@1.0'], 'npm');
    });
  });

  group('the key directive: the long form', () {
    test(
      'KD-10: only, except and rename pick and rename the source keys',
      () async {
        final tree = await _app({
          'common': {'buttons': _buttons},
          'a': {
            'b@common.buttons@.': {
              'mode': 'spread',
              'only': ['ok', 'cancel'],
              'rename': {'ok': 'confirm'},
            },
          },
          'c': {
            'b@common.buttons@.': {
              'mode': 'spread',
              'except': ['help'],
            },
          },
        });
        expect(tree['a'], {'confirm': 'OK', 'cancel': 'Cancel'});
        expect(tree['c'], {'ok': 'OK', 'cancel': 'Cancel'});
      },
    );

    test('KD-11: lists replace, append or merge', () async {
      Future<Object?> origins(String rule) async {
        final tree = await _app({
          'base': {
            'origins': ['a', 'b'],
          },
          'server': {
            'origins': ['b', 'c'],
            'base@base@.': {'mode': 'deepSpread', 'lists': rule},
          },
        });
        return (tree['server'] as Map)['origins'];
      }

      expect(await origins('replace'), ['b', 'c']);
      expect(await origins('append'), ['b', 'c', 'a', 'b']);
      expect(await origins('merge'), ['b', 'c', 'a']);
    });

    test('KD-12: wins: source in the long form', () async {
      final tree = await _app({
        'common': {'buttons': _buttons},
        'dialog': {
          'ok': 'Fine',
          'b@common.buttons@.': {'mode': 'spread', 'wins': 'source'},
        },
      });
      expect((tree['dialog'] as Map)['ok'], 'OK');
    });

    test('KD-13: optional: a missing source writes nothing; remove deletes '
        'keys of the holding map afterwards', () async {
      final tree = await _app({
        'dialog': {
          'legacyHint': 'old',
          'title': 'T',
          'x@dealer.overlay@.': {
            'mode': 'spread',
            'optional': true,
            'remove': ['legacyHint'],
          },
        },
      });
      expect(tree['dialog'], {'title': 'T'});
    });

    test('KD-14: take and takeAll in the long form', () async {
      final tree = await _app({
        'common': {'buttons': _buttons},
        'd': {
          'cancel@common.buttons@.': {'mode': 'take'},
          'all@common.buttons@.': {'mode': 'takeAll'},
        },
      });
      expect((tree['d'] as Map)['cancel'], 'Cancel');
      expect((tree['d'] as Map)['all'], _buttons);
    });
  });

  group('the key directive: where it reads from', () {
    test('KD-20: a named hierarchy as the stem', () async {
      final tree = await _tree({
        'app.json': {
          'dialog': {'buttons@dialog.buttons@tom_default': '...'},
        },
        'tom_default.json': {
          'dialog': {'buttons': _buttons},
        },
      });
      expect(tree['dialog'], _buttons);
    });

    test(
      'KD-21: a relative path is relative to the directive\'s map',
      () async {
        final tree = await _app({
          'mail': {
            'parts': {'greeting': 'Hi'},
            'greeting@.parts@.': '@',
          },
        });
        expect((tree['mail'] as Map)['greeting'], 'Hi');
      },
    );

    test('KD-22: a later stem replaces or removes a directive key, and its '
        'change of the source shows through', () async {
      final replaced = await _tree(
        {
          'app.json': {
            'common': {'buttons': _buttons},
            'dialog': {'b@common.buttons@.': '...'},
          },
          'local.json': {
            'common': {
              'buttons': {'ok': 'Okay'},
            },
            'dialog': {'b@common.buttons@.': '@remove'},
          },
        },
        stems: ['app', 'local'],
      );
      expect(replaced['dialog'], isEmpty);
      final changed = await _tree(
        {
          'app.json': {
            'common': {'buttons': _buttons},
            'dialog': {'b@common.buttons@.': '...'},
          },
          'local.json': {
            'common': {
              'buttons': {'ok': 'Okay'},
            },
          },
        },
        stems: ['app', 'local'],
      );
      expect((changed['dialog'] as Map)['ok'], 'Okay');
    });

    test('KD-23: in configuration and authorization files alike', () async {
      final config = await TomConfigResourceProvider.fromHierarchy(
        TomResourceHierarchy(
          ['config'],
          source: TomMemoryResourceSource({
            'config.json': {
              'defaults': {'timeout': 30, 'retries': 2},
              'api': {'timeout': 5, 'defaults@defaults@.': '..<<'},
            },
          }),
          localized: false,
        ),
      );
      expect(config.getObjectOrNull('api.timeout'), 5);
      expect(config.getObjectOrNull('api.retries'), 2);

      final auth = await TomCatalogueAuthorization.loadHierarchy(
        ['auth'],
        source: TomMemoryResourceSource({
          'auth.json': {
            'catalogue': {
              'files': {'saveAction@saveAction@shared': '='},
            },
          },
          'shared.json': {
            'saveAction': {'default': 'read'},
          },
        }),
      );
      expect(auth.packageDefault('files.saveAction'), TomAuthState.read);
    });
  });

  group('the key directive: refusals and cycles', () {
    final cases = <String, (Object?, String)>{
      'unknown short mode': ('merge', 'unknown mode'),
      'no mode': (<String, Object?>{'wins': 'local'}, 'names no "mode"'),
      'unknown mode': (<String, Object?>{'mode': 'fuse'}, 'unknown mode'),
      'unknown field': (
        <String, Object?>{
          'mode': 'spread',
          'onyl': ['ok'],
        },
        'unknown field "onyl"',
      ),
      'wins with take': (
        <String, Object?>{'mode': 'take', 'wins': 'source'},
        '"wins" applies',
      ),
      'bad lists': (
        <String, Object?>{'mode': 'spread', 'lists': 'zip'},
        '"lists"',
      ),
      'a number': (3, 'not int'),
    };
    for (final MapEntry(key: name, value: (spec, detail)) in cases.entries) {
      test('KD-30: refused, naming the key: $name', () async {
        await expectLater(
          _app({
            'common': {'buttons': _buttons},
            'd': {'ok@common.buttons@.': spec},
          }),
          _structureError(
            'malformed_directive',
            detail: contains(detail),
            key: 'd.ok@common.buttons@.',
          ),
        );
      });
    }

    test('KD-31: a marker in a directive key is refused', () async {
      await expectLater(
        _app({
          'common': {'buttons': _buttons},
          'd': {r'b@common.${x}@.': '...'},
        }),
        _structureError('malformed_directive', detail: contains('marker')),
      );
    });

    test('KD-32: a key with more than two "@" that is no directive', () async {
      await expectLater(
        _app({
          'd': {'a@b@c@d': '...'},
        }),
        _structureError('malformed_directive', detail: contains('"@"')),
      );
    });

    test('KD-33: a missing source; a source that is no map where one is '
        'needed', () async {
      await expectLater(
        _app({
          'd': {'b@common.buttons@.': '...'},
        }),
        _structureError('missing_target'),
      );
      await expectLater(
        _app({
          'common': {'title': 'T'},
          'd': {'b@common.title@.': '...'},
        }),
        _structureError('not_a_map'),
      );
    });

    test(
      'KD-34: a directive that reads the map holding it is a cycle',
      () async {
        await expectLater(
          _app({
            'd': {'x': 'X', 'copy@d@.': '='},
          }),
          _structureError('cycle'),
        );
      },
    );

    test('KD-35: nothing is built on a failure', () async {
      final hierarchy = TomResourceHierarchy(
        ['app'],
        source: TomMemoryResourceSource({
          'app.json': {
            'ok': 'fine',
            'd': {'b@missing@.': '...'},
          },
        }),
      );
      await expectLater(
        hierarchy.loadFor(language: 'en'),
        _structureError('missing_target'),
      );
      expect(hierarchy.treeFor(), isNull);
    });
  });

  group('deferred references: what the tree keeps', () {
    test(
      'DR-01: a reference with markers stays in the built tree as written',
      () async {
        final tree = await _app({
          'mail': {
            'salutation': {'female': 'Dear Mrs', 'other': 'Dear'},
            'greeting': r'@ref:.salutation.${gender}, .salutation.other',
            'footer': r'@ref:footers.#{tenant}, footers.default',
          },
          'footers': {'default': 'Regards'},
        });
        expect(
          (tree['mail'] as Map)['greeting'],
          r'@ref:.salutation.${gender}, .salutation.other',
        );
        expect(
          (tree['mail'] as Map)['footer'],
          r'@ref:footers.#{tenant}, footers.default',
        );
      },
    );

    test(
      'DR-02: checked at load: a literal alternative that does not exist, '
      'a hierarchy written with a marker, a reference that does not parse',
      () async {
        await expectLater(
          _app({
            'mail': {'greeting': r'@ref:.salutation.${gender}, .nothing'},
          }),
          _structureError('missing_target'),
        );
        await expectLater(
          _app({
            'mail': {'greeting': r'@ref:x.${y}@#{profile}'},
          }),
          _structureError('malformed_directive', detail: contains('hierarchy')),
        );
        await expectLater(
          _app({
            'mail': {'greeting': r'@ref:x.${y'},
          }),
          _structureError('malformed_directive', detail: contains('parse')),
        );
      },
    );

    test('DR-03: a spread with markers is refused', () async {
      await expectLater(
        _app({
          'mail': {'...': r'@ref:parts.${kind}'},
        }),
        _structureError('malformed_directive', detail: contains('spread')),
      );
    });

    test('DR-04: a literal reference with alternatives takes the first that '
        'exists, at load', () async {
      final tree = await _app({
        'a': {'other': 'O'},
        'x': '@ref:a.missing, a.other',
      });
      expect(tree['x'], 'O');
      await expectLater(
        _app({'x': '@ref:a.missing, b.missing'}),
        _structureError('missing_target'),
      );
    });

    test('DR-05: a literal reference copying a deferred one keeps it pointing '
        'where it was written', () async {
      final tree = await _app({
        'mail': {
          'salutation': {'female': 'Dear Mrs', 'other': 'Dear'},
          'greeting': r'@ref:.salutation.${gender}, .salutation.other',
        },
        'letter': {'greeting': '@ref:mail.greeting'},
      });
      expect(
        (tree['letter'] as Map)['greeting'],
        r'@ref:mail.salutation.${gender}, mail.salutation.other',
      );
    });

    test('DR-06: "@@ref:" is a text that begins with @ref:', () async {
      final tree = await _app({'doc': '@@ref:x is how a reference starts'});
      expect(
        TomTextTemplate.renderText(tree['doc'] as String),
        '@ref:x is how a reference starts',
      );
    });
  });

  group('deferred references: reading them', () {
    Future<TomTexts> texts(Map<String, Object?> app) async {
      final provider = await TomTextResourceProvider.fromHierarchy(
        TomResourceHierarchy([
          'app',
        ], source: TomMemoryResourceSource({'app.json': app})),
      );
      TomTextResourceProvider.setAppResourceProvider(provider);
      return TomScope.withScope('mail', TomTexts.new);
    }

    final mail = {
      'mail': {
        'salutation': {'female': r'Dear Mrs ${name}', 'other': r'Dear ${name}'},
        'greeting': r'@ref:.salutation.${gender}, .salutation.other',
        'onlyFemale': r'@ref:.salutation.${gender}',
        'letter': r'@{.greeting}, how are you?',
      },
    };

    test('DR-10: a text reads its first existing alternative, rendered with '
        'the same parameters', () async {
      final t = await texts(mail);
      expect(
        t.text('greeting', params: {'gender': 'female', 'name': 'Ada'}),
        'Dear Mrs Ada',
      );
      expect(t.text('greeting', params: {'name': 'Bo'}), 'Dear Bo');
      expect(
        t.text('letter', params: {'gender': 'female', 'name': 'Ada'}),
        'Dear Mrs Ada, how are you?',
      );
    });

    test(
      'DR-11: none existing reads as a missing text: the key, or null',
      () async {
        final t = await texts(mail);
        expect(
          t.text('onlyFemale', params: {'gender': 'male'}),
          'mail.onlyFemale',
        );
        expect(t.textOrNull('onlyFemale', params: {'gender': 'male'}), isNull);
      },
    );

    test('DR-12: a cycle at a read names the chain', () async {
      final t = await texts({
        'mail': {'a': r'@ref:.b${x}', 'b1': '@ref:mail.a, mail.b1'},
      });
      expect(
        () => t.text('a', params: {'x': '1'}),
        throwsA(
          isA<TomTextTemplateException>()
              .having((e) => e.kind, 'kind', 'import_cycle')
              .having((e) => e.detail, 'detail', contains('mail.a')),
        ),
      );
    });

    test('DR-13: a context value chooses the target; a subtree is answered '
        'as a subtree', () async {
      final provider = await TomTextResourceProvider.fromHierarchy(
        TomResourceHierarchy(
          ['app'],
          source: TomMemoryResourceSource({
            'app.json': {
              'footers': {
                'acme': {'line': 'Acme Ltd'},
                'default': {'line': 'Tom'},
              },
              'footer': '@ref:footers.#{tenant}, footers.default',
            },
          }),
        ),
      );
      expect(provider.getObjectOrNull('footer'), {'line': 'Tom'});
      TomResourceContext.run({'tenant': 'acme'}, () {
        expect(provider.getObjectOrNull('footer'), {'line': 'Acme Ltd'});
      });
      expect(provider.existsObject('footer'), isTrue);
    });

    test('DR-14: configuration reads with context values only, and answers '
        'the value as it is; none existing is a missing key', () async {
      final config = await TomConfigResourceProvider.fromHierarchy(
        TomResourceHierarchy(
          ['config'],
          source: TomMemoryResourceSource({
            'config.json': {
              'limits': {'acme': 50, 'default': 10},
              'limit': '@ref:limits.#{tenant}, limits.default',
              'strict': '@ref:limits.#{tenant}',
            },
          }),
          localized: false,
        ),
      );
      expect(config.getObjectOrNull('limit'), 10);
      TomResourceContext.run({'tenant': 'acme'}, () {
        expect(config.getObjectOrNull('limit'), 50);
      });
      expect(config.getObjectOrNull('strict'), isNull);
      expect(config.getObject('strict'), 'strict');
      expect(config.exists('strict'), isFalse);
    });

    test('DR-15: an object read through a cycle names the chain', () async {
      final config = await TomConfigResourceProvider.fromHierarchy(
        TomResourceHierarchy(
          ['config'],
          source: TomMemoryResourceSource({
            'config.json': {'a': '@ref:b#{x}, z', 'b1': '@ref:a', 'z': 1},
          }),
          localized: false,
        ),
      );
      TomResourceContext.run({'x': '1'}, () {
        expect(
          () => config.getObjectOrNull('a'),
          throwsA(
            isA<TomResourceStructureException>()
                .having((e) => e.kind, 'kind', 'cycle')
                // The load-time copy made `b1` hold the reference itself.
                .having((e) => e.chain, 'chain', ['a', 'b1', 'b1']),
          ),
        );
      });
    });

    test(
      'DR-16: authorization grades read a context value at each resolve',
      () async {
        final auth = await TomCatalogueAuthorization.loadHierarchy(
          ['auth'],
          source: TomMemoryResourceSource({
            'auth.json': {
              'catalogue': {
                'files': {
                  'saveAction': {
                    'default':
                        '@ref:grades.#{tenant}@grades, grades.default@grades',
                  },
                  'deleteAction': {'default': '@ref:grades.#{tenant}@grades'},
                },
              },
              'policy': {
                'roles': {
                  'viewer': {
                    'fallback': 'default',
                    'paths': {
                      'files.deleteAction': '@ref:grades.#{tenant}@grades',
                    },
                  },
                },
              },
            },
            'grades.json': {
              'grades': {'acme': 'read', 'default': 'full'},
            },
          }),
        );
        expect(auth.packageDefault('files.saveAction'), TomAuthState.full);
        expect(
          auth.packageDefault('files.deleteAction'),
          TomAuthState.full,
          reason: 'a reference that finds nothing is no default',
        );
        expect(
          auth.resolve('files.deleteAction', ['viewer']),
          TomAuthState.full,
        );
        TomResourceContext.run({'tenant': 'acme'}, () {
          expect(auth.packageDefault('files.saveAction'), TomAuthState.read);
          expect(
            auth.resolve('files.deleteAction', ['viewer']),
            TomAuthState.read,
          );
        });
      },
    );

    test('DR-17: a restricted render never reads a reference', () {
      expect(
        TomTextTemplate.renderRestricted('@ref:secret.key'),
        '@ref:secret.key',
      );
    });
  });
}
