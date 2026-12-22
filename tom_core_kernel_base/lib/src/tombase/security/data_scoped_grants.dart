/// Data-scoped grants: a resource key with typed parameters, granted with each
/// parameter bound to what the grantee may reach.
///
/// An application declares a parameterized key — `orders.{region}.{amount}` —
/// with the type of each parameter ([TomResourceParameter]: an enumeration, a
/// string, an integer, a decimal or a date) in [TomDataScopedKeys]. A grant of it
/// binds every parameter in a deliberately simple language (Tom UAM, FR-29,
/// BQ-427):
///
/// | Binding | Example | Parameter types |
/// | --- | --- | --- |
/// | one value | `region:north` | every type |
/// | any value | `region:*` | every type |
/// | a set of values | `region:{north,east,south}` | every type |
/// | one comparison (`<`, `<=`, `>`, `>=`) | `amount:<=10000`, `created:>=2026-01-01` | integer, decimal, date |
/// | a closed range | `amount:1000..5000` | integer, decimal, date |
///
/// A grant is written as the key followed by one `<parameter>:<binding>`
/// segment per parameter, joined by dots:
/// `orders.region:{north,east}.amount:<=10000`. There is nothing more — no
/// combination of parameters, no negation, no functions, no reference to other
/// data: a set of values is checked as data passed at check time meets the
/// binding of **every** parameter of the grant ([TomDataScopedGrant.covers]).
/// [TomDataScopedGrant.parse] refuses a binding outside its parameter's type
/// with a [TomDataScopedGrantException], so a grant that is held is a grant that can
/// be evaluated.
///
/// The authorization token carries the grants as their text
/// (`TomAccessControlInformation.dataScopedGrants`), and the check is local:
/// `TomAccessControlInformation.holdsDataScopedKey`. [TomDataScopedGrantConformance]
/// is the table of cases every evaluator — this one and Tom UAM's server —
/// answers alike.
library;

import '../little_things/exception_base.dart';

/// A data-scoped grant, declaration or check value the language refuses.
///
/// Keys: `security.data_scoped_grant.invalid_declaration` (a parameterized key that
/// cannot be declared), `security.data_scoped_grant.undeclared_key` (a grant or check
/// of a key no declaration names), `security.data_scoped_grant.invalid_grant` (a
/// grant that is not the key followed by one binding per parameter),
/// `security.data_scoped_grant.invalid_binding` (a binding outside its parameter's
/// type, a comparison or range on a parameter that is neither a number nor a
/// date, a range whose lower bound exceeds its upper bound) and
/// `security.data_scoped_grant.invalid_value` (a check value missing or not of its
/// parameter's type).
class TomDataScopedGrantException extends TomException {
  /// Creates the exception; parameters mirror [TomException].
  TomDataScopedGrantException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
  });
}

/// The type of a [TomResourceParameter].
enum TomResourceParameterType {
  /// One of a declared list of values.
  enumeration,

  /// Any text.
  string,

  /// A whole number, of any size.
  integer,

  /// A decimal number, compared exactly.
  decimal,

  /// A calendar date, `YYYY-MM-DD`.
  date;

  /// Whether a comparison or a range may bind a parameter of this type.
  bool get isOrdered => this == integer || this == decimal || this == date;
}

/// One typed parameter of a [TomParameterizedResourceKey].
class TomResourceParameter {
  /// A parameter [name] of [type]; [values] is the domain of an enumeration.
  TomResourceParameter(this.name, this.type, {List<String> values = const []})
    : values = List.unmodifiable(values) {
    if (!_identifier.hasMatch(name)) {
      throw TomDataScopedGrantException(
        'security.data_scoped_grant.invalid_declaration',
        'A parameter name is a letter followed by letters, digits or _, not '
            '"$name".',
        parameters: {'parameter': name},
      );
    }
    if ((type == TomResourceParameterType.enumeration) == values.isEmpty) {
      throw TomDataScopedGrantException(
        'security.data_scoped_grant.invalid_declaration',
        'An enumeration parameter declares its values, and only an '
            'enumeration does: $name.',
        parameters: {'parameter': name},
      );
    }
    for (final value in values) {
      if (!_isPlainValue(value)) {
        throw TomDataScopedGrantException(
          'security.data_scoped_grant.invalid_declaration',
          'The enumeration value "$value" of $name holds a character the '
              'binding language reserves.',
          parameters: {'parameter': name, 'value': value},
        );
      }
    }
  }

  /// An enumeration of [values].
  TomResourceParameter.enumeration(String name, List<String> values)
    : this(name, TomResourceParameterType.enumeration, values: values);

  /// A string parameter.
  TomResourceParameter.string(String name)
    : this(name, TomResourceParameterType.string);

  /// An integer parameter.
  TomResourceParameter.integer(String name)
    : this(name, TomResourceParameterType.integer);

  /// A decimal parameter.
  TomResourceParameter.decimal(String name)
    : this(name, TomResourceParameterType.decimal);

  /// A date parameter.
  TomResourceParameter.date(String name)
    : this(name, TomResourceParameterType.date);

  /// The parameter's name.
  final String name;

  /// Its type.
  final TomResourceParameterType type;

  /// The domain of an enumeration; empty for every other type.
  final List<String> values;

  /// [text] as a value of this parameter, or `null` when it is none: an
  /// enumeration value of [values], any plain text, an integer, a decimal, a
  /// date `YYYY-MM-DD`.
  Comparable<Object>? literal(String text) {
    if (!_isPlainValue(text)) return null;
    switch (type) {
      case TomResourceParameterType.enumeration:
        return values.contains(text) ? text : null;
      case TomResourceParameterType.string:
        return text;
      case TomResourceParameterType.integer:
        return _integer.hasMatch(text) ? _Decimal.parse(text) : null;
      case TomResourceParameterType.decimal:
        return _decimal.hasMatch(text) ? _Decimal.parse(text) : null;
      case TomResourceParameterType.date:
        return _dateOf(text);
    }
  }

  /// A value passed at check time as a value of this parameter: text as
  /// [literal] reads it, a number for an integer or decimal, a [DateTime]
  /// (its calendar date) for a date.
  ///
  /// Throws [TomDataScopedGrantException] (`security.data_scoped_grant.invalid_value`) for
  /// a value of another type.
  Comparable<Object> checkValue(Object? value) {
    final Comparable<Object>? read = switch (value) {
      String text => literal(text),
      int number when type == TomResourceParameterType.integer =>
        _Decimal.parse('$number'),
      BigInt number when type == TomResourceParameterType.integer =>
        _Decimal.parse('$number'),
      num number when type == TomResourceParameterType.decimal =>
        number.isFinite ? literal('$number') : null,
      BigInt number when type == TomResourceParameterType.decimal =>
        _Decimal.parse('$number'),
      DateTime time when type == TomResourceParameterType.date => _DayOf(
        time.year,
        time.month,
        time.day,
      ),
      _ => null,
    };
    if (read == null) {
      throw TomDataScopedGrantException(
        'security.data_scoped_grant.invalid_value',
        'The value $value is not a value of the ${type.name} parameter '
            '$name.',
        parameters: {'parameter': name, 'value': '$value'},
      );
    }
    return read;
  }
}

/// A resource key with typed parameters: `orders.{region}.{amount}` is
/// [key] `orders` with the parameters `region` and `amount`.
class TomParameterizedResourceKey {
  /// The key [key] with [parameters], each name once.
  TomParameterizedResourceKey(this.key, List<TomResourceParameter> parameters)
    : parameters = List.unmodifiable(parameters) {
    if (key.isEmpty ||
        key.contains(':') ||
        key.contains('*') ||
        key.contains('{')) {
      throw TomDataScopedGrantException(
        'security.data_scoped_grant.invalid_declaration',
        'A parameterized key is a dotted resource key without patterns, not '
            '"$key".',
        parameters: {'key': key},
      );
    }
    final names = <String>{};
    for (final parameter in parameters) {
      if (!names.add(parameter.name)) {
        throw TomDataScopedGrantException(
          'security.data_scoped_grant.invalid_declaration',
          'The key $key declares the parameter ${parameter.name} twice.',
          parameters: {'key': key, 'parameter': parameter.name},
        );
      }
    }
    if (parameters.isEmpty) {
      throw TomDataScopedGrantException(
        'security.data_scoped_grant.invalid_declaration',
        'A parameterized key declares at least one parameter: $key.',
        parameters: {'key': key},
      );
    }
  }

  /// The key without its parameters.
  final String key;

  /// Its parameters, in declaration order.
  final List<TomResourceParameter> parameters;

  /// The parameter [name], or `null`.
  TomResourceParameter? parameter(String name) {
    for (final parameter in parameters) {
      if (parameter.name == name) return parameter;
    }
    return null;
  }

  /// The declaration as a manifest writes it: `orders.{region}.{amount}`.
  String get declaration => [
    key,
    for (final parameter in parameters) '{${parameter.name}}',
  ].join('.');

  @override
  String toString() => declaration;
}

/// How a grant binds one parameter; see the library documentation.
sealed class TomParameterBinding {
  const TomParameterBinding();

  /// Reads [text] as a binding of [parameter].
  ///
  /// Throws [TomDataScopedGrantException] (`security.data_scoped_grant.invalid_binding`)
  /// for a value outside the parameter's type, an empty set, a comparison or
  /// range on a parameter that is neither a number nor a date, and a range
  /// whose lower bound exceeds its upper bound.
  static TomParameterBinding parse(
    String text,
    TomResourceParameter parameter,
  ) {
    Comparable<Object> value(String literal) =>
        parameter.literal(literal) ??
        (throw _invalid(parameter, text, 'is not a ${parameter.type.name}'));
    if (text == '*') return const TomAnyBinding();
    if (text.startsWith('{')) {
      if (!text.endsWith('}') || text.length < 3) {
        throw _invalid(parameter, text, 'is not a set of values');
      }
      final members = text.substring(1, text.length - 1).split(',');
      return TomSetBinding._(
        [for (final member in members) value(member)],
        [for (final member in members) member],
      );
    }
    for (final operator in TomComparisonOperator.values) {
      if (text.startsWith(operator.symbol)) {
        if (!parameter.type.isOrdered) {
          throw _invalid(parameter, text, 'compares a ${parameter.type.name}');
        }
        // `<=` is tried before `<`, so the longer symbol wins.
        final literal = text.substring(operator.symbol.length);
        return TomComparisonBinding._(operator, value(literal), literal);
      }
    }
    final dots = text.indexOf('..');
    if (dots > 0) {
      if (!parameter.type.isOrdered) {
        throw _invalid(
          parameter,
          text,
          'is a range of a ${parameter.type.name}',
        );
      }
      final lowText = text.substring(0, dots);
      final highText = text.substring(dots + 2);
      final low = value(lowText);
      final high = value(highText);
      if (low.compareTo(high) > 0) {
        throw _invalid(parameter, text, 'has its lower bound above its upper');
      }
      return TomRangeBinding._(low, high, lowText, highText);
    }
    return TomValueBinding._(value(text), text);
  }

  /// Whether [value] — already read as the parameter's type — meets the
  /// binding.
  bool covers(Comparable<Object> value);

  /// The binding as a grant writes it.
  String get text;

  @override
  String toString() => text;
}

TomDataScopedGrantException _invalid(
  TomResourceParameter parameter,
  String text,
  String why,
) => TomDataScopedGrantException(
  'security.data_scoped_grant.invalid_binding',
  'The binding "$text" of ${parameter.name} $why.',
  parameters: {
    'parameter': parameter.name,
    'binding': text,
    'type': parameter.type.name,
  },
);

/// `*`: every value.
class TomAnyBinding extends TomParameterBinding {
  /// The binding.
  const TomAnyBinding();

  @override
  bool covers(Comparable<Object> value) => true;

  @override
  String get text => '*';
}

/// One value.
class TomValueBinding extends TomParameterBinding {
  TomValueBinding._(this.value, this.text);

  /// The value.
  final Comparable<Object> value;

  @override
  final String text;

  @override
  bool covers(Comparable<Object> value) => value.compareTo(this.value) == 0;
}

/// A set of values: `{north,east,south}`.
class TomSetBinding extends TomParameterBinding {
  TomSetBinding._(List<Comparable<Object>> values, List<String> texts)
    : values = List.unmodifiable(values),
      _texts = texts;

  /// The values.
  final List<Comparable<Object>> values;
  final List<String> _texts;

  @override
  bool covers(Comparable<Object> value) =>
      values.any((member) => member.compareTo(value) == 0);

  @override
  String get text => '{${_texts.join(',')}}';
}

/// The operators of a [TomComparisonBinding].
enum TomComparisonOperator {
  /// `<=`.
  atMost('<='),

  /// `>=`.
  atLeast('>='),

  /// `<`.
  below('<'),

  /// `>`.
  above('>');

  const TomComparisonOperator(this.symbol);

  /// How a grant writes it.
  final String symbol;
}

/// One comparison: `<=10000`, `>=2026-01-01`.
class TomComparisonBinding extends TomParameterBinding {
  TomComparisonBinding._(this.operator, this.bound, this._boundText);

  /// The operator.
  final TomComparisonOperator operator;

  /// The value compared with.
  final Comparable<Object> bound;
  final String _boundText;

  @override
  bool covers(Comparable<Object> value) {
    final order = value.compareTo(bound);
    return switch (operator) {
      TomComparisonOperator.atMost => order <= 0,
      TomComparisonOperator.atLeast => order >= 0,
      TomComparisonOperator.below => order < 0,
      TomComparisonOperator.above => order > 0,
    };
  }

  @override
  String get text => '${operator.symbol}$_boundText';
}

/// A closed range: `1000..5000`, both bounds included.
class TomRangeBinding extends TomParameterBinding {
  TomRangeBinding._(this.low, this.high, this._lowText, this._highText);

  /// The lower bound.
  final Comparable<Object> low;

  /// The upper bound.
  final Comparable<Object> high;
  final String _lowText;
  final String _highText;

  @override
  bool covers(Comparable<Object> value) =>
      value.compareTo(low) >= 0 && value.compareTo(high) <= 0;

  @override
  String get text => '$_lowText..$_highText';
}

/// A grant of a [TomParameterizedResourceKey] with every parameter bound.
class TomDataScopedGrant {
  TomDataScopedGrant._(this.declaration, this.bindings);

  /// Reads [grant] — `orders.region:{north,east}.amount:<=10000` — against
  /// [declaration], or against the declaration [TomDataScopedKeys] holds for its
  /// key.
  ///
  /// Throws [TomDataScopedGrantException]: `security.data_scoped_grant.undeclared_key` when
  /// no declaration names the key, `security.data_scoped_grant.invalid_grant` when
  /// the text is not the key followed by exactly one binding per parameter,
  /// `security.data_scoped_grant.invalid_binding` for a binding outside its type.
  factory TomDataScopedGrant.parse(
    String grant, [
    TomParameterizedResourceKey? declaration,
  ]) {
    final declared = declaration ?? TomDataScopedKeys.declarationFor(grant);
    if (declared == null) {
      throw TomDataScopedGrantException(
        'security.data_scoped_grant.undeclared_key',
        'No parameterized key is declared for the grant "$grant".',
        parameters: {'grant': grant},
      );
    }
    final prefix = '${declared.key}.';
    if (!grant.startsWith(prefix)) {
      throw _invalidGrant(grant, 'does not start with ${declared.key}');
    }
    final segments = grant.substring(prefix.length).split(_parameterSeparator);
    final bindings = <String, TomParameterBinding>{};
    for (final segment in segments) {
      final colon = segment.indexOf(':');
      final name = colon < 0 ? segment : segment.substring(0, colon);
      final parameter = declared.parameter(name);
      if (colon < 0 || parameter == null) {
        throw _invalidGrant(grant, 'binds "$segment", no declared parameter');
      }
      if (bindings.containsKey(name)) {
        throw _invalidGrant(grant, 'binds $name twice');
      }
      bindings[name] = TomParameterBinding.parse(
        segment.substring(colon + 1),
        parameter,
      );
    }
    for (final parameter in declared.parameters) {
      if (!bindings.containsKey(parameter.name)) {
        throw _invalidGrant(grant, 'leaves ${parameter.name} unbound');
      }
    }
    return TomDataScopedGrant._(declared, Map.unmodifiable(bindings));
  }

  /// The declaration the grant binds.
  final TomParameterizedResourceKey declaration;

  /// The binding of each parameter, by name.
  final Map<String, TomParameterBinding> bindings;

  /// The key granted.
  String get key => declaration.key;

  /// Whether [values] — a value per parameter, as
  /// [TomResourceParameter.checkValue] reads it — meets the binding of every
  /// parameter.
  ///
  /// Throws [TomDataScopedGrantException] (`security.data_scoped_grant.invalid_value`) for
  /// a parameter without a value or a value outside its type.
  bool covers(Map<String, Object?> values) {
    for (final parameter in declaration.parameters) {
      if (!bindings[parameter.name]!.covers(
        _checkValue(declaration, parameter, values),
      )) {
        return false;
      }
    }
    return true;
  }

  /// The grant as the token carries it, the parameters in declaration order.
  String get text => [
    key,
    for (final parameter in declaration.parameters)
      '${parameter.name}:${bindings[parameter.name]!.text}',
  ].join('.');

  @override
  String toString() => text;
}

Comparable<Object> _checkValue(
  TomParameterizedResourceKey declaration,
  TomResourceParameter parameter,
  Map<String, Object?> values,
) {
  if (!values.containsKey(parameter.name)) {
    throw TomDataScopedGrantException(
      'security.data_scoped_grant.invalid_value',
      'A check of ${declaration.key} names no value for ${parameter.name}.',
      parameters: {'key': declaration.key, 'parameter': parameter.name},
    );
  }
  return parameter.checkValue(values[parameter.name]);
}

TomDataScopedGrantException _invalidGrant(String grant, String why) =>
    TomDataScopedGrantException(
      'security.data_scoped_grant.invalid_grant',
      'The grant "$grant" $why.',
      parameters: {'grant': grant},
    );

/// The application's parameterized keys, process-wide: what its manifest
/// declares, so a grant read from a token can be typed.
abstract final class TomDataScopedKeys {
  static final Map<String, TomParameterizedResourceKey> _declarations = {};

  /// Declares [key]; a later declaration of the same key replaces it.
  static void declare(TomParameterizedResourceKey key) {
    _declarations[key.key] = key;
  }

  /// The declaration of [key], or `null`.
  static TomParameterizedResourceKey? declarationOf(String key) =>
      _declarations[key];

  /// The declaration whose key [grant] binds — the longest declared key that
  /// is followed by a `<parameter>:` segment in it — or `null`.
  static TomParameterizedResourceKey? declarationFor(String grant) {
    TomParameterizedResourceKey? found;
    for (final declaration in _declarations.values) {
      final prefix = '${declaration.key}.';
      if (grant.startsWith(prefix) &&
          _parameterStart.hasMatch(grant.substring(prefix.length)) &&
          (found == null || declaration.key.length > found.key.length)) {
        found = declaration;
      }
    }
    return found;
  }

  /// Every declaration.
  static List<TomParameterizedResourceKey> get declarations =>
      List.unmodifiable(_declarations.values);

  /// Removes every declaration — for tests.
  static void reset() => _declarations.clear();

  /// Whether one of [grants] — each the text of a data-scoped grant — covers
  /// [values] on [key].
  ///
  /// Only the grants of [key] are read. Throws [TomDataScopedGrantException] for a
  /// [key] no declaration names and for invalid [values]; a grant of [key]
  /// that does not parse covers nothing, as an unknown grant does.
  static bool anyCovers(
    Iterable<String> grants,
    String key,
    Map<String, Object?> values,
  ) {
    final declaration = _declarations[key];
    if (declaration == null) {
      throw TomDataScopedGrantException(
        'security.data_scoped_grant.undeclared_key',
        'No parameterized key $key is declared.',
        parameters: {'key': key},
      );
    }
    // The values are read first, so an invalid one is refused whatever is
    // granted.
    for (final parameter in declaration.parameters) {
      _checkValue(declaration, parameter, values);
    }
    for (final text in grants) {
      if (declarationFor(text) != declaration) continue;
      final TomDataScopedGrant grant;
      try {
        grant = TomDataScopedGrant.parse(text, declaration);
      } on TomDataScopedGrantException {
        continue;
      }
      if (grant.covers(values)) return true;
    }
    return false;
  }
}

/// The cases every evaluator of data-scoped grants answers alike — this
/// library and Tom UAM's server, which validates the grants it gives.
///
/// Each case declares a key, and either refuses a grant at parse time
/// ([TomDataScopedGrantCase.refusedWith] the exception key) or answers a check of
/// values under it ([TomDataScopedGrantCase.permitted]).
abstract final class TomDataScopedGrantConformance {
  static final TomParameterizedResourceKey _orders =
      TomParameterizedResourceKey('orders', [
        TomResourceParameter.enumeration('region', [
          'north',
          'east',
          'south',
          'west',
        ]),
        TomResourceParameter.decimal('amount'),
      ]);

  static final TomParameterizedResourceKey _invoices =
      TomParameterizedResourceKey('invoices', [
        TomResourceParameter.date('created'),
        TomResourceParameter.integer('lines'),
        TomResourceParameter.string('customer'),
      ]);

  /// The declarations the cases use: `orders.{region}.{amount}` (an
  /// enumeration north, east, south, west and a decimal) and
  /// `invoices.{created}.{lines}.{customer}` (a date, an integer, a string).
  static List<TomParameterizedResourceKey> get declarations => [
    _orders,
    _invoices,
  ];

  /// The cases.
  static final List<TomDataScopedGrantCase> cases = List.unmodifiable([
    // One comparison on a decimal.
    _check('orders.region:*.amount:<=10000', {
      'region': 'north',
      'amount': 8000,
    }, true),
    _check('orders.region:*.amount:<=10000', {
      'region': 'north',
      'amount': 12000,
    }, false),
    _check('orders.region:*.amount:<=10000', {
      'region': 'north',
      'amount': 10000,
    }, true),
    _check('orders.region:*.amount:<10000', {
      'region': 'north',
      'amount': 10000,
    }, false),
    _check('orders.region:*.amount:>9999.99', {
      'region': 'north',
      'amount': '10000.00',
    }, true),
    _check('orders.region:*.amount:>=10000', {
      'region': 'north',
      'amount': 9999.5,
    }, false),
    // A set of enumeration values.
    _check('orders.region:{north,east,south}.amount:*', {
      'region': 'east',
      'amount': 1,
    }, true),
    _check('orders.region:{north,east,south}.amount:*', {
      'region': 'west',
      'amount': 1,
    }, false),
    // One value, and every parameter must be met.
    _check('orders.region:north.amount:*', {
      'region': 'south',
      'amount': 1,
    }, false),
    _check('orders.region:north.amount:1000..5000', {
      'region': 'north',
      'amount': 3000,
    }, true),
    _check('orders.region:north.amount:1000..5000', {
      'region': 'north',
      'amount': 6000,
    }, false),
    _check('orders.region:north.amount:1000..5000', {
      'region': 'north',
      'amount': 1000,
    }, true),
    _check('orders.region:east.amount:1000..5000', {
      'region': 'north',
      'amount': 3000,
    }, false),
    // A decimal compares exactly, whatever its spelling.
    _check('orders.region:*.amount:{1.50,2}', {
      'region': 'north',
      'amount': '1.5',
    }, true),
    _check('orders.region:*.amount:-10..-1', {
      'region': 'north',
      'amount': -5,
    }, true),
    // Dates, integers and strings.
    _check('invoices.created:>=2026-01-01.lines:*.customer:*', {
      'created': '2026-03-01',
      'lines': 1,
      'customer': 'acme',
    }, true),
    _check('invoices.created:>=2026-01-01.lines:*.customer:*', {
      'created': '2025-12-31',
      'lines': 1,
      'customer': 'acme',
    }, false),
    _check('invoices.created:2026-01-01..2026-01-31.lines:<=10.customer:*', {
      'created': '2026-01-31',
      'lines': 10,
      'customer': 'acme',
    }, true),
    _check('invoices.created:*.lines:<=10.customer:*', {
      'created': '2026-01-01',
      'lines': 11,
      'customer': 'acme',
    }, false),
    _check('invoices.created:*.lines:*.customer:{acme,globex}', {
      'created': '2026-01-01',
      'lines': 1,
      'customer': 'globex',
    }, true),
    _check('invoices.created:*.lines:*.customer:acme', {
      'created': '2026-01-01',
      'lines': 1,
      'customer': 'initech',
    }, false),
    // Refused when given.
    _refused(
      'orders.region:{north,central}.amount:*',
      'security.data_scoped_grant.invalid_binding',
    ),
    _refused(
      'orders.region:<=north.amount:*',
      'security.data_scoped_grant.invalid_binding',
    ),
    _refused(
      'orders.region:north..south.amount:*',
      'security.data_scoped_grant.invalid_binding',
    ),
    _refused(
      'orders.region:*.amount:5000..1000',
      'security.data_scoped_grant.invalid_binding',
    ),
    _refused(
      'orders.region:*.amount:ten',
      'security.data_scoped_grant.invalid_binding',
    ),
    _refused(
      'orders.region:*.amount:{}',
      'security.data_scoped_grant.invalid_binding',
    ),
    _refused(
      'invoices.created:2026-02-30.lines:*.customer:*',
      'security.data_scoped_grant.invalid_binding',
    ),
    _refused(
      'invoices.created:*.lines:1.5.customer:*',
      'security.data_scoped_grant.invalid_binding',
    ),
    _refused(
      'invoices.created:*.lines:*.customer:>acme',
      'security.data_scoped_grant.invalid_binding',
    ),
    _refused('orders.region:north', 'security.data_scoped_grant.invalid_grant'),
    _refused(
      'orders.region:north.amount:*.amount:1',
      'security.data_scoped_grant.invalid_grant',
    ),
    _refused(
      'orders.region:north.amount:*.colour:red',
      'security.data_scoped_grant.invalid_grant',
    ),
    _refused(
      'customers.region:north',
      'security.data_scoped_grant.undeclared_key',
    ),
  ]);

  static TomDataScopedGrantCase _check(
    String grant,
    Map<String, Object?> values,
    bool permitted,
  ) => TomDataScopedGrantCase._(grant, values: values, permitted: permitted);

  static TomDataScopedGrantCase _refused(String grant, String key) =>
      TomDataScopedGrantCase._(grant, refusedWith: key);
}

/// One case of [TomDataScopedGrantConformance].
class TomDataScopedGrantCase {
  TomDataScopedGrantCase._(
    this.grant, {
    this.values = const {},
    this.permitted,
    this.refusedWith,
  });

  /// The grant's text.
  final String grant;

  /// The values checked, for a check case.
  final Map<String, Object?> values;

  /// Whether the check is permitted, for a check case; `null` for a refusal.
  final bool? permitted;

  /// The exception key the grant is refused with, or `null` for a check.
  final String? refusedWith;

  @override
  String toString() => refusedWith == null
      ? '$grant with $values: ${permitted! ? 'permitted' : 'refused'}'
      : '$grant: refused with $refusedWith';
}

final RegExp _identifier = RegExp(r'^[A-Za-z][A-Za-z0-9_]*$');
final RegExp _parameterStart = RegExp(r'^[A-Za-z][A-Za-z0-9_]*:');

/// The dot before a `<parameter>:` segment — not the dot inside a decimal or
/// a range, which is followed by a digit, a sign or another dot.
final RegExp _parameterSeparator = RegExp(r'\.(?=[A-Za-z][A-Za-z0-9_]*:)');
final RegExp _integer = RegExp(r'^-?\d+$');
final RegExp _decimal = RegExp(r'^-?\d+(\.\d+)?$');
final RegExp _date = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

bool _isPlainValue(String text) =>
    text.isNotEmpty &&
    !text.contains(RegExp(r'[{},:*<>]')) &&
    !text.contains('..');

_DayOf? _dateOf(String text) {
  final match = _date.firstMatch(text);
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime.utc(year, month, day);
  if (date.year != year || date.month != month || date.day != day) {
    return null;
  }
  return _DayOf(year, month, day);
}

/// A calendar date, ordered.
class _DayOf implements Comparable<Object> {
  const _DayOf(this.year, this.month, this.day);

  final int year;
  final int month;
  final int day;

  int get _ordinal => (year * 13 + month) * 32 + day;

  @override
  int compareTo(Object other) => _ordinal.compareTo((other as _DayOf)._ordinal);
}

/// An exact decimal: [digits] × 10^-[scale].
class _Decimal implements Comparable<Object> {
  const _Decimal(this.digits, this.scale);

  factory _Decimal.parse(String text) {
    final point = text.indexOf('.');
    if (point < 0) return _Decimal(BigInt.parse(text), 0);
    final fraction = text.substring(point + 1);
    return _Decimal(
      BigInt.parse(text.substring(0, point) + fraction),
      fraction.length,
    );
  }

  final BigInt digits;
  final int scale;

  @override
  int compareTo(Object other) {
    final that = other as _Decimal;
    final scale = this.scale > that.scale ? this.scale : that.scale;
    return (digits * BigInt.from(10).pow(scale - this.scale)).compareTo(
      that.digits * BigInt.from(10).pow(scale - that.scale),
    );
  }
}
