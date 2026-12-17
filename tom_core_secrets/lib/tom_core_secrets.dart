/// The secrets port of the Tom Framework: what a secret store implements and
/// what a server resolves its `secret:` references through, without the
/// server.
///
/// - `TomSecrets`, `TomSecretsProvider`, `TomSecretReference`,
///   `TomSecretPayload`, `TomMapSecretsProvider` and `TomSecretsException` —
///   configuration values written as `secret:<provider>:<path>[#<field>]`,
///   resolved at start and refreshed on rotation.
/// - `TomKeyEncryptionKey` and `TomKeyEncryptionKeyKinds` — the key that wraps
///   field encryption's data keys, and the kinds a key-management service's
///   package registers.
/// - `TomSecretsConfiguration` — the configuration a provider reads its own
///   settings from.
/// - `TomWritableSecretsProvider` — a store that can also be written (put a
///   version, delete, list by labels), every write labelled with its writer;
///   for synchronising secrets into a cloud's store or a cluster.
///
/// `tom_core_server` depends on this package and re-exports it. The stores are
/// `tom_core_secrets_providers` (Vault, AWS, Azure, GCP, Kubernetes) and the Tom Secrets
/// Manager's `tom_secrets_provider`.
library;

export 'src/key_encryption_key.dart';
export 'src/secrets.dart';
export 'src/secrets_configuration.dart';
export 'src/writable_secrets.dart';
