/// Tom Core Cloud Credentials — what a request to a cloud provider is signed
/// or authorized with, without the server.
///
/// - **AWS:** [TomAwsV4Signer] signs a request with Signature Version 4 from
///   [TomAwsCredentials], which a [TomAwsCredentialsSource] supplies per
///   request (static keys, or a role's refreshed temporary credentials).
/// - **Google:** [TomGoogleServiceAccountCredential] mints an OAuth 2.0 access
///   token from a service-account key (the JWT-bearer grant), for any Google
///   API's scope.
/// - [TomCloudCredentialException] is what a credential raises when it cannot
///   supply one, transient or permanent.
///
/// The S3 blob store, the push transport, the AWS and Google message-bus
/// adapters and the cloud secrets providers all build on these; none of them
/// needs `tom_core_server` for it. `tom_core_server` re-exports this library.
///
/// ```dart
/// import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
/// ```
///
/// > **Work in progress — unstable API.** This package is under active
/// > development and not yet stable; the version number is a publishing counter
/// > and carries no promise about API maturity.
library;

export 'src/aws_role_credentials.dart';
export 'src/aws_v4_signer.dart';
export 'src/cloud_credential_exception.dart';
export 'src/google_metadata_credential.dart';
export 'src/google_service_account_credential.dart';
