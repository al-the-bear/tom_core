/// The refresh token of a server-side session kept in the operating system's
/// keychain, so a desktop build resumes its session after a restart.
///
/// [TomSecureTokenStore] is the kernel's `TomRefreshTokenStore` over a
/// tom_core_storage `TomSecretStore`. [TomSecureTokenStore.open] picks the
/// platform's store:
///
/// | Platform | Kept in |
/// | --- | --- |
/// | macOS | the login keychain: one item the program makes itself, whose access list trusts that program alone |
/// | Windows | the Credential Manager (`CRED_TYPE_GENERIC`, target `<service>/<handle>`) |
/// | Linux | the Secret Service through libsecret (gnome-keyring, KeePassXC, KWallet) |
/// | web, iOS, Android | nothing: memory only — a browser has no keychain a page may use, and a mobile app passes a store of its own |
///
/// A store that does not answer — a Linux machine without a Secret Service, a
/// Windows logon without credentials, a locked keychain — makes the token
/// store **memory only**: the session works, the user signs in again after a
/// restart, and one warning is logged. The token is never written anywhere
/// else; a file beside the program would protect nothing.
///
/// ```dart
/// final client = TomSessionClient(
///   transport,
///   tokenStore: await TomSecureTokenStore.open(service: 'acme-console'),
/// );
/// if (await client.resume() != TomSessionRenewal.renewed) {
///   // sign in; client.store(result) keeps the refresh token
/// }
/// // client.logout() deletes it
/// ```
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_storage/settings.dart';

import 'secure_token_store_platform_neutral.dart'
    if (dart.library.io) 'secure_token_store_platform_io.dart'
    as platform;

/// Keeps the session's refresh token in a [TomSecretStore], or in memory
/// only — see the library documentation.
class TomSecureTokenStore implements TomRefreshTokenStore {
  /// A token store over [secrets] — `null` for memory only — keeping the
  /// token under [handle].
  TomSecureTokenStore(this.secrets, {this.handle = defaultHandle});

  /// A token store that keeps the token in memory only.
  TomSecureTokenStore.memory({this.handle = defaultHandle}) : secrets = null;

  /// The handle the token is kept under when none is named.
  static const String defaultHandle = 'tom.session.refresh-token';

  /// The store of this platform for [service] (the keychain's service name,
  /// e.g. `acme-console`; letters, digits and `. _ : @ -`) — or [secrets]
  /// when given (a mobile app's own store) — or memory only where there is
  /// none or it does not answer now.
  static Future<TomSecureTokenStore> open({
    required String service,
    String handle = defaultHandle,
    TomSecretStore? secrets,
  }) async {
    secrets ??= platform.tomPlatformSecretStore(service);
    if (secrets == null) return TomSecureTokenStore.memory(handle: handle);
    if (secrets is TomSecretStoreAvailability &&
        !await (secrets as TomSecretStoreAvailability).isAvailable()) {
      tomLog.warn(
        "The operating system's keychain does not answer for '$service': the "
        'session is kept in memory only, and the user signs in again after a '
        'restart.',
      );
      return TomSecureTokenStore.memory(handle: handle);
    }
    return TomSecureTokenStore(secrets, handle: handle);
  }

  /// Where the token is kept, or `null` for memory only.
  final TomSecretStore? secrets;

  /// The handle the token is kept under.
  final String handle;

  String? _memory;

  /// Whether the token outlives the process.
  bool get persists => secrets != null;

  @override
  Future<String?> read() async {
    final store = secrets;
    return store == null ? _memory : store.read(handle);
  }

  @override
  Future<void> write(String refreshToken) async {
    final store = secrets;
    if (store == null) {
      _memory = refreshToken;
      return;
    }
    await store.write(handle, refreshToken);
  }

  @override
  Future<void> delete() async {
    _memory = null;
    await secrets?.delete(handle);
  }
}
