# Changelog

## 1.4.0

### Added

- **Values that are bytes:** `TomWritableSecretsProvider.putSecret` takes a
  `List<int>` or a `Map<String, List<int>>` beside a `String` and a
  `Map<String, String>`, for a value that is no text (a PKCS #12 file, a
  keystore, a DER certificate). `TomSecretValueForm` and `tomSecretValueForm`
  name a value's form; `tomSecretValueRefused` is the `secrets.write.invalid`
  a store answers for a form it cannot hold. `TomMapSecretsProvider` keeps
  bytes as a copy and reads them as their UTF-8 text
  (`secrets.fetch.binary_not_text` when they are none).

## 1.3.0

### Added

- `TomSecretListing.annotations`: a listed secret's annotations, where the
  store keeps them beside its labels (a Kubernetes Secret), else empty. An
  annotation holds what a label cannot (a reference with slashes, a value
  longer than 63), so a reader sees it without a second read.

## 1.2.0

### Added

- **Key kinds that take a credential:** `TomKeyEncryptionKeyKinds.register`
  takes `takesCredential` — a KMIP or PKCS #11 HSM that cannot trust a
  workload identity — and `takesCredential(kind)` says whether a kind does;
  its factory finds the credential, a `TomProtectedValue`, under
  `TomKeyEncryptionKeyKinds.credentialSetting`.

## 1.1.0

### Added

- **Writing to a store** (`writable_secrets.dart`):
  `TomWritableSecretsProvider` — `putSecret` (a `String` or
  `Map<String, String>` as the new version, with labels), `deleteSecret`,
  `listSecrets` by labels and prefix — every write labelled with its `writer`
  (`tom-writer`); `TomSecretWritten`, `TomSecretListing`, `tomWriterLabels`,
  `tomLabelsMatch`; failures `secrets.write.denied`, `.invalid`,
  `.unsupported`, `.not_found`, `.conflict`, `.failed`.
- `TomMapSecretsProvider` is writable (`writer`, `labels`, versions from 1).

## 1.0.0

### Changed

- **The package is the secrets port.** Up to 0.4.1 `tom_core_secrets` held the
  HashiCorp Vault, AWS Secrets Manager and Azure Key Vault providers; they are
  now the package `tom_core_secrets_providers` (`vault.dart`, `aws.dart`,
  `azure.dart`), and a deployment that used them takes that package instead.
  This package holds what they implement, out of `tom_core_server`
  (`tom_core_server` 1.13.0 depends on and re-exports it): `TomSecrets`,
  `TomSecretsProvider`, `TomMapSecretsProvider`, `TomSecretReference`,
  `TomSecretPayload`, `TomSecretSubscription`, `TomSecretsRefresh` and
  `TomSecretsException` (now a `TomException`), and the key-encryption key of
  field encryption, `TomKeyEncryptionKey` with `TomKeyEncryptionKeyFactory`.
  It depends on `tom_core_kernel_base` alone.

### Added

- **`TomKeyEncryptionKeyKinds`**: the kinds of key-encryption key a
  key-management service's package registers, and their factories — what
  `TomFieldEncryption.registerKeyKind` held. Registering `aes` or an empty
  kind throws `secrets.kek.kind_reserved`.
- **`TomSecretsConfiguration`**: the configuration a provider reads its own
  settings from, with `from(map)` and the installed `current` source.
  `tom_core_server`'s `TomServerConfigResourceProvider` implements it and
  installs itself.
