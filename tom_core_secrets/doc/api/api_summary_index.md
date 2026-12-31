# Tom Core Secrets API Reference: Index

API summaries for `tom_core_secrets` — the secrets port of the Tom Framework.
The barrel (`lib/tom_core_secrets.dart`) exports one module, documented here.

Each summary follows the standard format (Overview with source paths, class
hierarchy, per-class constructors and members, and top-level
functions/constants). Only public members are listed; `_`-prefixed
declarations are omitted.

## Quick Navigation

| Module | Summary | What it provides |
| --- | --- | --- |
| Secrets | [api_summary_secrets.md](api_summary_secrets.md) | Secret references and the providers they are resolved through, rotation, the key-encryption key of field encryption with its kind registry, and the configuration a provider reads. |

## Modules

### Secrets (`lib/src/`)

| Type | Kind | Description |
| --- | --- | --- |
| `TomSecrets` | abstract final class | The registered secrets providers and the secrets resolved through them: load, substitute, refresh, watch. |
| `TomSecretsProvider` | abstract class | A secret store, registered under the name `secret:<provider>:…` references use. |
| `TomMapSecretsProvider` | class | A provider answering from a map, for tests and local development; writable. |
| `TomWritableSecretsProvider` | abstract class | A store that can also be written: put, delete, list by labels; every write labelled with its writer. |
| `TomSecretWritten` | class | What a write did: path and version. |
| `TomSecretListing` | class | A secret as a listing answers it: path, labels, annotations, version, updated. |
| `TomSecretValueForm` | enum | The forms of a value `putSecret` takes: text, fields, bytes, byte fields. |
| `tomWriterLabels` · `tomLabelsMatch` | function | A write's labels with the writer's; whether labels hold every wanted entry. |
| `tomSecretValueForm` · `tomSecretValueRefused` | function | A value's form for `putSecret`, `null` for none; the refusal of a form a store does not take. |
| `TomSecretReference` | class | A parsed `secret:<provider>:<path>[#<field>]` reference. |
| `TomSecretPayload` | class | What a provider read for one path. |
| `TomSecretSubscription` | class | A watcher's registration, ended by `cancel`. |
| `TomSecretsRefresh` | class | What one refresh found: changed and failed references. |
| `TomSecretsException` | class | A secret that could not be read or resolved (extends `TomException`). |
| `TomKeyEncryptionKey` | abstract class | What wraps field encryption's data keys. |
| `TomKeyEncryptionKeyFactory` | typedef | Builds the key-encryption key of a `fieldEncryption.keys` entry of a registered kind. |
| `TomKeyEncryptionKeyKinds` | abstract final class | The kinds of key-encryption key packages registered, and their factories. |
| `TomSecretsConfiguration` | abstract interface class | The configuration a secrets provider reads its own settings from. |
