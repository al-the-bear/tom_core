/// `TomAuthorizationScope`: a `TomAuthorization.refresh()` — a sign-in, new
/// roles, a reloaded policy — rebuilds what reads its grades.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

/// An adapter over a session that may change: the secret is shown to a
/// signed-in principal only.
class _SessionAdapter implements TomAuthorizationAdapter {
  bool signedIn = false;
  int asked = 0;

  @override
  TomAuthState resolveAuth(String resourceKeyPath) {
    asked++;
    if (resourceKeyPath != 'secretText') return TomAuthState.full;
    return signedIn ? TomAuthState.full : TomAuthState.none;
  }
}

/// Counts its builds and the revision it read.
class _RevisionProbe extends StatelessWidget {
  const _RevisionProbe(this.seen);

  final List<int> seen;

  @override
  Widget build(BuildContext context) {
    seen.add(TomAuthorizationScope.revisionOf(context));
    return const SizedBox.shrink();
  }
}

void main() {
  late _SessionAdapter session;

  setUp(() => TomAuthorization.adapter = session = _SessionAdapter());
  tearDown(TomAuthorization.reset);

  // The tomId widget is constructed once, above the scope's build: what it
  // shows changes only because its build runs again and asks again.
  Widget app() => TomAuthorizationScope(
    child: MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            TomText(text: 'Secret', tomId: 'secretText'),
            const Text('Public'),
          ],
        ),
      ),
    ),
  );

  testWidgets('a principal change followed by refresh() shows a hidden '
      'tomId widget', (tester) async {
    await tester.pumpWidget(app());
    expect(find.text('Secret'), findsNothing);
    expect(find.text('Public'), findsOneWidget);

    session.signedIn = true;
    await tester.pump();
    expect(
      find.text('Secret'),
      findsNothing,
      reason: 'without a refresh nothing announces the change',
    );

    TomAuthorization.refresh();
    await tester.pump();
    expect(find.text('Secret'), findsOneWidget);

    session.signedIn = false;
    TomAuthorization.refresh();
    await tester.pump();
    expect(find.text('Secret'), findsNothing);
  });

  testWidgets('installing another adapter rebuilds too', (tester) async {
    await tester.pumpWidget(app());
    expect(find.text('Secret'), findsNothing);
    TomAuthorization.adapter = null; // no adapter: everything is full
    await tester.pump();
    expect(find.text('Secret'), findsOneWidget);
  });

  testWidgets('revisionOf follows the refreshes and rebuilds its readers', (
    tester,
  ) async {
    final seen = <int>[];
    await tester.pumpWidget(TomAuthorizationScope(child: _RevisionProbe(seen)));
    final start = TomAuthorization.revision;
    expect(seen.last, start);
    TomAuthorization.refresh();
    await tester.pump();
    expect(seen.last, start + 1);
  });

  testWidgets('a refresh during a build is applied after the frame', (
    tester,
  ) async {
    var refreshed = false;
    await tester.pumpWidget(
      TomAuthorizationScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              if (!refreshed) {
                refreshed = true;
                session.signedIn = true;
                TomAuthorization.refresh();
              }
              return TomText(text: 'Secret', tomId: 'secretText');
            },
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(find.text('Secret'), findsOneWidget);
  });

  testWidgets('a disposed scope stops listening', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpWidget(const SizedBox.shrink());
    session.asked = 0;
    TomAuthorization.refresh();
    await tester.pump();
    expect(session.asked, 0);
  });
}
