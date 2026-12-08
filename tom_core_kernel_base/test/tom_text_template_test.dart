import 'package:test/test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

/// `TomTextTemplate`: the text language of the resources, marker by marker,
/// and what it reports for a text it cannot render.
///
/// Texts are written as raw Dart strings (`r'...'`), because `${` in an
/// ordinary Dart string is Dart's own interpolation.
enum _Level { warning, error }

void main() {
  /// Renders [source] as the text of [key] over [texts].
  String render(
    String source, {
    String? key,
    Map<String, Object?>? params,
    Map<String, String> texts = const {},
    String? language,
  }) => TomTextTemplate.renderText(
    source,
    key: key,
    params: params,
    lookup: (k) => texts[k],
    language: language,
  );

  Matcher fails(String kind, {String? textKey, Object? position}) => throwsA(
    isA<TomTextTemplateException>()
        .having((e) => e.kind, 'kind', kind)
        .having((e) => e.key, 'key', 'resources.text_template.$kind')
        .having((e) => e.textKey, 'textKey', textKey ?? anything)
        .having((e) => e.position, 'position', position ?? anything),
  );

  setUp(() {
    TomResourceContext.reset();
    TomTextFunctions.reset();
    TomTextTemplate.scriptEvaluator = null;
    TomTextTemplate.clearCache();
  });

  group('TPL-PARAM \${name}', () {
    test('TPL-PARAM-01: a parameter is inserted as its text', () {
      expect(
        render(
          r'Row has ${count} errors in ${field}.',
          params: {'count': 3, 'field': 'Name'},
        ),
        'Row has 3 errors in Name.',
      );
    });

    test('TPL-PARAM-02: a parameter that was not passed, or is null, stays '
        'as written', () {
      expect(
        render(r'Hello ${name}, ${missing}', params: {'name': 'Ada'}),
        r'Hello Ada, ${missing}',
      );
      expect(
        render(r'Hello ${name}', params: {'name': null}),
        r'Hello ${name}',
      );
      expect(render(r'Hello ${name}'), r'Hello ${name}');
    });

    test('TPL-PARAM-03: an inserted value is never rendered again', () {
      expect(
        render(r'${a} and ${b}', params: {'a': r'${b}', 'b': 2}),
        r'${b} and 2',
      );
    });

    test('TPL-PARAM-04: a path reads into a map and a list', () {
      final params = {
        'order': {
          'total': 12.5,
          'customer': {'name': 'Kyaw'},
          'lines': ['first', 'second'],
        },
      };
      expect(render(r'${order.total}', params: params), '12.5');
      expect(render(r'${order.customer.name}', params: params), 'Kyaw');
      expect(render(r'${order.lines.1}', params: params), 'second');
      // A step that is not there is a missing value: the marker stays.
      expect(render(r'${order.missing}', params: params), r'${order.missing}');
      expect(render(r'${order.lines.7}', params: params), r'${order.lines.7}');
    });

    test('TPL-PARAM-05: reading into a value that is no map, no list and '
        'not reflected is an error naming the text', () {
      expect(
        () => render(r'${when.year}', key: 'a.b', params: {'when': Object()}),
        fails('unreadable_member', textKey: 'a.b', position: 0),
      );
    });

    test('TPL-PARAM-06: braces without a prefix are text; a doubled prefix '
        'is the literal', () {
      expect(
        render(r'{a} {} { x } ${x}', params: {'a': 1, 'x': 2}),
        '{a} {} { x } 2',
      );
      expect(
        render(r'$${x} ##{x} @@{x} %%{if} =={x} !!{x}', params: {'x': 1}),
        r'${x} #{x} @{x} %{if} ={x} !{x}',
      );
      expect(render(r'costs 5$ {net}'), r'costs 5$ {net}');
    });

    test('TPL-PARAM-07: valueToText decides how a value is shown', () {
      expect(
        TomTextTemplate.renderText(
          r'Saved ${what}.',
          params: {'what': const _Ref('file')},
          valueToText: (v) => v is _Ref ? 'the ${v.id}' : '$v',
        ),
        'Saved the file.',
      );
    });

    test('TPL-PARAM-08: a function value is called when the text reads it, '
        'and only then', () {
      var calls = 0;
      Object? count() {
        calls++;
        return 3;
      }

      expect(render(r'${n} items', params: {'n': count}), '3 items');
      expect(calls, 1);
      expect(render('no parameter', params: {'n': count}), 'no parameter');
      expect(calls, 1, reason: 'a text without the parameter never calls it');
      expect(
        render(
          r'%{if ${n}}${n|upper}%{else}none%{endif}',
          params: {'n': () => null},
        ),
        'none',
      );
      expect(
        render(r'${n}', params: {'n': () => null}),
        r'${n}',
        reason: 'a null result is a missing value',
      );
    });

    test('TPL-PARAM-09: a path reads into a computed value, and a computed '
        'member is called too', () {
      expect(
        render(
          r'${order.total} by ${order.customer.name}',
          params: {
            'order': () => {
              'total': () => 42,
              'customer': {'name': 'Ada'},
            },
          },
        ),
        '42 by Ada',
      );
      expect(
        render(
          r'%{for l in ${lines}}${l}%{endfor}',
          params: {
            'lines': () => ['a', 'b'],
          },
        ),
        'ab',
      );
    });
  });

  group('TPL-CTX #{name}', () {
    test('TPL-CTX-01: a context value is inserted; one that is not set '
        'stays as written', () {
      TomResourceContext.setApplication({'stage': 'prod'});
      expect(render('Stage #{stage}, #{tenant}'), 'Stage prod, #{tenant}');
    });

    test('TPL-CTX-02: the context of the request wins over the '
        "application's, and the language is a context value", () {
      TomResourceContext.setApplication({'stage': 'prod'});
      TomResourceContext.setLocale('de', 'CH');
      final text = TomResourceContext.run({
        'stage': 'test',
      }, () => render('#{stage} #{language}-#{country}'));
      expect(text, 'test de-CH');
    });
  });

  group('TPL-FILTER \${x|filter:arg}', () {
    test('TPL-FILTER-01: filters apply left to right, with their '
        'arguments', () {
      expect(render(r'${name|trim|upper}', params: {'name': ' ada '}), 'ADA');
      expect(
        render(r"${text|cut:11:'…'}", params: {'text': 'one two three four'}),
        'one two…',
      );
      expect(
        render(r"${text|replace:'-':' '}", params: {'text': 'a-b-c'}),
        'a b c',
      );
    });

    test('TPL-FILTER-02: an argument may be a parameter or a context '
        'value', () {
      expect(
        render(
          r'${name|prefix:${title}}',
          params: {'name': 'Kyaw', 'title': 'Dr. '},
        ),
        'Dr. Kyaw',
      );
    });

    test('TPL-FILTER-03: a missing value skips the filters and stays as '
        'written, unless one of them is default', () {
      expect(render(r'${name|upper}'), r'${name|upper}');
      expect(render(r"${note|default:'—'}"), '—');
      expect(render(r"${note|default:'none'|upper}"), 'NONE');
      expect(render(r"${note|default:'—'}", params: {'note': 'x'}), 'x');
      expect(render(r"${note|default:'—'}", params: {'note': '  '}), '—');
    });

    test('TPL-FILTER-04: an unknown function is an error naming the text '
        'and the place, also when the value is missing', () {
      expect(
        () => render(
          r'Hi ${name|shout}',
          key: 'a.greeting',
          params: {'name': 'x'},
        ),
        fails('unknown_function', textKey: 'a.greeting', position: 10),
      );
      expect(
        () => render(r'Hi ${name|shout}', key: 'a.greeting'),
        fails('unknown_function', textKey: 'a.greeting'),
      );
    });

    test('TPL-FILTER-05: a function called directly, and a function '
        'without arguments read like a parameter', () {
      TomTextFunctions.register('today', (args, context) => '2026-11-30');
      expect(
        render(
          r"${join(${items}, ' / ')}",
          params: {
            'items': ['a', 'b'],
          },
        ),
        'a / b',
      );
      expect(render(r'${today}'), '2026-11-30');
      // A parameter of that name wins.
      expect(render(r'${today}', params: {'today': 'now'}), 'now');
    });

    test('TPL-FILTER-06: a function that fails is an error naming the '
        'text and the function', () {
      expect(
        () => render(r'${text|cut:many}', key: 'k', params: {'text': 'x'}),
        throwsA(
          isA<TomTextTemplateException>()
              .having((e) => e.kind, 'kind', 'function_failed')
              .having((e) => e.textKey, 'textKey', 'k')
              .having((e) => e.detail, 'detail', contains('"cut"')),
        ),
      );
    });
  });

  group('TPL-IMPORT @{key}', () {
    const texts = {
      'common.save': 'Save',
      'salutation.female': 'Mrs',
      'salutation.male': 'Mr',
      'salutation.other': '',
      'mail.signature': r'Regards, ${sender}',
      'mail.body': r'Hello. @{.signature}',
      'mail.parts.footer': r'@{..signature} / @{common.save}',
      'results.one': '1 result',
      'results.other': r'${count} results',
      'results.zero': 'No results',
      'search.summary': r'@{results.${count|plural}}',
      'search.summaryZero':
          r'@{results.${count|plural:zero}, results.${count|plural}}',
    };

    test('TPL-IMPORT-01: an import is the text at the key, rendered with '
        'the same parameters', () {
      expect(render(r'@{common.save}!', texts: texts), 'Save!');
      expect(
        render(r'@{mail.signature}', texts: texts, params: {'sender': 'Al'}),
        'Regards, Al',
      );
    });

    test('TPL-IMPORT-02: .x is a sibling of the text, ..x one level up', () {
      expect(
        render(
          texts['mail.body']!,
          key: 'mail.body',
          texts: texts,
          params: {'sender': 'Al'},
        ),
        'Hello. Regards, Al',
      );
      expect(
        render(
          texts['mail.parts.footer']!,
          key: 'mail.parts.footer',
          texts: texts,
          params: {'sender': 'Al'},
        ),
        'Regards, Al / Save',
      );
    });

    test('TPL-IMPORT-03: a key built from a parameter chooses the text', () {
      expect(
        render(
          r'Dear @{salutation.${gender}} ${name}',
          texts: texts,
          params: {'gender': 'female', 'name': 'Kyaw'},
        ),
        'Dear Mrs Kyaw',
      );
    });

    test('TPL-IMPORT-04: of several alternatives the first that exists is '
        'taken; one built from a missing value does not exist', () {
      const source = r'@{salutation.${gender}, salutation.other}|';
      expect(render(source, texts: texts, params: {'gender': 'male'}), 'Mr|');
      expect(render(source, texts: texts, params: {'gender': 'x'}), '|');
      expect(render(source, texts: texts), '|');
    });

    test('TPL-IMPORT-05: a missing import renders as its key', () {
      expect(render(r'@{nothing.here}', texts: texts), 'nothing.here');
      expect(render(r'@{.gone}', key: 'mail.body', texts: texts), 'mail.gone');
      // No alternative could even be named: the marker, like a parameter.
      expect(render(r'@{a.${x}}', texts: texts), r'@{a.${x}}');
    });

    test('TPL-IMPORT-06: counts are keys named by the plural form', () {
      String summary(int n) => render(
        texts['search.summary']!,
        key: 'search.summary',
        texts: texts,
        params: {'count': n},
      );
      expect(summary(1), '1 result');
      expect(summary(0), '0 results');
      expect(summary(5), '5 results');
      expect(
        render(
          texts['search.summaryZero']!,
          texts: texts,
          params: {'count': 0},
        ),
        'No results',
      );
    });

    test('TPL-IMPORT-07: an import that leads back to itself is an error '
        'naming the chain', () {
      const loop = {'a.x': r'@{a.y}', 'a.y': r'see @{a.x}'};
      expect(
        () => render(loop['a.x']!, key: 'a.x', texts: loop),
        throwsA(
          isA<TomTextTemplateException>()
              .having((e) => e.kind, 'kind', 'import_cycle')
              .having((e) => e.detail, 'detail', contains('a.x -> a.y -> a.x')),
        ),
      );
    });

    test('TPL-IMPORT-08: a relative import in a text without a key is an '
        'error, and so is one that leaves the resources', () {
      expect(
        () => render(r'@{.x}', texts: texts),
        fails('relative_import_without_key'),
      );
      expect(
        () => render(r'@{...x}', key: 'a.b', texts: texts),
        fails('malformed_marker', textKey: 'a.b'),
      );
    });

    test('TPL-IMPORT-09: a named hierarchy is an error until the '
        'structural resolver exists', () {
      expect(
        () => render(r'@{common.save@tom_default}', key: 'k', texts: texts),
        fails('hierarchy_unavailable', textKey: 'k', position: 0),
      );
    });

    test('TPL-IMPORT-10: an error in an imported text names that text', () {
      const broken = {'a': r'@{b}', 'b': r'${x|nope}'};
      expect(
        () => render(broken['a']!, key: 'a', texts: broken, params: {'x': 1}),
        fails('unknown_function', textKey: 'b'),
      );
    });

    test('TPL-IMPORT-11: without a lookup and without installed resources '
        'an import renders as its key', () {
      TomTextResourceProvider.clearAppResourceProvider();
      addTearDown(
        () => TomTextResourceProvider.setAppResourceProvider(
          TomTextResourceProvider.from({}),
        ),
      );
      expect(TomTextTemplate.renderText(r'@{common.save}'), 'common.save');
    });
  });

  group('TPL-IF %{if}', () {
    test('TPL-IF-01: presence and negation', () {
      const source = r'Call us%{if ${phone}} on ${phone}%{endif}.';
      expect(render(source, params: {'phone': '123'}), 'Call us on 123.');
      expect(render(source), 'Call us.');
      expect(render(source, params: {'phone': '  '}), 'Call us.');
      expect(render(r'%{if !${phone}}no phone%{endif}'), 'no phone');
      expect(
        render(r'%{if !${phone}}no phone%{endif}', params: {'phone': '1'}),
        '',
      );
    });

    test('TPL-IF-02: what counts as set', () {
      String set(Object? v) =>
          render(r'%{if ${v}}yes%{else}no%{endif}', params: {'v': v});
      expect(set(true), 'yes');
      expect(set(false), 'no');
      expect(set(0), 'yes');
      expect(set(''), 'no');
      expect(set(<String>[]), 'no');
      expect(set(['a']), 'yes');
      expect(set(null), 'no');
    });

    test('TPL-IF-03: equality and inequality with a literal, and with '
        'another value', () {
      const source =
          r"%{if ${gender} == 'female'}Mrs%{elseif ${gender} == 'male'}Mr"
          r'%{else}Mx%{endif}';
      expect(render(source, params: {'gender': 'female'}), 'Mrs');
      expect(render(source, params: {'gender': 'male'}), 'Mr');
      expect(render(source, params: {'gender': 'x'}), 'Mx');
      expect(render(source), 'Mx');
      expect(render(r'%{if ${n} == 1}one%{endif}', params: {'n': 1}), 'one');
      expect(render(r'%{if ${n} != 1}many%{endif}', params: {'n': 2}), 'many');
      expect(
        render(r'%{if ${a} == ${b}}same%{endif}', params: {'a': 'x', 'b': 'x'}),
        'same',
      );
    });

    test('TPL-IF-04: predicates, && and ||, and parentheses', () {
      expect(
        render(
          r"%{if matches(${zip}, '^[0-9]{5}$')}ok%{else}bad%{endif}",
          params: {'zip': '70173'},
        ),
        'ok',
      );
      expect(
        render(
          r"%{if matches(${zip}, '^[0-9]{5}$')}ok%{else}bad%{endif}",
          params: {'zip': '7017'},
        ),
        'bad',
      );
      const both =
          r'%{if ${a} && ${b}}both%{elseif ${a} || ${b}}one'
          r'%{else}none%{endif}';
      expect(render(both, params: {'a': 1, 'b': 1}), 'both');
      expect(render(both, params: {'b': 1}), 'one');
      expect(render(both), 'none');
      expect(
        render(
          r'%{if (${a} || ${b}) && !${c}}yes%{else}no%{endif}',
          params: {'b': 1},
        ),
        'yes',
      );
      expect(
        render(
          r'%{if all(${street}, ${city})}full%{else}partial%{endif}',
          params: {'street': 'x'},
        ),
        'partial',
      );
    });

    test('TPL-IF-05: a context value and an import can be tested', () {
      TomResourceContext.setApplication({'stage': 'prod'});
      expect(render(r"%{if #{stage} == 'prod'}live%{endif}"), 'live');
      expect(
        render(r'%{if @{a.b}}has%{else}none%{endif}', texts: {'a.b': 'x'}),
        'has',
      );
      expect(render(r'%{if @{a.b}}has%{else}none%{endif}'), 'none');
    });

    test('TPL-IF-06: conditions nest', () {
      const source = r'%{if ${a}}A%{if ${b}}B%{else}b%{endif}%{else}a%{endif}';
      expect(render(source, params: {'a': 1, 'b': 1}), 'AB');
      expect(render(source, params: {'a': 1}), 'Ab');
      expect(render(source), 'a');
    });

    test('TPL-IF-07: a block that is not closed, or closed twice, is an '
        'error at the directive', () {
      expect(
        () => render(r'x %{if ${a}}y', key: 'k'),
        fails('unbalanced_block', textKey: 'k', position: 2),
      );
      expect(() => render(r'%{endif}'), fails('unbalanced_block'));
      expect(() => render(r'%{else}'), fails('unbalanced_block'));
      expect(
        () => render(r'%{if ${a}}%{else}%{else}%{endif}'),
        fails('unbalanced_block'),
      );
      expect(
        () => render(r'%{if ${a}}%{else}%{elseif ${b}}%{endif}'),
        fails('unbalanced_block'),
      );
      expect(() => render(r'%{if ${a}}%{endfor}'), fails('unbalanced_block'));
    });

    test('TPL-IF-08: an unknown directive and a malformed condition are '
        'errors', () {
      expect(() => render(r'%{unless ${a}}'), fails('unknown_directive'));
      expect(
        () => render(r'%{if ${a} ==}x%{endif}'),
        fails('malformed_marker'),
      );
      expect(() => render(r'%{if gender}x%{endif}'), fails('malformed_marker'));
      expect(() => render(r'%{if (${a}}x%{endif}'), fails('malformed_marker'));
    });
  });

  group('TPL-FOR %{for}', () {
    test('TPL-FOR-01: the body is rendered once per item, with the item '
        'and its position', () {
      expect(
        render(
          r'%{for line in ${lines}}${lineIndex}:${line}'
          r'%{if !${lineLast}}, %{endif}%{endfor}',
          params: {
            'lines': ['a', 'b', 'c'],
          },
        ),
        '0:a, 1:b, 2:c',
      );
      expect(
        render(
          r'%{for p in ${people}}%{if ${pFirst}}> %{endif}${p.name} '
          r'%{endfor}',
          params: {
            'people': [
              {'name': 'Ada'},
              {'name': 'Bob'},
            ],
          },
        ),
        '> Ada Bob ',
      );
    });

    test('TPL-FOR-02: a missing or empty list renders nothing; a value '
        'that is no list is an error', () {
      expect(render(r'[%{for x in ${xs}}${x}%{endfor}]'), '[]');
      expect(
        render(r'[%{for x in ${xs}}${x}%{endfor}]', params: {'xs': <int>[]}),
        '[]',
      );
      expect(
        () => render(
          r'%{for x in ${xs}}${x}%{endfor}',
          key: 'k',
          params: {'xs': 5},
        ),
        fails('not_a_list', textKey: 'k', position: 0),
      );
    });

    test('TPL-FOR-03: a repetition that is malformed or not closed is an '
        'error', () {
      expect(
        () => render(r'%{for x of ${xs}}%{endfor}'),
        fails('malformed_marker'),
      );
      expect(() => render(r'%{for x in ${xs}}'), fails('unbalanced_block'));
    });
  });

  group('TPL-OBS observables are read as their values', () {
    test('TPL-OBS-01: an observable is inserted as the value it holds', () {
      expect(
        render(
          r'${name} is ${age}, ${share}, ${active}',
          params: {
            'name': TomString('Ada'),
            'age': TomInt(36),
            'share': TomDouble(0.5),
            'active': TomBool(true),
          },
        ),
        'Ada is 36, 0.5, true',
      );
    });

    test('TPL-OBS-02: an observable holding null is missing', () {
      expect(
        render(r'[${mail}]', params: {'mail': TomNString(null)}),
        r'[${mail}]',
      );
      expect(
        render(r"${mail|default:'none'}", params: {'mail': TomNString(null)}),
        'none',
      );
    });

    test('TPL-OBS-03: conditions and comparisons read the value', () {
      final params = {'active': TomBool(false), 'state': TomString('open')};
      expect(
        render(r'%{if ${active}}on%{else}off%{endif}', params: params),
        'off',
      );
      expect(
        render(r"%{if ${state} == 'open'}open%{endif}", params: params),
        'open',
      );
    });

    test('TPL-OBS-04: a function receives the value', () {
      expect(
        render(r'${name|upper}', params: {'name': TomString('Ada')}),
        'ADA',
      );
      expect(
        render(r'${name|cut:2}', params: {'name': TomString('Ada')}),
        isNot(contains('~')),
      );
    });

    test('TPL-OBS-05: a repetition walks a TomList and reads its items', () {
      final lines = TomList<TomString>()
        ..addAll([TomString('a'), TomString('b')]);
      expect(
        render(
          r'%{for line in ${lines}}${line};%{endfor} ${lines.1}',
          params: {'lines': lines},
        ),
        'a;b; b',
      );
    });

    test('TPL-OBS-06: a TomMap is read by its keys', () {
      final totals = TomMap<String, TomInt>()..add('eu', TomInt(3));
      expect(render(r'${totals.eu}', params: {'totals': totals}), '3');
    });

    test('TPL-OBS-07: an enum, also an observable one, shows its name', () {
      expect(
        render(
          r'${level} ${observed}',
          params: {
            'level': _Level.warning,
            'observed': TomObservableEnum(_Level.error, values: _Level.values),
          },
        ),
        'warning error',
      );
    });

    test('TPL-OBS-08: a context value may be an observable', () {
      TomResourceContext.setApplication({'dealer': TomString('4711')});
      expect(render(r'#{dealer}'), '4711');
    });

    test('TPL-OBS-09: an observable a function returns is unpacked', () {
      TomTextFunctions.register('greeting', (args, c) => TomString('Hi'));
      expect(render(r'${greeting}'), 'Hi');
    });
  });

  group('TPL-RESERVED ={ } and !{ }', () {
    test('TPL-RESERVED-01: ={ } is refused, naming the text', () {
      expect(
        () => render(r'Total ={ ${a} + 1 }', key: 'order.total'),
        fails('expression_reserved', textKey: 'order.total', position: 6),
      );
    });

    test('TPL-RESERVED-02: !{ } without an evaluator is an error naming '
        'the text', () {
      expect(
        () => render(r'x !{ now() }', key: 'k'),
        fails('script_evaluator_missing', textKey: 'k', position: 2),
      );
    });

    test('TPL-RESERVED-03: !{ } is handed to the installed evaluator with '
        'the key, the parameters, the context and the language', () {
      final evaluator = _Evaluator();
      TomTextTemplate.scriptEvaluator = evaluator;
      TomResourceContext.setApplication({'stage': 'test'});
      expect(
        render(r'[!{ a + b }]', key: 'k', params: {'a': 1}, language: 'de'),
        '[script(a + b)]',
      );
      expect(evaluator.scope!.key, 'k');
      expect(evaluator.scope!.params, {'a': 1});
      expect(evaluator.scope!.context['stage'], 'test');
      expect(evaluator.scope!.language, 'de');
    });
  });

  group('TPL-ERR malformed markers', () {
    test('TPL-ERR-01: a marker that is not closed, or has no name, is an '
        'error with its position', () {
      expect(
        () => render(r'Hello ${name', key: 'k'),
        fails('malformed_marker', textKey: 'k', position: 6),
      );
      expect(() => render(r'${}'), fails('malformed_marker', position: 0));
      expect(() => render(r'${a b}'), fails('malformed_marker'));
      expect(() => render(r'${a.}'), fails('malformed_marker'));
      expect(() => render(r'${a|}'), fails('malformed_marker'));
      expect(() => render(r"${a|default:'x}"), fails('malformed_marker'));
      expect(() => render(r'@{}'), fails('malformed_marker'));
      expect(() => render(r'@{a@}'), fails('malformed_marker'));
    });

    test('TPL-ERR-02: the message names the key, the offset and the '
        'text', () {
      try {
        render(r'Hello ${name', key: 'app.greeting');
        fail('no exception');
      } on TomTextTemplateException catch (e) {
        expect(e.defaultUserMessage, contains('"app.greeting"'));
        expect(e.defaultUserMessage, contains('offset 6'));
        expect(e.defaultUserMessage, contains(r'Hello ${name'));
      }
    });
  });

  group('TPL-API the template', () {
    test('TPL-API-01: a text without a marker is answered as it is, and '
        'is plain', () {
      const plain = 'Nothing {here} to do';
      expect(TomTextTemplate.hasMarkers(plain), isFalse);
      expect(identical(TomTextTemplate.renderText(plain), plain), isTrue);
      expect(TomTextTemplate.parse(plain).isPlain, isTrue);
      expect(TomTextTemplate.parse(r'${x}').isPlain, isFalse);
    });

    test('TPL-API-02: a text is parsed once', () {
      const source = r'Hello ${name}';
      expect(
        identical(TomTextTemplate.parse(source), TomTextTemplate.parse(source)),
        isTrue,
      );
    });

    test('TPL-API-03: a template names the parameters, context values and '
        'functions it uses, loop variables left out', () {
      final template = TomTextTemplate.parse(
        r'${a|upper} #{stage} @{k.${b|plural}} %{if matches(${c}, ${d})}'
        r'%{for x in ${xs}}${x} ${xIndex} ${e}%{endfor}%{endif}',
      );
      expect(template.parameterNames, {'a', 'b', 'c', 'd', 'xs', 'e'});
      expect(template.contextNames, {'stage'});
      expect(template.functionNames, {'upper', 'plural', 'matches'});
    });

    test('TPL-API-04: the language given wins over the context', () {
      const texts = {'n.one': 'one', 'n.few': 'few', 'n.many': 'many'};
      expect(
        render(
          r'@{n.${c|plural}}',
          texts: texts,
          params: {'c': 3},
          language: 'pl',
        ),
        'few',
      );
      TomResourceContext.setLocale('pl');
      expect(
        render(r'@{n.${c|plural}}', texts: texts, params: {'c': 5}),
        'many',
      );
    });
  });

  test('TPL-SCRIPT-USES: usesScripts says whether a text holds a !{} script, '
      'in a condition or a repetition too', () {
    expect(TomTextTemplate.parse(r'Hello ${name}').usesScripts, isFalse);
    expect(TomTextTemplate.parse('!!{ literal }').usesScripts, isFalse);
    expect(TomTextTemplate.parse('a !{ 1 + 1 } b').usesScripts, isTrue);
    expect(
      TomTextTemplate.parse(r'%{if ${x}}!{ x }%{endif}').usesScripts,
      isTrue,
    );
    expect(
      TomTextTemplate.parse(r'%{for i in ${xs}}!{ i }%{endfor}').usesScripts,
      isTrue,
    );
  });
}

class _Ref {
  const _Ref(this.id);
  final String id;
}

class _Evaluator implements TomTextScriptEvaluator {
  TomTextScriptScope? scope;

  @override
  Object? evaluate(String script, TomTextScriptScope scope) {
    this.scope = scope;
    return 'script($script)';
  }
}
