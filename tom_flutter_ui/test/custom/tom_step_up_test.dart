import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

// The step-up hand-off: an operation the server holds back for a step-up
// opens the sign-in page and resumes after it.

/// A fake server operation: refuses with a step-up demand until [stepUp]
/// was called (the user signed in again).
class _FakeServer {
  bool steppedUp = false;
  int calls = 0;
  Object Function() refusal = () => TomStepUpRequiredError(
    const TomStepUpDemand(acr: 'mfa', maxAge: Duration(minutes: 5)),
  );

  Future<String> deleteUser(String id) async {
    calls++;
    if (!steppedUp) throw refusal();
    return 'deleted $id';
  }
}

/// A sign-in page: "Sign in" steps up and pops true, "Cancel" pops false.
Widget _signInPage(
  BuildContext context,
  TomStepUpDemand demand,
  _FakeServer server,
) => Scaffold(
  body: Column(
    children: [
      Text('Sign in again (${demand.acr}, ${demand.maxAge?.inMinutes} min)'),
      TextButton(
        onPressed: () {
          server.steppedUp = true;
          Navigator.of(context).pop(true);
        },
        child: const Text('Sign in'),
      ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('Cancel'),
      ),
    ],
  ),
);

void main() {
  late _FakeServer server;
  late BuildContext screen;

  setUp(() => server = _FakeServer());

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: TomStepUpScope(
        signIn: TomStepUp.route((c, d) => _signInPage(c, d, server)),
        child: Builder(
          builder: (context) {
            screen = context;
            return const Scaffold(body: Text('admin'));
          },
        ),
      ),
    ),
  );

  testWidgets('STU-01: a held call resumes after the step-up', (tester) async {
    await pump(tester);
    String? result;
    TomStepUp.run(
      screen,
      () => server.deleteUser('u7'),
    ).then((r) => result = r);
    await tester.pumpAndSettle();

    // The sign-in page is open with the demand; the operation is held.
    expect(find.text('Sign in again (mfa, 5 min)'), findsOneWidget);
    expect(server.calls, 1);
    expect(result, isNull);

    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(server.calls, 2, reason: 'the same operation ran again');
    expect(result, 'deleted u7');
    expect(find.text('admin'), findsOneWidget);
  });

  testWidgets('STU-02: a cancelled step-up throws and does not run the '
      'operation again', (tester) async {
    await pump(tester);
    Object? error;
    TomStepUp.run(screen, () => server.deleteUser('u7')).catchError((Object e) {
      error = e;
      return '';
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(error, isA<TomStepUpCancelledException>());
    expect((error as TomStepUpCancelledException).demand.acr, 'mfa');
    expect(server.calls, 1);
  });

  testWidgets('STU-03: the server connection\'s error (key and body) is a '
      'demand too', (tester) async {
    server.refusal = () => TomServerConnectionException(
      TomStepUpDemand.errorKey,
      TomStepUpDemand.errorKey,
      autoLog: false,
      serverCallError: TomServerCallError(
        statusCode: 403,
        response: jsonEncode({
          'errorKey': TomStepUpDemand.errorKey,
          'details': {'acr': 'hwk', 'maxAge': 60},
        }),
      ),
    );
    await pump(tester);
    String? result;
    TomStepUp.run(
      screen,
      () => server.deleteUser('u8'),
    ).then((r) => result = r);
    await tester.pumpAndSettle();
    expect(find.text('Sign in again (hwk, 1 min)'), findsOneWidget);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(result, 'deleted u8');
  });

  testWidgets('STU-04: other errors pass through; a second demand after the '
      'step-up is rethrown', (tester) async {
    await pump(tester);
    await expectLater(
      TomStepUp.run(screen, () async => throw StateError('boom')),
      throwsA(isA<StateError>()),
    );

    // The server keeps demanding: one step-up, then the demand is rethrown.
    Object? error;
    TomStepUp.run<void>(screen, () async {
      server.calls++;
      throw TomStepUpRequiredError(const TomStepUpDemand());
    }).then<void>((_) {}, onError: (Object e) => error = e);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(error, isA<TomStepUpRequiredError>());
    expect(server.calls, 2);
  });

  test('STU-05: demandOf reads the demand or answers null', () {
    expect(TomStepUp.demandOf(StateError('x')), isNull);
    expect(
      TomStepUp.demandOf(TomException('other.key', 'x', autoLog: false)),
      isNull,
    );
    final bare = TomStepUp.demandOf(
      TomException(TomStepUpDemand.errorKey, 'x', autoLog: false),
    );
    expect(bare, isNotNull);
    expect(bare!.acr, isNull);
  });

  testWidgets('STU-06: without a sign-in the demand is rethrown', (
    tester,
  ) async {
    late BuildContext bare;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            bare = context;
            return const SizedBox();
          },
        ),
      ),
    );
    await expectLater(
      TomStepUp.run(bare, () => server.deleteUser('u1')),
      throwsA(isA<TomStepUpRequiredError>()),
    );
  });
}
