/// The step-up hand-off: an operation the server holds back for a fresher or
/// stronger sign-in opens the sign-in page, and resumes once the user signed
/// in again.
///
/// A server with server-side sessions answers an operation that needs a
/// step-up with the demand `authentication.step_up.required` (its class and
/// age; tom_core_kernel's `TomStepUpDemand`). [TomStepUp.run] runs an
/// operation, recognises that demand in what it throws ([TomStepUp.demandOf]:
/// a `TomStepUpRequiredError`, or a `TomException` with the demand's key and
/// the server's error body), hands it to a [TomStepUpSignIn] — the
/// application's sign-in page, from [TomStepUpScope] or passed in — and, when
/// the step-up succeeded, runs the same operation again. The operation is held,
/// not lost: its caller awaits one future that completes with the result of
/// the resumed call.
library;

import 'package:material_ui/material_ui.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

/// Opens the sign-in page for [demand] and answers whether the step-up
/// succeeded (`false`: the user cancelled).
typedef TomStepUpSignIn = Future<bool> Function(
  BuildContext context,
  TomStepUpDemand demand,
);

/// Thrown by [TomStepUp.run] when the user cancelled the step-up the
/// operation needed; the operation did not run.
class TomStepUpCancelledException extends TomException {
  /// The cancelled step-up of [demand].
  TomStepUpCancelledException(this.demand)
    : super(
        errorKey,
        'The operation needs a fresh sign-in, which was cancelled.',
      );

  /// The error key.
  static const String errorKey = 'authentication.step_up.cancelled';

  /// What the server asked for.
  final TomStepUpDemand demand;
}

/// Provides the application's [TomStepUpSignIn] to [TomStepUp.run] below it.
class TomStepUpScope extends InheritedWidget {
  /// The scope of [signIn] over [child].
  const TomStepUpScope({super.key, required this.signIn, required super.child});

  /// Opens the sign-in page.
  final TomStepUpSignIn signIn;

  /// The nearest scope's sign-in, or `null`.
  static TomStepUpSignIn? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TomStepUpScope>()?.signIn;

  @override
  bool updateShouldNotify(TomStepUpScope oldWidget) =>
      signIn != oldWidget.signIn;
}

/// The step-up hand-off — see the library documentation.
abstract final class TomStepUp {
  /// The step-up demand [error] carries, or `null` when it is no demand: a
  /// `TomStepUpRequiredError`'s own, or a `TomException` keyed
  /// `authentication.step_up.required` (the server connection's error),
  /// read from the server's error body — a demand without class or age when
  /// the body does not say.
  static TomStepUpDemand? demandOf(Object error) {
    if (error is TomStepUpRequiredError) return error.demand;
    if (error is TomException && error.key == TomStepUpDemand.errorKey) {
      return TomStepUpDemand.fromResponseBody(
            error.serverCallError?.response,
          ) ??
          const TomStepUpDemand();
    }
    return null;
  }

  /// Runs [operation]; when it throws a step-up demand, opens the sign-in
  /// ([signIn], else the nearest [TomStepUpScope]'s) and, once the user signed
  /// in again, runs [operation] again and completes with its result.
  ///
  /// At most [maxStepUps] step-ups are made for one call; a demand after
  /// that, or with no sign-in to open, is rethrown as it is. A cancelled
  /// sign-in throws [TomStepUpCancelledException]. Every other error is
  /// rethrown untouched.
  static Future<T> run<T>(
    BuildContext context,
    Future<T> Function() operation, {
    TomStepUpSignIn? signIn,
    int maxStepUps = 1,
  }) async {
    final open = signIn ?? TomStepUpScope.maybeOf(context);
    var stepUps = 0;
    while (true) {
      try {
        return await operation();
      } catch (error) {
        final demand = demandOf(error);
        if (demand == null || open == null || stepUps >= maxStepUps) rethrow;
        if (!context.mounted) rethrow;
        stepUps++;
        final signedIn = await open(context, demand);
        if (!signedIn) throw TomStepUpCancelledException(demand);
      }
    }
  }

  /// A [TomStepUpSignIn] that pushes [page] as a route; the page pops with
  /// `true` once the user signed in again (`false` or a back gesture: the
  /// step-up was cancelled).
  static TomStepUpSignIn route(
    Widget Function(BuildContext context, TomStepUpDemand demand) page, {
    bool fullscreenDialog = true,
  }) =>
      (context, demand) async =>
          await Navigator.of(context).push<bool>(
            MaterialPageRoute<bool>(
              fullscreenDialog: fullscreenDialog,
              builder: (routeContext) => page(routeContext, demand),
            ),
          ) ??
          false;
}
