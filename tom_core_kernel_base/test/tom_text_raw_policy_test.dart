/// Raw texts (`@raw:`), the text policies, cleaning a user's text and
/// rendering any string with restrictions.
library;

import 'package:test/test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

Matcher _forbidden(String kind) => throwsA(
  isA<TomTextTemplateException>()
      .having((e) => e.kind, 'kind', 'forbidden_marker')
      .having((e) => e.detail, 'detail', contains(kind)),
);

void main() {
  tearDown(TomTextResourceProvider.clearAppResourceProvider);

  group('raw texts', () {
    test('RAW-1: a raw text is delivered without its prefix, unrendered, '
        'even when it holds markers that would not parse', () {
      const text = r'@raw:Write ${name} to insert it; @{x} and ${ stay.';
      expect(
        TomTextTemplate.renderText(text, params: {'name': 'Ada'}),
        r'Write ${name} to insert it; @{x} and ${ stay.',
      );
      final template = TomTextTemplate.parse(text);
      expect(template.isRaw, isTrue);
      expect(template.parameterNames, isEmpty);
      expect(TomTextTemplate.renderText('@raw:'), '');
      expect(
        TomTextTemplate.renderText(
          r'@raw:${x}',
          policy: TomTextPolicy.userText,
        ),
        r'${x}',
        reason: 'a raw text is never processed, so no policy applies',
      );
    });

    test('RAW-2: the readers deliver a raw resource text the same way', () {
      TomTextResourceProvider.setAppResourceProvider(
        TomTextResourceProvider.from({
          'app': {
            'formatHelp': r'@raw:Write ${name} to insert the name.',
            'intro': r'Hello ${name}. @{.formatHelp}',
            'viaT': r'${t("app.formatHelp")}',
          },
        }),
      );
      final texts = TomScope.withScope('app', TomTexts.new);
      expect(
        texts.text('formatHelp', params: {'name': 'Ada'}),
        r'Write ${name} to insert the name.',
      );
      expect(
        texts.text('intro', params: {'name': 'Ada'}),
        r'Hello Ada. Write ${name} to insert the name.',
        reason: 'an imported raw text is delivered unrendered too',
      );
      expect(texts.text('viaT'), r'Write ${name} to insert the name.');
      expect(
        TomTextResourceProvider.getAppResources().getText('app.formatHelp'),
        r'@raw:Write ${name} to insert the name.',
        reason: 'the provider answers the text as written; readers render',
      );
    });

    test('RAW-3: the resolver keeps @raw: values, and @@raw: is a text that '
        'begins with @raw:', () async {
      final tree = await TomResourceHierarchy(
        ['app'],
        source: TomMemoryResourceSource({
          'app.json': {'help': r'@raw:Use ${x}.', 'literal': r'@@raw:${x}'},
        }),
      ).load(context: TomResourceContext.of({'language': 'en'}));
      expect(tree.textAt('help'), r'@raw:Use ${x}.');
      expect(TomTextTemplate.renderText(tree.textAt('help')!), r'Use ${x}.');
      expect(
        TomTextTemplate.renderText(tree.textAt('literal')!, params: {'x': 'X'}),
        r'@raw:${x}',
      );
    });
  });

  group('rendering with a policy', () {
    test('POL-1: the userText policy renders parameters, formatting '
        'functions and conditions', () {
      expect(
        TomTextTemplate.renderRestricted(
          r'Dear ${name|upper}, %{if ${count}}${count} ${count|plural}%{else}none%{endif}; ${amount|number:"0.00"}',
          params: {'name': 'Ada', 'count': 2, 'amount': 3.5},
        ),
        'Dear ADA, 2 other; 3.50',
      );
    });

    test('POL-2: the userText policy refuses what reads beyond the given '
        'parameters', () {
      TomTextFunctions.register('appOwn', (args, context) => 'x');
      addTearDown(() => TomTextFunctions.unregister('appOwn'));
      final cases = {
        r'@{secret.key}': 'import',
        r'#{tenant}': 'context value',
        r'${order.total}': 'member path',
        r'${t("secret.key")}': 'function t',
        r'${config("db.password")}': 'function config',
        r'${x|appOwn}': 'function appOwn',
        r'!{ code }': 'script',
        r'%{for i in ${list}}${i}%{endfor}': 'repetition',
        r'%{if #{tenant}}a%{endif}': 'context value',
        r'${x|default:#{tenant}}': 'context value',
      };
      for (final MapEntry(key: text, value: kind) in cases.entries) {
        expect(
          () => TomTextTemplate.renderRestricted(text, params: {'x': 1}),
          _forbidden(kind),
          reason: text,
        );
      }
    });

    test('POL-3: the standalone policy allows context values, member paths '
        'and repetitions, and refuses what reads the resource system', () {
      expect(
        TomTextTemplate.renderRestricted(
          r'#{tenant}: %{for l in ${lines}}${l.name}%{if !${lLast}}, %{endif}%{endfor}',
          params: {
            'lines': [
              {'name': 'a'},
              {'name': 'b'},
            ],
          },
          contextValues: {'tenant': 'acme'},
          policy: TomTextPolicy.standalone,
        ),
        'acme: a, b',
      );
      for (final text in [r'@{x}', r'${t("x")}', r'${exists("x")}']) {
        expect(
          () => TomTextTemplate.renderRestricted(
            text,
            policy: TomTextPolicy.standalone,
          ),
          _forbidden(text.startsWith('@') ? 'import' : 'function'),
          reason: text,
        );
      }
    });

    test('POL-6: scripts and unregistered functions are refused by both '
        'policies', () {
      for (final policy in [TomTextPolicy.userText, TomTextPolicy.standalone]) {
        expect(
          () => TomTextTemplate.renderRestricted(r'!{ code }', policy: policy),
          _forbidden('script'),
          reason: '$policy',
        );
        expect(
          () => TomTextTemplate.renderRestricted(
            r'${x|nope}',
            params: {'x': 1},
            policy: policy,
          ),
          _forbidden('function nope'),
          reason: '$policy',
        );
      }
    });

    test(
      'POL-4: context values give the formatting functions their locale',
      () {
        final date = DateTime.utc(2026, 3, 9);
        expect(
          TomTextTemplate.renderRestricted(
            r'${d|date:long}',
            params: {'d': date},
            contextValues: {'language': 'de'},
          ),
          '9. März 2026',
        );
        expect(
          TomTextTemplate.renderRestricted(
            r'${d|date:long}',
            params: {'d': date},
            language: 'en',
          ),
          'March 9, 2026',
        );
      },
    );

    test('POL-5: findings list every forbidden marker in order', () {
      final template = TomTextTemplate.parse(
        r'${name} @{a} #{b} ${c.d} ${e|t}',
      );
      expect(template.findings(TomTextPolicy.userText).map((f) => f.kind), [
        'import',
        'context_value',
        'member_path',
        'function',
      ]);
      expect(template.findings(TomTextPolicy.standalone).map((f) => f.kind), [
        'import',
        'function',
      ]);
    });
  });

  group('cleaning a user\'s text', () {
    String shown(String text) =>
        TomTextTemplate.renderRestricted(text, params: {'name': 'Ada'});

    test('SAN-1: a forbidden marker is escaped, so it shows as typed; the '
        'allowed ones stay', () {
      final cleaned = TomTextTemplate.sanitize(r'Hi ${name}, @{secret} #{t}');
      expect(cleaned.text, r'Hi ${name}, @@{secret} ##{t}');
      expect(cleaned.changed, isTrue);
      expect(cleaned.findings.map((f) => f.kind), ['import', 'context_value']);
      expect(shown(cleaned.text), r'Hi Ada, @{secret} #{t}');
    });

    test('SAN-2: a marker holding a forbidden one is escaped whole, inner '
        'markers included', () {
      final cleaned = TomTextTemplate.sanitize(r'${x|default:${y.z}} ${name}');
      expect(shown(cleaned.text), r'${x|default:${y.z}} Ada');
    });

    test('SAN-3: a condition over a forbidden value escapes all of its '
        'block\'s markers; the bodies are checked on their own', () {
      final cleaned = TomTextTemplate.sanitize(
        r'%{if #{tenant}}A ${name}%{elseif ${x}}B%{else}C @{k}%{endif}!',
      );
      expect(
        shown(cleaned.text),
        r'%{if #{tenant}}A Ada%{elseif ${x}}B%{else}C @{k}%{endif}!',
      );
      expect(cleaned.findings.map((f) => f.kind), ['context_value', 'import']);
    });

    test('SAN-4: a repetition escapes %{for} and %{endfor}', () {
      final cleaned = TomTextTemplate.sanitize(
        r'%{for i in ${list}}[${name}]%{endfor}',
      );
      expect(shown(cleaned.text), r'%{for i in ${list}}[Ada]%{endfor}');
    });

    test('SAN-5: a text that does not parse is escaped as a whole', () {
      for (final text in [r'${unclosed', r'={1 + 1} ${name}', r'%{endif}']) {
        final cleaned = TomTextTemplate.sanitize(text);
        expect(cleaned.findings.single.kind, 'malformed', reason: text);
        expect(shown(cleaned.text), text, reason: text);
      }
    });

    test('SAN-6: a clean text, a plain text and a raw text are left as they '
        'are', () {
      for (final text in [
        r'Hi ${name|upper}',
        'plain',
        r'@raw:${x} @{y}',
        r'$${name}',
      ]) {
        final cleaned = TomTextTemplate.sanitize(text);
        expect(cleaned.text, text);
        expect(cleaned.changed, isFalse);
      }
    });

    test('SAN-7: a cleaned text always renders under the policy it was '
        'cleaned for', () {
      final inputs = [
        r'@{a}${b.c}#{d}!{e}%{for x in ${l}}${x}%{endfor}',
        r'%{if ${t("k")}}a%{else}b%{endif}',
        r'${name|config:"x"}${name|nope}',
        r'$${name} $$$${name} @@@{x}',
        r'}{${',
        r'%{if ${a}}%{for i in ${b}}x%{endfor}%{endif}',
      ];
      for (final policy in [TomTextPolicy.userText, TomTextPolicy.standalone]) {
        for (final text in inputs) {
          final cleaned = TomTextTemplate.sanitize(text, policy: policy);
          expect(
            () => TomTextTemplate.renderRestricted(
              cleaned.text,
              params: {
                'name': 'Ada',
                'l': [1],
                'b': [1],
              },
              policy: policy,
            ),
            returnsNormally,
            reason: '$policy: $text -> ${cleaned.text}',
          );
        }
      }
    });
  });

  group('escape', () {
    test('ESC-1: an escaped text renders as exactly itself', () {
      for (final text in [
        r'${x}',
        r'$${x}',
        r'$$${x}',
        r'#${x} @{y} %{if ${z}}a%{endif} !{s} ={e}',
        r'no markers',
        r'{ ${ }',
      ]) {
        expect(
          TomTextTemplate.renderText(
            TomTextTemplate.escape(text),
            params: {'x': 'X', 'z': true},
          ),
          text,
          reason: text,
        );
      }
    });
  });
}
