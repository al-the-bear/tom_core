// The structural resolver: sources, stems with their locale chain, context
// stems, named hierarchies and the `@` directives.
import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

TomResourceHierarchy _hierarchy(
  List<String> stems,
  Map<String, Object> files, {
  String name = 'memory',
}) => TomResourceHierarchy(
  stems,
  source: TomMemoryResourceSource(files, name: name),
);

Future<TomResourceTree> _load(
  List<String> stems,
  Map<String, Object> files, {
  String language = 'en',
  String? country,
  List<String> contextPath = const [],
}) => _hierarchy(
  stems,
  files,
).loadFor(language: language, country: country, contextPath: contextPath);

Matcher _structureError(
  String kind, {
  String? resourceKey,
  String? file,
  Object? chain,
}) => throwsA(
  isA<TomResourceStructureException>()
      .having((e) => e.kind, 'kind', kind)
      .having((e) => e.resourceKey, 'resourceKey', resourceKey ?? anything)
      .having((e) => e.file, 'file', file ?? anything)
      .having((e) => e.chain, 'chain', chain ?? anything),
);

void main() {
  tearDown(TomResourceContext.reset);

  group('sources', () {
    test(
      'RH-SRC-01: a stem is read as JSON, YAML or a map in memory',
      () async {
        final source = TomMemoryResourceSource({
          'a.json': '{"x": "json"}',
          'b.yaml': 'x: yaml\nlist:\n  - 1\n  - two\n',
          'c.json': {'x': 'map'},
        });
        expect((await source.loadTree('a', null))!.tree, {'x': 'json'});
        expect((await source.loadTree('b', null))!.tree, {
          'x': 'yaml',
          'list': [1, 'two'],
        });
        final c = (await source.loadTree('c', null))!;
        expect(c.tree, {'x': 'map'});
        expect(c.file, 'c.json');
        expect(c.source, 'memory');
        expect(await source.loadTree('a', 'de'), isNull);
      },
    );

    test(
      'RH-SRC-02: chained sources: the first that has the tree answers',
      () async {
        final database = TomMemoryResourceSource({
          'app_de.json': {'title': 'from the database'},
        }, name: 'db');
        final files = TomMemoryResourceSource({
          'app.json': {'title': 'reference', 'other': 'file'},
          'app_de.json': {'title': 'from the file'},
        }, name: 'files');
        final tree = await TomResourceHierarchy(
          ['app'],
          source: TomResourceSource.chain([database, files]),
        ).loadFor(language: 'de');
        expect(tree.values, {'title': 'from the database', 'other': 'file'});
        expect(tree.files, ['files:app.json', 'db:app_de.json']);
      },
    );

    test('RH-SRC-03: paths resolve relative to the naming file', () {
      expect(
        TomResourceSource.resolvePath('res/app.json', 'mails/a.tpl'),
        'res/mails/a.tpl',
      );
      expect(
        TomResourceSource.resolvePath('res/mails/a.yaml', '../shared/b.yaml'),
        'res/shared/b.yaml',
      );
      expect(TomResourceSource.resolvePath('app.json', './x.tpl'), 'x.tpl');
      expect(TomResourceSource.resolvePath('res/app.json', '/abs/x'), '/abs/x');
    });

    test('RH-SRC-04: a file that is no map, or no JSON, is an error', () async {
      expect(
        () => TomMemoryResourceSource({'a.json': '[1, 2]'}).loadTree('a', null),
        throwsA(
          isA<TomResourceException>().having(
            (e) => e.key,
            'key',
            'resources.source.not_a_map',
          ),
        ),
      );
      expect(
        () => TomMemoryResourceSource({'a.json': '{oops'}).loadTree('a', null),
        throwsA(
          isA<TomResourceException>().having(
            (e) => e.key,
            'key',
            'resources.source.unreadable',
          ),
        ),
      );
    });
  });

  group('locale chain and merge order', () {
    final files = <String, Object>{
      'app.json': {
        'a': 'ref',
        'b': 'ref',
        'c': 'ref',
        'nested': {'x': 'ref', 'y': 'ref'},
      },
      'app_de.json': {
        'b': 'de',
        'c': 'de',
        'nested': {'y': 'de'},
      },
      'app_de_CH.json': {'c': 'de_CH'},
    };

    test(
      'RH-LOC-01: reference, language, language_COUNTRY; the last wins',
      () async {
        final tree = await _load(['app'], files, language: 'de', country: 'CH');
        expect(tree.values, {
          'a': 'ref',
          'b': 'de',
          'c': 'de_CH',
          'nested': {'x': 'ref', 'y': 'de'},
        });
        expect(tree.files, [
          'memory:app.json',
          'memory:app_de.json',
          'memory:app_de_CH.json',
        ]);
        expect(TomResourceHierarchy.localeChain('de', 'CH'), [
          null,
          'de',
          'de_CH',
        ]);
      },
    );

    test('RH-LOC-02: a missing locale file is left out', () async {
      expect((await _load(['app'], files, language: 'fr')).values['b'], 'ref');
      expect(
        (await _load(
          ['app'],
          files,
          language: 'de',
          country: 'AT',
        )).values['c'],
        'de',
      );
    });

    test(
      'RH-MRG-01: a later stem wins; maps merge, lists and shapes replace',
      () async {
        final tree = await _load(
          ['tom_default', 'forge_shared', 'forge_app'],
          {
            'tom_default.json': {
              'ok': 'OK',
              'cancel': 'Cancel',
              'list': ['a', 'b', 'c'],
              'shape': 'a text',
              'menu': {'open': 'Open', 'close': 'Close'},
            },
            'forge_shared.json': {
              'ok': 'Fine',
              'list': ['x'],
              'shape': {'now': 'a map'},
              'menu': {'close': 'Shut'},
            },
            'forge_app.json': {'cancel': 'Abort'},
          },
        );
        expect(tree.values, {
          'ok': 'Fine',
          'cancel': 'Abort',
          'list': ['x'],
          'shape': {'now': 'a map'},
          'menu': {'open': 'Open', 'close': 'Shut'},
        });
      },
    );

    test('RH-MRG-02: @remove deletes from the stems below; a later stem may '
        'add it again', () async {
      final tree = await _load(
        ['base', 'app', 'local'],
        {
          'base.json': {
            'gone': 'base',
            'back': 'base',
            'nested': {'gone': 'x', 'kept': 'y'},
          },
          'app.json': {
            'gone': '@remove',
            'back': '@remove',
            'nested': {'gone': '@remove'},
            'never': '@remove',
          },
          'local.json': {'back': 'again'},
        },
      );
      expect(tree.values, {
        'back': 'again',
        'nested': {'kept': 'y'},
      });
    });

    test('RH-MRG-03: the sources keep their trees', () async {
      final original = {
        'a': {'b': 'c'},
        'gone': '@remove',
      };
      final files = <String, Object>{
        'one.json': {
          'a': {'x': 'y'},
          'gone': 'here',
        },
        'two.json': original,
      };
      await _load(['one', 'two'], files);
      expect(files['one.json'], {
        'a': {'x': 'y'},
        'gone': 'here',
      });
      expect(original, {
        'a': {'b': 'c'},
        'gone': '@remove',
      });
    });
  });

  group('context stems', () {
    final files = <String, Object>{
      'shared.json': {'who': 'shared', 'level': 'plain', 'a': 'shared'},
      'app.json': {'who': 'app', 'b': 'app'},
      'shared@EU.json': {'level': 'EU shared', 'a': 'EU shared'},
      'app@EU.json': {'level': 'EU app'},
      'app@EU_de.json': {'b': 'EU app de'},
      'shared@EU@Hamburg.json': {'level': 'Hamburg shared'},
      'app@US@Hamburg.json': {'level': 'the other Hamburg'},
    };

    test('RH-CTX-01: stems, then per level the context stem of every stem', () {
      expect(_hierarchy(['shared', 'app'], files).stemsFor(['EU', 'Hamburg']), [
        'shared',
        'app',
        'shared@EU',
        'app@EU',
        'shared@EU@Hamburg',
        'app@EU@Hamburg',
      ]);
    });

    test('RH-CTX-02: a context stem wins over every plain one, a deeper level '
        'over a shallower one; each has its locale chain', () async {
      final eu = await _load(
        ['shared', 'app'],
        files,
        language: 'de',
        contextPath: ['EU'],
      );
      expect(eu.values, {
        'who': 'app',
        'level': 'EU app',
        'a': 'EU shared',
        'b': 'EU app de',
      });
      final hamburg = await _load(
        ['shared', 'app'],
        files,
        contextPath: ['EU', 'Hamburg'],
      );
      // Cumulative stem names: the Hamburg in the US stays apart.
      expect(hamburg.values['level'], 'Hamburg shared');
      expect(hamburg.values['b'], 'app');
    });

    test('RH-CTX-03: the context hierarchy is global; a name without a value '
        'ends the chain', () {
      TomResourceContext.setHierarchy(['region', 'city']);
      expect(TomResourceContext.hierarchy, ['region', 'city']);
      TomResourceContext.setApplication({'region': 'EU', 'city': 'Hamburg'});
      expect(TomResourceContext.current.contextPath, ['EU', 'Hamburg']);
      TomResourceContext.setApplication({'city': 'Hamburg'});
      expect(TomResourceContext.current.contextPath, isEmpty);
      TomResourceContext.setApplication({'region': 'EU'});
      expect(TomResourceContext.current.contextPath, ['EU']);
    });

    test('RH-CTX-04: each request context picks its tree, kept per locale and '
        'context path', () async {
      TomResourceContext.setHierarchy(['region', 'city']);
      final hierarchy = _hierarchy(['shared', 'app'], files);
      final plain = await hierarchy.load();
      final eu = await TomResourceContext.run({
        'region': 'EU',
      }, () => hierarchy.load());
      final hamburg = await TomResourceContext.run({
        'region': 'EU',
        'city': 'Hamburg',
        'language': 'de',
      }, () => hierarchy.load());
      expect(plain.values['level'], 'plain');
      expect(eu.values['level'], 'EU app');
      expect(hamburg.values['level'], 'Hamburg shared');
      expect(hamburg.language, 'de');
      expect(hamburg.contextPath, ['EU', 'Hamburg']);
      // The same context gets the same tree, not a rebuilt one.
      final again = await TomResourceContext.run({
        'region': 'EU',
      }, () => hierarchy.load());
      expect(identical(again, eu), isTrue);
      hierarchy.clearCache();
      final rebuilt = await TomResourceContext.run({
        'region': 'EU',
      }, () => hierarchy.load());
      expect(identical(rebuilt, eu), isFalse);
    });
  });

  group('@ref', () {
    test('RH-REF-01: absolute, sibling and parent references', () async {
      final tree = await _load(
        ['app'],
        {
          'app.json': {
            'buttons': {'ok': 'OK', 'cancel': 'Cancel'},
            'dialog': {
              'title': 'Title',
              'ok': '@ref:buttons.ok',
              'heading': '@ref:.title',
              'cancel': '@ref:..buttons.cancel',
              'all': '@ref:buttons',
            },
          },
        },
      );
      expect(tree.values['dialog'], {
        'title': 'Title',
        'ok': 'OK',
        'heading': 'Title',
        'cancel': 'Cancel',
        'all': {'ok': 'OK', 'cancel': 'Cancel'},
      });
    });

    test(
      'RH-REF-02: resolved after merging: a later stem shows through',
      () async {
        final tree = await _load(
          ['base', 'app'],
          {
            'base.json': {'brand': 'Tom', 'title': '@ref:brand'},
            'app.json': {'brand': 'Forge'},
          },
        );
        expect(tree.values['title'], 'Forge');
      },
    );

    test('RH-REF-03: a reference to a reference, and references inside the '
        'subtree a reference takes', () async {
      final tree = await _load(
        ['app'],
        {
          'app.json': {
            'a': '@ref:b',
            'b': '@ref:c',
            'c': 'end',
            'group': {'x': '@ref:.y', 'y': 'Y'},
            'copy': '@ref:group',
          },
        },
      );
      expect(tree.values['a'], 'end');
      expect(tree.values['copy'], {'x': 'Y', 'y': 'Y'});
    });

    test('RH-REF-04: key@stem reads from a named hierarchy, loaded with the '
        'locale chain and kept', () async {
      final source = TomMemoryResourceSource({
        'app.json': {
          'ok': '@ref:buttons.ok@tom_default',
          'buttons': '@ref:buttons@tom_default',
        },
        'tom_default.json': {
          'buttons': {'ok': 'OK', 'cancel': '@ref:.ok'},
        },
        'tom_default_de.json': {
          'buttons': {'ok': 'In Ordnung'},
        },
      });
      final hierarchy = TomResourceHierarchy(['app'], source: source);
      final tree = await hierarchy.loadFor(language: 'de');
      expect(tree.values, {
        'ok': 'In Ordnung',
        'buttons': {'ok': 'In Ordnung', 'cancel': 'In Ordnung'},
      });
      expect(tree.hierarchyNames, {'tom_default'});
      expect(tree.valueAt('buttons.cancel', stem: 'tom_default'), 'In Ordnung');
      // Kept per locale chain: another tree with the same chain (here, one
      // for a context path) takes the named hierarchy as it was loaded.
      source.put('tom_default_de.json', {
        'buttons': {'ok': 'Gut'},
      });
      final inContext = await hierarchy.loadFor(
        language: 'de',
        contextPath: ['EU'],
      );
      expect(inContext.values['ok'], 'In Ordnung');
      // Another locale chain loads it again.
      final swiss = await hierarchy.loadFor(language: 'de', country: 'CH');
      expect(swiss.values['ok'], 'Gut');
      hierarchy.clearCache();
      expect((await hierarchy.loadFor(language: 'de')).values['ok'], 'Gut');
    });

    test(
      'RH-REF-05: a missing target names the chain, source, file and key',
      () async {
        await expectLater(
          _load(
            ['app'],
            {
              'app.json': {
                'a': {'b': '@ref:c'},
                'c': '@ref:nowhere.to.be.found',
              },
            },
          ),
          _structureError(
            'missing_target',
            resourceKey: 'c',
            file: 'app.json',
            chain: ['a.b', 'c', 'nowhere.to.be.found'],
          ),
        );
        try {
          await _load(
            ['app'],
            {
              'app.json': {'x': '@ref:missing@tom_default'},
            },
          );
          fail('no error');
        } on TomResourceStructureException catch (e) {
          expect(e.source, 'memory');
          expect(e.defaultUserMessage, contains('tom_default'));
          expect(e.defaultUserMessage, contains('"x"'));
          expect(e.defaultUserMessage, contains('app.json'));
        }
      },
    );

    test('RH-REF-06: cycles are errors naming the chain', () async {
      await expectLater(
        _load(
          ['app'],
          {
            'app.json': {'a': '@ref:b', 'b': '@ref:c', 'c': '@ref:a'},
          },
        ),
        _structureError('cycle', chain: contains('a')),
      );
      await expectLater(
        _load(
          ['app'],
          {
            'app.json': {'self': '@ref:self'},
          },
        ),
        _structureError('cycle', resourceKey: 'self'),
      );
      await expectLater(
        _load(
          ['app'],
          {
            'app.json': {
              'group': {'inner': '@ref:group'},
            },
          },
        ),
        _structureError('cycle'),
      );
      await expectLater(
        _load(
          ['app'],
          {
            'app.json': {'x': '@ref:y@other'},
            'other.json': {'y': '@ref:x@app'},
          },
        ),
        _structureError('cycle'),
      );
    });

    test(
      'RH-REF-07: a relative reference that leaves the tree is an error',
      () async {
        await expectLater(
          _load(
            ['app'],
            {
              'app.json': {'a': '@ref:...x'},
            },
          ),
          _structureError('malformed_directive', resourceKey: 'a'),
        );
      },
    );
  });

  group('@file and @tree', () {
    test('RH-FILE-01: @file is the text of a file relative to the naming '
        'file, rendered like any text', () async {
      final tree = await _load(
        ['res/app'],
        {
          'res/app.json': {
            'mail': {'body': '@file:mails/welcome.tpl'},
          },
          'res/mails/welcome.tpl': r'Welcome, ${name}!',
        },
      );
      final body = tree.textAt('mail.body')!;
      expect(body, r'Welcome, ${name}!');
      expect(
        TomTextTemplate.renderText(body, params: {'name': 'Erin'}),
        'Welcome, Erin!',
      );
    });

    test('RH-TREE-01: @tree places a JSON or YAML tree, whose own @ values '
        'resolve relative to it', () async {
      final tree = await _load(
        ['res/app'],
        {
          'res/app.json': {
            'brand': 'Forge',
            'address': '@tree:shared/address.yaml',
            'footer': '@tree:shared/footer.json',
          },
          'res/shared/address.yaml':
              'street: Main 1\ncity: Hamburg\n'
              'signature: "@file:../mails/signature.txt"\n'
              'product: "@ref:brand"\n',
          'res/mails/signature.txt': 'The Forge team',
          'res/shared/footer.json': '{"text": "@@Forge"}',
        },
      );
      expect(tree.values['address'], {
        'street': 'Main 1',
        'city': 'Hamburg',
        'signature': 'The Forge team',
        'product': 'Forge',
      });
      expect(tree.values['footer'], {'text': '@Forge'});
    });

    test(
      'RH-FILE-02: a missing file names the file chain, source and key',
      () async {
        await expectLater(
          _load(
            ['res/app'],
            {
              'res/app.json': {'a': '@tree:one.json'},
              'res/one.json': {'b': '@file:missing.txt'},
            },
          ),
          _structureError(
            'missing_file',
            resourceKey: 'a.b',
            file: 'res/one.json',
            chain: ['res/app.json', 'res/one.json', 'res/missing.txt'],
          ),
        );
      },
    );

    test('RH-FILE-03: a file that includes itself is a cycle', () async {
      await expectLater(
        _load(
          ['app'],
          {
            'app.json': {'a': '@tree:one.yaml'},
            'one.yaml': 'b: "@tree:two.yaml"\n',
            'two.yaml': 'c: "@tree:one.yaml"\n',
          },
        ),
        _structureError(
          'cycle',
          chain: ['app.json', 'one.yaml', 'two.yaml', 'one.yaml'],
        ),
      );
    });

    test('RH-FILE-04: an @tree file that is no map is an error', () async {
      await expectLater(
        _load(
          ['app'],
          {
            'app.json': {'a': '@tree:list.json'},
            'list.json': '[1]',
          },
        ),
        _structureError('unreadable_file', resourceKey: 'a'),
      );
    });
  });

  group('spread, @@, unknown directives', () {
    test('RH-SPR-01: "..." adds the entries of a subtree; keys of the map win; '
        'the key does not remain', () async {
      final tree = await _load(
        ['app'],
        {
          'app.json': {
            'buttons': {'ok': 'OK', 'cancel': 'Cancel'},
            'dialog': {'...': '@ref:buttons', 'cancel': 'Close'},
          },
        },
      );
      expect(tree.values['dialog'], {'cancel': 'Close', 'ok': 'OK'});
    });

    test(
      'RH-SPR-02: a list of @ref and @tree entries, applied in order',
      () async {
        final tree = await _load(
          ['app'],
          {
            'app.json': {
              'a': {'x': 'from a', 'y': 'from a'},
              'dialog': {
                '...': [
                  '@ref:a',
                  '@tree:extra.yaml',
                  '@ref:labels@tom_default',
                  '@ref:..local',
                ],
                'own': 'own',
              },
              'local': {'w': 'sibling'},
            },
            'extra.yaml': 'y: from extra\nz: from extra\n',
            'tom_default.json': {
              'labels': {'z': 'default', 'v': 'default'},
            },
          },
        );
        expect(tree.values['dialog'], {
          'own': 'own',
          'x': 'from a',
          'y': 'from a',
          'z': 'from extra',
          'v': 'default',
          'w': 'sibling',
        });
      },
    );

    test('RH-SPR-03: a spread that names no map is an error', () async {
      await expectLater(
        _load(
          ['app'],
          {
            'app.json': {
              'text': 'a text',
              'group': {'...': '@ref:text'},
            },
          },
        ),
        _structureError('not_a_map', resourceKey: 'group.<spread>'),
      );
      await expectLater(
        _load(
          ['app'],
          {
            'app.json': {
              'group': {'...': 'just a text'},
            },
          },
        ),
        _structureError('malformed_directive'),
      );
    });

    test('RH-ESC-01: @@ is a literal @; other @ values are text, but an '
        'unknown @name: is an error', () async {
      final tree = await _load(
        ['app'],
        {
          'app.json': {
            'handle': '@@forge',
            'removeWord': '@@remove',
            'zoned': '@D@2026-01-01',
            'mail': 'erin@example.com',
          },
        },
      );
      expect(tree.values, {
        'handle': '@forge',
        'removeWord': '@remove',
        'zoned': '@D@2026-01-01',
        'mail': 'erin@example.com',
      });
      await expectLater(
        _load(
          ['app'],
          {
            'app.json': {'typo': '@rfe:a'},
          },
        ),
        _structureError('malformed_directive', resourceKey: 'typo'),
      );
    });
  });

  group('the three processTree directives', () {
    // processTree read `keyName@path@profileName` keys and resolved them
    // against a profile. Each of its value forms has a form here, the
    // profile being a named hierarchy.
    final files = <String, Object>{
      'profile.json': {
        'db': {'host': 'db.example.com', 'port': 5432, 'user': 'admin'},
      },
    };

    test('RH-PT-01: "..." (spread the subtree, without overwriting) is '
        '"...": "@ref:path@stem"', () async {
      final tree = await _load(
        ['app'],
        {
          ...files,
          'app.json': {
            'connection': {'...': '@ref:db@profile', 'port': 6543},
          },
        },
      );
      expect(tree.values['connection'], {
        'port': 6543,
        'host': 'db.example.com',
        'user': 'admin',
      });
    });

    test('RH-PT-02: "@" (the entry of the same name) is '
        '"keyName": "@ref:path.keyName@stem"', () async {
      final tree = await _load(
        ['app'],
        {
          ...files,
          'app.json': {
            'connection': {'host': '@ref:db.host@profile'},
          },
        },
      );
      expect(tree.values['connection'], {'host': 'db.example.com'});
    });

    test('RH-PT-03: any other value (the whole subtree) is '
        '"keyName": "@ref:path@stem"', () async {
      final tree = await _load(
        ['app'],
        {
          ...files,
          'app.json': {'database': '@ref:db@profile'},
        },
      );
      expect(tree.values['database'], {
        'host': 'db.example.com',
        'port': 5432,
        'user': 'admin',
      });
    });

    test('RH-PT-04: the directives are consumed: no @ value is left', () async {
      final tree = await _load(
        ['app'],
        {
          ...files,
          'app.json': {
            'a': {'...': '@ref:db@profile'},
            'b': '@ref:db.host@profile',
          },
        },
      );
      expect(tree.values.toString(), isNot(contains('@ref')));
      expect(tree.values['a'], isNot(contains('...')));
    });
  });

  group('atomic failure', () {
    test('RH-ATOM-01: a failing tree is not built and not kept; the next load '
        'reads the sources again', () async {
      final source = TomMemoryResourceSource({
        'app.json': {'ok': 'OK', 'broken': '@ref:nowhere'},
      });
      final hierarchy = TomResourceHierarchy(['app'], source: source);
      await expectLater(
        hierarchy.loadFor(language: 'en'),
        _structureError('missing_target'),
      );
      source.put('app.json', {'ok': 'OK', 'broken': '@ref:ok'});
      final tree = await hierarchy.loadFor(language: 'en');
      expect(tree.values, {'ok': 'OK', 'broken': 'OK'});
    });

    test(
      'RH-ATOM-02: a failing context keeps the trees already built',
      () async {
        final hierarchy = _hierarchy(
          ['app'],
          {
            'app.json': {'ok': 'OK'},
            'app@EU.json': {'x': '@ref:missing'},
          },
        );
        final plain = await hierarchy.loadFor(language: 'en');
        await expectLater(
          hierarchy.loadFor(language: 'en', contextPath: ['EU']),
          _structureError('missing_target', file: 'app@EU.json'),
        );
        expect(
          identical(await hierarchy.loadFor(language: 'en'), plain),
          isTrue,
        );
      },
    );
  });

  group('atomic failure of a named hierarchy', () {
    test(
      'RH-ATOM-03: a named hierarchy that fails to load is not kept',
      () async {
        final source = TomMemoryResourceSource({
          'app.json': {'ok': '@ref:ok@tom_default'},
          'tom_default.json': {'ok': '@file:ok.txt'},
        });
        final hierarchy = TomResourceHierarchy(['app'], source: source);
        await expectLater(
          hierarchy.loadFor(language: 'en'),
          _structureError('missing_file', file: 'tom_default.json'),
        );
        source.put('ok.txt', 'OK');
        expect((await hierarchy.loadFor(language: 'en')).values, {'ok': 'OK'});
      },
    );
  });

  group('texts of named hierarchies', () {
    test('RH-TXT-01: @{key@stem} in a text reads the named hierarchy, whose '
        'own imports stay in it', () async {
      final tree = await _load(
        ['app'],
        {
          'app.json': {'greeting': r'@{mail.hello@tom_default}, ${name}'},
          'tom_default.json': {
            'mail': {'hello': '@{.word} there', 'word': 'Hello'},
          },
          'tom_default_de.json': {
            'mail': {'word': 'Hallo'},
          },
        },
        language: 'de',
      );
      expect(tree.hierarchyNames, {'tom_default'});
      final text = TomTextTemplate.renderText(
        tree.textAt('greeting')!,
        key: 'greeting',
        params: {'name': 'Erin'},
        lookup: tree.textAt,
        hierarchyLookup: (key, stem) => tree.textAt(key, stem: stem),
      );
      expect(text, 'Hallo there, Erin');
    });

    test(
      'RH-TXT-02: without a hierarchy lookup such an import is an error',
      () {
        expect(
          () => TomTextTemplate.renderText(
            '@{a@tom_default}',
            lookup: (_) => null,
          ),
          throwsA(
            isA<TomTextTemplateException>().having(
              (e) => e.kind,
              'kind',
              'hierarchy_unavailable',
            ),
          ),
        );
        expect(TomTextTemplate.parse('@{a@x} @{b} @{c@y, d}').hierarchyNames, {
          'x',
          'y',
        });
      },
    );
  });
}
