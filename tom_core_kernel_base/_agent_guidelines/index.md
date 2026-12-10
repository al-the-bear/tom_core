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

## Test Ids

A test name starts with its id, `<PREFIX>-<n>: <description>`. A prefix names the area a test file covers and belongs to that file (`TPL-PARAM` and the other `TPL-*` to `tom_text_template_test.dart`, `RH-*` to `tom_resource_hierarchy_test.dart`, `TXT-*` to `tom_texts_test.dart`); a test of an area that lives in another file (a fixture it needs) keeps the area prefix and takes the next free number of it.

Every id is unique in the package (the workspace rule: `dart/test_tracking.md` § ID Conventions): `issuekit :validate` reports a second use as `Duplicate <id>`. A new test continues after the highest number of its prefix (`grep -rhoE "TPL-PARAM-[0-9]+" test | sort -t- -k3 -n | tail -1`); a new file gets a prefix of its own; a group that carries an id takes `<PREFIX>-G<n>`.
