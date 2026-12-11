/// Reflection seed for the `observing/` tests.
///
/// `TomObserving` is held to rebuild when a field of a `TomClass` changes, and
/// a `TomClass` discovers its members through reflection: constructing one
/// without a generated mirror throws *"Reflection has not been initialized"*.
/// The generator reads this file (see `buildkit.yaml`) and emits
/// `observing_fixtures.reflection.dart`, which the tests initialise from.
///
/// The class is deliberately plain — two `TomString` fields and no form — so
/// the generated graph stays small.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

export 'observing_fixtures.reflection.dart';

/// One line of an order: a `TomClass` whose fields the tests change.
@tomReflector
class OrderItem extends TomClass {
  /// Product name.
  late final product = TomString('');

  /// Quantity as text.
  late final quantity = TomString('1');
}

/// The generator treats a seed as a runnable program and requires a `main`.
/// Nothing executes it.
void main() {}
