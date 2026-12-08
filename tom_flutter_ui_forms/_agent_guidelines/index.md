# Tom Flutter UI Forms Project Guidelines

**Project:** `tom_flutter_ui_forms`
**Type:** Flutter package

## Global Guidelines

| Document | Purpose |
| --- | --- |
| [Documentation Guidelines](../../../../../../../../_agent_guidelines/documentation_guidelines.md) | Where to place user docs vs development docs |

## Dart Guidelines

| Document | Purpose |
| --- | --- |
| [Coding Guidelines](../../../../_agent_guidelines/dart/coding_guidelines.md) | Naming conventions, error handling, patterns |
| [Unit Tests](../../../../_agent_guidelines/dart/unit_tests.md) | Test structure, matchers, mocking patterns |
| [Examples](../../../../_agent_guidelines/dart/examples.md) | Example file creation guidelines |

## Project-Specific Rules

- **What belongs here.** The form system and what it stands on. A library is
  moved here when the forms import it, never by copying: each declaration
  lives in one package.
- **What may never come in.** No import of `package:tom_flutter_ui` or
  `package:tom_core_kernel` (the forms stand on `tom_core_kernel_base`), no
  HTTP client, no token handling, and `dart:io` only behind the file opener's
  conditional export. `test/supply_chain_test.dart` fails on any of them.
- **tom_flutter_ui's guidelines apply**: the modules are its, documented with
  it ([`refactoring_plan.md`](../../tom_flutter_ui/_agent_guidelines/refactoring_plan.md)).
- **Each library here keeps its tom_flutter_ui URI** through a forwarding file
  at the same path in `tom_flutter_ui` (generated `*.reflection.dart` files and
  other packages name it); never delete one.
