// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// [TomSecretStore] over a program's one macOS keychain item
/// ([TomMacKeychainItem]).
library;

import '../settings/secret_store.dart';
import 'mac_keychain.dart';

/// [TomSecretStore] over a program's one keychain item (macOS), whose
/// access list trusts that program alone.
///
/// With [legacy], a handle the item does not hold is looked for among the
/// items the `security` command line made for its service (as
/// `TomDesktopSecretStore` kept them before) when [owns] picks it: found,
/// it is moved into the item and deleted there, so nothing a program kept
/// is lost and no copy stays readable by every program of the user. A
/// handle written or deleted here is deleted there too.
final class TomMacKeychainItemStore
    implements TomSecretStore, TomSecretStoreAvailability {
  /// The store over [item]; legacy items of [legacy] that [owns] picks
  /// (default: every one) are moved in as they are asked for.
  TomMacKeychainItemStore(
    this.item, {
    this.legacy,
    bool Function(String handle)? owns,
  }) : owns = owns ?? ((_) => true);

  /// The program's item.
  final TomMacKeychainItem item;

  /// The `security` items moved in on a miss, or null.
  final TomMacLegacyKeychain? legacy;

  /// Which legacy handles are this program's.
  final bool Function(String handle) owns;

  T _guard<T>(TomSecretStoreStep step, T Function() call) {
    try {
      return call();
    } on Object catch (e) {
      throw TomSecretStoreException(step, e);
    }
  }

  @override
  Future<String?> read(String handle) async {
    final value = _guard(TomSecretStoreStep.read, () => item.read(handle));
    if (value != null) return value;
    final old = legacy;
    if (old == null || !owns(handle) || old.isProgramItem(handle)) {
      return null;
    }
    final found = await old.read(handle);
    if (found == null) return null;
    _guard(TomSecretStoreStep.write, () => item.write(handle, found));
    // Deleted only once the item holds it.
    await old.delete(handle);
    return found;
  }

  @override
  Future<void> write(String handle, String secret) async {
    _guard(TomSecretStoreStep.write, () => item.write(handle, secret));
    await _forgetLegacy(handle);
  }

  @override
  Future<void> delete(String handle) async {
    _guard(TomSecretStoreStep.write, () => item.delete(handle));
    await _forgetLegacy(handle);
  }

  Future<void> _forgetLegacy(String handle) async {
    final old = legacy;
    if (old != null && owns(handle) && !old.isProgramItem(handle)) {
      await old.delete(handle);
    }
  }

  @override
  Future<bool> isAvailable() async {
    try {
      return item.isAvailable();
    } on Object {
      return false;
    }
  }

  /// Moves every legacy item [owns] picks into the item at once and deletes
  /// it there; answers the handles moved. A keychain that cannot be read
  /// now moves nothing: a later call tries again.
  Future<List<String>> migrate() async {
    final old = legacy;
    if (old == null) return const [];
    try {
      return await item.migrate(old, owns);
    } on Object {
      return const [];
    }
  }
}
