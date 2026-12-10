# Tom Flutter UI — Copilot Guidelines

**Project:** `tom_flutter_ui`
**Type:** Flutter package / widget library (`publish_to: none`)

## Project-Specific Guidelines

| Document | Purpose |
| -------- | ------- |
| [refactoring_plan.md](refactoring_plan.md) | Step-by-step refactor / test / example / document plan; reference target state is `tom_core_kernel`. Its *Project-Specific Notes* carry the standing package conventions, including the package-barrel import rule for tests and examples |

## Applicable Global Guidelines

| Document | Purpose |
| -------- | ------- |
| [Coding Guidelines](../../../../_agent_guidelines/dart/coding_guidelines.md) | Naming, error handling, patterns |
| [Clean Code](../../../../_agent_guidelines/dart/clean_code_principles.md) | DRY, abstractions, code smells |
| [Documentation](../../../../../../../../_agent_guidelines/documentation_guidelines.md) | User docs vs development docs |
| [Unit Tests](../../../../_agent_guidelines/dart/unit_tests.md) | Test structure, matchers, mocking |
| [Examples](../../../../_agent_guidelines/dart/examples.md) | Example file creation |

## Test Ids

A test name starts with its id, `<PREFIX>-<n>: <description>`. Each test file has prefixes of its own (`ACG` for `acl_container_group_test.dart`, `prm-*` for `wrapper_text_params_test.dart`, the `tcc*` / `tcinc*` codes of the todo that added a file); a prefix belongs to one file.

Every id is unique in the package (the workspace rule: `dart/test_tracking.md` § ID Conventions): `issuekit :validate` reports a second use as `Duplicate <id>`. A new test continues after the highest number of its prefix; a new file gets a prefix of its own; a group that carries an id takes `<PREFIX>-G<n>` (`group('ACG-G1: a container group', ...)`).
