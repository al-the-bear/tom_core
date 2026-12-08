/// tom_flutter_ui's text-key catalogue, read as data: which keys every widget
/// wrapper and every form element reads under its resource path.
///
/// tom_flutter_ui states the keys in `tomWrapperTextKeys`,
/// `tomWrapperTextKeysBySuffix` and `tomFormFieldTextKeys`, and ships them for
/// tools that cannot import a Flutter package as
/// `lib/resources/tom_flutter_ui_text_keys.json` (sections `wrappers`,
/// `wrappersBySuffix`, `formFields`, and `components` for the components that
/// are no wrapper, `formFieldFamily` for the classes each `TomFormFieldFamily`
/// method builds). This package is such a tool: the
/// coverage check reads the file of the tom_flutter_ui the checked package
/// resolves ([TextKeyCatalogue.forPackage]), so it always knows the keys of
/// the widgets that package draws, and a copy of the file for a package that
/// resolves none ([TextKeyCatalogue.bundled]).
library;

import 'dart:convert';
import 'dart:io';

import 'tom_flutter_ui_text_keys_copy.dart';

/// What a key holds.
enum CatalogueKeyKind {
  /// A text the user reads.
  text,

  /// A text only assistive technology reads.
  semantics,

  /// A value read through the text resources and never shown, so never
  /// translated: a format, a validator list, a restoration id.
  setting,
}

/// Whether a resource file has to hold a key.
enum CatalogueKeyPresence {
  /// The component shows the dotted key when the resource is missing.
  required,

  /// The component shows nothing when the resource is missing.
  optional,
}

/// One key a component reads: its suffix after the element's path, what it
/// holds and whether a resource file has to hold it.
class CatalogueKey {
  const CatalogueKey(this.suffix, this.kind, this.presence);

  /// The key after the element's path, dotted for a key in a group
  /// (`add.label`).
  final String suffix;

  /// What it holds.
  final CatalogueKeyKind kind;

  /// Whether a resource file has to hold it.
  final CatalogueKeyPresence presence;

  /// Whether it is a [CatalogueKeyKind.setting].
  bool get isSetting => kind == CatalogueKeyKind.setting;

  /// Whether it is [CatalogueKeyPresence.required].
  bool get isRequired => presence == CatalogueKeyPresence.required;

  @override
  String toString() => '$suffix (${kind.name}, ${presence.name})';
}

/// Thrown when a catalogue file cannot be read as one.
class TextKeyCatalogueException implements Exception {
  TextKeyCatalogueException(this.source, this.message);

  /// Where it was read.
  final String source;

  /// What is wrong.
  final String message;

  @override
  String toString() => 'TextKeyCatalogueException: $source: $message';
}

/// The keys the components of tom_flutter_ui read, by class name.
class TextKeyCatalogue {
  TextKeyCatalogue._(
    this.source,
    this._wrappers,
    this._wrappersBySuffix,
    this._formFields,
    this._components,
    this._familyClasses,
  );

  /// Reads the catalogue from the data file's JSON; [source] says where it
  /// came from, for messages.
  factory TextKeyCatalogue.fromJson(
    Map<String, dynamic> json, {
    required String source,
  }) {
    Map<String, List<CatalogueKey>> classes(Object? section, String name) {
      if (section is! Map<String, dynamic>) {
        throw TextKeyCatalogueException(source, '"$name" is no object');
      }
      return {
        for (final entry in section.entries)
          entry.key: _keys(entry.value, source, '$name.${entry.key}'),
      };
    }

    final bySuffix = json['wrappersBySuffix'];
    if (bySuffix is! Map<String, dynamic>) {
      throw TextKeyCatalogueException(
        source,
        '"wrappersBySuffix" is no object',
      );
    }
    // Why the defaults: a tom_flutter_ui released before these sections
    // existed ships a file without them.
    final family = json['formFieldFamily'] ?? const <String, Object?>{};
    if (family is! Map<String, dynamic>) {
      throw TextKeyCatalogueException(source, '"formFieldFamily" is no object');
    }
    List<String> names(String method, Object? list) {
      if (list is! List || list.any((name) => name is! String)) {
        throw TextKeyCatalogueException(
          source,
          '"formFieldFamily.$method" is no list of class names',
        );
      }
      return list.cast<String>();
    }

    return TextKeyCatalogue._(
      source,
      classes(json['wrappers'], 'wrappers'),
      {
        for (final entry in bySuffix.entries)
          entry.key: classes(entry.value, 'wrappersBySuffix.${entry.key}'),
      },
      classes(json['formFields'], 'formFields'),
      classes(json['components'] ?? const <String, Object?>{}, 'components'),
      {
        for (final entry in family.entries)
          entry.key: names(entry.key, entry.value),
      },
    );
  }

  /// The copy of the catalogue this package ships, for a package that
  /// resolves no tom_flutter_ui. tom_flutter_ui's
  /// `test/widget_base/text_keys_file_test.dart` (TKF-2) holds it equal to
  /// the data file.
  static final TextKeyCatalogue bundled = TextKeyCatalogue.fromJson(
    jsonDecode(tomFlutterUiTextKeysJson) as Map<String, dynamic>,
    source: 'the copy bundled with tom_resource_testing',
  );

  /// The catalogue of the tom_flutter_ui the package at [packageRoot]
  /// resolves (its `.dart_tool/package_config.json`), or [bundled] when it
  /// resolves none, has not been resolved yet, or its tom_flutter_ui ships
  /// no data file.
  static TextKeyCatalogue forPackage(String packageRoot) {
    final file = _resolvedDataFile(packageRoot);
    if (file == null) return bundled;
    final Object? json;
    try {
      json = jsonDecode(file.readAsStringSync());
    } on FormatException catch (error) {
      throw TextKeyCatalogueException(file.path, 'not JSON: ${error.message}');
    }
    if (json is! Map<String, dynamic>) {
      throw TextKeyCatalogueException(file.path, 'the top level is no object');
    }
    return TextKeyCatalogue.fromJson(json, source: file.path);
  }

  /// The data file of the tom_flutter_ui [packageRoot] resolves, or null.
  static File? _resolvedDataFile(String packageRoot) {
    final dartTool = Directory('$packageRoot/.dart_tool');
    final config = File('${dartTool.path}/package_config.json');
    if (!config.existsSync()) return null;
    final Object? json;
    try {
      json = jsonDecode(config.readAsStringSync());
    } on FormatException {
      return null;
    }
    if (json is! Map<String, dynamic> || json['packages'] is! List) {
      return null;
    }
    for (final package in json['packages'] as List) {
      if (package is! Map<String, dynamic> ||
          package['name'] != 'tom_flutter_ui') {
        continue;
      }
      final rootUri = package['rootUri'];
      if (rootUri is! String) return null;
      final libUri = package['packageUri'] is String
          ? package['packageUri'] as String
          : 'lib/';
      // Why: a rootUri is relative to the file that holds it, here the
      // `.dart_tool/` folder.
      final base = Uri.directory(dartTool.absolute.path);
      final root = base.resolve(rootUri.endsWith('/') ? rootUri : '$rootUri/');
      final file = File.fromUri(
        root.resolve(libUri).resolve('resources/tom_flutter_ui_text_keys.json'),
      );
      return file.existsSync() ? file : null;
    }
    return null;
  }

  /// Where the catalogue was read: a file path, or the bundled copy.
  final String source;

  final Map<String, List<CatalogueKey>> _wrappers;
  final Map<String, Map<String, List<CatalogueKey>>> _wrappersBySuffix;
  final Map<String, List<CatalogueKey>> _formFields;
  final Map<String, List<CatalogueKey>> _components;
  final Map<String, List<String>> _familyClasses;

  /// The wrapper classes the catalogue knows.
  Iterable<String> get wrappers => _wrappers.keys;

  /// The form classes the catalogue knows (fields, list forms, list
  /// toolbars and their buttons).
  Iterable<String> get formFields => _formFields.keys;

  /// The keys [wrapper] reads, for an element named [elementName] when given
  /// (a text field whose element ends in `SearchField` reads its hint and
  /// no label); null for a class the catalogue does not know.
  List<CatalogueKey>? wrapperKeys(String wrapper, {String? elementName}) {
    final bySuffix = _wrappersBySuffix[wrapper];
    if (bySuffix != null && elementName != null) {
      for (final entry in bySuffix.entries) {
        if (elementName.endsWith(entry.key)) return entry.value;
      }
    }
    return _wrappers[wrapper];
  }

  /// The keys a component that is no widget wrapper reads (`TomEmptyState`,
  /// `TomAction`); null for a class the catalogue does not list there.
  List<CatalogueKey>? componentKeys(String className) => _components[className];

  /// The keys [className] reads, a wrapper ([wrapperKeys]) or another
  /// component ([componentKeys]); null for a class the catalogue does not
  /// know.
  List<CatalogueKey>? keysOf(String className, {String? elementName}) =>
      wrapperKeys(className, elementName: elementName) ??
      componentKeys(className);

  /// The classes the `TomFormFieldFamily` method [method] builds, the
  /// Material class first; null for a name that is no such method.
  List<String>? familyClasses(String method) => _familyClasses[method];

  /// The keys the form class [className] reads under its field's path; null
  /// for a class the catalogue does not know.
  List<CatalogueKey>? formFieldKeys(String className) => _formFields[className];

  static List<CatalogueKey> _keys(Object? list, String source, String at) {
    if (list is! List) {
      throw TextKeyCatalogueException(source, '"$at" is no list');
    }
    return [
      for (final key in list)
        if (key is Map<String, dynamic>)
          CatalogueKey(
            key['suffix'] as String,
            CatalogueKeyKind.values.byName(key['kind'] as String),
            CatalogueKeyPresence.values.byName(key['presence'] as String),
          )
        else
          throw TextKeyCatalogueException(source, '"$at" holds a non-object'),
    ];
  }
}
