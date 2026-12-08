import 'package:test/test.dart';
import 'package:tom_resource_testing/tom_resource_testing.dart';

void main() {
  const kinds = TextElementKinds.standard;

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
      expect(progress.missingRequired({}), isEmpty);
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
}
