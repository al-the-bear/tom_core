/// Demonstrates the structural resolver: stems, the locale chain, context
/// stems and the values that begin with `@`.
///
/// This example covers:
/// - a hierarchy of two stems, each with its locale chain, a later one
///   winning
/// - `@ref:` (also into a named hierarchy), `@file:`, `@tree:`, the `...`
///   spread and `@remove`
/// - context stems chosen by the context hierarchy, per request
/// - a structural error, naming the key, the file and the source
///
/// The reference is `doc/resources/text_language.md`, section "Structure of
/// the resources".
///
/// To run this file on its own:
/// ```bash
/// dart run --enable-asserts example/samples/resources/08_resource_hierarchy_example.dart
/// ```
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../../sample_preamble.dart';

Future<void> run() async {
  print('=== 08: Resource Hierarchy Example ===\n');

  // Files in memory; a server reads files or a database the same way.
  final source = TomMemoryResourceSource({
    'tom_default.json': {
      'buttons': {'ok': 'OK', 'cancel': 'Cancel'},
      'footer': 'Built with Tom Core',
    },
    'tom_default_de.json': {
      'buttons': {'ok': 'OK', 'cancel': 'Abbrechen'},
    },
    'res/forge_app.json': {
      'title': 'Forge',
      'dialog': {'...': '@ref:buttons@tom_default', 'heading': '@ref:..title'},
      'footer': '@remove',
      'mail': {'welcome': '@file:mails/welcome.tpl'},
      'address': '@tree:shared/address.yaml',
    },
    'res/forge_app_de.json': {
      'dialog': {'ok': 'Übernehmen'},
    },
    'res/forge_app@EU.json': {'title': 'Forge Europe'},
    'res/mails/welcome.tpl': r'Welcome to ${product}, ${name}!',
    'res/shared/address.yaml': 'street: Main 1\ncity: Hamburg\n',
  });
  final hierarchy = TomResourceHierarchy([
    'tom_default',
    'res/forge_app',
  ], source: source);

  // ===========================================================================
  // Example 1: the locale chain and the directives
  // ===========================================================================

  print('1. German, with every directive resolved:');
  final german = await hierarchy.loadFor(language: 'de');
  print('   dialog:  ${german.values['dialog']}');
  print('   address: ${german.values['address']}');
  print('   footer removed: ${!german.values.containsKey('footer')}');
  final welcome = TomTextTemplate.renderText(
    german.textAt('mail.welcome')!,
    params: {'product': german.textAt('title'), 'name': 'Erin'},
  );
  print('   mail:    $welcome');
  print('');

  // ===========================================================================
  // Example 2: context stems, per request
  // ===========================================================================

  print('2. A context stem for the region EU:');
  TomResourceContext.setHierarchy(['region']);
  final europe = await TomResourceContext.run({
    'region': 'EU',
  }, () => hierarchy.load());
  print('   files: ${europe.files.join(', ')}');
  print('   title: ${europe.textAt('title')}');
  print('');

  // ===========================================================================
  // Example 3: a structural error
  // ===========================================================================

  print('3. A reference to a key that does not exist:');
  source.put('res/forge_app_fr.json', {'title': '@ref:nowhere'});
  String? error;
  try {
    await hierarchy.loadFor(language: 'fr');
  } on TomResourceStructureException catch (e) {
    error = '${e.kind} at ${e.resourceKey} in ${e.file}';
  }
  print('   $error');
  print('');

  // ===========================================================================
  // Assertions
  // ===========================================================================

  assert(
    german.values['dialog'].toString() ==
        '{heading: Forge, ok: Übernehmen, cancel: Abbrechen}',
  );
  assert(
    german.values['address'].toString() == '{street: Main 1, city: Hamburg}',
  );
  assert(!german.values.containsKey('footer'));
  assert(welcome == 'Welcome to Forge, Erin!');
  assert(europe.textAt('title') == 'Forge Europe');
  assert(europe.contextPath.single == 'EU');
  assert(error == 'missing_target at title in res/forge_app_fr.json');

  TomResourceContext.setHierarchy(const []);
}

/// Standalone entry point.
Future<void> main() async {
  prepareSampleProcess();
  await run();
}
