// Reflection entry point for the client core's OWN tests.
//
// The client core's typed parsers round-trip two families of reflected types
// through the kernel reflection path:
//
//   * the shared advanced_todo_domain entities (Workspace/Project/TodoList/
//     TodoItem/TodoComment) the app-API parsers build, and
//   * the reflection-first contract DTOs (LoginRequest/LoginResult/UserDto/
//     RoleDto/GroupDto/GrantMatrixDto/ShareRequest/GradedFieldDto/…) the
//     `dtoFromJson`/`dtoToJsonString` helpers serialize.
//
// The generated `initializeReflection()` resets the reflection registry and
// registers the reflection segments of advanced_todo_domain,
// advanced_todo_contracts, this package and the framework's, then its own data,
// so exactly one seed runs per program and both families come from their
// packages' segments. This file is the seed the client-core tests install (the
// Flutter apps install their own, which registers the same segments and their
// forms).
//
// This seed is intentionally NOT re-exported from `advanced_client_core.dart`:
// the Flutter apps that consume the client core install their own
// `initializeReflection`, so exporting this one from the public barrel would
// collide with theirs. The client-core tests import this file directly.

// ignore: unused_import
import 'package:advanced_todo_domain/advanced_todo_domain.dart';
// ignore: unused_import
import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';

// Re-export only the generated `initializeReflection()`. The two source barrels
// are imported (above) so their segments are linked, and are not re-exported:
// the client-core tests import them directly.
export 'reflection_seed.reflection.dart' show initializeReflection;

// The reflection generator treats this file as a runnable program and requires a
// `main`. It is never executed; this stub satisfies that generator contract.
void main() {}
