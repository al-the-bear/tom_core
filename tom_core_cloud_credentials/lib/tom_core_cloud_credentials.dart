/// Tom Core Cloud Credentials — what a request to a cloud provider is signed
/// or authorized with, without the server.
///
/// - **AWS:** [TomAwsV4Signer] signs a request with Signature Version 4 from
///   [TomAwsCredentials], which a [TomAwsCredentialsSource] supplies per
///   request (static keys, or a role's refreshed temporary credentials).
/// - **AWS STS:** [TomAwsSts] (`AssumeRole`, `GetSessionToken`,
///   `AssumeRoleWithWebIdentity`), the renewing sources
///   [TomAwsAssumedRoleCredentials] and [TomAwsWebIdentityCredentials]
///   (IRSA), and the shared configuration files' profiles
///   ([TomAwsProfiles]).
/// - **Azure:** [TomAzureClientSecretCredential],
///   [TomAzureManagedIdentityCredential] and [TomAzureStaticTokenCredential]
///   answer the Entra ID bearer token of a request.
/// - **Google:** [TomGoogleServiceAccountCredential] mints an OAuth 2.0 access
///   token from a service-account key (the JWT-bearer grant), for any Google
///   API's scope.
/// - [TomCloudCredentialException] is what a credential raises when it cannot
///   supply one, transient or permanent.
///
/// And the verifying side, other parties' workload identities, each answered
/// as a [TomWorkloadIdentity] (platform, account, principal, attributes):
///
/// - **AWS:** [TomAwsCallerIdentityVerifier] checks a caller's signed
///   `sts:GetCallerIdentity` request ([TomAwsIdentityProof]) and asks STS
///   whose it is; [TomAwsInstanceIdentityVerifier] checks an EC2 instance
///   identity document's PKCS#7 signature.
/// - **Google:** [TomGcpIdentityTokenVerifier] checks instance and workload
///   identity tokens against Google's key set.
/// - **Azure:** [TomAzureManagedIdentityVerifier] checks managed-identity
///   tokens against Entra ID's keys.
/// - **Kubernetes:** [TomKubernetesTokenVerifier] checks projected
///   service-account tokens by the cluster's issuer or the TokenReview API.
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

export 'src/aws_identity.dart';
export 'src/aws_profiles.dart';
export 'src/aws_role_credentials.dart';
export 'src/aws_sts.dart';
export 'src/aws_v4_signer.dart';
export 'src/azure_credentials.dart';
export 'src/azure_identity.dart';
export 'src/cloud_credential_exception.dart';
export 'src/gcp_identity.dart';
export 'src/google_metadata_credential.dart';
export 'src/google_service_account_credential.dart';
export 'src/identity_token.dart';
export 'src/io_files.dart';
export 'src/kubernetes_identity.dart';
export 'src/workload_identity.dart';
