# Tom Core Cloud Credentials Project Guidelines

**Project:** `tom_core_cloud_credentials`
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

- **What belongs here.** What a request to a cloud provider is signed or
  authorized with, and what that needs. A protocol client (a bus, a secrets
  provider, a blob store) stays with its package and takes its credential from
  here.
- **What may never come in.** `tom_core_server`, or anything that brings its
  database drivers, PDF renderer, OpenTelemetry or shelf: the point of the
  package is that an adapter resolves none of them.
- **Failures are classified.** Every failure a credential raises is a
  `TomCloudCredentialException` with `isTransient` set, so a caller can decide
  between retrying and reporting a configuration error; a caller with its own
  vocabulary (the push transport) translates the keys.
