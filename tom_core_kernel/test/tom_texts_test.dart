import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

/// `fillTextParams` and `TomTexts`: texts with `{name}` parameters, read
/// under the scope a component was constructed in, by code that is no
/// widget.
void main() {
  group('TXT-FILL fillTextParams', () {
    test('TXT-FILL-01: each {name} is replaced by its value as text', () {
      expect(
        fillTextParams('Row has {count} errors in {field}.', {
          'count': 3,
          'field': 'Name',
        }),
        'Row has 3 errors in Name.',
      );
    });

    test('TXT-FILL-02: a placeholder without a value stays as written', () {
      expect(
        fillTextParams('Hello {name}, {missing}', {'name': 'Ada'}),
        'Hello Ada, {missing}',
      );
      expect(fillTextParams('Hello {name}', null), 'Hello {name}');
      expect(fillTextParams('Hello {name}', const {}), 'Hello {name}');
    });

    test('TXT-FILL-03: an inserted value is never filled again', () {
      // Replacing one name after the other would turn the inserted `{b}`
      // into `2`, depending on the map's order.
      expect(fillTextParams('{a} and {b}', {'a': '{b}', 'b': 2}), '{b} and 2');
      expect(fillTextParams('{b} and {a}', {'a': '{b}', 'b': 2}), '2 and {b}');
    });

    test('TXT-FILL-04: a placeholder used twice is filled twice; braces '
        'around no name are text', () {
      expect(fillTextParams('{x}-{x}', {'x': 1}), '1-1');
      expect(fillTextParams('{} { x } {{x}}', {'x': 1}), '{} { x } {1}');
    });

    test('TXT-FILL-05: a null value is written as null, like toString', () {
      expect(fillTextParams('[{v}]', {'v': null}), '[null]');
    });

    test('TXT-FILL-06: valueToText decides how a value is shown, e.g. a text '
        'reference resolved first', () {
      expect(
        fillTextParams(
          'Saved {what}.',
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
              'doneMessage': 'Renamed {from} to {to}.',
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
        'Renamed x to {to}.',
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
