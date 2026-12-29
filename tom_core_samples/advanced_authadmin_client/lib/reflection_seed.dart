/// Reflection seed for `advanced_authadmin_client` — the single entry point the
/// reflection generator reads to decide what to emit into
/// `reflection_seed.reflection.dart` (see `buildkit.yaml`).
///
/// What needs reflecting, and why: a `TomForm` is itself a `TomClass`, and
/// `bind`/`save` enumerate a form's fields through kernel reflection — so both
/// the `@tomReflector` entities the forms bind AND the `@tomReflector` forms
/// themselves must be in the reflected graph. The admin console binds
/// *client-local* reflected drafts ([UserDraft]/[RoleDraft]/[GroupDraft]) in its
/// forms, and round-trips the reflection-first wire DTOs
/// ([UserDto]/[RoleDto]/[GroupDto]/[GrantMatrixDto]/…) through the client core —
/// so the seed pulls in the drafts, the five forms (the user, role and group
/// editors over the drafts, the login and second-factor forms over their
/// credentials), AND the contract DTOs.
///
/// Why one seed, and what it holds: the generated `initializeReflection()`
/// resets the reflection registry, registers the reflection segments of the
/// packages this program reaches (advanced_todo_contracts, the framework's) and
/// then its own data, so exactly one seed's `initializeReflection()` runs per
/// program. The contract DTOs come from advanced_todo_contracts' segment; this
/// seed holds the client-local drafts and forms and the classes no segment
/// holds.
library;

// ignore: unused_import
import 'domain/admin_drafts.dart';
// ignore: unused_import
import 'domain/admin_login_credentials.dart';
// ignore: unused_import
import 'domain/admin_second_factor_code.dart';
// ignore: unused_import
import 'forms/admin_login_form.dart';
// ignore: unused_import
import 'forms/admin_second_factor_form.dart';
// ignore: unused_import
import 'forms/user_form.dart';
// ignore: unused_import
import 'forms/role_form.dart';
// ignore: unused_import
import 'forms/group_form.dart';

// The reflection-first contract DTOs the live admin backend round-trips through
// the client core, so that `dtoFromJson`/`dtoToJsonString` resolve at runtime:
// they are in advanced_todo_contracts' segment, which the seed registers.
// ignore: unused_import
import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';

// Re-export the client-local reflected types so they are discoverable through
// this one entry point, plus the generated output so `main.dart` and the tests
// get `initializeReflection()` from here (keeping
// `reflection_seed.reflection.dart` — do-not-edit, regenerate-only — an
// implementation detail).
export 'domain/admin_drafts.dart';
export 'domain/admin_login_credentials.dart';
export 'domain/admin_second_factor_code.dart';
export 'forms/admin_login_form.dart';
export 'forms/admin_second_factor_form.dart';
export 'forms/user_form.dart';
export 'forms/role_form.dart';
export 'forms/group_form.dart';
export 'reflection_seed.reflection.dart';

// The reflection generator treats this file as a runnable program and requires a
// `main`. It is never executed by the app (the entry point is `main.dart`); this
// stub exists solely to satisfy that generator contract.
void main() {}
