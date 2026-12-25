// Reflection entry point: the single seed file the reflection generator reads
// to decide what to emit into `reflection_seed.reflection.dart`.
//
// What needs reflecting, and why: a `TomForm` is itself a `TomClass`, and
// `bind`/`setValues`/`save` enumerate a form's fields through kernel
// reflection — so both the @tomReflector domain entities the forms bind AND the
// @tomReflector forms themselves must be in the reflected graph. This app binds
// cross-package todo_domain entities ([TodoItem], [User]) plus the client-local
// [LoginCredentials], so the seed imports all three sources.
//
// Why one seed, and what it holds: the generated `initializeReflection()`
// resets the reflection registry, registers the reflection segments of the
// packages this program reaches (todo_domain and the framework's) and then its
// own data, so exactly one seed's `initializeReflection()` runs per program.
// todo_domain's entities come from its segment; the import below puts
// todo_domain into the program the generator links.

// ignore: unused_import
import 'domain/login_credentials.dart';
// ignore: unused_import
import 'forms/login_form.dart';
// ignore: unused_import
import 'forms/todo_item_form.dart';

// ignore: unused_import
import 'package:todo_domain/todo_domain.dart';

// Re-export the reflected types so they are discoverable through this one entry
// point, plus the generated output so `main.dart` and the tests get
// `initializeReflection()` from here (keeping `reflection_seed.reflection.dart`
// — do-not-edit, regenerate-only-on-signature-change — an implementation
// detail).
export 'domain/login_credentials.dart';
export 'forms/login_form.dart';
export 'forms/todo_item_form.dart';
// todo_domain is imported (above) so its segment is linked, and not
// re-exported: callers import todo_domain directly for its entities, and this
// file stays the one place that says which reflection the program installs.
export 'reflection_seed.reflection.dart';

// The reflection generator treats this file as a runnable program and requires
// a `main`. It is never executed by the app (the entry point is `main.dart`);
// this stub exists solely to satisfy that generator contract.
void main() {}
