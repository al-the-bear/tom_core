/// Key-encryption keys: what wraps the data keys of field encryption, and the
/// kinds a key-management service's package registers.
///
/// `tom_core_server`'s field encryption keeps its data keys in the database,
/// each wrapped under a [TomKeyEncryptionKey] that never touches it. The
/// server builds an application-held AES key itself (kind
/// [TomKeyEncryptionKeyKinds.applicationKeyKind]); a key held by a
/// key-management service — AWS KMS, Azure Key Vault, Vault transit — is built
/// by the factory its provider package registered for its kind, from the rest
/// of the `fieldEncryption.keys` entry.
library;

import 'secrets.dart';

/// A key-encryption key: what wraps the data keys, and never touches the
/// database.
abstract class TomKeyEncryptionKey {
  /// The key's id, recorded with every data key it wraps.
  String get id;

  /// [dataKey], wrapped; [keyId] is the data key's id, bound into the wrapping
  /// so a wrapped key cannot be passed off as another.
  Future<List<int>> wrap(List<int> dataKey, {required String keyId});

  /// The data key [wrapped] holds; throws when it was not wrapped by this key
  /// for [keyId].
  Future<List<int>> unwrap(List<int> wrapped, {required String keyId});
}

/// Builds the key-encryption key [id] of a `fieldEncryption.keys` entry from
/// the entry's [settings] — what a provider package registers for its `kind`
/// with [TomKeyEncryptionKeyKinds.register].
typedef TomKeyEncryptionKeyFactory =
    Future<TomKeyEncryptionKey> Function(
      String id,
      Map<String, Object?> settings,
    );

/// The kinds of key-encryption key provider packages registered, and the
/// factory of each.
abstract final class TomKeyEncryptionKeyKinds {
  /// The kind of an application-held AES key, which the server builds itself
  /// and no package may register.
  static const String applicationKeyKind = 'aes';

  static final Map<String, TomKeyEncryptionKeyFactory> _factories = {};

  /// Lets a `fieldEncryption.keys` entry of [kind] build its key with
  /// [factory] — how a provider package offers a key held by its
  /// key-management service. Registering a kind again replaces its factory.
  ///
  /// Throws [TomSecretsException] under `secrets.kek.kind_reserved` for
  /// [applicationKeyKind] or an empty kind.
  static void register(String kind, TomKeyEncryptionKeyFactory factory) {
    if (kind == applicationKeyKind || kind.isEmpty) {
      throw TomSecretsException(
        'secrets.kek.kind_reserved',
        "The key kind '$kind' cannot be registered: `$applicationKeyKind` is "
            'built in.',
        parameters: {'kind': kind},
      );
    }
    _factories[kind] = factory;
  }

  /// The registered kinds, without [applicationKeyKind].
  static Iterable<String> get kinds => _factories.keys;

  /// The factory registered for [kind], or `null` when none is.
  static TomKeyEncryptionKeyFactory? factoryFor(String kind) =>
      _factories[kind];
}
