import 'package:test/test.dart';
import 'package:tom_resource_testing/tom_resource_testing.dart';

void main() {
  // The kinds as the check uses them: the guideline's table resolved against
  // tom_flutter_ui's text-key catalogue.
  final kinds = TextElementKinds.standard.resolvedWith(
    TextKeyCatalogue.bundled,
  );

  test('the longest suffix names the kind', () {
    expect(kinds.suffixOf('saveButton'), 'Button');
    expect(kinds.suffixOf('closeIconButton'), 'IconButton');
    expect(kinds.suffixOf('filterSearchField'), 'SearchField');
    expect(kinds.suffixOf('nameField'), 'Field');
    expect(kinds.suffixOf('dateDialog'), 'Dialog');
    expect(kinds.suffixOf('datePickerDialog'), 'PickerDialog');
    expect(kinds.suffixOf('emptyEmptyState'), 'EmptyState');
  });

  test('a suffix needs a lowercase-led word before it', () {
    expect(kinds.kindOf('Button'), isNull);
    expect(kinds.kindOf('buttons'), isNull);
    expect(kinds.kindOf('settings'), isNull);
    expect(kinds.kindOf('SaveButton'), isNull);
  });

  test('allowed keys, with groups', () {
    final field = kinds.kindOf('nameField')!;
    expect(field.allows('label'), isTrue);
    expect(field.allows('error.empty'), isTrue);
    expect(field.allows('error'), isFalse);
    expect(field.allows('tooltip'), isFalse);
  });

  test('required keys as alternatives', () {
    final message = kinds.kindOf('savedMessage')!;
    expect(message.missingRequired({'text'}), isEmpty);
    expect(message.missingRequired({'one', 'other'}), isEmpty);
    expect(message.missingRequired({'one'}), ['other']);
    expect(message.requiredText, 'text | one + other');
    expect(kinds.kindOf('datePickerDialog')!.missingRequired({}), isEmpty);
    expect(kinds.kindOf('renameDialog')!.missingRequired({}), ['title']);
  });

  // The guideline's section 3, revised to follow tom_flutter_ui's text-key
  // catalogue (`tomWrapperTextKeys`).
  group('the suffix table of the guideline', () {
    test('a field allows prefix, suffix and initialValue, and is complete '
        'with hint alone (TomCupertinoTextField)', () {
      final field = kinds.kindOf('nameField')!;
      for (final key in ['prefix', 'suffix', 'initialValue', 'hint']) {
        expect(field.allows(key), isTrue, reason: key);
      }
      expect(field.missingRequired({'hint'}), isEmpty);
      expect(field.missingRequired({'label'}), isEmpty);
      expect(field.missingRequired({'helper'}), ['label']);
      expect(field.requiredText, 'label | hint');
    });

    test('a select allows the one error of a TomDropdownMenu beside its '
        'groups, and is complete with hint alone (TomDropdownButton)', () {
      final select = kinds.kindOf('sizeSelect')!;
      expect(select.allows('error'), isTrue);
      expect(select.allows('error.empty'), isTrue);
      expect(select.missingRequired({'hint'}), isEmpty);
      expect(select.missingRequired({'tooltip'}), isEmpty);
      expect(select.requiredText, 'label | tooltip | hint');
    });

    test('a progress indicator allows label, the fallback of its '
        'semantics label', () {
      final progress = kinds.kindOf('uploadProgress')!;
      expect(progress.allows('label'), isTrue);
      expect(progress.allows('semanticsValue'), isTrue);
    });

    test('an icon or image requires alt', () {
      for (final name in ['warningIcon', 'logoImage']) {
        final kind = kinds.kindOf(name)!;
        expect(kind.missingRequired({}), ['alt'], reason: name);
        expect(kind.missingRequired({'alt'}), isEmpty, reason: name);
      }
    });

    test('a picker dialog has no title', () {
      final picker = kinds.kindOf('datePickerDialog')!;
      expect(picker.allows('title'), isFalse);
      expect(picker.allows('help'), isTrue);
    });

    test('a button may have a tooltip beside its required label', () {
      final button = kinds.kindOf('saveButton')!;
      expect(button.allows('tooltip'), isTrue);
      expect(button.missingRequired({'label'}), isEmpty);
    });
  });

  // The keys of a kind come from the components that draw it (section 3's
  // Component column), read from the catalogue; the table adds only what no
  // component reads.
  group('the kinds take their keys from the catalogue', () {
    test('every component the table names is in the catalogue', () {
      final catalogue = TextKeyCatalogue.bundled;
      for (final kind in TextElementKinds.standard.kinds) {
        for (final component in kind.components) {
          expect(
            catalogue.keysOf(component),
            isNotNull,
            reason: '${kind.suffixes.first} names $component',
          );
        }
      }
    });

    test('a kind with components lists by hand only keys no component '
        'reads', () {
      final catalogue = TextKeyCatalogue.bundled;
      for (final kind in TextElementKinds.standard.kinds) {
        final read = {
          for (final component in kind.components)
            for (final suffix in kind.suffixes)
              ...catalogue
                  .keysOf(component, elementName: 'x$suffix')!
                  .map((k) => k.suffix),
        };
        expect(
          kind.allowed.where(read.contains),
          isEmpty,
          reason: '${kind.suffixes.first}: a hand copy of catalogue keys',
        );
      }
    });

    test('a field allows the settings its components read, and knows them '
        'as settings', () {
      final field = kinds.kindOf('nameField')!;
      expect(field.allows('obscuringCharacter'), isTrue);
      expect(field.isSetting('obscuringCharacter'), isTrue);
      expect(field.isSetting('label'), isFalse);
      expect(field.allows('error.taken'), isTrue, reason: 'a table key');
    });

    test('a key every component requires is required: a progress '
        'indicator\'s label', () {
      final progress = kinds.kindOf('uploadProgress')!;
      expect(progress.missingRequired({}), ['label']);
      expect(progress.missingRequired({'label'}), isEmpty);
    });

    test('the table\'s alternatives stay: a field is complete with label or '
        'hint', () {
      final field = kinds.kindOf('nameField')!;
      expect(field.requiredText, 'label | hint');
    });

    test('a kind without components keeps its keys from the table', () {
      final view = kinds.kindOf('settingsView')!;
      expect(view.allows('title'), isTrue);
      expect(view.allows('label'), isFalse);
    });
  });

  group(
    'the empty state and the action take their keys from the catalogue',
    () {
      test('an empty state reads its keys from TomEmptyState', () {
        final kind = TextElementKinds.standard.kindOf('noFilesEmptyState')!;
        expect(kind.components, ['TomEmptyState']);
        final empty = kinds.kindOf('noFilesEmptyState')!;
        expect(empty.allows('actionLabel'), isTrue);
        expect(empty.missingRequired({}), ['title']);
      });

      test('an action reads its keys from TomAction, and keeps the kit\'s '
          'description', () {
        final kind = TextElementKinds.standard.kindOf('saveAction')!;
        expect(kind.components, ['TomAction']);
        expect(kind.allowed, ['description']);
        final action = kinds.kindOf('saveAction')!;
        expect(action.allows('tooltip'), isTrue);
        expect(action.isSetting('icon'), isTrue);
        expect(action.missingRequired({}), ['label']);
      });
    },
  );

  test('a field drawn by a TomInputDatePickerFormField may word its two '
      'validation messages, which Flutter words when they are absent', () {
    final kind = TextElementKinds.standard.kindOf('dueField')!;
    expect(kind.components, contains('TomInputDatePickerFormField'));
    final field = kinds.kindOf('dueField')!;
    expect(field.allows('errorFormat'), isTrue);
    expect(field.allows('errorInvalid'), isTrue);
    expect(field.missingRequired({'label'}), isEmpty);
  });
}
