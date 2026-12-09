/// The exception a cloud credential raises when it cannot supply what a
/// request is signed or authorized with.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

/// A credential could not be read or could not be obtained.
///
/// [isTransient] tells a caller what to do about it: a transient failure — the
/// token endpoint unreachable, or answering with a status that may pass — is
/// worth trying again; a permanent one — a malformed key, a refused grant —
/// will fail the same way until someone changes the configuration.
///
/// Error keys:
///
/// - `cloud_credentials.service_account.bad_json` — the service-account key
///   file is not JSON with `client_email` and `private_key`; permanent.
/// - `cloud_credentials.service_account.bad_key` — the private key is not an
///   RSA private key in PEM form; permanent.
/// - `cloud_credentials.service_account.unavailable` — the token endpoint could
///   not be reached or answered with a transient status; transient.
/// - `cloud_credentials.service_account.refused` — the token endpoint refused
///   the assertion (a revoked key, a wrong account); permanent.
class TomCloudCredentialException extends TomException {
  /// Creates the exception under [key]; [isTransient] says whether trying
  /// again can succeed.
  TomCloudCredentialException(
    super.key,
    super.defaultUserMessage, {
    required this.isTransient,
    this.statusCode,
    super.parameters,
    super.rootException,
    super.stack,
  });

  /// Whether trying again can succeed.
  final bool isTransient;

  /// The HTTP status the token endpoint answered with, when it answered.
  final int? statusCode;
}
