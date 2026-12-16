/// The functions a text may call, by name: filters (`${title|upper}`),
/// predicates (`%{if matches(${zip}, '^[0-9]{5}$')}`) and value functions
/// (`${personName(${first}, ${last})}`).
///
/// A text can call only what is registered here, so a checker can list what
/// a text uses, and an application adds functions of its own without
/// touching Tom Core ([TomTextFunctions.register]).
library;

import 'dart:convert';

import 'package:meta/meta.dart';
import 'package:tom_basics/tom_basics.dart';

import 'tom_resource_provider.dart';
import 'tom_text_formats.dart';

/// A function a text calls by name.
///
/// As a filter (`${x|cut:40}`) it receives the value on its left as the first
/// of [args], then the filter's own arguments; called directly
/// (`cut(${x}, 40)`) it receives its arguments as written. What it returns is
/// the value passed on: to the next filter, into the text, or to a condition.
typedef TomTextFunction =
    Object? Function(List<Object?> args, TomTextFunctionContext context);

/// What a [TomTextFunction] knows about the text that calls it.
class TomTextFunctionContext {
  /// The context of one call; built by the text engine.
  TomTextFunctionContext({
    required this.key,
    required this.params,
    required this.context,
    required this.language,
    this.country,
    required String Function(Object? value) toText,
    required String? Function(String key, Map<String, Object?>? params)
    renderKey,
  }) : _toText = toText,
       _renderKey = renderKey;

  /// The resource key of the text that is rendered, or null for a text
  /// rendered without one.
  final String? key;

  /// The parameters the code passed.
  final Map<String, Object?> params;

  /// The context values (`TomResourceContext`).
  final Map<String, Object?> context;

  /// The language the text is rendered for.
  final String language;

  /// The country the text is rendered for (`CH`), or null when none is set.
  final String? country;

  /// The locale numbers and dates are formatted for: [language] and
  /// [country] (`de_CH`), or [language] alone.
  String get locale => country == null ? language : '${language}_$country';

  final String Function(Object? value) _toText;
  final String? Function(String key, Map<String, Object?>? params) _renderKey;

  /// [value] as the text it is shown as: null as nothing, a value the
  /// caller's `valueToText` knows as it answers, anything else by
  /// `toString()`.
  String text(Object? value) => _toText(value);

  /// The text at the resource key [key], rendered with the same parameters
  /// (or with [params] instead), or null when there is none.
  String? textAt(String key, {Map<String, Object?>? params}) =>
      _renderKey(key, params);
}

class _Entry {
  const _Entry(this.function, {this.handlesMissing = false});
  final TomTextFunction function;
  final bool handlesMissing;
}

/// The registry of the functions texts may call.
///
/// Tom Core registers the functions of its language reference
/// (`doc/resources/text_language.md`); an application adds its own:
///
/// ```dart
/// TomTextFunctions.register(
///   'dealerLine',
///   (args, context) => '${context.text(args[0])} (${context.context['dealerId']})',
/// );
/// // In a text: ${name|dealerLine}
/// ```
///
/// A function may be implemented by anything, also by a script the
/// application evaluates. Registering a name again replaces its function.
abstract final class TomTextFunctions {
  static final Map<String, _Entry> _functions = _builtIns();

  static final RegExp _name = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

  /// Registers [function] under [name], replacing a function of that name.
  ///
  /// With [handlesMissing] the function is also called as a filter for a
  /// value that is missing (a parameter the code did not pass, or null), and
  /// then receives null; `default` is such a function. Every other filter is
  /// skipped for a missing value, which stays missing.
  static void register(
    String name,
    TomTextFunction function, {
    bool handlesMissing = false,
  }) {
    if (!_name.hasMatch(name)) {
      throw ArgumentError.value(
        name,
        'name',
        'A text function name is an identifier (letters, digits, _)',
      );
    }
    _functions[name] = _Entry(function, handlesMissing: handlesMissing);
  }

  /// Removes the function [name]; answers whether there was one.
  static bool unregister(String name) => _functions.remove(name) != null;

  /// Whether a function [name] is registered.
  static bool isRegistered(String name) => _functions.containsKey(name);

  /// The names of the registered functions, sorted.
  static List<String> get names => _functions.keys.toList()..sort();

  /// The function [name], or null.
  static TomTextFunction? lookup(String name) => _functions[name]?.function;

  /// Whether the function [name] is called for a missing value.
  static bool handlesMissing(String name) =>
      _functions[name]?.handlesMissing ?? false;

  /// Restores the built-in functions and forgets every other one.
  @visibleForTesting
  static void reset() {
    clock = tomNow;
    _functions
      ..clear()
      ..addAll(_builtIns());
  }

  /// The resource key the pattern of `personName` is read from.
  ///
  /// `personName(first, last)` renders the text at this key with the
  /// parameters `first` and `last`, so a language that writes the family
  /// name first says so in its resources (`${last} ${first}`). Without the
  /// resource the order is first name, last name.
  static const String personNameKey = 'format.personName';

  /// The resource key under which the full names of time zones are read.
  ///
  /// `zoneName:full` shows the text at `format.zoneName.<IANA id>`
  /// (`format.zoneName.Europe/Berlin`) when the resources have one, and the
  /// IANA id otherwise.
  static const String zoneNameKey = 'format.zoneName';

  /// Where `now` reads the current time from; `DateTime.now` unless an
  /// application or a test sets another clock.
  static DateTime Function() clock = tomNow;

  static Map<String, _Entry> _builtIns() => {
    // --- Text ---------------------------------------------------------
    'upper': _Entry((a, c) => c.text(_at(a, 0)).toUpperCase()),
    'lower': _Entry((a, c) => c.text(_at(a, 0)).toLowerCase()),
    'capitalize': _Entry((a, c) {
      final s = c.text(_at(a, 0));
      return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
    }),
    'trim': _Entry((a, c) => c.text(_at(a, 0)).trim()),
    'cut': _Entry(_cut),
    'cutBytes': _Entry(_cutBytes),
    'default': _Entry((a, c) {
      final value = _at(a, 0);
      return _isEmpty(value) ? _at(a, 1) ?? '' : value;
    }, handlesMissing: true),
    'prefix': _Entry((a, c) {
      final s = c.text(_at(a, 0));
      return s.isEmpty ? s : c.text(_at(a, 1)) + s;
    }),
    'suffix': _Entry((a, c) {
      final s = c.text(_at(a, 0));
      return s.isEmpty ? s : s + c.text(_at(a, 1));
    }),
    'replace': _Entry((a, c) {
      _need('replace', a, 3);
      return c.text(a[0]).replaceAll(c.text(a[1]), c.text(a[2]));
    }),
    // --- Escaping -----------------------------------------------------
    'xml': _Entry((a, c) => _escapeXml(c.text(_at(a, 0)))),
    'html': _Entry((a, c) => _escapeXml(c.text(_at(a, 0)))),
    'json': _Entry((a, c) {
      final encoded = jsonEncode(c.text(_at(a, 0)));
      return encoded.substring(1, encoded.length - 1);
    }),
    'url': _Entry((a, c) => Uri.encodeComponent(c.text(_at(a, 0)))),
    'stripMarkup': _Entry(
      (a, c) => c.text(_at(a, 0)).replaceAll(RegExp(r'<[^<>]+>'), ''),
    ),
    // --- Lists --------------------------------------------------------
    'join': _Entry((a, c) {
      final separator = a.length > 1 ? c.text(a[1]) : ', ';
      return _items(
        _at(a, 0),
      ).map(c.text).where((s) => s.isNotEmpty).join(separator);
    }),
    'first': _Entry((a, c) {
      final items = _items(_at(a, 0));
      return items.isEmpty ? null : items.first;
    }),
    'rest': _Entry((a, c) => _items(_at(a, 0)).skip(1).toList()),
    'count': _Entry((a, c) {
      final value = _at(a, 0);
      if (value is String) return value.length;
      if (value is Map) return value.length;
      return _items(value).length;
    }, handlesMissing: true),
    // --- Predicates ---------------------------------------------------
    'matches': _Entry((a, c) {
      _need('matches', a, 2);
      final text = c.text(a[0]);
      final match = RegExp(c.text(a[1])).matchAsPrefix(text);
      return match != null && match.end == text.length;
    }, handlesMissing: true),
    'contains': _Entry((a, c) {
      _need('contains', a, 2);
      final value = a[0];
      if (value is Iterable) {
        return value.any((e) => c.text(e) == c.text(a[1]));
      }
      return c.text(value).contains(c.text(a[1]));
    }, handlesMissing: true),
    'startsWith': _Entry((a, c) {
      _need('startsWith', a, 2);
      return c.text(a[0]).startsWith(c.text(a[1]));
    }, handlesMissing: true),
    'endsWith': _Entry((a, c) {
      _need('endsWith', a, 2);
      return c.text(a[0]).endsWith(c.text(a[1]));
    }, handlesMissing: true),
    'isEmpty': _Entry((a, c) => _isEmpty(_at(a, 0)), handlesMissing: true),
    'all': _Entry((a, c) => a.every((v) => !_isEmpty(v)), handlesMissing: true),
    'none': _Entry((a, c) => a.every(_isEmpty), handlesMissing: true),
    'any': _Entry((a, c) => a.any((v) => !_isEmpty(v)), handlesMissing: true),
    'notLatin': _Entry(
      (a, c) => _notLatin.hasMatch(c.text(_at(a, 0))),
      handlesMissing: true,
    ),
    // --- Lookups ------------------------------------------------------
    't': _Entry((a, c) {
      _need('t', a, 1);
      final key = c.text(a[0]);
      return c.textAt(key) ?? (a.length > 1 ? a[1] : key);
    }),
    'exists': _Entry((a, c) {
      _need('exists', a, 1);
      return c.textAt(c.text(a[0])) != null;
    }),
    'config': _Entry((a, c) {
      _need('config', a, 1);
      final found = TomConfigResourceProvider.isAppConfigProviderInstalled
          ? TomConfigResourceProvider.getAppConfig().getObjectOrNull(
              c.text(a[0]),
            )
          : null;
      return found ?? (a.length > 1 ? a[1] : null);
    }),
    'option': _Entry((a, c) {
      _need('option', a, 2);
      final value = c.text(a[0]);
      if (value.isEmpty) return '';
      return c.textAt('${c.text(a[1])}.$value') ?? value;
    }, handlesMissing: true),
    // --- Names --------------------------------------------------------
    'personName': _Entry((a, c) {
      _need('personName', a, 2);
      final first = c.text(a[0]).trim();
      final last = c.text(a[1]).trim();
      // The pattern is a text like any other; it sees `first` and `last`.
      final rendered = c.textAt(
        personNameKey,
        params: {'first': first, 'last': last},
      );
      return (rendered ?? '$first $last').trim().replaceAll(
        RegExp(r'\s{2,}'),
        ' ',
      );
    }, handlesMissing: true),
    // --- Numbers (the form of a count) --------------------------------
    'plural': _Entry((a, c) {
      final value = _at(a, 0);
      if (a.length > 1 && c.text(a[1]) == 'zero' && _isZero(value)) {
        return 'zero';
      }
      return TomPluralRules.categoryOf(value, c.language);
    }),
    // --- Numbers, dates and time zones (package:intl) -----------------
    for (final format in tomTextFormatFunctions().entries)
      format.key: _Entry(format.value),
  };

  static final RegExp _notLatin = RegExp(r'[^\u0000-ɏḀ-ỿ -⁯₠-⃏]');

  static Object? _at(List<Object?> args, int index) =>
      index < args.length ? args[index] : null;

  static void _need(String name, List<Object?> args, int count) {
    if (args.length < count) {
      throw ArgumentError(
        '$name takes at least $count argument(s), got ${args.length}',
      );
    }
  }

  static bool _isEmpty(Object? value) => switch (value) {
    null => true,
    final String s => s.trim().isEmpty,
    final Iterable<Object?> i => i.isEmpty,
    final Map<Object?, Object?> m => m.isEmpty,
    _ => false,
  };

  static bool _isZero(Object? value) => switch (value) {
    final num n => n == 0,
    final String s => num.tryParse(s.trim()) == 0,
    _ => false,
  };

  static Iterable<Object?> _items(Object? value) => switch (value) {
    null => const [],
    final Iterable<Object?> i => i,
    _ => [value],
  };

  static int _int(String name, Object? value) {
    final parsed = value is int ? value : int.tryParse('$value'.trim());
    if (parsed == null || parsed < 0) {
      throw ArgumentError('$name takes a whole number, got "$value"');
    }
    return parsed;
  }

  /// `cut:n[:ellipsis]`: at most n characters, cut at the last space before
  /// the limit (a word is never split unless it alone is longer).
  static Object? _cut(List<Object?> a, TomTextFunctionContext c) {
    _need('cut', a, 2);
    final text = c.text(a[0]);
    final limit = _int('cut', a[1]);
    final ellipsis = a.length > 2 ? c.text(a[2]) : '';
    if (text.length <= limit) return text;
    final head = text.substring(0, limit);
    final space = head.lastIndexOf(' ');
    return (space > 0 ? head.substring(0, space) : head).trimRight() + ellipsis;
  }

  /// `cutBytes:n[:encoding]`: as many whole characters as fit into n bytes
  /// of the encoding: UTF-8 (the default), ISO 8859-1 (`'iso-8859-1'`) or
  /// ASCII (`ascii`).
  static Object? _cutBytes(List<Object?> a, TomTextFunctionContext c) {
    _need('cutBytes', a, 2);
    final text = c.text(a[0]);
    final limit = _int('cutBytes', a[1]);
    final name = a.length > 2 ? c.text(a[2]).toLowerCase() : 'utf8';
    final int Function(int rune) width = switch (name) {
      'utf8' || 'utf-8' => (r) => utf8.encode(String.fromCharCode(r)).length,
      'latin1' || 'iso-8859-1' || 'ascii' || 'us-ascii' => (_) => 1,
      _ => throw ArgumentError(
        'cutBytes knows utf8, latin1 and ascii, not "$name"',
      ),
    };
    final out = StringBuffer();
    var used = 0;
    for (final rune in text.runes) {
      used += width(rune);
      if (used > limit) break;
      out.writeCharCode(rune);
    }
    return out.toString();
  }

  static String _escapeXml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}

/// The plural form a count takes in a language, by the CLDR plural rules.
///
/// A count text has one entry per form, named as CLDR names them: `zero`,
/// `one`, `two`, `few`, `many`, `other`. English has `one` and `other`;
/// Polish and Russian add `few` and `many`; Arabic uses all six. `other` is
/// the form every language has, and the one for anything no rule names.
///
/// The table covers the languages listed in [languages]; a language that is
/// not in it takes the rule of English (`one` for 1, else `other`).
abstract final class TomPluralRules {
  /// Every form, in CLDR's order.
  static const List<String> forms = [
    'zero',
    'one',
    'two',
    'few',
    'many',
    'other',
  ];

  static const Map<String, List<String>> _formsOf = {
    'ar': ['zero', 'one', 'two', 'few', 'many', 'other'],
    'cs': ['one', 'few', 'many', 'other'],
    'sk': ['one', 'few', 'many', 'other'],
    'pl': ['one', 'few', 'many', 'other'],
    'ru': ['one', 'few', 'many', 'other'],
    'uk': ['one', 'few', 'many', 'other'],
    'fr': ['one', 'many', 'other'],
    'es': ['one', 'many', 'other'],
    'it': ['one', 'many', 'other'],
    'pt': ['one', 'many', 'other'],
    'he': ['one', 'two', 'other'],
    'ja': ['other'],
    'zh': ['other'],
    'ko': ['other'],
    'vi': ['other'],
    'th': ['other'],
    'id': ['other'],
    'en': ['one', 'other'],
    'de': ['one', 'other'],
    'nl': ['one', 'other'],
    'sv': ['one', 'other'],
    'da': ['one', 'other'],
    'nb': ['one', 'other'],
    'no': ['one', 'other'],
    'fi': ['one', 'other'],
    'el': ['one', 'other'],
    'hu': ['one', 'other'],
    'tr': ['one', 'other'],
  };

  /// The languages the table has a rule for.
  static List<String> get languages => _formsOf.keys.toList()..sort();

  /// The forms [language] uses, in CLDR's order; a count text of that
  /// language needs one entry for each.
  static List<String> formsOf(String language) =>
      _formsOf[_base(language)] ?? const ['one', 'other'];

  static String _base(String language) =>
      language.split(RegExp('[-_]')).first.toLowerCase();

  /// The form of [count] in [language].
  ///
  /// [count] is a number, or a text holding one; anything else is `other`.
  /// A whole `double` (`1.0`) counts as the integer; a text keeps its decimal
  /// places (`"1.0"` is `other` in English, as in "1.0 stars").
  static String categoryOf(Object? count, String language) {
    final String text;
    switch (count) {
      case final int i:
        text = '$i';
      case final double d when d.isFinite && d == d.truncateToDouble():
        text = d.truncate().toString();
      case final num n when n.isFinite:
        text = n.toString();
      case final String s when num.tryParse(s.trim()) != null:
        text = s.trim();
      default:
        return 'other';
    }
    final unsigned = text.startsWith('-') ? text.substring(1) : text;
    if (unsigned.contains(RegExp('[eE]'))) return 'other';
    final dot = unsigned.indexOf('.');
    final integerPart = dot < 0 ? unsigned : unsigned.substring(0, dot);
    // CLDR's operands: i the integer digits, v the number of visible
    // fraction digits, n the absolute value.
    final i = BigInt.tryParse(integerPart.isEmpty ? '0' : integerPart);
    if (i == null) return 'other';
    final v = dot < 0 ? 0 : unsigned.length - dot - 1;
    final n = double.parse(unsigned);
    final i10 = (i % BigInt.from(10)).toInt();
    final i100 = (i % BigInt.from(100)).toInt();
    final million =
        v == 0 && i != BigInt.zero && i % BigInt.from(1000000) == BigInt.zero;
    final isInt = v == 0;

    switch (_base(language)) {
      case 'ja' || 'zh' || 'ko' || 'vi' || 'th' || 'id':
        return 'other';
      case 'fr' || 'pt':
        if (i == BigInt.zero || i == BigInt.one) return 'one';
        return million ? 'many' : 'other';
      case 'es':
        if (n == 1) return 'one';
        return million ? 'many' : 'other';
      case 'it':
        if (i == BigInt.one && isInt) return 'one';
        return million ? 'many' : 'other';
      case 'pl':
        if (!isInt) return 'other';
        if (i == BigInt.one) return 'one';
        if (i10 >= 2 && i10 <= 4 && !(i100 >= 12 && i100 <= 14)) return 'few';
        return 'many';
      case 'ru' || 'uk':
        if (!isInt) return 'other';
        if (i10 == 1 && i100 != 11) return 'one';
        if (i10 >= 2 && i10 <= 4 && !(i100 >= 12 && i100 <= 14)) return 'few';
        return 'many';
      case 'cs' || 'sk':
        if (!isInt) return 'many';
        if (i == BigInt.one) return 'one';
        if (i >= BigInt.two && i <= BigInt.from(4)) return 'few';
        return 'other';
      case 'ar':
        if (!isInt) return 'other';
        if (i == BigInt.zero) return 'zero';
        if (i == BigInt.one) return 'one';
        if (i == BigInt.two) return 'two';
        if (i100 >= 3 && i100 <= 10) return 'few';
        if (i100 >= 11 && i100 <= 99) return 'many';
        return 'other';
      case 'he':
        if (i == BigInt.one && isInt) return 'one';
        if (i == BigInt.two && isInt) return 'two';
        return 'other';
      case 'sv' || 'da' || 'nb' || 'no' || 'fi' || 'el' || 'hu' || 'tr':
        return n == 1 ? 'one' : 'other';
      default:
        // en, de, nl and every language without a rule of its own.
        return i == BigInt.one && isInt ? 'one' : 'other';
    }
  }
}
