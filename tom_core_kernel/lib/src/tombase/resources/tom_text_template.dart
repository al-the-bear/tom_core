/// The text language of Tom Core's resources: parameters, context values,
/// imports of other texts, filters, conditions and repetitions inside a
/// text.
///
/// A marker is a prefix character followed by `{`; braces without a prefix
/// are ordinary text, and a prefix written twice is the literal (`$${` gives
/// `${`):
///
/// | Marker | Meaning |
/// | ------ | ------- |
/// | `${name}` | a parameter the code passes; `${order.total}` reads into a map, a list or a reflected object |
/// | `#{name}` | a value of the [TomResourceContext] |
/// | `@{key}` | the text at another key, rendered with the same parameters; `@{.sibling}`, `@{..up}`; `@{a.${x}, a.other}` takes the first that exists |
/// | `${x\|filter:arg}` | functions of [TomTextFunctions], applied left to right |
/// | `%{if cond}…%{elseif cond}…%{else}…%{endif}` | a condition |
/// | `%{for item in ${list}}…%{endfor}` | a repetition |
/// | `={ … }` | reserved for the expression language |
/// | `!{ … }` | a script for the installed [TomTextScriptEvaluator] |
///
/// The reference with every function is `doc/resources/text_language.md`.
library;

import 'package:meta/meta.dart';

import '../little_things/exception_base.dart';
import '../reflection/reflection.dart';
import 'tom_resource_context.dart';
import 'tom_resource_provider.dart';
import 'tom_text_functions.dart';

/// Answers the text stored under a resource key, or null: where the engine
/// finds the texts an import names.
typedef TomTextLookup = String? Function(String key);

/// Answers the text stored under a resource key of the named hierarchy
/// [stem] (`@{key@tom_default}`), or null.
typedef TomTextHierarchyLookup = String? Function(String key, String stem);

/// Raised when a text cannot be parsed or rendered: a marker that is not
/// closed, an unknown function, an import that leads back to itself.
///
/// The key is `resources.text_template.<kind>`; [kind] is one of
/// `malformed_marker`, `unknown_directive`, `unbalanced_block`,
/// `unknown_function`, `function_failed`, `import_cycle`,
/// `relative_import_without_key`, `hierarchy_unavailable`,
/// `unreadable_member`, `not_a_list`, `expression_reserved` and
/// `script_evaluator_missing`. The message names the resource key of the
/// text ([textKey], when it has one) and the place in it ([position]).
///
/// A faulty text is reported, never shown: no caller sees the raw marker of
/// a text that could not be rendered.
class TomTextTemplateException extends TomException {
  /// An error of [kind] in the text [source] at [position].
  TomTextTemplateException(
    this.kind,
    this.detail, {
    this.textKey,
    this.position,
    this.source,
    Object? cause,
  }) : super(
         'resources.text_template.$kind',
         _message(detail, textKey, position, source),
         parameters: {'textKey': textKey, 'position': position},
         rootException: cause,
       );

  /// What went wrong, as the last segment of the exception key.
  final String kind;

  /// The problem in words, without the place.
  final String detail;

  /// The resource key of the text, or null for a text rendered without one.
  final String? textKey;

  /// The offset of the faulty marker in [source], or null.
  final int? position;

  /// The text that could not be rendered.
  final String? source;

  TomTextTemplateException _at(String? key) => textKey != null || key == null
      ? this
      : TomTextTemplateException(
          kind,
          detail,
          textKey: key,
          position: position,
          source: source,
          cause: rootException,
        );

  static String _message(
    String detail,
    String? textKey,
    int? position,
    String? source,
  ) {
    final where = StringBuffer(textKey == null ? 'Text' : 'Text "$textKey"');
    if (position != null) where.write(' at offset $position');
    final excerpt = source == null
        ? ''
        : ' in "${source.length > 120 ? '${source.substring(0, 120)}…' : source}"';
    return '$where: $detail$excerpt';
  }
}

/// Evaluates the scripts of `!{ … }` markers.
///
/// Tom Core has no script language of its own. An application that wants
/// one installs an evaluator ([TomTextTemplate.scriptEvaluator]), for
/// example over an interpreter such as tom_d4rt, and a text can then hold
/// `!{ … }`. Without an evaluator such a marker is an error that names the
/// text.
abstract interface class TomTextScriptEvaluator {
  /// The value of [script] for the text described by [scope]; it is shown as
  /// the text a parameter of that value would be.
  Object? evaluate(String script, TomTextScriptScope scope);
}

/// What a script of a `!{ … }` marker may read.
class TomTextScriptScope {
  /// The scope of one evaluation; built by the text engine.
  const TomTextScriptScope({
    required this.key,
    required this.params,
    required this.context,
    required this.language,
  });

  /// The resource key of the text, or null.
  final String? key;

  /// The parameters the code passed.
  final Map<String, Object?> params;

  /// The context values.
  final Map<String, Object?> context;

  /// The language the text is rendered for.
  final String language;
}

/// A text of the resource language, parsed once.
///
/// [renderText] is the entry point for a text read from the resources:
///
/// ```dart
/// TomTextTemplate.renderText(
///   r'Dear @{salutation.${gender}, salutation.other} ${lastName}',
///   key: 'mail.greeting',
///   params: {'gender': 'female', 'lastName': 'Kyaw'},
/// );
/// ```
///
/// A parsed template is kept by its text, so a text rendered again is not
/// parsed again, whatever key, language or context it is rendered for.
class TomTextTemplate {
  TomTextTemplate._(this.source, this._nodes);

  /// The text as written.
  final String source;

  final List<_Node> _nodes;

  static final Map<String, TomTextTemplate> _cache = {};
  static const int _cacheLimit = 4096;

  static final RegExp _marker = RegExp(r'[$#@%=!]\{');

  /// The evaluator of `!{ … }` markers, or null when the application has
  /// none.
  static TomTextScriptEvaluator? scriptEvaluator;

  /// Whether [source] holds anything the engine reads: a marker, or a
  /// doubled prefix. A text without one is rendered as it is.
  static bool hasMarkers(String source) => _marker.hasMatch(source);

  /// Parses [source], or answers the template kept from the last time.
  ///
  /// Throws a [TomTextTemplateException] for a text that is not well formed.
  factory TomTextTemplate.parse(String source) {
    final kept = _cache[source];
    if (kept != null) return kept;
    final parsed = TomTextTemplate._(source, _Parser(source).parse());
    if (_cache.length >= _cacheLimit) _cache.clear();
    return _cache[source] = parsed;
  }

  /// Forgets every parsed template.
  @visibleForTesting
  static void clearCache() => _cache.clear();

  /// Whether the text has no marker at all.
  bool get isPlain => _nodes.every((node) => node is _Text);

  /// The parameters the text reads (`${name}`, `${order.total}` as `order`),
  /// loop variables left out.
  Set<String> get parameterNames => _collect((c) => c.parameters);

  /// The context values the text reads (`#{name}`).
  Set<String> get contextNames => _collect((c) => c.contextValues);

  /// The functions the text calls, as filters or directly.
  Set<String> get functionNames => _collect((c) => c.functions);

  /// The named hierarchies the text imports from (`@{key@tom_default}`):
  /// what a resolved resource tree loads so these imports can be answered.
  Set<String> get hierarchyNames => _collect((c) => c.hierarchies);

  /// Whether the text holds a `!{ … }` script, which only an installed
  /// [scriptEvaluator] can render: what a resource check asks before it
  /// ships the text to an application without one.
  bool get usesScripts {
    final names = _Names();
    for (final node in _nodes) {
      node.collect(names, const {});
    }
    return names.scripts > 0;
  }

  Set<String> _collect(Set<String> Function(_Names) pick) {
    final names = _Names();
    for (final node in _nodes) {
      node.collect(names, const {});
    }
    return pick(names);
  }

  /// Renders the text.
  ///
  /// - [key] is the resource key the text was read from. Relative imports
  ///   (`@{.sibling}`) start from it, and errors name it.
  /// - [params] are the parameters the code passes.
  /// - [lookup] finds the texts imports name; by default the application's
  ///   [TomTextResourceProvider], when one is installed. [hierarchyLookup]
  ///   finds those of a named hierarchy (`@{key@tom_default}`), by default
  ///   the application's provider's when [lookup] is not given; without
  ///   one such an import is an error (`hierarchy_unavailable`).
  /// - [context] is the resource context, by default
  ///   [TomResourceContext.current]; [language] overrides its language and
  ///   [country] its country. A [language] other than the context's drops
  ///   the context's country, unless [country] names one: the numbers and
  ///   dates of a text in Japanese are not formatted for Switzerland because
  ///   the application runs there.
  /// - [valueToText] decides how a value is shown, by default its
  ///   `toString()`.
  String render({
    String? key,
    Map<String, Object?>? params,
    TomTextLookup? lookup,
    TomTextHierarchyLookup? hierarchyLookup,
    TomResourceContext? context,
    String? language,
    String? country,
    String Function(Object? value)? valueToText,
  }) {
    final resourceContext = context ?? TomResourceContext.current;
    final sameLanguage =
        language == null || language == resourceContext.language;
    final run = _Run(
      lookup: lookup ?? _applicationLookup(),
      hierarchyLookup:
          hierarchyLookup ?? (lookup == null ? _applicationHierarchy() : null),
      context: resourceContext.values,
      language: language ?? resourceContext.language,
      country: country ?? (sameLanguage ? resourceContext.country : null),
      valueToText: valueToText,
    );
    try {
      return run.renderRoot(this, key, params ?? const {});
    } on TomTextTemplateException catch (e) {
      throw e._at(key);
    }
  }

  /// Renders [source]: parses it (once) and renders it as [render] does.
  /// A text without a marker is answered as it is.
  static String renderText(
    String source, {
    String? key,
    Map<String, Object?>? params,
    TomTextLookup? lookup,
    TomTextHierarchyLookup? hierarchyLookup,
    TomResourceContext? context,
    String? language,
    String? country,
    String Function(Object? value)? valueToText,
  }) {
    if (!hasMarkers(source)) return source;
    final TomTextTemplate template;
    try {
      template = TomTextTemplate.parse(source);
    } on TomTextTemplateException catch (e) {
      throw e._at(key);
    }
    return template.render(
      key: key,
      params: params,
      lookup: lookup,
      hierarchyLookup: hierarchyLookup,
      context: context,
      language: language,
      country: country,
      valueToText: valueToText,
    );
  }

  static TomTextHierarchyLookup? _applicationHierarchy() =>
      TomTextResourceProvider.isAppResourceProviderInstalled
      ? TomTextResourceProvider.getAppResources().getHierarchyTextOrNull
      : null;

  static TomTextLookup? _applicationLookup() =>
      TomTextResourceProvider.isAppResourceProviderInstalled
      ? TomTextResourceProvider.getAppResources().getTextOrNull
      : null;

  @override
  String toString() => 'TomTextTemplate($source)';
}

// =============================================================================
// The syntax tree
// =============================================================================

/// A value that is not there: a parameter the code did not pass, or null.
const Object _missing = _Missing();

class _Missing {
  const _Missing();
}

/// The names a template uses, for [TomTextTemplate.parameterNames] and its
/// siblings.
class _Names {
  final Set<String> parameters = {};
  final Set<String> contextValues = {};
  final Set<String> functions = {};
  final Set<String> hierarchies = {};
  int scripts = 0;
}

sealed class _Node {
  const _Node();

  /// Adds the names this node uses; [locals] are the loop variables in scope.
  void collect(_Names names, Set<String> locals);
}

class _Text extends _Node {
  const _Text(this.text);
  final String text;

  @override
  void collect(_Names names, Set<String> locals) {}
}

/// A function call: `name(args)`, or one filter of a chain.
class _Call {
  const _Call(this.name, this.args, this.position);
  final String name;
  final List<_Operand> args;
  final int position;

  void collect(_Names names, Set<String> locals) {
    names.functions.add(name);
    for (final arg in args) {
      arg.collect(names, locals);
    }
  }
}

/// Something with a value: a literal, a `${}` / `#{}` marker, an import, a
/// call.
sealed class _Operand {
  const _Operand();
  void collect(_Names names, Set<String> locals);
}

class _Literal extends _Operand {
  const _Literal(this.value);
  final Object? value;

  @override
  void collect(_Names names, Set<String> locals) {}
}

class _CallOperand extends _Operand {
  const _CallOperand(this.call);
  final _Call call;

  @override
  void collect(_Names names, Set<String> locals) => call.collect(names, locals);
}

/// `${path|filters}`, `#{path|filters}` or `${name(args)|filters}`.
class _Value extends _Operand implements _Node {
  const _Value({
    required this.source,
    required this.position,
    required this.fromContext,
    required this.path,
    required this.call,
    required this.filters,
  });

  final String source;
  final int position;
  final bool fromContext;

  /// The path read (`order.total`), or empty when the head is a [call].
  final List<String> path;
  final _Call? call;
  final List<_Call> filters;

  @override
  void collect(_Names names, Set<String> locals) {
    if (call != null) {
      call!.collect(names, locals);
    } else if (fromContext) {
      names.contextValues.add(path.first);
    } else if (!locals.contains(path.first)) {
      names.parameters.add(path.first);
    }
    for (final filter in filters) {
      filter.collect(names, locals);
    }
  }
}

/// One alternative of an import: the key, built from text and markers.
class _KeySpec {
  const _KeySpec(this.parts, this.stem);
  final List<_Node> parts;
  final String? stem;
}

/// `@{key, other.key}`.
class _Import extends _Operand implements _Node {
  const _Import(this.source, this.position, this.alternatives);
  final String source;
  final int position;
  final List<_KeySpec> alternatives;

  @override
  void collect(_Names names, Set<String> locals) {
    for (final alternative in alternatives) {
      if (alternative.stem != null) names.hierarchies.add(alternative.stem!);
      for (final part in alternative.parts) {
        part.collect(names, locals);
      }
    }
  }
}

class _If extends _Node {
  const _If(this.branches, this.otherwise);
  final List<(_Expr, List<_Node>)> branches;
  final List<_Node>? otherwise;

  @override
  void collect(_Names names, Set<String> locals) {
    for (final (condition, body) in branches) {
      condition.collect(names, locals);
      for (final node in body) {
        node.collect(names, locals);
      }
    }
    for (final node in otherwise ?? const <_Node>[]) {
      node.collect(names, locals);
    }
  }
}

class _For extends _Node {
  const _For(this.variable, this.list, this.body, this.position);
  final String variable;
  final _Operand list;
  final List<_Node> body;
  final int position;

  /// The names a loop adds beside its variable.
  static const List<String> extras = ['Index', 'First', 'Last'];

  @override
  void collect(_Names names, Set<String> locals) {
    list.collect(names, locals);
    final inner = {...locals, variable, for (final e in extras) '$variable$e'};
    for (final node in body) {
      node.collect(names, inner);
    }
  }
}

class _Script extends _Node {
  const _Script(this.script, this.position);
  final String script;
  final int position;

  @override
  void collect(_Names names, Set<String> locals) => names.scripts++;
}

sealed class _Expr {
  const _Expr();
  void collect(_Names names, Set<String> locals);
}

class _Truth extends _Expr {
  const _Truth(this.operand);
  final _Operand operand;

  @override
  void collect(_Names names, Set<String> locals) =>
      operand.collect(names, locals);
}

class _Not extends _Expr {
  const _Not(this.inner);
  final _Expr inner;

  @override
  void collect(_Names names, Set<String> locals) =>
      inner.collect(names, locals);
}

class _Compare extends _Expr {
  const _Compare(this.left, this.right, {required this.equal});
  final _Operand left;
  final _Operand right;
  final bool equal;

  @override
  void collect(_Names names, Set<String> locals) {
    left.collect(names, locals);
    right.collect(names, locals);
  }
}

class _Junction extends _Expr {
  const _Junction(this.terms, {required this.all});
  final List<_Expr> terms;
  final bool all;

  @override
  void collect(_Names names, Set<String> locals) {
    for (final term in terms) {
      term.collect(names, locals);
    }
  }
}

// =============================================================================
// The parser
// =============================================================================

/// An open `%{if}` or `%{for}` while its body is read.
class _Block {
  _Block.root() : kind = '', position = 0, variable = null, list = null;
  _Block.condition(_Expr first, this.position)
    : kind = 'if',
      variable = null,
      list = null {
    branches.add((first, nodes));
  }
  _Block.loop(this.variable, this.list, this.position) : kind = 'for';

  final String kind;
  final int position;
  final String? variable;
  final _Operand? list;
  final List<(_Expr, List<_Node>)> branches = [];
  List<_Node> nodes = [];
  List<_Node>? otherwise;
}

class _Parser {
  _Parser(this.s);

  final String s;

  static const String _prefixes = r'$#@%=!';
  static final RegExp _identifier = RegExp(r'[A-Za-z_][A-Za-z0-9_]*');
  static final RegExp _segment = RegExp(r'[A-Za-z0-9_]+');
  static final RegExp _number = RegExp(r'-?[0-9]+(\.[0-9]+)?');
  static final RegExp _for = RegExp(r'^for\s+([A-Za-z_][A-Za-z0-9_]*)\s+in\s+');

  Never _fail(String kind, String detail, int position) =>
      throw TomTextTemplateException(
        kind,
        detail,
        position: position,
        source: s,
      );

  bool _isMarkerAt(int i, int end) =>
      i + 1 < end && _prefixes.contains(s[i]) && s[i + 1] == '{';

  /// The index of the `}` that closes the marker whose body starts at
  /// [from]. Quoted strings and nested braces are skipped.
  int _closing(int from, int markerStart) {
    var depth = 0;
    for (var j = from; j < s.length; j++) {
      final c = s[j];
      if (c == "'" || c == '"') {
        j = _endOfQuote(j, markerStart);
      } else if (c == '{') {
        depth++;
      } else if (c == '}') {
        if (depth == 0) return j;
        depth--;
      }
    }
    _fail(
      'malformed_marker',
      'the marker ${s.substring(markerStart, from)} is not closed',
      markerStart,
    );
  }

  /// The index of the quote that closes the string opened at [open].
  int _endOfQuote(int open, int markerStart) {
    final quote = s[open];
    for (var j = open + 1; j < s.length; j++) {
      if (s[j] == r'\') {
        j++;
      } else if (s[j] == quote) {
        return j;
      }
    }
    _fail(
      'malformed_marker',
      'a quoted text opened at offset $open is not closed',
      markerStart,
    );
  }

  List<_Node> parse() {
    final stack = <_Block>[_Block.root()];
    final text = StringBuffer();
    void flush() {
      if (text.isEmpty) return;
      stack.last.nodes.add(_Text(text.toString()));
      text.clear();
    }

    var i = 0;
    while (i < s.length) {
      final c = s[i];
      if (_prefixes.contains(c)) {
        // A doubled prefix is the literal: `$${` gives `${`.
        if (i + 2 < s.length && s[i + 1] == c && s[i + 2] == '{') {
          text
            ..write(c)
            ..write('{');
          i += 3;
          continue;
        }
        if (_isMarkerAt(i, s.length)) {
          final end = _closing(i + 2, i);
          flush();
          switch (c) {
            case r'$' || '#':
              stack.last.nodes.add(_value(i, end));
            case '@':
              stack.last.nodes.add(_import(i, end));
            case '!':
              stack.last.nodes.add(_Script(s.substring(i + 2, end).trim(), i));
            case '=':
              _fail(
                'expression_reserved',
                'the marker ={ } is reserved for the expression language and '
                    'cannot be used yet (write =={ for a literal ={)',
                i,
              );
            default:
              _directive(i, end, stack);
          }
          i = end + 1;
          continue;
        }
      }
      text.write(c);
      i++;
    }
    flush();
    if (stack.length > 1) {
      final open = stack.last;
      _fail(
        'unbalanced_block',
        '%{${open.kind}} is not closed by %{end${open.kind}}',
        open.position,
      );
    }
    return stack.single.nodes;
  }

  void _directive(int start, int end, List<_Block> stack) {
    final raw = s.substring(start + 2, end);
    final body = raw.trim();
    final bodyStart = start + 2 + raw.length - raw.trimLeft().length;
    final word = RegExp(r'^[A-Za-z]+').stringMatch(body) ?? '';
    final top = stack.last;
    void need(String kind) {
      if (top.kind != kind) {
        _fail('unbalanced_block', '%{$word} without an open %{$kind}', start);
      }
    }

    switch (word) {
      case 'if':
        final condition = _expression(bodyStart + 2, end);
        stack.add(_Block.condition(condition, start));
      case 'elseif':
        need('if');
        if (top.otherwise != null) {
          _fail('unbalanced_block', '%{elseif} after %{else}', start);
        }
        top.nodes = [];
        top.branches.add((_expression(bodyStart + 6, end), top.nodes));
      case 'else':
        need('if');
        if (body != 'else' || top.otherwise != null) {
          _fail('unbalanced_block', 'a second or malformed %{else}', start);
        }
        top.nodes = top.otherwise = [];
      case 'endif':
        need('if');
        stack.removeLast();
        stack.last.nodes.add(_If(top.branches, top.otherwise));
      case 'for':
        final head = _for.firstMatch(body);
        if (head == null) {
          _fail(
            'malformed_marker',
            r'a repetition is written %{for item in ${list}}',
            start,
          );
        }
        final cursor = _Cursor(bodyStart + head.end, end);
        final list = _operand(cursor, start);
        _expectEnd(cursor, start);
        stack.add(_Block.loop(head.group(1), list, start));
      case 'endfor':
        need('for');
        stack.removeLast();
        stack.last.nodes.add(
          _For(top.variable!, top.list!, top.nodes, top.position),
        );
      default:
        _fail(
          'unknown_directive',
          'unknown directive %{$word}; there are if, elseif, else, endif, '
              'for and endfor',
          start,
        );
    }
  }

  // --- ${ } and #{ } -----------------------------------------------------

  _Value _value(int start, int end) {
    final cursor = _Cursor(start + 2, end);
    _skipSpace(cursor);
    final nameStart = cursor.pos;
    final name = _identifier.matchAsPrefix(s, cursor.pos)?.group(0);
    if (name == null || nameStart + name.length > end) {
      _fail(
        'malformed_marker',
        'a name is expected after ${s.substring(start, start + 2)}',
        start,
      );
    }
    cursor.pos += name.length;
    _skipSpace(cursor);
    _Call? call;
    final path = <String>[];
    if (cursor.pos < end && s[cursor.pos] == '(') {
      call = _Call(name, _arguments(cursor, start), nameStart);
    } else {
      path.add(name);
      while (cursor.pos < end && s[cursor.pos] == '.') {
        cursor.pos++;
        final segment = _segment.matchAsPrefix(s, cursor.pos)?.group(0);
        if (segment == null || cursor.pos + segment.length > end) {
          _fail('malformed_marker', 'a name is expected after "."', start);
        }
        path.add(segment);
        cursor.pos += segment.length;
      }
    }
    final filters = <_Call>[];
    _skipSpace(cursor);
    while (cursor.pos < end && s[cursor.pos] == '|') {
      cursor.pos++;
      _skipSpace(cursor);
      final filterStart = cursor.pos;
      final filter = _identifier.matchAsPrefix(s, cursor.pos)?.group(0);
      if (filter == null || cursor.pos + filter.length > end) {
        _fail(
          'malformed_marker',
          'a function name is expected after "|"',
          start,
        );
      }
      cursor.pos += filter.length;
      final args = <_Operand>[];
      _skipSpace(cursor);
      while (cursor.pos < end && s[cursor.pos] == ':') {
        cursor.pos++;
        args.add(_filterArgument(cursor, start));
        _skipSpace(cursor);
      }
      filters.add(_Call(filter, args, filterStart));
    }
    _expectEnd(cursor, start);
    return _Value(
      source: s.substring(start, end + 1),
      position: start,
      fromContext: s[start] == '#',
      path: path,
      call: call,
      filters: filters,
    );
  }

  void _skipSpace(_Cursor cursor) {
    while (cursor.pos < cursor.end && s[cursor.pos].trim().isEmpty) {
      cursor.pos++;
    }
  }

  void _expectEnd(_Cursor cursor, int markerStart) {
    _skipSpace(cursor);
    if (cursor.pos < cursor.end) {
      _fail(
        'malformed_marker',
        'unexpected "${s.substring(cursor.pos, cursor.end)}"',
        markerStart,
      );
    }
  }

  /// `(a, b)` with the cursor on the opening parenthesis.
  List<_Operand> _arguments(_Cursor cursor, int markerStart) {
    cursor.pos++;
    final args = <_Operand>[];
    _skipSpace(cursor);
    if (cursor.pos < cursor.end && s[cursor.pos] == ')') {
      cursor.pos++;
      return args;
    }
    while (true) {
      args.add(_operand(cursor, markerStart));
      _skipSpace(cursor);
      if (cursor.pos < cursor.end && s[cursor.pos] == ',') {
        cursor.pos++;
        continue;
      }
      if (cursor.pos < cursor.end && s[cursor.pos] == ')') {
        cursor.pos++;
        return args;
      }
      _fail('malformed_marker', 'a "," or ")" is expected', markerStart);
    }
  }

  /// An argument after a filter's `:`. Quoted texts and markers are read as
  /// operands; anything else is taken as written, up to the next `:` or `|`.
  _Operand _filterArgument(_Cursor cursor, int markerStart) {
    _skipSpace(cursor);
    if (cursor.pos < cursor.end) {
      final c = s[cursor.pos];
      if (c == "'" || c == '"' || _isMarkerAt(cursor.pos, cursor.end)) {
        return _operand(cursor, markerStart);
      }
    }
    final from = cursor.pos;
    while (cursor.pos < cursor.end &&
        s[cursor.pos] != ':' &&
        s[cursor.pos] != '|') {
      cursor.pos++;
    }
    return _Literal(s.substring(from, cursor.pos).trim());
  }

  /// A quoted text, a number, `true` / `false` / `null`, a marker or a call.
  _Operand _operand(_Cursor cursor, int markerStart) {
    _skipSpace(cursor);
    if (cursor.pos >= cursor.end) {
      _fail('malformed_marker', 'a value is expected', markerStart);
    }
    final c = s[cursor.pos];
    if (c == "'" || c == '"') {
      final close = _endOfQuote(cursor.pos, markerStart);
      final raw = s.substring(cursor.pos + 1, close);
      cursor.pos = close + 1;
      return _Literal(
        raw.replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1)!),
      );
    }
    if (_isMarkerAt(cursor.pos, cursor.end)) {
      final start = cursor.pos;
      final close = _closing(start + 2, start);
      cursor.pos = close + 1;
      return switch (c) {
        r'$' || '#' => _value(start, close),
        '@' => _import(start, close),
        _ => _fail(
          'malformed_marker',
          'only \${ }, #{ } and @{ } can be used as a value',
          start,
        ),
      };
    }
    final number = _number.matchAsPrefix(s, cursor.pos)?.group(0);
    if (number != null && cursor.pos + number.length <= cursor.end) {
      cursor.pos += number.length;
      return _Literal(num.parse(number));
    }
    final nameStart = cursor.pos;
    final name = _identifier.matchAsPrefix(s, cursor.pos)?.group(0);
    if (name != null && cursor.pos + name.length <= cursor.end) {
      cursor.pos += name.length;
      _skipSpace(cursor);
      if (cursor.pos < cursor.end && s[cursor.pos] == '(') {
        return _CallOperand(
          _Call(name, _arguments(cursor, markerStart), nameStart),
        );
      }
      switch (name) {
        case 'true':
          return const _Literal(true);
        case 'false':
          return const _Literal(false);
        case 'null':
          return const _Literal(null);
      }
      _fail(
        'malformed_marker',
        'unexpected name "$name": a parameter is written \${$name}, a text '
            "'$name'",
        markerStart,
      );
    }
    _fail(
      'malformed_marker',
      'unexpected "${s.substring(cursor.pos, cursor.end)}"',
      markerStart,
    );
  }

  // --- @{ } --------------------------------------------------------------

  _Import _import(int start, int end) {
    final alternatives = <_KeySpec>[];
    var from = start + 2;
    var depth = 0;
    for (var j = from; j <= end; j++) {
      final atEnd = j == end;
      if (!atEnd) {
        final c = s[j];
        if (c == '{') depth++;
        if (c == '}') depth--;
        if (c != ',' || depth > 0) continue;
      }
      alternatives.add(_keySpec(from, j, start));
      from = j + 1;
    }
    return _Import(s.substring(start, end + 1), start, alternatives);
  }

  _KeySpec _keySpec(int from, int to, int markerStart) {
    final parts = <_Node>[];
    final text = StringBuffer();
    String? stem;
    var i = from;
    while (i < to) {
      if (_isMarkerAt(i, to) && (s[i] == r'$' || s[i] == '#')) {
        if (text.isNotEmpty) parts.add(_Text(text.toString()));
        text.clear();
        final close = _closing(i + 2, i);
        parts.add(_value(i, close));
        i = close + 1;
        continue;
      }
      if (s[i] == '@') {
        // `key@stem`: the rest names a hierarchy.
        stem = s.substring(i + 1, to).trim();
        break;
      }
      text.write(s[i]);
      i++;
    }
    if (text.isNotEmpty) parts.add(_Text(text.toString()));
    final empty =
        parts.isEmpty ||
        (parts.length == 1 &&
            parts.single is _Text &&
            (parts.single as _Text).text.trim().isEmpty);
    if (empty || (stem != null && stem.isEmpty)) {
      _fail(
        'malformed_marker',
        'an import names a key: @{key}, @{.sibling} or @{key@hierarchy}',
        markerStart,
      );
    }
    return _KeySpec(parts, stem);
  }

  // --- conditions --------------------------------------------------------

  _Expr _expression(int from, int end) {
    final cursor = _Cursor(from, end);
    final expression = _or(cursor, from);
    _expectEnd(cursor, from);
    return expression;
  }

  bool _take(_Cursor cursor, String token) {
    _skipSpace(cursor);
    if (s.startsWith(token, cursor.pos) &&
        cursor.pos + token.length <= cursor.end) {
      cursor.pos += token.length;
      return true;
    }
    return false;
  }

  _Expr _or(_Cursor cursor, int start) {
    final terms = [_and(cursor, start)];
    while (_take(cursor, '||')) {
      terms.add(_and(cursor, start));
    }
    return terms.length == 1 ? terms.single : _Junction(terms, all: false);
  }

  _Expr _and(_Cursor cursor, int start) {
    final terms = [_unary(cursor, start)];
    while (_take(cursor, '&&')) {
      terms.add(_unary(cursor, start));
    }
    return terms.length == 1 ? terms.single : _Junction(terms, all: true);
  }

  _Expr _unary(_Cursor cursor, int start) {
    _skipSpace(cursor);
    // `!${x}` negates; `!=` belongs to a comparison and never starts a term.
    if (cursor.pos < cursor.end &&
        s[cursor.pos] == '!' &&
        !_isMarkerAt(cursor.pos, cursor.end)) {
      cursor.pos++;
      return _Not(_unary(cursor, start));
    }
    if (_take(cursor, '(')) {
      final inner = _or(cursor, start);
      if (!_take(cursor, ')')) {
        _fail('malformed_marker', 'a ")" is expected', start);
      }
      return inner;
    }
    final left = _operand(cursor, start);
    if (_take(cursor, '==')) {
      return _Compare(left, _operand(cursor, start), equal: true);
    }
    if (_take(cursor, '!=')) {
      return _Compare(left, _operand(cursor, start), equal: false);
    }
    return _Truth(left);
  }
}

class _Cursor {
  _Cursor(this.pos, this.end);
  int pos;
  final int end;
}

// =============================================================================
// The renderer
// =============================================================================

/// What one text is rendered with: its key and the parameters in scope.
class _Scope {
  const _Scope(this.key, this.params, [this.stem]);
  final String? key;
  final Map<String, Object?> params;

  /// The named hierarchy the text came from (`@{key@tom_default}`), whose
  /// texts its own imports are looked up in; null for the main one.
  final String? stem;
}

class _Run {
  _Run({
    required this.lookup,
    required this.hierarchyLookup,
    required this.context,
    required this.language,
    required this.country,
    required this.valueToText,
  });

  final TomTextLookup? lookup;
  final TomTextHierarchyLookup? hierarchyLookup;
  final Map<String, Object?> context;
  final String language;
  final String? country;
  final String Function(Object? value)? valueToText;

  /// The keys of the texts being rendered, outermost first.
  final List<String> _chain = [];

  String toText(Object? value) {
    if (value == null || identical(value, _missing)) return '';
    return valueToText == null ? '$value' : valueToText!(value);
  }

  Never _fail(
    String kind,
    String detail,
    _Scope scope,
    int? position, {
    Object? cause,
  }) => throw TomTextTemplateException(
    kind,
    detail,
    textKey: scope.key,
    position: position,
    cause: cause,
  );

  String renderRoot(
    TomTextTemplate template,
    String? key,
    Map<String, Object?> params,
  ) {
    if (key != null) _chain.add(key);
    try {
      return _nodes(template._nodes, _Scope(key, params));
    } finally {
      if (key != null) _chain.removeLast();
    }
  }

  /// The text at [key] rendered with [params], or null when there is none.
  String? renderKey(
    String key,
    Map<String, Object?> params,
    _Scope from, {
    String? stem,
  }) {
    final String? source;
    if (stem == null) {
      source = lookup?.call(key);
    } else {
      final find = hierarchyLookup;
      if (find == null) {
        _fail(
          'hierarchy_unavailable',
          'the text "$key" is read from the hierarchy "$stem", and the text '
              'is rendered without named hierarchies',
          from,
          null,
        );
      }
      source = find(key, stem);
    }
    if (source == null) return null;
    if (!TomTextTemplate.hasMarkers(source)) return source;
    final link = stem == null ? key : '$key@$stem';
    if (_chain.contains(link)) {
      _fail(
        'import_cycle',
        'the text imports itself: ${[..._chain, link].join(' -> ')}',
        from,
        null,
      );
    }
    final TomTextTemplate template;
    try {
      template = TomTextTemplate.parse(source);
    } on TomTextTemplateException catch (e) {
      throw e._at(key);
    }
    _chain.add(link);
    try {
      return _nodes(template._nodes, _Scope(key, params, stem));
    } on TomTextTemplateException catch (e) {
      throw e._at(key);
    } finally {
      _chain.removeLast();
    }
  }

  String _nodes(List<_Node> nodes, _Scope scope) {
    if (nodes.length == 1) return _node(nodes.single, scope);
    final out = StringBuffer();
    for (final node in nodes) {
      out.write(_node(node, scope));
    }
    return out.toString();
  }

  String _node(_Node node, _Scope scope) {
    switch (node) {
      case _Text():
        return node.text;
      case _Value():
        final value = _valueOf(node, scope);
        // A parameter nobody passed stays as written, so it is seen.
        return identical(value, _missing) ? node.source : toText(value);
      case _Import():
        final (text, firstKey) = _importOf(node, scope);
        return text ?? firstKey ?? node.source;
      case _If():
        for (final (condition, body) in node.branches) {
          if (_test(condition, scope)) return _nodes(body, scope);
        }
        return node.otherwise == null ? '' : _nodes(node.otherwise!, scope);
      case _For():
        return _repeat(node, scope);
      case _Script():
        final evaluator = TomTextTemplate.scriptEvaluator;
        if (evaluator == null) {
          _fail(
            'script_evaluator_missing',
            'the text holds a script (!{ }), and the application has '
                'installed no TomTextTemplate.scriptEvaluator',
            scope,
            node.position,
          );
        }
        return toText(
          evaluator.evaluate(
            node.script,
            TomTextScriptScope(
              key: scope.key,
              params: scope.params,
              context: context,
              language: language,
            ),
          ),
        );
    }
  }

  String _repeat(_For node, _Scope scope) {
    final list = _operand(node.list, scope);
    if (list == null) return '';
    if (list is! Iterable) {
      _fail(
        'not_a_list',
        '%{for ${node.variable} in …} needs a list, got a ${list.runtimeType}',
        scope,
        node.position,
      );
    }
    final items = list.toList();
    final out = StringBuffer();
    for (var i = 0; i < items.length; i++) {
      out.write(
        _nodes(
          node.body,
          _Scope(scope.key, {
            ...scope.params,
            node.variable: items[i],
            '${node.variable}Index': i,
            '${node.variable}First': i == 0,
            '${node.variable}Last': i == items.length - 1,
          }),
        ),
      );
    }
    return out.toString();
  }

  // --- values ------------------------------------------------------------

  /// The value of an operand; a missing value is null.
  Object? _operand(_Operand operand, _Scope scope) {
    switch (operand) {
      case _Literal():
        return operand.value;
      case _CallOperand():
        return _invoke(operand.call, const [], scope);
      case _Value():
        final value = _valueOf(operand, scope);
        return identical(value, _missing) ? null : value;
      case _Import():
        return _importOf(operand, scope).$1;
    }
  }

  /// The value of a `${}` / `#{}` marker, or [_missing].
  Object? _valueOf(_Value node, _Scope scope) {
    Object? value;
    if (node.call != null) {
      value = _invoke(node.call!, const [], scope);
    } else {
      final root = node.fromContext ? context : scope.params;
      final first = node.path.first;
      value = root[first];
      if (value == null) {
        // `${now}`: a function without arguments reads like a parameter.
        if (!node.fromContext &&
            node.path.length == 1 &&
            !root.containsKey(first) &&
            TomTextFunctions.isRegistered(first)) {
          value = _invoke(
            _Call(first, const [], node.position),
            const [],
            scope,
          );
        } else {
          value = _missing;
        }
      }
      for (
        var i = 1;
        i < node.path.length && !identical(value, _missing);
        i++
      ) {
        value = _member(value, node.path[i], node, scope) ?? _missing;
      }
    }
    for (final filter in node.filters) {
      if (identical(value, _missing)) {
        if (!TomTextFunctions.isRegistered(filter.name)) {
          _unknownFunction(filter, scope);
        }
        if (!TomTextFunctions.handlesMissing(filter.name)) continue;
        value = null;
      }
      value = _invoke(filter, [value], scope);
    }
    return value;
  }

  Object? _member(Object? target, String name, _Value node, _Scope scope) {
    if (target is Map) return target[name];
    if (target is List) {
      final index = int.tryParse(name);
      return index != null && index >= 0 && index < target.length
          ? target[index]
          : null;
    }
    try {
      if (target != null && tomReflector.canReflect(target)) {
        return tomReflector.reflect(target).invokeGetter(name);
      }
    } on Object catch (e) {
      _fail(
        'unreadable_member',
        'cannot read "$name" of a ${target.runtimeType} in ${node.source}',
        scope,
        node.position,
        cause: e,
      );
    }
    _fail(
      'unreadable_member',
      'cannot read "$name" of a ${target.runtimeType} in ${node.source}: it '
          'is no map, no list and not reflected',
      scope,
      node.position,
    );
  }

  Never _unknownFunction(_Call call, _Scope scope) => _fail(
    'unknown_function',
    'unknown function "${call.name}"; registered: '
        '${TomTextFunctions.names.join(', ')}',
    scope,
    call.position,
  );

  Object? _invoke(_Call call, List<Object?> leading, _Scope scope) {
    final function = TomTextFunctions.lookup(call.name);
    if (function == null) _unknownFunction(call, scope);
    final args = [
      ...leading,
      for (final arg in call.args) _operand(arg, scope),
    ];
    try {
      return function(
        args,
        TomTextFunctionContext(
          key: scope.key,
          params: scope.params,
          context: context,
          language: language,
          country: country,
          toText: toText,
          renderKey: (key, params) =>
              renderKey(key, params ?? scope.params, scope, stem: scope.stem),
        ),
      );
    } on TomTextTemplateException {
      rethrow;
    } on Object catch (e) {
      _fail(
        'function_failed',
        'the function "${call.name}" failed: $e',
        scope,
        call.position,
        cause: e,
      );
    }
  }

  // --- imports -----------------------------------------------------------

  /// The imported text and the first key that could be built; the text is
  /// null when no alternative exists.
  (String?, String?) _importOf(_Import node, _Scope scope) {
    String? firstKey;
    for (final alternative in node.alternatives) {
      final key = _keyOf(alternative, node, scope);
      if (key == null) continue;
      firstKey ??= key;
      final stem = alternative.stem ?? scope.stem;
      if (stem != null && hierarchyLookup == null) {
        _fail(
          'hierarchy_unavailable',
          'the import ${node.source} names the hierarchy "$stem", and the '
              'text is rendered without named hierarchies',
          scope,
          node.position,
        );
      }
      final text = renderKey(key, scope.params, scope, stem: stem);
      if (text != null) return (text, firstKey);
    }
    return (null, firstKey);
  }

  /// The key an alternative names, or null when a value it is built from is
  /// missing.
  String? _keyOf(_KeySpec spec, _Import node, _Scope scope) {
    final built = StringBuffer();
    for (final part in spec.parts) {
      if (part is _Text) {
        built.write(part.text);
        continue;
      }
      final value = _valueOf(part as _Value, scope);
      if (value == null || identical(value, _missing)) return null;
      final text = toText(value);
      if (text.isEmpty) return null;
      built.write(text);
    }
    final written = built.toString().trim();
    if (!written.startsWith('.')) return written;
    // `.x` is a sibling of the text's key, `..x` one level further up.
    final key = scope.key;
    if (key == null) {
      _fail(
        'relative_import_without_key',
        'the import ${node.source} is relative, and the text has no key to '
            'start from',
        scope,
        node.position,
      );
    }
    final dots =
        written.length - written.replaceFirst(RegExp(r'^\.+'), '').length;
    final segments = key.split('.');
    if (dots > segments.length) {
      _fail(
        'malformed_marker',
        'the import ${node.source} leaves the resources: "$key" has only '
            '${segments.length} level(s)',
        scope,
        node.position,
      );
    }
    final base = segments.take(segments.length - dots).join('.');
    final rest = written.substring(dots);
    return base.isEmpty ? rest : '$base.$rest';
  }

  // --- conditions --------------------------------------------------------

  static bool _truthy(Object? value) => switch (value) {
    null => false,
    final bool b => b,
    final String s => s.trim().isNotEmpty,
    final Iterable<Object?> i => i.isNotEmpty,
    final Map<Object?, Object?> m => m.isNotEmpty,
    _ => true,
  };

  bool _test(_Expr expression, _Scope scope) {
    switch (expression) {
      case _Truth():
        return _truthy(_operand(expression.operand, scope));
      case _Not():
        return !_test(expression.inner, scope);
      case _Compare():
        final same =
            toText(_operand(expression.left, scope)) ==
            toText(_operand(expression.right, scope));
        return same == expression.equal;
      case _Junction():
        return expression.all
            ? expression.terms.every((term) => _test(term, scope))
            : expression.terms.any((term) => _test(term, scope));
    }
  }
}
