/// The server's step-up demand and the typed error a client throws with it.
///
/// Pure values — a JSON read and an exception — so the UI packages, which
/// reach the kernel only through `tom_core_kernel_base`, can name them in a
/// step-up hand-off; `tom_core_kernel` re-exports them with the rest of this
/// package.
library;

import 'dart:convert';

import '../little_things/exception_base.dart';

/// The server's step-up demand (`authentication.step_up.required`), as a
/// client reads it from an error response: the operation needs a fresher or
/// stronger authentication. A screen answers it with a step-up — the server's
/// `beginStepUp`, then the second factor's pass 2 — and retries the
/// operation.
class TomStepUpDemand {
  /// A demand for [acr] within [maxAge].
  const TomStepUpDemand({this.acr, this.maxAge});

  /// The error key of the demand.
  static const String errorKey = 'authentication.step_up.required';

  /// The authentication context class asked for, or `null`.
  final String? acr;

  /// How recent the authentication must be, or `null`.
  final Duration? maxAge;

  /// The demand an error response carries — its framework envelope's
  /// `errorKey` and the `details` beside it — or `null` when [body] is no
  /// step-up demand.
  static TomStepUpDemand? fromResponseBody(String? body) {
    if (body == null || body.isEmpty) return null;
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return null;
    }
    if (decoded is! Map || decoded['errorKey'] != errorKey) return null;
    final details = decoded['details'];
    final acr = details is Map ? details['acr'] : null;
    final maxAge = details is Map ? details['maxAge'] : null;
    return TomStepUpDemand(
      acr: acr is String ? acr : null,
      maxAge: maxAge is int ? Duration(seconds: maxAge) : null,
    );
  }

  @override
  String toString() =>
      'TomStepUpDemand(acr: $acr, maxAge: ${maxAge?.inSeconds}s)';
}

/// Thrown by a client when the server demanded a step-up: carries the
/// [demand], so a screen can run the step-up and retry.
class TomStepUpRequiredError extends TomException {
  /// The demand.
  TomStepUpRequiredError(this.demand)
    : super(TomStepUpDemand.errorKey, 'This operation needs a step-up.');

  /// What the server asked for.
  final TomStepUpDemand demand;
}
