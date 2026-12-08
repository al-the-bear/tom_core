import 'package:test/test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

/// `fillTextParams` and `TomTexts`: texts with `${name}` parameters, read
/// under the scope a component was constructed in, by code that is no
/// widget.
void main() {
  group('TXT-FILL fillTextParams', () {
    test('TXT-FILL-01: each \${name} is replaced by its value as text', () {
      expect(
        fillTextParams(r'Row has ${count} errors in ${field}.', {
          'count': 3,
          'field': 'Name',
        }),
        'Row has 3 errors in Name.',
      );
    });

    test('TXT-FILL-02: a parameter without a value stays as written', () {
      expect(
        fillTextParams(r'Hello ${name}, ${missing}', {'name': 'Ada'}),
        r'Hello Ada, ${missing}',
      );
      expect(fillTextParams(r'Hello ${name}', null), r'Hello ${name}');
      expect(fillTextParams(r'Hello ${name}', const {}), r'Hello ${name}');
      // Null is no value: written as "null" it would read as finished text.
      expect(fillTextParams(r'[${v}]', {'v': null}), r'[${v}]');
    });

    test('TXT-FILL-03: an inserted value is never filled again', () {
      expect(
        fillTextParams(r'${a} and ${b}', {'a': r'${b}', 'b': 2}),
        r'${b} and 2',
      );
      expect(
        fillTextParams(r'${b} and ${a}', {'a': r'${b}', 'b': 2}),
        r'2 and ${b}',
      );
    });

    test('TXT-FILL-04: a parameter used twice is filled twice; braces '
        'without a prefix are text', () {
      expect(fillTextParams(r'${x}-${x}', {'x': 1}), '1-1');
      expect(fillTextParams(r'{} {x} { x } ${x}', {'x': 1}), '{} {x} { x } 1');
    });

    test('TXT-FILL-05: the whole text language applies: filters, '
        'conditions', () {
      expect(
        fillTextParams(r'${name|upper}%{if ${vip}} (VIP)%{endif}', {
          'name': 'ada',
          'vip': true,
        }),
        'ADA (VIP)',
      );
    });

    test('TXT-FILL-06: valueToText decides how a value is shown, e.g. a text '
        'reference resolved first', () {
      expect(
        fillTextParams(
          r'Saved ${what}.',
          {'what': const _Ref('file')},
          valueToText: (value) => value is _Ref ? 'the ${value.id}' : '$value',
        ),
        'Saved the file.',
      );
    });
  });

  group('TXT-SCOPE TomTexts', () {
    setUp(() {
      TomTextResourceProvider.setAppResourceProvider(
        TomTextResourceProvider.from({
          'files': {
            'rename': {
              'doneMessage': r'Renamed ${from} to ${to}.',

              'title': 'Rename',
            },
          },
          'rename': {'title': 'Root rename'},
          'workbench': {
            'explorer': {
              'rename': {'title': 'Rename in explorer'},
            },
          },
        }),
      );
    });

    tearDown(TomTextResourceProvider.clearAppResourceProvider);

    test('TXT-SCOPE-01: the scope is the one current at construction, not '
        'at lookup', () {
      final texts = TomScope.withScope('files', () => TomTexts());
      expect(texts.scopePath, 'files');
      // Read outside the scope: the captured scope still applies.
      expect(texts.text('rename.title'), 'Rename');
      expect(texts.path('rename.title'), 'files.rename.title');
    });

    test('TXT-SCOPE-02: text fills its parameters', () {
      final texts = TomScope.withScope('files', () => TomTexts());
      expect(
        texts.text('rename.doneMessage', params: {'from': 'a', 'to': 'b'}),
        'Renamed a to b.',
      );
    });

    test('TXT-SCOPE-03: a missing text is its full path for text, null for '
        'textOrNull', () {
      final texts = TomScope.withScope('files', () => TomTexts());
      expect(texts.text('rename.nothing'), 'files.rename.nothing');
      expect(texts.textOrNull('rename.nothing'), isNull);
      expect(texts.exists('rename.title'), isTrue);
      expect(texts.exists('rename.nothing'), isFalse);
    });

    test('TXT-SCOPE-04: textOrNull fills its parameters too', () {
      final texts = TomScope.withScope('files', () => TomTexts());
      expect(
        texts.textOrNull('rename.doneMessage', params: {'from': 'x'}),
        r'Renamed x to ${to}.',
      );
    });

    test('TXT-SCOPE-05: nested scopes give a nested path; the root scope an '
        'id as written', () {
      final nested = TomScope.withScope(
        'workbench',
        () => TomScope.withScope('explorer', () => TomTexts()),
      );
      expect(nested.text('rename.title'), 'Rename in explorer');
      final root = TomTexts(TomScope.defaultScope);
      expect(root.scopePath, '');
      expect(root.path('rename.title'), 'rename.title');
      expect(root.text('rename.title'), 'Root rename');
    });

    test('TXT-SCOPE-06: an explicit scope wins over the current one', () {
      final files = TomScope.withScope('files', () => TomScope.current);
      final texts = TomScope.withScope('workbench', () => TomTexts(files));
      expect(texts.scopePath, 'files');
    });

    test('TXT-SCOPE-07: an explicit provider is read instead of the '
        "application's", () {
      final local = TomTextResourceProvider.from({
        'files': {
          'rename': {'title': 'Local'},
        },
      });
      final texts = TomScope.withScope('files', () => TomTexts(null, local));
      expect(texts.text('rename.title'), 'Local');
    });

    test('TXT-SCOPE-08: run executes a body in the captured scope', () {
      final texts = TomScope.withScope('files', () => TomTexts());
      expect(texts.run(() => TomScope.current.getScopePath()), 'files');
      expect(texts.run(() => TomTexts().scopePath), 'files');
    });

    test('TXT-SCOPE-09: without an installed provider a lookup is the '
        "bootstrap error it is for the provider's own readers", () {
      TomTextResourceProvider.clearAppResourceProvider();
      final texts = TomTexts();
      expect(() => texts.text('x'), throwsA(isA<TomResourceException>()));
    });
  });

  group('TXT-COUNT TomTexts.count and imports', () {
    setUp(() {
      TomResourceContext.reset();
      TomTextResourceProvider.setAppResourceProvider(
        TomTextResourceProvider.from({
          'files': {
            'doneMessage': r'Renamed ${from} to ${to}.',
            'again': r'@{.doneMessage} Again?',
            'resultsMessage': {
              'zero': 'No results',
              'one': '1 result',
              'other': r'${count} results in ${place}',
            },
            'itemsMessage': {'other': r'${count} items'},
            'plikiMessage': {
              'one': r'${count} plik',
              'few': r'${count} pliki',
              'many': r'${count} plików',
              'other': r'${count} pliku',
            },
          },
        }),
      );
    });

    tearDown(() {
      TomResourceContext.reset();
      TomTextResourceProvider.clearAppResourceProvider();
    });

    test('TXT-COUNT-01: the entry is the plural form of the count; zero '
        'when there is one for 0; the parameters and count are filled', () {
      final texts = TomScope.withScope('files', () => TomTexts());
      String results(num n) =>
          texts.count('resultsMessage', n, params: {'place': 'docs'});
      expect(results(0), 'No results');
      expect(results(1), '1 result');
      expect(results(7), '7 results in docs');
    });

    test('TXT-COUNT-02: without an entry for the form, other is taken; '
        'without any, the path', () {
      final texts = TomScope.withScope('files', () => TomTexts());
      expect(texts.count('itemsMessage', 0), '0 items');
      expect(texts.count('itemsMessage', 1), '1 items');
      expect(texts.count('nothingMessage', 2), 'files.nothingMessage');
    });

    test('TXT-COUNT-03: the form follows the language of the context', () {
      final texts = TomScope.withScope('files', () => TomTexts());
      TomResourceContext.setLocale('pl');
      expect(texts.count('plikiMessage', 1), '1 plik');
      expect(texts.count('plikiMessage', 3), '3 pliki');
      expect(texts.count('plikiMessage', 5), '5 plików');
      expect(
        TomResourceContext.run({
          'language': 'en',
        }, () => texts.count('plikiMessage', 3)),
        '3 pliku',
      );
    });

    test('TXT-COUNT-04: a text read through TomTexts imports relative to '
        'its own key, from the same provider', () {
      final texts = TomScope.withScope('files', () => TomTexts());
      expect(
        texts.text('again', params: {'from': 'a', 'to': 'b'}),
        'Renamed a to b. Again?',
      );
      expect(
        texts.textOrNull('again', params: {'from': 'a', 'to': 'b'}),
        'Renamed a to b. Again?',
      );
    });
  });

  group('TXT-PATH TomScope.joinPath', () {
    test('TXT-PATH-01: the separator is dropped at the root', () {
      expect(TomScope.joinPath('', 'save'), 'save');
      expect(TomScope.joinPath('files', 'save'), 'files.save');
      expect(TomScope.joinPath('a.b', 'c.d'), 'a.b.c.d');
    });
  });
}

/// A stand-in for a package family's own text reference type.
class _Ref {
  const _Ref(this.id);
  final String id;
}
