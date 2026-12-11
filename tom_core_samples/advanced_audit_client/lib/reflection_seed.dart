/// The reflection root of the audit application. The wire DTOs it decodes —
/// the audit-report answers and questions of the kernel's contract, and the
/// sample's login shapes — are in the reflection segments of `tom_core_kernel`
/// and `advanced_todo_contracts`; the seed generated into
/// `reflection_seed.reflection.dart` registers them, with its own data. Regenerate with
/// `buildkit :reflectiongenerator` when a reflected shape changes.
library;

// ignore: unused_import
import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';

export 'reflection_seed.reflection.dart';

/// Generator root; its body is empty by contract.
void main() {}
