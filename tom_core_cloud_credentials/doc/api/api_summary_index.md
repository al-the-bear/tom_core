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
| ------ | ------- | ---------------- |
| Cloud Credentials | [api_summary_cloud_credentials.md](api_summary_cloud_credentials.md) | AWS Signature Version 4 with its credentials and their source, the Google service-account access token, and the exception a credential raises. |

## Modules

### Cloud Credentials (`lib/src/`)

| Type | Kind | Description |
| ---- | ---- | ----------- |
| `TomAwsCredentials` | class | An AWS key pair, optionally with a session token. |
| `TomAwsCredentialsSource` | typedef | Supplies the credentials for each request. |
| `TomAwsRoleCredentials` | class | The credentials of the AWS role this process runs under (an ECS task's or an EC2 instance's), cached until shortly before they expire. |
| `TomAwsV4Signer` | class | Signs a request with AWS Signature Version 4. |
| `TomGoogleMetadataCredential` | class | The access token of the service account the process runs as in Google Cloud, from the metadata server, cached until shortly before it expires. |
| `TomGoogleServiceAccountCredential` | class | A Google OAuth 2.0 access token minted from a service-account key. |
| `TomCloudCredentialException` | class | A credential could not be read or obtained; transient or permanent (extends `TomException`). |
