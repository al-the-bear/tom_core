# Tom Core Secrets Project Guidelines

**Project:** `tom_core_secrets`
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

- **What belongs here.** What a secret store implements and what a server
  resolves its secret references through: the reference, the provider
  interface, the registry and its rotation, the key-encryption key with its
  kind registry, and the configuration a provider reads. A store itself is a
  package of its own (`tom_core_secrets_providers`, `tom_secrets_provider`).
- **What may never come in.** `tom_core_server`, `tom_core_kernel` or
  anything that brings a database driver, an HTTP client, crypto or
  OpenTelemetry: the package depends on `tom_core_kernel_base` alone, so a
  provider resolves almost nothing it does not use.
- **The server meets the port through interfaces.** The server implements
  `TomSecretsConfiguration` and reads `TomKeyEncryptionKeyKinds`; nothing here
  knows the server's types, and a server type is never moved here to save an
  interface.
