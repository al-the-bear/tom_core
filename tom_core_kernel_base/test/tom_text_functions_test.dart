import 'package:test/test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

/// `TomTextFunctions` (every built-in function, and an application's own),
/// `TomPluralRules` and `TomResourceContext`.
void main() {
  String render(
    String source, {
    Map<String, Object?>? params,
    Map<String, String> texts = const {},
    String? language,
  }) => TomTextTemplate.renderText(
    source,
    params: params,
    lookup: (k) => texts[k],
    language: language,
  );

  /// The value of the filter chain [chain] applied to [value].
  String filter(String chain, Object? value) =>
      render('\${v|$chain}', params: {'v': value});

  setUp(() {
    TomResourceContext.reset();
    TomTextFunctions.reset();
    TomTextTemplate.clearCache();
  });

  group('FN-TEXT text functions', () {
    test('FN-TEXT-01: upper, lower, capitalize, trim', () {
      expect(filter('upper', 'käse'), 'KÄSE');
      expect(filter('lower', 'ÄB'), 'äb');
      expect(filter('capitalize', 'élan vital'), 'Élan vital');
      expect(filter('capitalize', ''), '');
      expect(filter('trim', '  a b  '), 'a b');
    });

    test('FN-TEXT-02: cut keeps whole words within the limit', () {
      expect(filter('cut:40', 'short'), 'short');
      expect(filter('cut:9', 'one two three'), 'one two');
      expect(filter("cut:9:'…'", 'one two three'), 'one two…');
      // A word longer than the limit is cut.
      expect(filter('cut:4', 'abcdefgh'), 'abcd');
      expect(() => filter('cut:x', 'abc'), throwsA(isA<TomException>()));
    });

    test('FN-TEXT-03: cutBytes keeps whole characters within the bytes of '
        'the encoding', () {
      expect(filter('cutBytes:4', 'aäöü'), 'aä');
      expect(filter('cutBytes:5', 'aäöü'), 'aäö');
      expect(filter('cutBytes:3:latin1', 'aäöü'), 'aäö');
      expect(filter('cutBytes:100', 'aäöü'), 'aäöü');
      expect(
        () => filter('cutBytes:3:ebcdic', 'abc'),
        throwsA(isA<TomException>()),
      );
    });

    test('FN-TEXT-04: default stands in for a value that is missing or '
        'empty', () {
      expect(filter("default:'—'", null), '—');
      expect(filter("default:'—'", ''), '—');
      expect(filter("default:'—'", 'x'), 'x');
      expect(filter('default:0', 0), '0');
      expect(render(r"${nobody|default:'—'}"), '—');
    });

    test('FN-TEXT-05: prefix and suffix are added only to a value that is '
        'not empty', () {
      expect(filter("prefix:', '", 'Stuttgart'), ', Stuttgart');
      expect(filter("prefix:', '", ''), '');
      expect(filter("suffix:' km'", 12), '12 km');
      expect(filter("suffix:' km'", ''), '');
      expect(
        render(
          r"${street}${city|prefix:', '}",
          params: {'street': 'A', 'city': 'B'},
        ),
        'A, B',
      );
    });

    test('FN-TEXT-06: replace', () {
      expect(filter("replace:'-':' '", 'a-b-c'), 'a b c');
      expect(() => filter("replace:'-'", 'a'), throwsA(isA<TomException>()));
    });
  });

  group('FN-ESC escaping', () {
    test('FN-ESC-01: xml and html', () {
      expect(
        filter('xml', '<a href="x">Tom & \'Co\'</a>'),
        '&lt;a href=&quot;x&quot;&gt;Tom &amp; &#39;Co&#39;&lt;/a&gt;',
      );
      expect(filter('html', 'a < b'), 'a &lt; b');
    });

    test('FN-ESC-02: json, url, stripMarkup', () {
      expect(filter('json', 'say "hi"\nnow'), r'say \"hi\"\nnow');
      expect(filter('url', 'a b&c=d/é'), 'a%20b%26c%3Dd%2F%C3%A9');
      expect(
        filter('stripMarkup', '<b>bold</b> and <br/>plain'),
        'bold and plain',
      );
    });
  });

  group('FN-LIST lists', () {
    test('FN-LIST-01: join skips empty items', () {
      expect(filter('join', ['a', '', 'b', null, 3]), 'a, b, 3');
      expect(filter("join:' / '", ['a', 'b']), 'a / b');
      expect(filter('join', 'single'), 'single');
    });

    test('FN-LIST-02: first, rest and count', () {
      expect(filter('first', ['a', 'b', 'c']), 'a');
      expect(filter('first', <String>[]), '');
      expect(filter('rest|join', ['a', 'b', 'c']), 'b, c');
      expect(filter('count', ['a', 'b', 'c']), '3');
      expect(filter('count', 'abcd'), '4');
      expect(filter('count', {'a': 1}), '1');
      expect(filter('count', null), '0');
    });
  });

  group('FN-PRED predicates', () {
    String test_(String condition, Map<String, Object?> params) =>
        render('%{if $condition}yes%{else}no%{endif}', params: params);

    test('FN-PRED-01: matches is a match of the whole value', () {
      expect(test_(r"matches(${v}, '[0-9]+')", {'v': '123'}), 'yes');
      expect(test_(r"matches(${v}, '[0-9]+')", {'v': '123a'}), 'no');
      expect(test_(r"matches(${v}, '[0-9]+')", {}), 'no');
    });

    test('FN-PRED-02: contains, startsWith, endsWith', () {
      expect(test_(r"contains(${v}, 'ell')", {'v': 'hello'}), 'yes');
      expect(
        test_(r"contains(${v}, 'b')", {
          'v': ['a', 'b'],
        }),
        'yes',
      );
      expect(
        test_(r"contains(${v}, 'x')", {
          'v': ['a', 'b'],
        }),
        'no',
      );
      expect(test_(r"startsWith(${v}, 'he')", {'v': 'hello'}), 'yes');
      expect(test_(r"endsWith(${v}, 'lo')", {'v': 'hello'}), 'yes');
      expect(test_(r"endsWith(${v}, 'he')", {'v': 'hello'}), 'no');
    });

    test('FN-PRED-03: isEmpty, all, none, any', () {
      expect(test_(r'isEmpty(${v})', {}), 'yes');
      expect(test_(r'isEmpty(${v})', {'v': ' '}), 'yes');
      expect(test_(r'isEmpty(${v})', {'v': 0}), 'no');
      expect(test_(r'all(${a}, ${b})', {'a': 1, 'b': 2}), 'yes');
      expect(test_(r'all(${a}, ${b})', {'a': 1}), 'no');
      expect(test_(r'none(${a}, ${b})', {}), 'yes');
      expect(test_(r'none(${a}, ${b})', {'b': 2}), 'no');
      expect(test_(r'any(${a}, ${b})', {'b': 2}), 'yes');
      expect(test_(r'any(${a}, ${b})', {}), 'no');
    });

    test('FN-PRED-04: notLatin finds a character outside the Latin '
        'script', () {
      expect(test_(r'notLatin(${v})', {'v': 'Zoë Müller-Żak'}), 'no');
      expect(test_(r'notLatin(${v})', {'v': 'Иван'}), 'yes');
      expect(test_(r'notLatin(${v})', {'v': '田中'}), 'yes');
      expect(test_(r'notLatin(${v})', {}), 'no');
    });

    test('FN-PRED-05: a predicate can be used as a filter', () {
      expect(filter("startsWith:'he'", 'hello'), 'true');
    });
  });

  group('FN-LOOKUP lookups', () {
    const texts = {
      'status.open': 'Open',
      'status.done': r'Done by ${who}',
      'greeting': 'Hello',
    };

    test('FN-LOOKUP-01: t reads a computed key, rendered with the same '
        'parameters; a missing text is its key or the fallback', () {
      expect(
        render(r"${t('status.done')}", texts: texts, params: {'who': 'Al'}),
        'Done by Al',
      );
      expect(render(r"${t('nothing')}", texts: texts), 'nothing');
      expect(render(r"${t('nothing', 'n/a')}", texts: texts), 'n/a');
      expect(
        render(r'${key|t}', texts: texts, params: {'key': 'greeting'}),
        'Hello',
      );
    });

    test('FN-LOOKUP-02: exists', () {
      expect(
        render(r"%{if exists('greeting')}y%{else}n%{endif}", texts: texts),
        'y',
      );
      expect(
        render(r"%{if exists('nothing')}y%{else}n%{endif}", texts: texts),
        'n',
      );
    });

    test('FN-LOOKUP-03: option is the label of a chosen value', () {
      expect(
        render(
          r"${option(${s}, 'status')}",
          texts: texts,
          params: {'s': 'open'},
        ),
        'Open',
      );
      // An option without a label shows its value; none shows nothing.
      expect(
        render(
          r"${option(${s}, 'status')}",
          texts: texts,
          params: {'s': 'archived'},
        ),
        'archived',
      );
      expect(render(r"[${option(${s}, 'status')}]", texts: texts), '[]');
      expect(
        render(r"${s|option:'status'}", texts: texts, params: {'s': 'open'}),
        'Open',
      );
    });

    test('FN-LOOKUP-04: config reads the application configuration', () {
      TomConfigResourceProvider.setAppConfigProvider(
        TomConfigResourceProvider.from({
          'app': {'name': 'Forge', 'port': 8080},
        }),
      );
      addTearDown(TomConfigResourceProvider.clearAppConfigProvider);
      expect(
        render(r"${config('app.name')}:${config('app.port')}"),
        'Forge:8080',
      );
      expect(render(r"${config('app.nothing', 'none')}"), 'none');
      expect(render(r"[${config('app.nothing')}]"), '[]');
      TomConfigResourceProvider.clearAppConfigProvider();
      expect(render(r"${config('app.name', 'no config')}"), 'no config');
    });
  });

  group('FN-NAME personName', () {
    test('FN-NAME-01: first name, last name without a pattern', () {
      expect(
        render(r'${personName(${f}, ${l})}', params: {'f': 'Ada', 'l': 'Kyaw'}),
        'Ada Kyaw',
      );
      expect(
        render(r'${personName(${f}, ${l})}', params: {'l': 'Kyaw'}),
        'Kyaw',
      );
    });

    test('FN-NAME-02: the resource format.personName orders the names', () {
      const texts = {'format.personName': r'${last} ${first}'};
      expect(TomTextFunctions.personNameKey, 'format.personName');
      expect(
        render(
          r'${personName(${f}, ${l})}',
          texts: texts,
          params: {'f': 'Taro', 'l': 'Tanaka'},
        ),
        'Tanaka Taro',
      );
    });
  });

  group('FN-REG the registry', () {
    test('FN-REG-01: every function of the language reference is '
        'registered', () {
      expect(
        TomTextFunctions.names,
        containsAll([
          'upper', 'lower', 'capitalize', 'trim', 'cut', 'cutBytes',
          'default', 'prefix', 'suffix', 'replace', //
          'xml', 'html', 'json', 'url', 'stripMarkup', //
          'join', 'first', 'rest', 'count', //
          'matches', 'contains', 'startsWith', 'endsWith', 'isEmpty', 'all',
          'none', 'any', 'notLatin', //
          't', 'exists', 'config', 'option', 'personName', 'plural',
        ]),
      );
    });

    test('FN-REG-02: an application registers a function, as a filter, a '
        'predicate or a value; it sees the key, the parameters, the context '
        'and the language', () {
      TomResourceContext.setApplication({'dealerId': '4711'});
      TomTextFunctions.register(
        'dealerLine',
        (args, context) =>
            '${context.text(args[0])} (${context.context['dealerId']}, '
            '${context.language}, ${context.params.length}, ${context.key})',
      );
      expect(TomTextFunctions.isRegistered('dealerLine'), isTrue);
      expect(
        TomTextTemplate.renderText(
          r'${name|dealerLine}',
          key: 'k',
          params: {'name': 'Kyaw'},
          language: 'de',
        ),
        'Kyaw (4711, de, 1, k)',
      );
      expect(TomTextFunctions.unregister('dealerLine'), isTrue);
      expect(TomTextFunctions.isRegistered('dealerLine'), isFalse);
    });

    test('FN-REG-03: a function registered with handlesMissing is called '
        'for a missing value, any other is skipped', () {
      TomTextFunctions.register(
        'orNobody',
        (a, c) => a[0] ?? 'nobody',
        handlesMissing: true,
      );
      TomTextFunctions.register('shout', (a, c) => '${a[0]}!');
      expect(render(r'${who|orNobody}'), 'nobody');
      expect(render(r'${who|shout}'), r'${who|shout}');
      expect(render(r'${who|orNobody|shout}'), 'nobody!');
    });

    test('FN-REG-04: a name is an identifier; registering again replaces; '
        'reset restores the built-ins', () {
      expect(
        () => TomTextFunctions.register('a-b', (a, c) => ''),
        throwsArgumentError,
      );
      TomTextFunctions.register('upper', (a, c) => 'mine');
      expect(filter('upper', 'x'), 'mine');
      TomTextFunctions.reset();
      expect(filter('upper', 'x'), 'X');
    });
  });

  group('PLURAL TomPluralRules', () {
    String forms(String language, List<num> counts) =>
        counts.map((n) => TomPluralRules.categoryOf(n, language)).join(' ');

    test('PLURAL-01: en, de, nl: one for 1, other for the rest', () {
      for (final language in ['en', 'de', 'nl', 'en_US', 'de-CH']) {
        expect(
          forms(language, [0, 1, 2, 5, 21, 1.5]),
          'other one other other other other',
          reason: language,
        );
      }
    });

    test('PLURAL-02: fr: 0 and 1 are one; es and it: 1 is one; a whole '
        'million is many', () {
      expect(forms('fr', [0, 1, 1.5, 2, 1000000]), 'one one one other many');
      expect(forms('es', [0, 1, 2, 2000000]), 'other one other many');
      expect(forms('it', [0, 1, 2, 3000000]), 'other one other many');
    });

    test('PLURAL-03: pl', () {
      expect(
        forms('pl', [1, 2, 4, 5, 12, 14, 21, 22, 25, 112, 1.5]),
        'one few few many many many many few many many other',
      );
    });

    test('PLURAL-04: ru', () {
      expect(
        forms('ru', [1, 2, 5, 11, 12, 21, 22, 25, 101, 111, 0.5]),
        'one few many many many one few many one many other',
      );
    });

    test('PLURAL-05: cs', () {
      expect(forms('cs', [1, 2, 4, 5, 0, 1.5]), 'one few few other other many');
    });

    test('PLURAL-06: ar uses all six forms', () {
      expect(
        forms('ar', [0, 1, 2, 3, 10, 11, 99, 100, 102, 103]),
        'zero one two few few many many other other few',
      );
    });

    test('PLURAL-07: ja has one form', () {
      expect(forms('ja', [0, 1, 2, 100]), 'other other other other');
    });

    test('PLURAL-08: a text keeps its decimal places, a whole double does '
        'not; what is no number is other', () {
      expect(TomPluralRules.categoryOf('1', 'en'), 'one');
      expect(TomPluralRules.categoryOf('1.0', 'en'), 'other');
      expect(TomPluralRules.categoryOf(1.0, 'en'), 'one');
      expect(TomPluralRules.categoryOf(-1, 'en'), 'one');
      expect(TomPluralRules.categoryOf('many', 'en'), 'other');
      expect(TomPluralRules.categoryOf(null, 'en'), 'other');
      expect(TomPluralRules.categoryOf(double.nan, 'en'), 'other');
    });

    test('PLURAL-09: the forms a language uses; an unknown language takes '
        "English's rule", () {
      expect(TomPluralRules.formsOf('en'), ['one', 'other']);
      expect(TomPluralRules.formsOf('pl'), ['one', 'few', 'many', 'other']);
      expect(TomPluralRules.formsOf('ar'), TomPluralRules.forms);
      expect(TomPluralRules.formsOf('ja'), ['other']);
      expect(TomPluralRules.formsOf('xx'), ['one', 'other']);
      expect(TomPluralRules.categoryOf(1, 'xx'), 'one');
      expect(
        TomPluralRules.languages,
        containsAll([
          'en',
          'de',
          'fr',
          'es',
          'it',
          'nl',
          'pl',
          'ru',
          'cs',
          'ar',
          'ja',
        ]),
      );
      // Every rule answers only forms its language is listed with.
      for (final language in TomPluralRules.languages) {
        final used = {
          for (var n = 0; n <= 200; n++) TomPluralRules.categoryOf(n, language),
          TomPluralRules.categoryOf(1000000, language),
          TomPluralRules.categoryOf('1.5', language),
        };
        expect(
          TomPluralRules.formsOf(language),
          containsAll(used),
          reason: language,
        );
      }
    });

    test('PLURAL-10: the plural function uses the language of the text, '
        'and names zero when asked', () {
      expect(render(r'${n|plural}', params: {'n': 3}, language: 'pl'), 'few');
      expect(render(r'${n|plural}', params: {'n': 0}), 'other');
      expect(render(r'${n|plural:zero}', params: {'n': 0}), 'zero');
      expect(render(r'${n|plural:zero}', params: {'n': 1}), 'one');
    });
  });

  group('CTX TomResourceContext', () {
    test('CTX-01: the language is en until one is set; setLocale sets '
        'language and country', () {
      expect(TomResourceContext.current.language, 'en');
      expect(TomResourceContext.current.country, isNull);
      TomResourceContext.setLocale('de', 'CH');
      expect(TomResourceContext.current.language, 'de');
      expect(TomResourceContext.current.country, 'CH');
      expect(TomResourceContext.current['language'], 'de');
      TomResourceContext.setLocale('fr');
      expect(TomResourceContext.current.country, isNull);
      expect(TomResourceContext.current.has('country'), isFalse);
    });

    test('CTX-02: setApplication replaces the values and keeps the '
        'locale', () {
      TomResourceContext.setLocale('de', 'CH');
      TomResourceContext.setApplication({'stage': 'prod', 'tenant': 'a'});
      TomResourceContext.setApplication({'stage': 'test'});
      final context = TomResourceContext.current;
      expect(context.values, {
        'language': 'de',
        'country': 'CH',
        'stage': 'test',
      });
      TomResourceContext.setApplication({'language': 'it'});
      expect(TomResourceContext.current.language, 'it');
    });

    test('CTX-03: run lays values over the context for its body only, '
        'nested runs over each other', () {
      TomResourceContext.setApplication({'stage': 'prod', 'tenant': 'a'});
      TomResourceContext.run({'tenant': 'b', 'dealerId': '1'}, () {
        expect(TomResourceContext.current['tenant'], 'b');
        expect(TomResourceContext.current['stage'], 'prod');
        TomResourceContext.run({'dealerId': '2', 'stage': null}, () {
          expect(TomResourceContext.current['dealerId'], '2');
          expect(TomResourceContext.current['tenant'], 'b');
          expect(TomResourceContext.current.has('stage'), isFalse);
        });
        expect(TomResourceContext.current['dealerId'], '1');
      });
      expect(TomResourceContext.current['tenant'], 'a');
      expect(TomResourceContext.current.has('dealerId'), isFalse);
    });

    test('CTX-04: the context of a request reaches what its body '
        'schedules, and concurrent requests keep their own', () async {
      Future<String> request(String dealer) =>
          TomResourceContext.run({'dealerId': dealer}, () async {
            await Future<void>.delayed(Duration.zero);
            return '${TomResourceContext.current['dealerId']}';
          });
      expect(await Future.wait([request('1'), request('2')]), ['1', '2']);
    });

    test('CTX-05: the values cannot be changed through the context', () {
      expect(
        () => TomResourceContext.current.values['x'] = 1,
        throwsUnsupportedError,
      );
    });

    test('CTX-06: a change of the application context is announced like a '
        'new text bundle', () {
      final before = TomTextResourceProvider.appResourcesRevision.get();
      TomResourceContext.setLocale('de');
      TomResourceContext.setApplication({'stage': 'x'});
      expect(TomTextResourceProvider.appResourcesRevision.get(), before + 2);
    });
  });
}
