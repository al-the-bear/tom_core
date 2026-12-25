// Reflection entry point: the single seed file the reflection generator reads
// to decide what to emit into `reflection_seed.reflection.dart` (see buildkit.yaml).
//
// What needs reflecting, and why: a `TomForm` is itself a `TomClass`, and
// `bind`/`save` enumerate a form's fields through kernel reflection — so both
// the @tomReflector domain entities the forms bind AND the @tomReflector forms
// themselves must be in the reflected graph. This app binds the shared
// advanced_todo_domain entities ([TodoItem] and friends) plus the client-local
// [LoginCredentials], so the seed imports all the sources.
//
// Why one seed, and what it holds: the generated `initializeReflection()`
// resets the reflection registry, registers the reflection segments of the
// packages this program reaches (advanced_todo_domain, advanced_todo_contracts,
// advanced_client_core and the framework's) and then its own data, so exactly
// one seed's `initializeReflection()` runs per program. The domain entities and
// the contract DTOs come from their packages' segments; this seed holds the
// client-local types and the classes no segment holds. The package imports
// below put those packages into the program the generator links.

// ignore: unused_import
import 'domain/login_credentials.dart';
// ignore: unused_import
import 'forms/login_form.dart';
// ignore: unused_import
import 'forms/todo_item_form.dart';

// ignore: unused_import
import 'package:advanced_todo_domain/advanced_todo_domain.dart';
// The reflection-first contract DTOs the live app backend round-trips through
// the client core (LoginRequest/LoginResult/ShareRequest/GrantMatrixDto/
// ResourceBundleDto/AddCommentRequest/AddSubtaskRequest/…), so that
// `dtoFromJson`/`dtoToJsonString` resolve at runtime: they are in
// advanced_todo_contracts' segment, which the seed registers.
// ignore: unused_import
import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';

// Re-export the client-local reflected types so they are discoverable through
// this one entry point, plus the generated output so `main.dart` and the tests
// get `initializeReflection()` from here (keeping
// `reflection_seed.reflection.dart` — do-not-edit, regenerate-only — an
// implementation detail).
export 'domain/login_credentials.dart';
export 'forms/login_form.dart';
export 'forms/todo_item_form.dart';
export 'reflection_seed.reflection.dart';

// The reflection generator treats this file as a runnable program and requires a
// `main`. It is never executed by the app (the entry point is `main.dart`); this
// stub exists solely to satisfy that generator contract.
void main() {}
