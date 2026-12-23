# Tom Core Cloud Credentials API Reference: Index

API summaries for `tom_core_cloud_credentials` — what a request to a cloud
provider is signed or authorized with. The barrel
(`lib/tom_core_cloud_credentials.dart`) exports one module, documented here.

Each summary follows the standard format (Overview with source paths, class
hierarchy, per-class constructors and members, and top-level
functions/constants). Only public members are listed; `_`-prefixed
declarations are omitted.

## Quick Navigation

| Module | Summary | What it provides |
| --- | --- | --- |
| Cloud Credentials | [api_summary_cloud_credentials.md](api_summary_cloud_credentials.md) | AWS Signature Version 4 with its credentials and their source, the Google service-account access token, the exception a credential raises, and the workload-identity verifiers. |

## Modules

### Cloud Credentials (`lib/src/`)

| Type | Kind | Description |
| --- | --- | --- |
| `TomAwsCredentials` | class | An AWS key pair, optionally with a session token. |
| `TomAwsCredentialsSource` | typedef | Supplies the credentials for each request. |
| `TomAwsRoleCredentials` | class | The credentials of the AWS role this process runs under (an ECS task's or an EC2 instance's), cached until shortly before they expire. |
| `TomAwsV4Signer` | class | Signs a request with AWS Signature Version 4. |
| `TomGoogleMetadataCredential` | class | The access token of the service account the process runs as in Google Cloud, from the metadata server, cached until shortly before it expires. |
| `TomGoogleServiceAccountCredential` | class | A Google OAuth 2.0 access token minted from a service-account key. |
| `TomCloudCredentialException` | class | A credential could not be read or obtained; transient or permanent (extends `TomException`). |
| `TomAwsSts` · `TomAwsTemporaryCredentials` | class | STS calls and their temporary credentials. |
| `TomAwsAssumedRoleCredentials` · `TomAwsWebIdentityCredentials` | class | Renewing sources: an assumed role, a web identity (IRSA). |
| `TomAwsProfiles` · `TomAwsProfile` | class | The shared AWS files' profiles as sources. |
| `TomAzureCredential` · `TomAzureClientSecretCredential` · `TomAzureWorkloadIdentityCredential` · `TomAzureManagedIdentityCredential` · `TomAzureStaticTokenCredential` | class | The Entra ID token of an Azure request; `TomAzureCredential.fromEnvironment` is the default chain. |
| `TomWorkloadIdentity` | class | A workload's identity as verified. |
| `TomWorkloadPlatform` | class | The platform names. |
| `TomWorkloadIdentityVerifier` | class | Verifies one platform's proofs. |
| `TomWorkloadIdentityException` | class | A proof refused, malformed or not checkable now. |
| `TomWorkloadReplayGuard` · `TomMemoryWorkloadReplayGuard` | class | The single-use proofs already accepted. |
| `TomAwsIdentityProof` | class | The caller's signed, unsent GetCallerIdentity request. |
| `TomAwsCallerIdentityVerifier` | class | Checks it and asks STS. |
| `TomAwsInstanceIdentityVerifier` | class | An EC2 instance identity document by its PKCS#7 signature. |
| `TomGcpIdentityTokenVerifier` | class | Google identity tokens. |
| `TomAzureManagedIdentityVerifier` | class | Azure managed-identity tokens. |
| `TomKubernetesTokenVerifier` | class | Kubernetes service-account tokens. |
| `TomJsonWebKey` · `TomJsonWebKeySet` · `TomIdentityTokenCheck` | class | Key sets and identity-token checks. |
| `tomClaimAt` | function | A claim at a path. |
| `tomAwsSessionName` · `tomReadTextFile` | function | A valid role session name; a token file's text. |
| `tomAzureKeyVaultScope` · `tomAzureKeyVaultResource` | constant | Key Vault's scope and resource. |
| `tomAzureScopeOf` | function | A resource's Entra ID scope. |
