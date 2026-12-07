import 'dart:collection';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../support/recording_text_resource_provider.dart';
import 'widget_census.dart';
import 'widget_conformance_registry.dart';

// `tomWrapperTextKeys` against the wrappers themselves.
//
// The catalogue says, per wrapper, which text keys it reads under its resource
// path and whether a resource file has to hold each. Written by hand it would
// go stale the first time a wrapper gained a key, and a resource checker would
// then pass a file the screen cannot show. So it is held to behaviour, not to
// a reading of the sources:
//
// - Every wrapper of the conformance registry is built with a `tomId` and a
//   resource provider that records each key it is asked for and holds no text.
//   A key asked through the String family (`exists`, `getText`,
//   `getTextOrNull`) and never as an object is a text key. Asked with
//   `exists` or `getText`, a missing resource shows the dotted key, so the key
//   is required; asked only with `getTextOrNull`, the text is shown only when
//   the resource exists, so it is optional.
// - A wrapper that reads a text at build time is not seen by construction.
//   Every `TomCtr.text*` call with a literal suffix inside a wrapper's class is
//   therefore also read from the source, and must be in the catalogue.
//
// Object keys (colours, sizes) are told apart from text keys that found
// nothing by what follows: an object read ends in `getObjectOrNull`. The
// provider answers the non-text values a wrapper demands (`colorOrFail`,
// `doubleOrFail`, ...) from a backing map, as `widget_conformance_test.dart`
// does, so every wrapper builds.

/// The non-text values the wrappers demand, under the path [id].
TomTextResourceProvider _objectValues(String id) {
  final leaf = <String, dynamic>{};
  final demand = RegExp(r"TomCtr\.(\w+)OrFail\(basePath, '(\w+)'");
  for (final source in widgetKitSources()) {
    for (final m in demand.allMatches(source)) {
      final value = switch (m.group(1)!) {
        'color' => '#000000',
        'icon' => 'mSave',
        'double' || 'int' => '1',
        _ => null,
      };
      if (value != null) leaf[m.group(2)!] = value;
    }
  }
  return TomTextResourceProvider.from({id: leaf});
}

/// The text keys [build] reads at construction, under the path [id].
Set<TomTextKey> _recorded(String id, TomWidgetFactory build) {
  final provider = RecordingTextResourceProvider(_objectValues(id));
  TomTextResourceProvider.setAppResourceProvider(provider);
  build(id, null);
  return {
    for (final entry in provider.textKeysUnder(id).entries)
      TomTextKey(
        entry.key,
        // The kind is the catalogue's word; the recording knows the presence.
        TomTextKeyKind.text,
        entry.value ? TomTextKeyPresence.required : TomTextKeyPresence.optional,
      ),
  };
}

/// Every `TomCtr.text*` call with a literal suffix in `lib/src/widgets/`, by
/// the class whose body holds it. A call outside every class (a top-level
/// helper) is left out: the recording sees it through the wrappers that call
/// it.
Map<String, Set<String>> _sourceReads() {
  final call = RegExp(
    r"TomCtr\.(?:textOrFail|textOrNull|text)\(\s*"
    r"(?:basePath|_p\(tomId,\s*scope),\s*'([A-Za-z.]+)'",
  );
  final out = <String, Set<String>>{};
  for (final file in Directory('lib/src/widgets').listSync(recursive: true)) {
    if (file is! File || !file.path.endsWith('.dart')) continue;
    final source = file.readAsStringSync();
    final classes = [
      for (final m in declarationPattern.allMatches(source))
        (start: m.start, name: m.group(1)!),
    ];
    for (final m in call.allMatches(source)) {
      String? owner;
      for (final c in classes) {
        if (c.start < m.start) owner = c.name;
      }
      if (owner != null) {
        out.putIfAbsent(owner, () => <String>{}).add(m.group(1)!);
      }
    }
  }
  return out;
}

/// [keys] without their kind, which only the catalogue states.
Set<(String, TomTextKeyPresence)> _withoutKind(Iterable<TomTextKey> keys) => {
  for (final k in keys) (k.suffix, k.presence),
};

/// Answers every text key of [keys] under [id] with `${<key>}` (dots as
/// underscores), so a wrapper's text names the parameter it is rendered
/// with; every other value comes from [objects].
class _ParamTextProvider extends TomTextResourceProvider {
  _ParamTextProvider(this.id, this.keys, this.objects);

  final String id;
  final Set<String> keys;
  final TomTextResourceProvider objects;

  /// The text keys asked for, as suffixes.
  final Set<String> asked = {};

  String? _text(String path) {
    if (!path.startsWith('$id.')) return null;
    final suffix = path.substring(id.length + 1);
    if (keys.contains(suffix)) asked.add(suffix);
    return keys.contains(suffix) ? '\${${suffix.replaceAll('.', '_')}}' : null;
  }

  @override
  bool exists(String s) => _text(s) != null;

  @override
  String getText(String s) => _text(s) ?? s;

  @override
  String? getTextOrNull(String s) => _text(s);

  @override
  bool existsObject(String s) => objects.existsObject(s);

  @override
  Object? getObjectOrNull(String s) => objects.getObjectOrNull(s);
}

/// Parameters that answer every name with a function noting it: what a text
/// rendered with them asked for.
class _NotingParams extends MapBase<String, Object?> {
  final Set<String> asked = {};

  @override
  Object? operator [](Object? key) => () {
    asked.add('$key');
    return 'x';
  };

  @override
  void operator []=(String key, Object? value) {}

  @override
  void clear() {}

  @override
  Iterable<String> get keys => const [];

  @override
  Object? remove(Object? key) => null;
}

void main() {
  setUpAll(() {
    TomUIIcons.adapter = TomAllIconsAdapter();
    TomUIColors.adapter = TomAllColorsAdapter();
  });

  test('txtkeys-01: the catalogue lists every wrapper of the registry, and '
      'TomDataColumn', () {
    expect(tomWrapperTextKeys.keys.toSet(), {
      ...widgetConformanceRegistry.keys,
      'TomDataColumn',
    });
  });

  test('txtkeys-02: each wrapper reads at construction exactly the keys the '
      'catalogue gives it, with the presence it gives', () {
    final sourceReads = _sourceReads();
    final wrong = <String>[];
    for (final entry in widgetConformanceRegistry.entries) {
      final name = entry.key;
      final recorded = _recorded('w', entry.value);
      final listed = tomWrapperTextKeys[name]!;
      // A key read only at build time is in the source but not recorded.
      // A composed widget reads nothing itself: the widget it builds reads
      // its keys, at build time.
      final buildOnly = {
        for (final k in listed)
          if (composedSurfaceWidgets.contains(name) ||
              (!recorded.any((r) => r.suffix == k.suffix) &&
                  (sourceReads[name] ?? const <String>{}).contains(k.suffix)))
            k,
      };
      final expected = _withoutKind(listed.toSet().difference(buildOnly));
      final actual = _withoutKind(recorded);
      if (actual.length != expected.length || !actual.containsAll(expected)) {
        wrong.add(
          '$name: recorded ${actual.toList()..sort((a, b) => a.$1.compareTo(b.$1))}, '
          'listed ${expected.toList()..sort((a, b) => a.$1.compareTo(b.$1))}',
        );
      }
    }
    expect(wrong, isEmpty);
  });

  test('txtkeys-03: every text a wrapper reads in its source is in the '
      'catalogue, build-time reads included', () {
    final missing = <String>[];
    for (final entry in _sourceReads().entries) {
      final listed = tomWrapperTextKeys[entry.key];
      if (listed == null) {
        missing.add('${entry.key}: not in the catalogue');
        continue;
      }
      for (final suffix in entry.value) {
        if (!listed.any((k) => k.suffix == suffix)) {
          missing.add('${entry.key}.$suffix');
        }
      }
    }
    expect(missing, isEmpty);
  });

  test('txtkeys-04: a setting is never required, and the semantics keys are '
      'the accessibility texts', () {
    const semantics = {'semanticLabel', 'semanticsLabel', 'semanticsValue'};
    for (final entry in tomWrapperTextKeys.entries) {
      for (final key in entry.value) {
        final leaf = key.suffix.split('.').last;
        if (key.kind == TomTextKeyKind.setting) {
          expect(
            key.presence,
            TomTextKeyPresence.optional,
            reason: '${entry.key}.${key.suffix}',
          );
        }
        if (semantics.contains(leaf)) {
          expect(
            key.kind,
            TomTextKeyKind.semantics,
            reason: '${entry.key}.${key.suffix}',
          );
        }
      }
    }
  });

  test('txtkeys-05: the keys the text fields and tiles gained are in the '
      'catalogue as optional texts', () {
    const optional = TomTextKeyPresence.optional;
    for (final field in ['TomTextField', 'TomTextFormField']) {
      for (final suffix in ['helper', 'prefix', 'suffix']) {
        expect(
          tomWrapperTextKeys[field],
          contains(TomTextKey(suffix, TomTextKeyKind.text, optional)),
          reason: '$field.$suffix',
        );
      }
    }
    for (final tile in [
      'TomListTile',
      'TomSwitchListTile',
      'TomCheckboxListTile',
      'TomRadioListTile',
      'TomCupertinoListTile',
    ]) {
      expect(
        tomWrapperTextKeys[tile],
        contains(const TomTextKey('subtitle', TomTextKeyKind.text, optional)),
        reason: tile,
      );
    }
  });

  test('txtkeys-06: no wrapper reads a parameter name as a second key for '
      'the same text', () {
    // `titleText` beside `label`, `hintText` beside `hint`: one text, one key.
    const aliases = {'titleText', 'hintText', 'helperText', 'errorText'};
    for (final entry in tomWrapperTextKeys.entries) {
      for (final key in entry.value) {
        expect(
          aliases.contains(key.suffix),
          isFalse,
          reason: '${entry.key}.${key.suffix}',
        );
      }
    }
  });

  test('txtkeys-07: the table in doc/widgets.md is the catalogue', () {
    final doc = File('doc/widgets.md').readAsStringSync();
    final row = RegExp(
      r'^\| `(Tom\w+)` \| (.*?) \| (.*?) \|$',
      multiLine: true,
    );
    String cell(Iterable<TomTextKey> keys) => keys.isEmpty
        ? '—'
        : keys
              .map(
                (k) =>
                    '`${k.suffix}`'
                    '${k.kind == TomTextKeyKind.text ? '' : ' (${k.kind.name})'}',
              )
              .join(', ');
    final expected = {
      for (final entry in tomWrapperTextKeys.entries)
        if (entry.value.isNotEmpty)
          entry.key: (
            cell(
              entry.value.where(
                (k) => k.presence == TomTextKeyPresence.required,
              ),
            ),
            cell(
              entry.value.where(
                (k) => k.presence == TomTextKeyPresence.optional,
              ),
            ),
          ),
    };
    final section = doc.substring(doc.indexOf('## Text keys per wrapper'));
    final actual = {
      for (final m in row.allMatches(section))
        m.group(1)!: (m.group(2)!, m.group(3)!),
    };
    expect(actual, expected);
    expect(section, contains('A wrapper not listed reads no text.'));
  });

  test('txtkeys-08: a wrapper whose element suffix has its own key list '
      'reads exactly that list for an id ending in the suffix', () {
    final wrong = <String>[];
    for (final MapEntry(key: name, value: variants)
        in tomWrapperTextKeysBySuffix.entries) {
      expect(widgetConformanceRegistry, contains(name));
      for (final MapEntry(key: suffix, value: listed) in variants.entries) {
        final id = 'query$suffix';
        final actual = _withoutKind(
          _recorded(id, widgetConformanceRegistry[name]!),
        );
        final expected = _withoutKind(listed);
        if (actual.length != expected.length || !actual.containsAll(expected)) {
          wrong.add('$name/$suffix: recorded $actual, listed $expected');
        }
        expect(tomWrapperTextKeysFor(name, tomId: 'find.$id'), same(listed));
        expect(
          tomWrapperTextKeysFor(name, tomId: '$id.inner'),
          same(tomWrapperTextKeys[name]),
          reason: 'only the last segment names the element',
        );
      }
      expect(
        tomWrapperTextKeysFor(name, tomId: 'nameField'),
        same(tomWrapperTextKeys[name]),
      );
    }
    expect(wrong, isEmpty);
    expect(tomWrapperTextKeysFor('TomNoSuchWrapper'), isNull);
  });

  test('txtkeys-09: a search box needs its hint and no label', () {
    for (final name in ['TomTextField', 'TomTextFormField']) {
      final keys = tomWrapperTextKeysFor(name, tomId: 'querySearchField')!;
      expect(keys.map((k) => k.suffix), isNot(contains('label')), reason: name);
      expect(
        keys,
        contains(
          const TomTextKey(
            'hint',
            TomTextKeyKind.text,
            TomTextKeyPresence.required,
          ),
        ),
        reason: name,
      );
      expect(
        tomWrapperTextKeys[name],
        contains(
          const TomTextKey(
            'label',
            TomTextKeyKind.text,
            TomTextKeyPresence.required,
          ),
        ),
        reason: name,
      );
    }
  });

  test('txtkeys-10: each wrapper renders every text it reads at '
      'construction with the parameters it was given', () {
    final wrong = <String>[];
    for (final MapEntry(key: name, value: build)
        in widgetConformanceRegistry.entries) {
      final texts = {
        for (final k in tomWrapperTextKeys[name]!)
          if (k.kind != TomTextKeyKind.setting) k.suffix,
      };
      if (texts.isEmpty) continue;
      final provider = _ParamTextProvider('w', texts, _objectValues('w'));
      TomTextResourceProvider.setAppResourceProvider(provider);
      final params = _NotingParams();
      build('w', null, params);
      final read = provider.asked;
      final rendered = {for (final a in params.asked) a.replaceAll('_', '.')};
      final missed = read.difference(rendered);
      if (missed.isNotEmpty) wrong.add('$name: ${missed.toList()..sort()}');
    }
    expect(wrong, isEmpty, reason: 'texts read without the given params');
  });

  test('txtkeys-11: no text a widget of the package reads from resources '
      'is read without its params, settings and style values aside', () {
    // The construction-time reads are held to behaviour by txtkeys-10; this
    // catches the reads in `build` and in the form fields, which no
    // construction sees.
    const settings = {
      'blendMode',
      'curve',
      'hitTestBehavior',
      'keyboardType',
      'obscuringCharacter',
      'restorationId',
      'sensitivity',
      'src',
      'dateFormat',
      'dateTimeFormat',
      'policy',
      'timeFormat',
      'validators',
      'icon',
    };
    const exempt = [
      'lib/src/forms/style/', 'lib/src/theme/', 'lib/src/resource_auth/',
      'lib/src/widget_base/tom_construction_helpers.dart',
      // Framework captions and validation messages carry their own params.
      'lib/src/forms/tom_form_labels.dart',
      'lib/src/forms/files/tom_file_labels.dart',
      'lib/src/forms/decoration/tom_field_anatomy.dart',
    ];
    final call = RegExp(r'TomCtr\.(?:textOrFail|textOrNull|text)\(');
    // The arguments of the call whose `(` ends at [start].
    String argumentsAt(String source, int start) {
      var depth = 0;
      for (var i = start; i < source.length; i++) {
        final c = source[i];
        if (c == '(' || c == '[' || c == '{') depth++;
        if (c == ')' || c == ']' || c == '}') {
          if (depth == 0) return source.substring(start, i);
          depth--;
        }
      }
      return source.substring(start);
    }

    final offenders = <String>[];
    for (final file in Directory('lib/src').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll(r'\', '/');
      if (exempt.any(path.startsWith)) continue;
      final source = file.readAsStringSync();
      for (final m in call.allMatches(source)) {
        final args = argumentsAt(source, m.end);
        if (args.contains('params')) continue;
        final key = RegExp(r"'([\w.]+)'").firstMatch(args)?.group(1);
        if (key != null && settings.contains(key)) continue;
        final line = '\n'.allMatches(source.substring(0, m.start)).length + 1;
        final text = '${m.group(0)}$args)'.replaceAll(RegExp(r'\s+'), ' ');
        final lineStart = source.lastIndexOf('\n', m.start) + 1;
        if (source.substring(lineStart, m.start).trim().startsWith('//')) {
          continue;
        }
        offenders.add('$path:$line $text');
      }
    }
    expect(offenders, isEmpty);
  });
}
