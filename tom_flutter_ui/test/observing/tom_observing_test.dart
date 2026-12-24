/// `TomObserving` and `TomObsText`: Tom widgets that follow the observables
/// in their `params`, an `observe:` list and the resource context, without
/// their parent building again.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../support/observing_fixtures.dart';

/// A `TomInt` that counts the observers registered on it.
class _Watched extends TomInt {
  _Watched(super.value);

  int observers = 0;

  @override
  void addObserver(TomObserver observer) {
    observers++;
    super.addObserver(observer);
  }

  @override
  void removeObserver(TomObserver observer) {
    observers--;
    super.removeObserver(observer);
  }
}

/// Counts how often it builds: the parent that must not build again.
class _Parent extends StatelessWidget {
  const _Parent(this.builds, this.child);

  final List<int> builds;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    builds.add(1);
    return MaterialApp(home: Scaffold(body: child));
  }
}

const Map<String, Object?> _texts = {
  'greetingText': {'label': r'Hello ${name}'},
  'resultsMessage': {'one': '1 result', 'other': r'${count} results'},
  'resultsText': {'label': r'@{resultsMessage.${count|plural}}'},
  'linesText': {'label': r'%{for line in ${lines}}${line};%{endfor}'},
  'itemText': {'label': r'Item ${item.product}'},
  'countText': {'label': r'Count ${count}'},
  'dueText': {'label': r"Due ${due|time:'HH:mm'}"},
  'languageText': {'label': 'Language #{language}'},
};

void main() {
  setUpAll(initializeReflection);
  setUp(() {
    TomResourceContext.reset();
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(_texts),
    );
  });
  tearDown(() {
    TomResourceContext.reset();
    TomTextResourceProvider.clearAppResourceProvider();
  });

  Future<List<int>> pumpUnder(WidgetTester tester, Widget child) async {
    final builds = <int>[];
    await tester.pumpWidget(_Parent(builds, child));
    return builds;
  }

  group('TomObsText', () {
    testWidgets('follows a TomString without its parent building again', (
      tester,
    ) async {
      final name = TomString('Ada');
      final builds = await pumpUnder(
        tester,
        TomObsText(tomId: 'greetingText', params: {'name': name}),
      );
      expect(find.text('Hello Ada'), findsOneWidget);
      name | 'Grace';
      await tester.pump();
      expect(find.text('Hello Grace'), findsOneWidget);
      expect(builds, hasLength(1));
    });

    testWidgets('follows a TomInt in a count', (tester) async {
      final count = TomInt(1);
      await pumpUnder(
        tester,
        TomObsText(tomId: 'resultsText', params: {'count': count}),
      );
      expect(find.text('1 result'), findsOneWidget);
      count | 3;
      await tester.pump();
      expect(find.text('3 results'), findsOneWidget);
    });

    testWidgets('follows a TomList a repetition walks', (tester) async {
      final lines = TomList<TomString>()..add(TomString('a'));
      await pumpUnder(
        tester,
        TomObsText(tomId: 'linesText', params: {'lines': lines}),
      );
      expect(find.text('a;'), findsOneWidget);
      lines.add(TomString('b'));
      await tester.pump();
      expect(find.text('a;b;'), findsOneWidget);
    });

    testWidgets('follows a TomClass member a path reads', (tester) async {
      final item = OrderItem()..product.set('Tea');
      await pumpUnder(
        tester,
        TomObsText(tomId: 'itemText', params: {'item': item}),
      );
      expect(find.text('Item Tea'), findsOneWidget);
      item.product | 'Coffee';
      await tester.pump();
      expect(find.text('Item Coffee'), findsOneWidget);
    });

    testWidgets('a time-zone switch re-renders a date', (tester) async {
      final due = DateTime.utc(2026, 7, 1, 10, 5);
      await pumpUnder(
        tester,
        TomObsText(tomId: 'dueText', params: {'due': due}),
      );
      expect(find.text('Due 10:05'), findsOneWidget);
      TomResourceContext.setTimeZone('Asia/Tokyo');
      await tester.pump();
      expect(find.text('Due 19:05'), findsOneWidget);
    });

    testWidgets('a language switch re-renders', (tester) async {
      TomResourceContext.setLocale('en');
      await pumpUnder(tester, TomObsText(tomId: 'languageText'));
      expect(find.text('Language en'), findsOneWidget);
      TomResourceContext.setLocale('de');
      await tester.pump();
      expect(find.text('Language de'), findsOneWidget);
    });

    test("takes exactly TomText's constructor parameters", () {
      List<String> parametersOf(String source, String constructor) {
        final start = source.indexOf('  $constructor({');
        final end = source.indexOf('})', start);
        return [
          for (final match in RegExp(
            r'(?:this|super)\.(\w+)|(\w+),\s*$',
            multiLine: true,
          ).allMatches(source.substring(start, end)))
            match.group(1) ?? match.group(2)!,
        ];
      }

      final source = File('lib/src/widgets/labels/tom_labels.dart')
          .readAsStringSync();
      expect(
        parametersOf(source, 'TomObsText'),
        parametersOf(source, 'TomText'),
      );
      expect(parametersOf(source, 'TomText'), contains('scope'));
    });
  });

  group('TomObserving', () {
    testWidgets('follows the params of several Tom widgets it builds', (
      tester,
    ) async {
      final name = TomString('Ada');
      final count = TomInt(1);
      final builds = await pumpUnder(
        tester,
        TomObserving(
          builder: (_) => Column(
            children: [
              TomText(tomId: 'greetingText', params: {'name': name}),
              TomText(tomId: 'countText', params: {'count': count}),
            ],
          ),
        ),
      );
      name | 'Grace';
      count | 2;
      await tester.pump();
      expect(find.text('Hello Grace'), findsOneWidget);
      expect(find.text('Count 2'), findsOneWidget);
      expect(builds, hasLength(1));
    });

    testWidgets('follows what observe: names', (tester) async {
      final flag = TomBool(false);
      await pumpUnder(
        tester,
        TomObserving(
          observe: [flag],
          builder: (_) => Text(flag.get() ? 'on' : 'off'),
        ),
      );
      expect(find.text('off'), findsOneWidget);
      flag | true;
      await tester.pump();
      expect(find.text('on'), findsOneWidget);
    });

    testWidgets('builds in the scope current when it was constructed', (
      tester,
    ) async {
      final name = TomString('Ada');
      final observing = TomScope.withScope(
        'inner',
        () => TomObserving(
          builder: (_) =>
              TomText(tomId: 'greetingText', params: {'name': name}),
        ),
      );
      TomTextResourceProvider.setAppResourceProvider(
        TomTextResourceProvider.from({
          'inner': {
            'greetingText': {'label': r'Inner ${name}'},
          },
        }),
      );
      await pumpUnder(tester, observing);
      expect(find.text('Inner Ada'), findsOneWidget);
    });

    testWidgets('disposal releases every subscription', (tester) async {
      final count = _Watched(1);
      await pumpUnder(
        tester,
        TomObserving(
          builder: (_) => TomText(tomId: 'countText', params: {'count': count}),
        ),
      );
      expect(count.observers, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(count.observers, 0);
    });

    testWidgets('a changed params set moves the subscriptions, and none is '
        'left for a widget no longer built', (tester) async {
      final first = _Watched(1);
      final second = _Watched(2);
      final which = TomInt(0);
      await pumpUnder(
        tester,
        TomObserving(
          observe: [which],
          builder: (_) => switch (which.get()) {
            0 => TomText(tomId: 'countText', params: {'count': first}),
            1 => TomText(tomId: 'countText', params: {'count': second}),
            _ => const Text('nothing'),
          },
        ),
      );
      expect((first.observers, second.observers), (1, 0));
      which | 1;
      await tester.pump();
      expect(find.text('Count 2'), findsOneWidget);
      expect((first.observers, second.observers), (0, 1));
      which | 2;
      await tester.pump();
      expect((first.observers, second.observers), (0, 0));
      first | 5; // not followed any more: no rebuild, no error
      await tester.pump();
      expect(find.text('nothing'), findsOneWidget);
    });

    testWidgets('a notification during a build is applied after the frame', (
      tester,
    ) async {
      final count = TomInt(1);
      var bumped = false;
      await pumpUnder(
        tester,
        TomObserving(
          builder: (_) {
            if (!bumped) {
              bumped = true;
              count | 2; // notifies while building
            }
            return TomText(tomId: 'countText', params: {'count': count});
          },
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.pump();
      expect(find.text('Count 2'), findsOneWidget);
    });
  });

  group('TomObservedParams', () {
    test('collects observables at the top level and in plain maps and lists, '
        'not inside observables, not function values', () {
      final a = TomInt(1);
      final b = TomString('b');
      final list = TomList<TomString>()..add(TomString('inner'));
      final item = OrderItem();
      final (result, found) = TomObservedParams.collect(() {
        TomObservedParams.report({
          'a': a,
          'nested': {
            'b': b,
            'deeper': [list],
          },
          'item': item,
          'computed': () => a,
          'plain': 3,
        });
        TomObservedParams.report({'again': a});
        return 'done';
      });
      expect(result, 'done');
      expect(found.toList(), [a, b, list, item]);
    });

    test('reports outside a collection are dropped', () {
      TomObservedParams.report({'a': TomInt(1)});
      final (_, found) = TomObservedParams.collect(() => 0);
      expect(found, isEmpty);
    });

    test('a Tom widget constructed in the collection reports its params', () {
      final name = TomString('Ada');
      final (_, found) = TomObservedParams.collect(
        () => TomText(tomId: 'greetingText', params: {'name': name}),
      );
      expect(found, [name]);
    });
  });
}
