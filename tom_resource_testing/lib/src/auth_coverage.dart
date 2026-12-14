/// The authorization coverage check (section 8 of the workspace guideline
/// `_agent_guidelines/ui_authorization.md`): a package's authorization file
/// and its code held to each other.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'dart_source.dart';
import 'element_kinds.dart';
import 'text_coverage.dart';

/// The path of [packageName]'s authorization file, relative to the package
/// root: `lib/resources/<package>_auth.json`.
String authResourcePath(String packageName) =>
    'lib/resources/${packageName}_auth.json';

/// What an authorization finding is about.
enum AuthCoverageKind {
  /// The file breaks the shape of section 1 (top level, a node that is no
  /// object, `tags` that is no list, a dotted name), or it is missing while
  /// the code uses elements that must be declared.
  shape,

  /// An interactive element the code uses is not declared.
  undeclared,

  /// A declared element no code uses.
  unusedDeclaration,

  /// A declared leaf whose name ends in no type suffix.
  noSuffix,

  /// A `default` that is no grade (`full`, `read`, `disabled`, `none`).
  unknownGrade,

  /// A tag outside the vocabulary ([TomAuthTags.all]).
  unknownTag,

  /// An id written with an interpolation, so no check can follow it.
  nonLiteralId,

  /// An id that names the package (the scope adds it).
  packageName,
}

/// One thing the authorization coverage check found.
class AuthCoverageFinding {
  const AuthCoverageFinding({
    required this.kind,
    required this.message,
    required this.file,
    this.line,
    this.id,
  });

  /// What it is about.
  final AuthCoverageKind kind;

  /// What is wrong, in a sentence.
  final String message;

  /// The file it is in, relative to the package root.
  final String file;

  /// The 1-based line, for a finding in code.
  final int? line;

  /// The element path it is about, or null.
  final String? id;

  @override
  String toString() =>
      '[${kind.name}] $file${line == null ? '' : ':$line'}'
      '${id == null ? '' : ' $id'}: $message';
}

/// The authorization coverage check's result.
class AuthCoverageReport {
  const AuthCoverageReport(this.packageName, this.findings);

  /// The package checked.
  final String packageName;

  /// Everything found, in the order of the checks.
  final List<AuthCoverageFinding> findings;

  /// Whether nothing was found.
  bool get isClean => findings.isEmpty;

  /// The findings of [kind].
  List<AuthCoverageFinding> ofKind(AuthCoverageKind kind) => [
    for (final finding in findings)
      if (finding.kind == kind) finding,
  ];

  @override
  String toString() => isClean
      ? 'Authorization coverage of $packageName: clean'
      : 'Authorization coverage of $packageName: ${findings.length} '
            'finding(s)\n${findings.map((f) => '  $f').join('\n')}';
}

/// Thrown by [expectAuthCoverage] when the check finds anything; the test
/// fails with its message.
class AuthCoverageFailure implements Exception {
  AuthCoverageFailure(this.report);

  /// The report.
  final AuthCoverageReport report;

  @override
  String toString() => report.toString();
}

/// Checks [packageName]'s authorization file
/// (`lib/resources/<package>_auth.json`) and its code under [packageRoot]
/// (default: the current directory, the package root in its tests) against
/// each other, as section 8 of the guideline lists:
///
/// 1. every interactive element the code names ([TextElementKind.interactive]
///    of [kinds]: buttons, fields, actions, views, editors, configuration
///    panels ...) is declared;
/// 2. every declared element is named by the code;
/// 3. every declared leaf's name ends in a type suffix;
/// 4. every `default` is a grade and every tag is of [TomAuthTags.all];
/// 5. every node is an object and `tags` a list.
///
/// Ids are found where [carriers] say ([TextIdCarrier.standard] plus the
/// package family's own, such as Forge's action titles); a carrier whose
/// literal includes a key names the element without it. A package whose
/// code names no interactive element needs no file.
///
/// [usedIds] are element ids the code names in a way no carrier can read,
/// because they are built from data: the id of a view, an editor type or a
/// setting turned into its element id (`editors.yamlEditor`). The package's
/// test lists them from its real registrations; each counts as a use, in
/// the file `(data)`.
AuthCoverageReport checkAuthCoverage(
  String packageName, {
  String packageRoot = '.',
  List<TextIdCarrier> carriers = const [],
  TextElementKinds kinds = TextElementKinds.standard,
  Iterable<String> usedIds = const [],
}) => _AuthCheck(
  packageName: packageName,
  root: packageRoot,
  carriers: [...TextIdCarrier.standard, ...carriers],
  kinds: kinds,
  usedIds: usedIds.toList(),
).run();

/// Runs [checkAuthCoverage] and throws an [AuthCoverageFailure] naming every
/// finding unless the package is clean: one call in a package's
/// `test/auth_coverage_test.dart`.
void expectAuthCoverage(
  String packageName, {
  String packageRoot = '.',
  List<TextIdCarrier> carriers = const [],
  TextElementKinds kinds = TextElementKinds.standard,
  Iterable<String> usedIds = const [],
}) {
  final report = checkAuthCoverage(
    packageName,
    packageRoot: packageRoot,
    carriers: carriers,
    kinds: kinds,
    usedIds: usedIds,
  );
  if (!report.isClean) throw AuthCoverageFailure(report);
}

/// An element the code names: its path and where.
class _Use {
  _Use(this.id, this.file, this.line);

  final String id;
  final String file;
  final int? line;
}

class _AuthCheck {
  _AuthCheck({
    required this.packageName,
    required this.root,
    required this.carriers,
    required this.kinds,
    required this.usedIds,
  });

  /// Ids the code names through data, as the package's test lists them.
  final List<String> usedIds;

  final String packageName;
  final String root;
  final List<TextIdCarrier> carriers;
  final TextElementKinds kinds;

  final findings = <AuthCoverageFinding>[];

  /// Every declared node's path.
  final declared = <String>{};

  /// The declared nodes that are elements (named by a type suffix).
  final declaredElements = <String>{};

  late final String file = authResourcePath(packageName);

  void _add(
    AuthCoverageKind kind,
    String file,
    String message, {
    int? line,
    String? id,
  }) => findings.add(
    AuthCoverageFinding(
      kind: kind,
      message: message,
      file: file,
      line: line,
      id: id,
    ),
  );

  AuthCoverageReport run() {
    final uses = [
      ..._scanCode(),
      for (final id in usedIds) _Use(id, '(data)', null),
    ];
    final mustDeclare = [
      for (final use in uses)
        if (_isInteractive(use.id)) use,
    ];
    final block = _readFile(required: mustDeclare.isNotEmpty);
    if (block != null) _walk(block, '');
    if (block != null) {
      for (final use in mustDeclare) {
        if (!declared.contains(use.id)) {
          _add(
            AuthCoverageKind.undeclared,
            use.file,
            'an interactive element the code names but $file does not '
            'declare; add it (an empty object is enough)',
            line: use.line,
            id: use.id,
          );
        }
      }
      final used = {for (final use in uses) use.id};
      for (final element in declaredElements) {
        if (!used.contains(element)) {
          _add(
            AuthCoverageKind.unusedDeclaration,
            file,
            'no code names this element; remove it or use it',
            id: element,
          );
        }
      }
    }
    return AuthCoverageReport(packageName, List.unmodifiable(findings));
  }

  bool _isInteractive(String id) =>
      kinds.kindOf(id.split('.').last)?.interactive ?? false;

  // --- the file --------------------------------------------------------------

  Map<String, dynamic>? _readFile({required bool required}) {
    final handle = File('$root/$file');
    if (!handle.existsSync()) {
      if (required) {
        _add(
          AuthCoverageKind.shape,
          file,
          'the authorization file is missing, and the code names elements '
          'that must be declared',
        );
      }
      return null;
    }
    final Object? json;
    try {
      json = jsonDecode(handle.readAsStringSync());
    } on FormatException catch (error) {
      _add(AuthCoverageKind.shape, file, 'not JSON: ${error.message}');
      return null;
    }
    if (json is! Map<String, dynamic> ||
        json.length != 1 ||
        json[packageName] is! Map<String, dynamic>) {
      _add(
        AuthCoverageKind.shape,
        file,
        'the top level must be the one key "$packageName" holding an object',
      );
      return null;
    }
    final block = json[packageName] as Map<String, dynamic>;
    if (block.containsKey('default') || block.containsKey('tags')) {
      _add(
        AuthCoverageKind.shape,
        file,
        'the package block holds sections and elements, no default or tags '
        '(the application mounts it)',
        id: packageName,
      );
    }
    return block;
  }

  /// Walks the node [map] at [path] (empty for the package block).
  void _walk(Map<String, dynamic> map, String path) {
    var children = 0;
    for (final entry in map.entries) {
      final name = entry.key;
      // Why: a key directive is resolved away when the file is built.
      if (TomResourceHierarchy.isKeyDirective(name)) continue;
      final value = entry.value;
      final at = path.isEmpty ? name : '$path.$name';
      switch (name) {
        case 'default':
          if (path.isNotEmpty && tomAuthStateFromName(value) == null) {
            _add(
              AuthCoverageKind.unknownGrade,
              file,
              'unknown grade ${jsonEncode(value)} (full, read, disabled or '
              'none)',
              id: path,
            );
          }
        case 'tags':
          if (path.isEmpty) break;
          if (value is! List) {
            _add(AuthCoverageKind.shape, file, 'tags must be a list', id: path);
            break;
          }
          for (final tag in value) {
            if (tag is! String || !TomAuthTags.all.contains(tag)) {
              _add(
                AuthCoverageKind.unknownTag,
                file,
                'unknown tag ${jsonEncode(tag)} '
                '(${TomAuthTags.all.join(', ')})',
                id: path,
              );
            }
          }
        default:
          children++;
          if (name.contains('.') || name.contains('*') || name.isEmpty) {
            _add(
              AuthCoverageKind.shape,
              file,
              'a node name must hold no "." or "*"; nest it instead',
              id: at,
            );
            continue;
          }
          if (value is! Map<String, dynamic>) {
            _add(
              AuthCoverageKind.shape,
              file,
              'a node must be an object (write {"default": ...} for a grade)',
              id: at,
            );
            continue;
          }
          declared.add(at);
          if (TomUiElementNames.isElement(name)) declaredElements.add(at);
          _walk(value, at);
      }
    }
    if (path.isNotEmpty &&
        children == 0 &&
        !TomUiElementNames.isElement(path.split('.').last)) {
      _add(
        AuthCoverageKind.noSuffix,
        file,
        'a leaf is an element, and its name ends in no type suffix of the '
        'guideline (saveButton, explorerView, ...)',
        id: path,
      );
    }
  }

  // --- the code --------------------------------------------------------------

  List<_Use> _scanCode() {
    final uses = <_Use>[];
    for (final handle in libDartFiles(root)) {
      final relative = _relative(handle.path);
      final source = DartSource.parse(handle.readAsStringSync());
      for (final found in findIdLiterals(source, carriers)) {
        final literal = found.literal;
        if (literal.interpolated) {
          _add(
            AuthCoverageKind.nonLiteralId,
            relative,
            'an id with an interpolation; write each id as one literal',
            line: literal.line,
            id: found.shownValue,
          );
          continue;
        }
        final id = found.carrier.includesKey
            ? _elementOf(literal.value)
            : literal.value;
        if (id == packageName || id.startsWith('$packageName.')) {
          _add(
            AuthCoverageKind.packageName,
            relative,
            'the id names the package; ids are relative to the package, the '
            'scope adds its name',
            line: literal.line,
            id: id,
          );
        }
        uses.add(_Use(id, relative, literal.line));
      }
    }
    return uses;
  }

  /// The element of an id that includes a key: the id up to its last
  /// segment with a type suffix (`actions.saveAction.label` →
  /// `actions.saveAction`, `rename.nameField.error.empty` →
  /// `rename.nameField`); without one, the id without its last segment.
  String _elementOf(String idWithKey) {
    final segments = idWithKey.split('.');
    for (var i = segments.length - 2; i >= 0; i--) {
      if (kinds.kindOf(segments[i]) != null) {
        return segments.sublist(0, i + 1).join('.');
      }
    }
    return segments.sublist(0, segments.length - 1).join('.');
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
}
