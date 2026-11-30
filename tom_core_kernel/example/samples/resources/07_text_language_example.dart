/// Demonstrates the text language of the resources.
///
/// This example covers:
/// - imports (`@{key}`, relative `@{.sibling}`) and a key chosen by a
///   parameter, with an alternative
/// - a function applied to a value, and a default for a missing one
/// - a count text: one entry per plural form, chosen by the language
/// - a condition and a repetition
/// - the resource context (`#{name}`), and a function of the application
/// - numbers, dates and time zones, formatted for the locale
///
/// The reference is `doc/resources/text_language.md`. Texts are raw strings
/// here, because `${` in an ordinary Dart string is Dart's own interpolation.
///
/// To run this file on its own:
/// ```bash
/// dart run --enable-asserts example/samples/resources/07_text_language_example.dart
/// ```
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../../sample_preamble.dart';

void run() {
  print('=== 07: Text Language Example ===\n');

  TomTextResourceProvider.setAppResourceProvider(
    TomTextResourceProvider.from({
      'mail': {
        'salutation': {'female': 'Mrs', 'male': 'Mr', 'other': ''},
        'greeting':
            r'Dear @{.salutation.${gender}, .salutation.other} ${lastName|upper},',
        'signature': r'Regards, ${sender|default:"the team"} (#{stage})',
        'body': r'@{.greeting} thank you. @{.signature}',
        'overdue': {
          'one': r'${count} task is overdue',
          'other': r'${count} tasks are overdue',
        },
        'invoice':
            r'${amount|currency:EUR}, due ${due|date:long} at '
            r"${due|zone:'Europe/Berlin'|time} Berlin time",
        'tasks':
            r'%{if ${tasks}}Open: %{for t in ${tasks}}${t|shout}'
            r'%{if !${tLast}}, %{endif}%{endfor}%{else}Nothing open%{endif}',
      },
    }),
  );
  TomResourceContext.setApplication({'stage': 'test'});
  TomTextFunctions.register('shout', (args, context) => '${args[0]}!');
  final texts = TomScope.withScope('mail', () => TomTexts());

  // ===========================================================================
  // Example 1: imports, a chosen key, functions, the context
  // ===========================================================================

  print('1. Imports, a key chosen by a parameter, functions:');
  final body = texts.text(
    'body',
    params: {'gender': 'female', 'lastName': 'Kyaw'},
  );
  final unknown = texts.text(
    'greeting',
    params: {'gender': 'unknown', 'lastName': 'Kyaw'},
  );
  print('   $body');
  print('   $unknown');
  print('');

  // ===========================================================================
  // Example 2: a count text
  // ===========================================================================

  print('2. A count text:');
  final one = texts.count('overdue', 1);
  final many = texts.count('overdue', 4);
  print('   $one');
  print('   $many');
  print('');

  // ===========================================================================
  // Example 3: a condition and a repetition
  // ===========================================================================

  print('3. A condition and a repetition:');
  final open = texts.text(
    'tasks',
    params: {
      'tasks': ['call', 'write'],
    },
  );
  final none = texts.text('tasks');
  print('   $open');
  print('   $none');
  print('');

  // ===========================================================================
  // Example 4: numbers, dates and time zones
  // ===========================================================================

  print('4. Numbers, dates and time zones, per locale:');
  final invoice = {'amount': 1234.5, 'due': DateTime.utc(2026, 12, 1, 9)};
  final english = texts.text('invoice', params: invoice);
  // The locale comes from the context: here one block, on a server a request.
  final german = TomResourceContext.run({
    'language': 'de',
    'country': 'DE',
  }, () => texts.text('invoice', params: invoice));
  print('   $english');
  print('   $german');
  print('');

  // ===========================================================================
  // Assertions
  // ===========================================================================

  assert(body == 'Dear Mrs KYAW, thank you. Regards, the team (test)');
  assert(unknown == 'Dear  KYAW,');
  assert(one == '1 task is overdue');
  assert(many == '4 tasks are overdue');
  assert(open == 'Open: call!, write!');
  assert(none == 'Nothing open');
  // CLDR's spaces: a narrow no-break space before AM, a no-break one before €.
  assert(
    english == '€1,234.50, due December 1, 2026 at 10:00\u202fAM Berlin time',
  );
  assert(
    german == '1.234,50\u00a0€, due 1. Dezember 2026 at 10:00 Berlin time',
  );

  TomTextFunctions.unregister('shout');
  TomResourceContext.setApplication(const {});
}

/// Standalone entry point.
void main() {
  prepareSampleProcess();
  run();
}
