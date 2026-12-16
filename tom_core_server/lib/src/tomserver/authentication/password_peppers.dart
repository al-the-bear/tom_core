/// The password pepper keys a server reads from its configuration.
///
/// tom_crypto's `TomPasswordPeppers` mixes a secret key into every password
/// before it is hashed, and every hash records the version of the key it was
/// made with. This library installs the keys from two configuration keys:
///
/// ```yaml
/// passwordPeppers:
///   1: secret:vault:secret/data/tom/peppers#v1
///   2: secret:vault:secret/data/tom/peppers#v2
/// passwordPepperVersion: 2
/// ```
///
/// Each value is the key's text (its UTF-8 bytes are the key), typically a
/// `secret:` reference that tom_core_secrets resolves like every other secret
/// of the configuration. Rotating the key means adding a version and making it
/// current: hashes made under an older version keep verifying under their own
/// key and are rehashed under the current one at the next sign-in, so no
/// stored password is invalidated. A version may be removed once no stored
/// hash names it.
library;

import 'dart:convert';

import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

import '../configuration/base_server_configuration.dart';
import '../configuration/tom_config.dart';

/// Installs `TomPasswordPeppers` from the server configuration.
abstract final class TomPasswordPepperConfiguration {
  /// The configuration key of the keys: a map of version → key text.
  static const String peppersKey = 'passwordPeppers';

  /// The configuration key of the version new hashes are made with.
  static const String versionKey = 'passwordPepperVersion';

  /// The fewest bytes a pepper key may have: 128 bits.
  static const int minimumKeyBytes = 16;

  /// Reads [peppersKey] and [versionKey] from [config] (the server's
  /// configuration by default) and installs them; answers whether anything
  /// was installed. Configuring neither installs nothing.
  ///
  /// Throws [TomConfigurationException] for a malformed configuration: keys
  /// without a version or a version without keys
  /// (`configuration.password_peppers.incomplete`), a key map that is not a
  /// map of whole-number versions (`configuration.password_peppers.not_a_map`,
  /// `.invalid_version`), a key shorter than [minimumKeyBytes]
  /// (`.key_too_short`), or a current version with no key
  /// (`.unknown_version`).
  static bool installFromConfiguration([
    TomServerConfigResourceProvider? config,
  ]) {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    final hasKeys = provider.exists(peppersKey);
    final hasVersion = provider.exists(versionKey);
    // Read where they are checked: a key nobody configured reads as its own
    // name.
    final current = hasVersion ? provider.get(versionKey) : null;
    if (!hasKeys && !hasVersion) return false;
    if (!hasKeys || !hasVersion) {
      throw _invalid(
        'configuration.password_peppers.incomplete',
        '$peppersKey and $versionKey are configured together.',
      );
    }
    final raw = TomSecrets.substitute(provider.get(peppersKey));
    if (raw is! Map) {
      throw _invalid(
        'configuration.password_peppers.not_a_map',
        '$peppersKey must map versions to keys.',
      );
    }
    final keys = <int, List<int>>{};
    for (final MapEntry(key: version, value: text) in raw.entries) {
      final number = version is int ? version : int.tryParse('$version');
      if (number == null) {
        throw _invalid(
          'configuration.password_peppers.invalid_version',
          '$peppersKey has a version "$version" that is not a whole number.',
        );
      }
      final bytes = utf8.encode('${text ?? ''}');
      if (bytes.length < minimumKeyBytes) {
        throw _invalid(
          'configuration.password_peppers.key_too_short',
          'The pepper key of version $number has ${bytes.length} bytes; '
              'at least $minimumKeyBytes are needed.',
        );
      }
      keys[number] = bytes;
    }
    final currentNumber = current is int ? current : int.tryParse('$current');
    if (currentNumber == null || !keys.containsKey(currentNumber)) {
      throw _invalid(
        'configuration.password_peppers.unknown_version',
        '$versionKey is "$current", and $peppersKey has no key of that '
            'version.',
      );
    }
    TomPasswordPeppers.install(keys, current: currentNumber);
    return true;
  }

  static TomConfigurationException _invalid(String key, String message) =>
      TomConfigurationException(key, message);
}
