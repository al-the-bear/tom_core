## 1.4.0

### Added

- **STS** (`aws_sts.dart`): `TomAwsSts` — `assumeRole` and
  `getSessionToken` signed with `TomAwsV4Signer`, `assumeRoleWithWebIdentity`
  unsigned — answering `TomAwsTemporaryCredentials` (with
  `toCredentialProcessJson`); the renewing sources
  `TomAwsAssumedRoleCredentials` and `TomAwsWebIdentityCredentials`
  (`fromEnvironment`: IRSA); `tomAwsSessionName`. Failures are
  `cloud_credentials.aws_sts.*`.
- **Profiles** (`aws_profiles.dart`): `TomAwsProfiles` reads the shared
  credentials and config files — static keys, `role_arn` with
  `source_profile` or `web_identity_token_file`. IAM Identity Center,
  `credential_process` and `credential_source` are refused by name
  (`cloud_credentials.aws_profile.unsupported`).
- **EKS Pod Identity**: `TomAwsRoleCredentials` sends the token of
  `AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE`, read at every fetch
  (`cloud_credentials.aws_role.no_token`).
- **Azure** (`azure_credentials.dart`): `TomAzureCredential`,
  `TomAzureClientSecretCredential` (any `scope`),
  `TomAzureManagedIdentityCredential` (any `resource`),
  `TomAzureStaticTokenCredential`, `tomAzureKeyVaultScope`,
  `tomAzureKeyVaultResource` — moved from `tom_core_secrets_providers`,
  which re-exports them. Failures are `cloud_credentials.azure.token_failed`.
- `tomReadTextFile` (`io_files.dart`), the default of every `readFile`; the
  package now uses `dart:io` for it.

## 1.3.0

### Added

- **Workload identity, the verifying side:** other parties' cloud
  identities verified into one result, `TomWorkloadIdentity` (platform,
  account, principal, attributes, until when, single use), by a
  `TomWorkloadIdentityVerifier` per platform; refusals and outages are
  `TomWorkloadIdentityException` (`cloud_credentials.workload_identity.*`,
  the reason in `reason`).
  - AWS: `TomAwsIdentityProof` builds a signed, unsent
    `sts:GetCallerIdentity` request naming the server it is meant for
    (`x-tom-server-id`, signed in); `TomAwsCallerIdentityVerifier` checks
    endpoint, body, signed headers, server id and window, refuses a replay
    (`TomWorkloadReplayGuard`, `TomMemoryWorkloadReplayGuard`) and asks STS
    whose it is. `TomAwsInstanceIdentityVerifier` checks an EC2 instance
    identity document's RSA-2048 PKCS#7 signature against AWS's regional
    certificates.
  - Google: `TomGcpIdentityTokenVerifier` (instance and workload identity
    tokens, the `google.compute_engine` claims).
  - Azure: `TomAzureManagedIdentityVerifier` (Entra ID managed-identity
    tokens, both issuer versions per tenant, `xms_mirid`).
  - Kubernetes: `TomKubernetesTokenVerifier` (projected service-account
    tokens by the cluster's issuer, or `.tokenReview` by the TokenReview
    API).
  - The token core: `TomJsonWebKeySet` (fetched, discovered or fixed,
    cached, fetched again for a rotated key), `TomJsonWebKey` (RS256,
    ES256), `TomIdentityTokenCheck` (issuer, audience, `exp`, `nbf`, `iat`
    with clock skew), `tomClaimAt`.
- Depends on `pointycastle` (RS256, ES256, the instance document's RSA
  signature).

## 1.2.0

### Added

- `TomGoogleMetadataCredential`: the access token of the service account
  the process runs as in Google Cloud, from the metadata server
  (`GCE_METADATA_HOST` names another), cached until a minute before it
  expires. Failures are `cloud_credentials.gcp_metadata.*`.

## 1.1.0

### Added

- `TomAwsRoleCredentials`: the credentials of the AWS role the process runs
  under, from an ECS task's container credential endpoint or an EC2
  instance's metadata service (IMDSv2), cached until five minutes before
  they expire; a `TomAwsCredentialsSource` through `source`. Failures are
  `cloud_credentials.aws_role.*`.

## 1.0.0

### Added

- **The package.** What a request to a cloud provider is signed or
  authorized with, out of `tom_core_server` (`tom_core_server` 1.12.0 depends
  on and re-exports it): `TomAwsV4Signer`, `TomAwsCredentials` and
  `TomAwsCredentialsSource`, moved from the server's `file_storage/`, and
  `TomGoogleServiceAccountCredential`, the Google OAuth 2.0 JWT-bearer grant
  that was the core of the server's FCM credential, now for any scope, with
  `TomCloudCredentialException` (`cloud_credentials.service_account.*`,
  transient or permanent). It depends on `tom_core_kernel`, `http`, `crypto`
  and `dart_jsonwebtoken`: no `tom_core_server`.
