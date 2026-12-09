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
