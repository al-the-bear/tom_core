# Tom Core Kernel Base Project Guidelines

**Project:** `tom_core_kernel_base`  
**Type:** Dart Package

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

- **What belongs here.** Only what a user interface takes from the kernel and
  what that needs. A library is moved here when it is imported by one of
  those types, never by copying: each declaration lives in one package.
- **What may never come in.** No `dart:io`, no `package:http`, no
  `package:tom_crypto`, and no dependency whose closure brings `tom_crypto`,
  `pointycastle`, `asn1lib` or `dart_jsonwebtoken`.
  `test/supply_chain_test.dart` fails on either.
- **The kernel's guidelines apply**: the modules are the kernel's, documented
  with it ([`refactor_test_example_document_all.md`](../../tom_core_kernel/_agent_guidelines/refactor_test_example_document_all.md)).
- **Each library here keeps its kernel URI** through a forwarding file at the
  same path in `tom_core_kernel` (generated `*.reflection.dart` files and other
  packages name it); never delete one.
