/// The coverage check of the internationalisation guideline (section 7 of the
/// workspace guideline `_agent_guidelines/i18n.md`): a package's resource
/// files and its code held to each other.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'dart_source.dart';
import 'element_kinds.dart';
import 'package_texts.dart';
import 'text_key_catalogue.dart';

/// Where code names a text id: a named argument (`tomId: '...'`) or the
/// first argument of a call (`TomCtr.resolvePath('...')`,
/// `ForgeText('...')`), always as one string literal.
class TextIdCarrier {
  /// The named argument [name]: `tomId: 'rename.nameField'`. The literal is
  /// an element id.
  const TextIdCarrier.namedArgument(this.name)
    : callPattern = null,
      includesKey = false,
      paramsArgument = null,
      implicitParams = const {};

  /// A call whose name (the code just before its `(`) matches [pattern]
  /// directly before the `(`: `r'\bForgeText'` finds `ForgeText('...')` but
  /// not `ForgeText.literal('...')`, `r'\bscope\.text'` finds
  /// `scope.text('...')`. The literal is its first argument.
  ///
  /// With [includesKey] the literal is an element id followed by one of its
  /// keys (`actions.saveAction.label`); with [paramsArgument] the call's
  /// named argument of that name is a map literal whose keys are the text's
  /// parameters (`params: {'name': ...}`), checked against the text's
  /// `${name}` parameters. [implicitParams] are parameters the call passes
  /// beside that map (`TomTexts.count` passes `count`).
  const TextIdCarrier.call(
    String pattern, {
    this.includesKey = false,
    this.paramsArgument,
    this.implicitParams = const {},
  }) : callPattern = pattern,
       name = null;

  /// The named argument's name, for [TextIdCarrier.namedArgument].
  final String? name;

  /// The call's name pattern, for [TextIdCarrier.call].
  final String? callPattern;

  /// Whether the literal ends in a key of the element.
  final bool includesKey;

  /// The named argument holding the parameters, or null.
  final String? paramsArgument;

  /// The parameters the call passes beside [paramsArgument]'s map.
  final Set<String> implicitParams;

  /// `tomId: '...'`: every `tom_flutter_ui` widget.
  static const tomId = TextIdCarrier.namedArgument('tomId');

  /// `TomCtr.resolvePath('...', scope)`: a plain widget resolving an
  /// element's path to read its texts.
  static const resolvePath = TextIdCarrier.call(r'\bTomCtr\.resolvePath');

  /// The carriers every check knows.
  static const standard = [tomId, resolvePath];

  RegExp get _regExp => name != null
      ? RegExp('\\b${RegExp.escape(name!)}\\s*:\\s*')
      : RegExp('(?:$callPattern)\\s*\\(\\s*');

  @override
  String toString() => name != null ? '$name:' : '$callPattern(';
}

/// An id literal a carrier found in a source file (shared by the text and
/// the authorization coverage checks; not exported).
class FoundIdLiteral {
  FoundIdLiteral(this.carrier, this.match, this.literal);

  /// The carrier that found it.
  final TextIdCarrier carrier;

  /// The carrier's match in [DartSource.masked], ending at the literal.
  final Match match;

  /// The literal.
  final DartStringLiteral literal;

  /// Its value with each interpolation written as `${}`.
  String get shownValue =>
      literal.value.replaceAll(DartStringLiteral.interpolationMark, r'${}');
}

/// Every id literal [carriers] find in [source], carrier by carrier.
List<FoundIdLiteral> findIdLiterals(
  DartSource source,
  List<TextIdCarrier> carriers,
) => [
  for (final carrier in carriers)
    for (final match in carrier._regExp.allMatches(source.masked))
      if (source.literalAt(match.end) case final literal?)
        FoundIdLiteral(carrier, match, literal),
];

/// The Dart files of [root]`/lib`, generated files left out, sorted.
List<File> libDartFiles(String root) {
  final lib = Directory('$root/lib');
  if (!lib.existsSync()) return [];
  return lib
      .listSync(recursive: true)
      .whereType<File>()
      .where(
        (f) =>
            f.path.endsWith('.dart') &&
            !f.path.endsWith('.g.dart') &&
            !f.path.endsWith('.freezed.dart'),
      )
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
}

/// A string literal in `lib/` that the check would report as user-visible
/// but that is not, with the reason.
class AllowedLiteral {
  const AllowedLiteral({
    required this.file,
    required this.text,
    required this.reason,
  });

  /// The file, relative to the package root (`lib/src/x.dart`).
  final String file;

  /// The literal's text as it reads (escapes resolved, an interpolation as
  /// `${...}` is not matched: allow such a literal by its text with each
  /// interpolation written as `{}`).
  final String text;

  /// Why it is not translated.
  final String reason;
}

/// What a finding is about.
enum TextCoverageKind {
  /// The resource file breaks the shape of section 1 (top level, dotted key,
  /// `null`, list, a value that is neither a text nor a map).
  shape,

  /// An id the code uses is not in the file.
  missingId,

  /// A key the code uses (an id that includes its key) is not in the file.
  missingKey,

  /// An element of the file no code uses.
  unusedEntry,

  /// An entry with texts whose name ends in no type suffix of section 3.
  noSuffix,

  /// A key the element's kind does not allow.
  disallowedKey,

  /// A required key of the element's kind is missing.
  missingRequiredKey,

  /// The parameters a call passes and the text's placeholders differ.
  placeholders,

  /// A user-visible string literal left in `lib/`.
  literal,

  /// An allow-list entry no literal matches any more.
  unusedAllowance,

  /// Another language's file differs from the reference file.
  language,

  /// An id written with an interpolation, so no check can follow it.
  nonLiteralId,

  /// An id that names the package (the scope adds it).
  packageName,
}

/// One thing the coverage check found.
class TextCoverageFinding {
  const TextCoverageFinding({
    required this.kind,
    required this.message,
    required this.file,
    this.line,
    this.id,
    this.key,
  });

  /// What it is about.
  final TextCoverageKind kind;

  /// What is wrong, in a sentence.
  final String message;

  /// The file it is in, relative to the package root.
  final String file;

  /// The 1-based line, for a finding in code.
  final int? line;

  /// The id (element path) it is about, or null.
  final String? id;

  /// The key it is about, or null.
  final String? key;

  @override
  String toString() =>
      '[${kind.name}] $file${line == null ? '' : ':$line'}'
      '${id == null ? '' : ' $id${key == null ? '' : ' / $key'}'}: $message';
}

/// The coverage check's result.
class TextCoverageReport {
  const TextCoverageReport(this.packageName, this.findings);

  /// The package checked.
  final String packageName;

  /// Everything found, in the order of the checks.
  final List<TextCoverageFinding> findings;

  /// Whether nothing was found.
  bool get isClean => findings.isEmpty;

  /// The findings of [kind].
  List<TextCoverageFinding> ofKind(TextCoverageKind kind) => [
    for (final finding in findings)
      if (finding.kind == kind) finding,
  ];

  @override
  String toString() => isClean
      ? 'Text coverage of $packageName: clean'
      : 'Text coverage of $packageName: ${findings.length} finding(s)\n'
            '${findings.map((f) => '  $f').join('\n')}';
}

/// Thrown by [expectTextCoverage] when the check finds anything; the test
/// fails with its message.
class TextCoverageFailure implements Exception {
  TextCoverageFailure(this.report);

  /// The report.
  final TextCoverageReport report;

  @override
  String toString() => report.toString();
}

/// Calls whose string arguments are never shown to a user: log and trail
/// output, assertions, developer messages of errors and exceptions, keys,
/// patterns and URIs. Matched against the name of the call a literal is an
/// argument of.
const List<String> defaultNonUserCalls = [
  r'^(print|debugPrint|log|assert|Symbol|RegExp)$',
  r'[tT]rail$',
  r'^tomLog\.',
  r'(Error|Exception)$',
  r'^(Key|ValueKey|ObjectKey|GlobalKey|PageStorageKey|LocalKey)$',
  r'^Uri\.',
  r'^(DateFormat|NumberFormat)$',
];

/// Checks [packageName]'s resource files and code under [packageRoot]
/// (default: the current directory, the package root in its tests) against
/// each other, as section 7 of the guideline lists:
///
/// 1. every id the code uses is in `lib/resources/<package>_<reference>.json`
///    (and a key named with it, for a carrier that [TextIdCarrier.includesKey]);
/// 2. no element of the file is unused;
/// 3. every element's name ends in a type suffix of [kinds], with only
///    allowed keys and its required keys; the keys a kind allows and
///    requires are those its components read in tom_flutter_ui's text-key
///    [catalogue] (default: the one the package resolves,
///    [TextKeyCatalogue.forPackage]) plus the guideline's own. A form field
///    (`TomFormStringInput('name', ...)` under its form's `formId`) and a
///    list form or list toolbar named by `tomId` are checked by their class
///    against the catalogue's form keys instead, and need no type suffix;
///    besides their class's keys they may hold the shared captions
///    (`form.*`, `file.*`) and validation messages (`error.*`);
/// 4. the parameters a call passes match the text's `${name}` parameters;
/// 5. no user-visible string literal is left in `lib/` (unless a call of
///    [nonUserCalls] or an entry of [allowedLiterals] says why not);
/// 6. every other language's file has the reference file's texts with the
///    same placeholders (plus plural forms of its own), except the settings
///    (keys the catalogue marks `setting`: read, never shown, never
///    translated), which another language's file does not carry.
///
/// Ids are found where [carriers] say ([TextIdCarrier.standard] plus the
/// package family's own, such as `ForgeText`). [checkLiterals] off skips
/// point 5, for a package that is not migrated yet.
TextCoverageReport checkTextCoverage(
  String packageName, {
  String packageRoot = '.',
  String referenceLanguage = 'en',
  List<TextIdCarrier> carriers = const [],
  List<String> nonUserCalls = const [],
  List<AllowedLiteral> allowedLiterals = const [],
  TextElementKinds kinds = TextElementKinds.standard,
  TextKeyCatalogue? catalogue,
  bool checkLiterals = true,
}) => _Check(
  packageName: packageName,
  root: packageRoot,
  referenceLanguage: referenceLanguage,
  carriers: [...TextIdCarrier.standard, ...carriers],
  nonUserCalls: [
    for (final pattern in [...defaultNonUserCalls, ...nonUserCalls])
      RegExp(pattern),
  ],
  allowedLiterals: allowedLiterals,
  catalogue: catalogue ?? TextKeyCatalogue.forPackage(packageRoot),
  kinds: kinds,
  checkLiterals: checkLiterals,
).run();

/// Runs [checkTextCoverage] and throws a [TextCoverageFailure] naming every
/// finding unless the package is clean: one call in a package's
/// `test/i18n_coverage_test.dart`.
void expectTextCoverage(
  String packageName, {
  String packageRoot = '.',
  String referenceLanguage = 'en',
  List<TextIdCarrier> carriers = const [],
  List<String> nonUserCalls = const [],
  List<AllowedLiteral> allowedLiterals = const [],
  TextElementKinds kinds = TextElementKinds.standard,
  TextKeyCatalogue? catalogue,
  bool checkLiterals = true,
}) {
  final report = checkTextCoverage(
    packageName,
    packageRoot: packageRoot,
    referenceLanguage: referenceLanguage,
    carriers: carriers,
    nonUserCalls: nonUserCalls,
    allowedLiterals: allowedLiterals,
    kinds: kinds,
    catalogue: catalogue,
    checkLiterals: checkLiterals,
  );
  if (!report.isClean) throw TextCoverageFailure(report);
}

/// An element of a resource file: its path, kind (or the form classes that
/// read it) and keys with their texts.
class _Element {
  _Element(this.path, this.kind, [this.formClasses = const {}]);

  final String path;
  final TextElementKind? kind;

  /// The form classes the code reads this element with (a form field, a
  /// list form, a list toolbar); empty for an element checked by suffix.
  final Set<String> formClasses;
  final Map<String, String> texts = {};

  /// Its keys that are settings (read, never shown, never translated).
  final Set<String> settings = {};
}

/// A use of an id in code.
class _Use {
  _Use(
    this.id,
    this.file,
    this.line,
    this.carrier,
    this.params, {
    this.formClasses = const {},
    this.via,
    this.textless = false,
  });

  final String id;
  final String file;
  final int line;
  final TextIdCarrier carrier;
  final Set<String>? params;

  /// The form classes that read the element, for a form field or a form
  /// element named by `tomId`: one for a constructor, both a
  /// `TomFormFieldFamily` method can build for a family call; empty for an
  /// element checked by suffix.
  final Set<String> formClasses;

  /// How the code names it, when it is no carrier (`TomFormStringInput(`).
  final String? via;

  /// Whether a wrapper that reads no text names it (`TomSegmentedButton`,
  /// `TomCheckbox`, `TomDialog`): an element the guideline's table does not
  /// list has no texts of its own, so it needs no entry (it is still declared
  /// for authorization when it is interactive).
  final bool textless;

  String get naming => via ?? '$carrier';
}

/// A method call (`family.stringInput(`), its type arguments and the opening
/// of its arguments: a `TomFormFieldFamily` method when the catalogue names
/// it.
final RegExp _methodCall = RegExp(
  r'\.([a-z][A-Za-z0-9]*)\s*(?:<[^<>()]*(?:<[^<>()]*>[^<>()]*)*>\s*)?\(\s*',
);

/// `form:` as a named argument.
final RegExp _formArgument = RegExp(r'\bform\s*:');

/// A form field's constructor: a class of tom_flutter_ui's forms, its type
/// arguments, and the field id as its first argument.
final RegExp _formFieldConstructor = RegExp(
  r'\b((?:TomForm|TomCupertinoForm)[A-Za-z0-9]*)\s*(?:<[^<>()]*(?:<[^<>()]*>[^<>()]*)*>\s*)?\(\s*',
);

/// `class Name` (also `abstract class`, `final class`, ...).
final RegExp _classDeclaration = RegExp(r'\bclass\s+[A-Za-z_$][A-Za-z0-9_$]*');

/// `formId:` as a named argument.
final RegExp _formIdArgument = RegExp(r'\bformId\s*:\s*');

class _Check {
  _Check({
    required this.packageName,
    required this.root,
    required this.referenceLanguage,
    required this.carriers,
    required this.nonUserCalls,
    required this.allowedLiterals,
    required this.catalogue,
    required TextElementKinds kinds,
    required this.checkLiterals,
  }) : kinds = kinds.resolvedWith(catalogue);

  final String packageName;
  final String root;
  final String referenceLanguage;
  final List<TextIdCarrier> carriers;
  final List<RegExp> nonUserCalls;
  final List<AllowedLiteral> allowedLiterals;
  final TextKeyCatalogue catalogue;

  /// The kinds resolved against [catalogue]: the keys their components read.
  final TextElementKinds kinds;
  final bool checkLiterals;

  final findings = <TextCoverageFinding>[];
  final elements = <String, _Element>{};

  /// The elements the code reads with a form class, by path.
  final formClasses = <String, Set<String>>{};

  late final String referenceFile = textResourcePath(
    packageName,
    referenceLanguage,
  );

  void _add(
    TextCoverageKind kind,
    String file,
    String message, {
    int? line,
    String? id,
    String? key,
  }) => findings.add(
    TextCoverageFinding(
      kind: kind,
      message: message,
      file: file,
      line: line,
      id: id,
      key: key,
    ),
  );

  TextCoverageReport run() {
    // Why the code first: a form element is checked by the class the code
    // reads it with, which the file alone does not say.
    final uses = _scanCode();
    for (final use in uses) {
      if (use.formClasses.isNotEmpty) {
        formClasses.putIfAbsent(use.id, () => {}).addAll(use.formClasses);
      }
    }
    final reference = _readFile(referenceFile);
    if (reference != null) _collectElements(reference, '', referenceFile);
    _checkUses(uses);
    _checkLanguages(reference);
    return TextCoverageReport(packageName, List.unmodifiable(findings));
  }

  // --- the resource files -------------------------------------------------

  /// The block of [relative] under the package name, or null (with a shape
  /// finding) when it cannot be used.
  Map<String, dynamic>? _readFile(String relative) {
    final file = File('$root/$relative');
    if (!file.existsSync()) {
      _add(TextCoverageKind.shape, relative, 'the resource file is missing');
      return null;
    }
    final Object? json;
    try {
      json = jsonDecode(file.readAsStringSync());
    } on FormatException catch (error) {
      _add(TextCoverageKind.shape, relative, 'not JSON: ${error.message}');
      return null;
    }
    if (json is! Map<String, dynamic> ||
        json.length != 1 ||
        json[packageName] is! Map<String, dynamic>) {
      _add(
        TextCoverageKind.shape,
        relative,
        'the top level must be the one key "$packageName" holding an object',
      );
      return null;
    }
    final block = json[packageName] as Map<String, dynamic>;
    _checkShape(block, '', relative);
    return block;
  }

  void _checkShape(Map<String, dynamic> map, String path, String file) {
    for (final entry in map.entries) {
      // Why: a key directive is resolved away when the tree is built; the
      // texts it takes in are checked where they are written.
      if (TomResourceHierarchy.isKeyDirective(entry.key)) continue;
      final at = path.isEmpty ? entry.key : '$path.${entry.key}';
      final value = entry.value;
      if (entry.key.contains('.')) {
        _add(
          TextCoverageKind.shape,
          file,
          'a dotted key; nest it instead',
          id: at,
        );
      }
      if (value is Map<String, dynamic>) {
        _checkShape(value, at, file);
      } else if (value == null) {
        _add(
          TextCoverageKind.shape,
          file,
          'null; leave an untranslated entry out instead',
          id: at,
        );
      } else if (value is List) {
        _add(TextCoverageKind.shape, file, 'a list; texts only', id: at);
      } else if (value is! String) {
        _add(
          TextCoverageKind.shape,
          file,
          'a ${value.runtimeType}; texts only',
          id: at,
        );
      }
    }
  }

  /// Walks [map] (at [path]) for elements: an entry whose name ends in a type
  /// suffix, or that holds texts directly.
  void _collectElements(Map<String, dynamic> map, String path, String file) {
    for (final entry in map.entries) {
      if (TomResourceHierarchy.isKeyDirective(entry.key)) continue;
      final value = entry.value;
      if (value is! Map<String, dynamic>) continue;
      final at = path.isEmpty ? entry.key : '$path.${entry.key}';
      if (formClasses[at] case final classes?) {
        _collectFormElement(at, classes, value, file);
        continue;
      }
      final kind = kinds.kindOf(entry.key);
      final holdsTexts = value.entries.any(
        (e) => e.value is String && !TomResourceHierarchy.isKeyDirective(e.key),
      );
      if (kind == null && !holdsTexts) {
        _collectElements(value, at, file);
        continue;
      }
      final element = _Element(at, kind);
      elements[at] = element;
      _collectKeys(element, value, '', file);
      if (kind != null) {
        element.settings.addAll(element.texts.keys.where(kind.isSetting));
      }
      if (kind == null) {
        _add(
          TextCoverageKind.noSuffix,
          file,
          '"${entry.key}" holds texts but ends in no type suffix of the '
          'guideline (nameText, saveButton, ...)',
          id: at,
        );
        continue;
      }
      for (final key in element.texts.keys) {
        if (!kind.allows(key)) {
          _add(
            TextCoverageKind.disallowedKey,
            file,
            'a ${kinds.suffixOf(entry.key)} (${kind.description}) allows '
            '${kind.allowed.join(', ')}',
            id: at,
            key: key,
          );
        }
      }
      final missing = kind.missingRequired(element.texts.keys.toSet());
      if (missing.isNotEmpty) {
        _add(
          TextCoverageKind.missingRequiredKey,
          file,
          'a ${kinds.suffixOf(entry.key)} requires ${kind.requiredText}; '
          'missing ${missing.join(', ')}',
          id: at,
          key: missing.first,
        );
      }
    }
  }

  /// The element at [at] that the code reads with the form [classes]: only
  /// the keys those classes read, the shared captions (`form.*`, `file.*`)
  /// and the validation messages (`error.*`); every form key is optional, and
  /// no type suffix is asked for.
  void _collectFormElement(
    String at,
    Set<String> classes,
    Map<String, dynamic> value,
    String file,
  ) {
    final element = _Element(at, null, classes);
    elements[at] = element;
    _collectKeys(element, value, '', file);
    final read = <String, CatalogueKey>{
      for (final className in classes)
        for (final key in catalogue.formFieldKeys(className)!) key.suffix: key,
    };
    for (final key in element.texts.keys) {
      final known = read[key];
      if (known != null) {
        if (known.isSetting) element.settings.add(key);
        continue;
      }
      if (_sharedFormKey.hasMatch(key)) continue;
      final names = (classes.toList()..sort()).join(', ');
      _add(
        TextCoverageKind.disallowedKey,
        file,
        'a $names (form element) reads '
        '${read.isEmpty ? 'no key of its own' : (read.keys.toList()..sort()).join(', ')}, '
        'besides the shared captions (form.*, file.*) and validation '
        'messages (error.*)',
        id: at,
        key: key,
      );
    }
  }

  /// The keys every form element may hold beside its class's own: a field's
  /// overrides of the shared captions (`TomFormLabels`, `TomFileLabels`) and
  /// its validation messages.
  static final RegExp _sharedFormKey = RegExp(r'^(form|file|error)\.');

  /// Adds [map]'s texts to [element] under [prefix]; a map named by a type
  /// suffix is an element of its own.
  void _collectKeys(
    _Element element,
    Map<String, dynamic> map,
    String prefix,
    String file,
  ) {
    for (final entry in map.entries) {
      if (TomResourceHierarchy.isKeyDirective(entry.key)) continue;
      final key = prefix.isEmpty ? entry.key : '$prefix.${entry.key}';
      final value = entry.value;
      if (value is String) {
        element.texts[key] = value;
      } else if (value is Map<String, dynamic>) {
        if (prefix.isEmpty &&
            element.formClasses.isEmpty &&
            kinds.kindOf(entry.key) != null) {
          _collectElements({entry.key: value}, element.path, file);
        } else {
          _collectKeys(element, value, key, file);
        }
      }
    }
  }

  // --- the code -------------------------------------------------------------

  List<_Use> _scanCode() {
    final uses = <_Use>[];
    final files = libDartFiles(root);
    final usedAllowances = <AllowedLiteral>{};
    for (final file in files) {
      final relative = _relative(file.path);
      final source = DartSource.parse(file.readAsStringSync());
      final idLiterals = <int>{};
      uses.addAll(_formFields(source, relative, idLiterals));
      for (final found in findIdLiterals(source, carriers)) {
        final literal = found.literal;
        idLiterals.add(literal.start);
        if (literal.interpolated) {
          _add(
            TextCoverageKind.nonLiteralId,
            relative,
            'an id with an interpolation; write each id as one literal '
            '(a switch answers the literal ids)',
            line: literal.line,
            id: found.shownValue,
          );
          continue;
        }
        // A list form or list toolbar named by `tomId` reads the keys of its
        // class in the form catalogue.
        final call = found.carrier == TextIdCarrier.tomId
            ? source.enclosingCall(literal.start)
            : null;
        final params = found.carrier.paramsArgument == null
            ? null
            : _params(source, found.match, found.carrier.paramsArgument!);
        uses.add(
          _Use(
            literal.value,
            relative,
            literal.line,
            found.carrier,
            params == null
                ? null
                : {...params, ...found.carrier.implicitParams},
            formClasses: call != null && catalogue.formFieldKeys(call) != null
                ? {call}
                : const {},
            textless:
                call != null && catalogue.wrapperKeys(call)?.isEmpty == true,
          ),
        );
      }
      if (checkLiterals) {
        _checkLiterals(source, relative, idLiterals, usedAllowances);
      }
    }
    if (checkLiterals) {
      for (final allowed in allowedLiterals) {
        if (!usedAllowances.contains(allowed)) {
          _add(
            TextCoverageKind.unusedAllowance,
            allowed.file,
            'the allow-list names "${allowed.text}", which is no longer in '
            'the file; remove the entry',
          );
        }
      }
    }
    return uses;
  }

  /// The form fields constructed in [source]: a class of the catalogue's form
  /// keys whose first argument is the field id, placed under the `formId`
  /// written as a literal in the class that constructs it
  /// (`super(formId: 'customer')` and `TomFormStringInput('name', ...)` read
  /// `customer.name`). A field id or form id that is no literal is reported:
  /// the check cannot place the field.
  List<_Use> _formFields(
    DartSource source,
    String relative,
    Set<int> idLiterals,
  ) {
    final uses = <_Use>[];
    for (final match in _formFieldConstructor.allMatches(source.masked)) {
      final className = match.group(1)!;
      if (catalogue.formFieldKeys(className) == null) continue;
      final literal = source.literalAt(match.end);
      if (literal == null) continue; // a named argument first, or a variable
      idLiterals.add(literal.start);
      final formId = _formIdOf(source, match.start);
      if (literal.interpolated || formId == null) {
        _unplaceable(relative, literal, 'this $className');
        continue;
      }
      idLiterals.add(formId.start);
      uses.add(
        _Use(
          '${formId.value}.${literal.value}',
          relative,
          literal.line,
          TextIdCarrier.tomId,
          _params(source, match, 'params'),
          formClasses: {className},
          via: '$className(',
        ),
      );
    }
    uses.addAll(_familyFields(source, relative, idLiterals));
    return uses;
  }

  /// The form fields built by a `TomFormFieldFamily` method
  /// (`TomFormFieldFamily.material.stringInput('name', '', form: this)`),
  /// placed like a constructed field and read with both classes the method
  /// can build (the family is often chosen at run time). Why only a call that
  /// passes `form:`: a method of the same name may belong to another type (a
  /// map's `lookup('key')`), and a field built for a form names it.
  List<_Use> _familyFields(
    DartSource source,
    String relative,
    Set<int> idLiterals,
  ) {
    final uses = <_Use>[];
    for (final match in _methodCall.allMatches(source.masked)) {
      final method = match.group(1)!;
      final classes = catalogue.familyClasses(method);
      if (classes == null) continue;
      final literal = source.literalAt(match.end);
      if (literal == null) continue;
      final arguments = source.masked.substring(
        match.end,
        source.closingParen(match.end),
      );
      if (!_formArgument.hasMatch(arguments)) continue;
      idLiterals.add(literal.start);
      final formId = _formIdOf(source, match.start);
      if (literal.interpolated || formId == null) {
        _unplaceable(relative, literal, 'this $method field');
        continue;
      }
      idLiterals.add(formId.start);
      uses.add(
        _Use(
          '${formId.value}.${literal.value}',
          relative,
          literal.line,
          TextIdCarrier.tomId,
          _params(source, match, 'params'),
          formClasses: {
            for (final name in classes)
              if (catalogue.formFieldKeys(name) != null) name,
          },
          via: '.$method(',
        ),
      );
    }
    return uses;
  }

  /// Reports a form field the check cannot place: its id [literal] holds an
  /// interpolation, or the form of [what] writes no literal `formId` in the
  /// class that builds the field.
  void _unplaceable(String relative, DartStringLiteral literal, String what) {
    _add(
      TextCoverageKind.nonLiteralId,
      relative,
      literal.interpolated
          ? 'a field id with an interpolation; write it as one literal'
          : 'the form of $what writes no literal formId in the class that '
                'builds the field, so the check cannot place it; write '
                '`super(formId: \'...\')` there',
      line: literal.line,
      id: literal.interpolated
          ? literal.value.replaceAll(
              DartStringLiteral.interpolationMark,
              r'${}',
            )
          : literal.value,
    );
  }

  /// The `formId:` literal in the body of the class that holds [offset], or
  /// null.
  DartStringLiteral? _formIdOf(DartSource source, int offset) {
    final masked = source.masked;
    for (final declaration in _classDeclaration.allMatches(masked)) {
      final open = masked.indexOf('{', declaration.end);
      if (open < 0 || open > offset) continue;
      var depth = 0;
      var close = masked.length;
      for (var i = open; i < masked.length; i++) {
        final c = masked.codeUnitAt(i);
        if (c == 0x7B) depth++;
        if (c == 0x7D && --depth == 0) {
          close = i;
          break;
        }
      }
      if (offset > close) continue;
      for (final argument in _formIdArgument.allMatches(
        masked.substring(open, close),
      )) {
        final literal = source.literalAt(open + argument.end);
        if (literal != null && !literal.interpolated) return literal;
      }
      return null;
    }
    return null;
  }

  /// The keys of the map literal passed as [argument] in the call whose id
  /// [match] found; an empty set when the call passes none.
  Set<String> _params(DartSource source, Match match, String argument) {
    final close = source.closingParen(match.end);
    final args = source.masked.substring(match.end, close);
    final named = RegExp(
      '\\b${RegExp.escape(argument)}\\s*:\\s*(?:const\\s*)?(?:<[^>]*>\\s*)?\\{',
    ).firstMatch(args);
    if (named == null) return {};
    final open = match.end + named.end;
    final end = source.closingParen(open);
    final keys = <String>{};
    var depth = 0;
    for (var i = open; i < end; i++) {
      final c = source.masked.codeUnitAt(i);
      if (c == 0x28 || c == 0x5B || c == 0x7B) depth++;
      if (c == 0x29 || c == 0x5D || c == 0x7D) depth--;
      if (depth != 0) continue;
      final literal = source.literalAt(i);
      if (literal == null) continue;
      final after = source.masked.substring(literal.end).trimLeft();
      if (after.startsWith(':')) keys.add(literal.value);
      i = literal.end - 1;
    }
    return keys;
  }

  void _checkLiterals(
    DartSource source,
    String relative,
    Set<int> idLiterals,
    Set<AllowedLiteral> usedAllowances,
  ) {
    for (final literal in source.literals) {
      if (idLiterals.contains(literal.start)) continue;
      final shown = literal.value.replaceAll(
        DartStringLiteral.interpolationMark,
        '{}',
      );
      if (!_looksUserVisible(shown)) continue;
      if (_isDirective(source, literal)) continue;
      final call = source.enclosingCall(literal.start);
      if (call != null && nonUserCalls.any((p) => p.hasMatch(call))) continue;
      final outer = source.literalAround(literal.start);
      if (outer != null && outer.start != literal.start) {
        // Inside an interpolation: the outer literal is judged already.
        continue;
      }
      AllowedLiteral? allowance;
      for (final allowed in allowedLiterals) {
        if (allowed.text == shown && relative.endsWith(allowed.file)) {
          allowance = allowed;
          break;
        }
      }
      if (allowance != null) {
        usedAllowances.add(allowance);
        continue;
      }
      _add(
        TextCoverageKind.literal,
        relative,
        'a user-visible literal "$shown"; move it into $referenceFile and '
        'name it by id, or allow-list it with the reason it is not '
        'translated',
        line: literal.line,
      );
    }
  }

  // Letters of any script, so `Größe ändern`, `Français` and `Español` are
  // found as `Save as` and `Save` are.
  static final RegExp _sentence = RegExp(
    r'\p{L}{2,}[^ ]* +[^ ]*\p{L}',
    unicode: true,
  );
  static final RegExp _word = RegExp(r'^\p{Lu}\p{Ll}+[.…!?:]*$', unicode: true);

  /// A heuristic: two words with a space between, or one capitalised word
  /// (`Save`, `Cancel…`, `Größe`, `Français`), in any script that has
  /// letter case. Ids, paths, keys and patterns have neither.
  bool _looksUserVisible(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.contains('://')) return false;
    return _sentence.hasMatch(trimmed) || _word.hasMatch(trimmed);
  }

  /// Whether [literal] is the URI of an `import`, `export` or `part`.
  bool _isDirective(DartSource source, DartStringLiteral literal) {
    final lineStart = source.masked.lastIndexOf('\n', literal.start) + 1;
    final head = source.masked.substring(lineStart, literal.start).trim();
    return RegExp(r'^(import|export|part(\s+of)?)$').hasMatch(head);
  }

  /// [path] relative to the package root, with `/` between segments on
  /// every platform: findings and allow-list entries name files that way, and
  /// a listed file reads `<root>/lib\x.dart` on Windows.
  String _relative(String path) {
    final prefix = '$root/';
    final relative = path.startsWith(prefix)
        ? path.substring(prefix.length)
        : path;
    return relative.replaceAll(r'\', '/');
  }

  // --- uses against the file -----------------------------------------------

  void _checkUses(List<_Use> uses) {
    final used = <String>{};
    for (final use in uses) {
      if (use.id == packageName || use.id.startsWith('$packageName.')) {
        _add(
          TextCoverageKind.packageName,
          use.file,
          'the id names the package; ids are relative to the package, the '
          'scope adds its name',
          line: use.line,
          id: use.id,
        );
      }
      _Element? element;
      String? key;
      if (use.carrier.includesKey) {
        for (final candidate in elements.values) {
          if (use.id.startsWith('${candidate.path}.') &&
              (element == null ||
                  candidate.path.length > element.path.length)) {
            element = candidate;
          }
        }
        if (element != null) key = use.id.substring(element.path.length + 1);
      } else {
        element = elements[use.id];
      }
      if (element == null && use.textless) continue;
      if (element == null) {
        _add(
          TextCoverageKind.missingId,
          use.file,
          'used by ${use.naming} but not in $referenceFile',
          line: use.line,
          id: use.id,
        );
        continue;
      }
      used.add(element.path);
      if (key != null && !element.texts.containsKey(key)) {
        _add(
          TextCoverageKind.missingKey,
          use.file,
          'used by ${use.naming} but $referenceFile has no such key',
          line: use.line,
          id: element.path,
          key: key,
        );
        continue;
      }
      // Why: a raw text (`@raw:`) is shown as written; whoever reads it gets
      // it without the prefix and may fill it in however it likes, so it is
      // never compared with what the call passes.
      final compared = [
        for (final text
            in key != null ? [element.texts[key]!] : element.texts.values)
          if (!TomTextTemplate.isRawText(text)) text,
      ];
      final params = use.params;
      if (params != null && compared.isNotEmpty) {
        final placeholders = {
          for (final text in compared) ..._placeholders(text),
        };
        final unknown = params.difference(placeholders);
        final missing = placeholders.difference(params);
        if (unknown.isNotEmpty || missing.isNotEmpty) {
          _add(
            TextCoverageKind.placeholders,
            use.file,
            [
              if (missing.isNotEmpty)
                'the text has {${missing.join('}, {')}}, which the call does '
                    'not pass',
              if (unknown.isNotEmpty)
                'the call passes ${unknown.join(', ')}, which the text does '
                    'not hold',
            ].join('; '),
            line: use.line,
            id: element.path,
            key: key,
          );
        }
      }
    }
    _addImported(used);
    for (final element in elements.values) {
      if (!used.contains(element.path)) {
        _add(
          TextCoverageKind.unusedEntry,
          referenceFile,
          'no code uses this element; remove it or use it',
          id: element.path,
        );
      }
    }
  }

  /// Adds to [used] every element a used element's text imports, and what
  /// those import in turn: an element only another text reads (a count's
  /// forms a sentence imports, `@{..resultsMessage.${count|plural}}`) is used.
  /// Imports in a package's file are relative: `.x` is a key of the same
  /// element, each further dot one section up.
  void _addImported(Set<String> used) {
    final pending = [...used];
    while (pending.isNotEmpty) {
      final element = elements[pending.removeLast()];
      if (element == null) continue;
      for (final text in element.texts.values) {
        for (final target in _importTargets(element.path, text)) {
          final imported = _elementOf(target);
          if (imported != null && used.add(imported.path)) {
            pending.add(imported.path);
          }
        }
      }
    }
  }

  /// The paths a text of the element at [elementPath] imports, cut before
  /// the first segment that holds a parameter (`${count|plural}`). A raw
  /// text (`@raw:`) imports nothing: nothing in it is read.
  Iterable<String> _importTargets(String elementPath, String text) sync* {
    if (TomTextTemplate.isRawText(text)) return;
    for (final match in _importMarker.allMatches(text)) {
      for (final alternative in _splitAlternatives(match.group(1)!)) {
        final dots = RegExp(r'^\.+').stringMatch(alternative)?.length ?? 0;
        if (dots == 0) continue; // absolute: not one of the package's
        final base = elementPath.split('.');
        final up = dots - 1;
        if (up > base.length) continue;
        final segments = [
          ...base.sublist(0, base.length - up),
          for (final segment in alternative.substring(dots).split('.'))
            if (segment.isNotEmpty) segment,
        ];
        final fixed = segments.takeWhile((s) => !s.contains(r'${'));
        yield fixed.join('.');
      }
    }
  }

  /// The element at [path] or the nearest one above it.
  _Element? _elementOf(String path) {
    var segments = path.split('.');
    while (segments.isNotEmpty) {
      final element = elements[segments.join('.')];
      if (element != null) return element;
      segments = segments.sublist(0, segments.length - 1);
    }
    return null;
  }

  /// `@{` ... `}` with the parameters inside it (`${...}`) kept whole.
  static final RegExp _importMarker = RegExp(r'@\{((?:\$\{[^}]*\}|[^}])*)\}');

  static Iterable<String> _splitAlternatives(String body) sync* {
    var depth = 0;
    var start = 0;
    for (var i = 0; i < body.length; i++) {
      final c = body[i];
      if (c == '{') depth++;
      if (c == '}') depth--;
      if (c == ',' && depth == 0) {
        yield body.substring(start, i).trim();
        start = i + 1;
      }
    }
    yield body.substring(start).trim();
  }

  /// A parameter of Tom Core's text language: `${name}`, also with a path
  /// (`${order.total}`) or functions (`${count|plural}`); the name is what
  /// the code passes.
  static final RegExp _placeholder = RegExp(
    r'(?<!\$)\$\{([A-Za-z][A-Za-z0-9]*)[^}]*\}',
  );

  /// The parameters [text] reads; none for a raw text (`@raw:`), which is
  /// shown as written (`@@raw:` is a normal text).
  Set<String> _placeholders(String text) {
    if (TomTextTemplate.isRawText(text)) return const {};
    try {
      // Why: the template knows its loop variables (`%{for item in ...}`
      // adds `item`, `itemIndex`, `itemFirst`, `itemLast`), which are no
      // parameters a call passes.
      return TomTextTemplate.parse(text).parameterNames;
    } on Object {
      return {
        for (final match in _placeholder.allMatches(text)) match.group(1)!,
      };
    }
  }

  // --- the other languages -------------------------------------------------

  void _checkLanguages(Map<String, dynamic>? reference) {
    if (reference == null) return;
    final dir = Directory('$root/lib/resources');
    if (!dir.existsSync()) return;
    final expected = _flatten(reference);
    // Why: a setting is read through the text resources but never shown, so
    // it is not translated; only the reference file carries it.
    final settings = {
      for (final element in elements.values)
        for (final key in element.settings) '${element.path}.$key',
    };
    final pattern = RegExp(
      '^${RegExp.escape(packageName)}_([A-Za-z_]+)\\.json\$',
    );
    final files = dir.listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final name = file.uri.pathSegments.last;
      final match = pattern.firstMatch(name);
      if (match == null || match.group(1) == referenceLanguage) continue;
      // `<package>_auth.json` is the authorization file, no language.
      if (match.group(1) == 'auth') continue;
      final relative = 'lib/resources/$name';
      final block = _readFile(relative);
      if (block == null) continue;
      final actual = _flatten(block);
      for (final path in expected.keys) {
        if (settings.contains(path)) {
          if (actual.containsKey(path)) {
            _add(
              TextCoverageKind.language,
              relative,
              'a setting (read through the resources, never shown): it is not '
              'translated; leave it out of this file',
              id: path,
            );
          }
          continue;
        }
        if (!actual.containsKey(path)) {
          _add(
            TextCoverageKind.language,
            relative,
            'missing; $referenceFile has it',
            id: path,
          );
        } else if (!_samePlaceholders(expected[path]!, actual[path]!)) {
          _add(
            TextCoverageKind.language,
            relative,
            'its placeholders differ from $referenceFile\'s '
            '(${_placeholders(expected[path]!).join(', ')})',
            id: path,
          );
        }
      }
      for (final path in actual.keys) {
        if (expected.containsKey(path) || _isExtraPluralForm(path, expected)) {
          continue;
        }
        _add(
          TextCoverageKind.language,
          relative,
          'not in $referenceFile',
          id: path,
        );
      }
    }
  }

  bool _samePlaceholders(String a, String b) {
    final pa = _placeholders(a);
    final pb = _placeholders(b);
    return pa.length == pb.length && pa.containsAll(pb);
  }

  /// A plural form a language adds (`zero`, `two`, `few`, `many`) beside
  /// the reference's `one` / `other` (the CLDR plural categories Tom Core's
  /// counts use).
  bool _isExtraPluralForm(String path, Map<String, String> expected) {
    final dot = path.lastIndexOf('.');
    if (dot < 0) return false;
    final form = path.substring(dot + 1);
    final element = path.substring(0, dot);
    return const {'zero', 'two', 'few', 'many'}.contains(form) &&
        expected.containsKey('$element.one') &&
        expected.containsKey('$element.other');
  }

  Map<String, String> _flatten(Map<String, dynamic> map, [String path = '']) {
    final out = <String, String>{};
    for (final entry in map.entries) {
      if (TomResourceHierarchy.isKeyDirective(entry.key)) continue;
      final at = path.isEmpty ? entry.key : '$path.${entry.key}';
      final value = entry.value;
      if (value is String) {
        out[at] = value;
      } else if (value is Map<String, dynamic>) {
        out.addAll(_flatten(value, at));
      }
    }
    return out;
  }
}
