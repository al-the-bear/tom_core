# Configuration

The environment variables `tom_core_cloud_credentials` reads. The package never
reads the process environment itself: each type below takes an `environment`
map, which a caller usually fills with `Platform.environment`, and reads only
the variables named here. They are the cloud platforms' own variables, set by
the platform that runs the workload (an ECS task, an EKS or AKS pod, App
Service, a Compute Engine instance) or by the operator.

How each credential is used is in [Cloud Credentials](cloud_credentials.md);
the member-by-member reference is the
[API summary](api/api_summary_cloud_credentials.md).

## Table of Contents

- [AWS](#aws)
- [Azure](#azure)
- [Google Cloud](#google-cloud)

## AWS

| Variable | Read by | Meaning |
| --- | --- | --- |
| `AWS_CONTAINER_CREDENTIALS_RELATIVE_URI` | `TomAwsRoleCredentials` | The path of the ECS task role's credential endpoint, resolved against the container endpoint `169.254.170.2`. Set by ECS. |
| `AWS_CONTAINER_CREDENTIALS_FULL_URI` | `TomAwsRoleCredentials` | The full URL of the container credential endpoint; wins over the relative one. Set by EKS Pod Identity. |
| `AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE` | `TomAwsRoleCredentials` | A file holding the token sent to the container credential endpoint, read for every request because it rotates. Set by EKS Pod Identity. |
| `AWS_CONTAINER_AUTHORIZATION_TOKEN` | `TomAwsRoleCredentials` | The token itself, when no token file is named. |
| `AWS_ROLE_ARN` | `TomAwsWebIdentityCredentials.fromEnvironment` | The role assumed with a web identity token (IRSA). Without it, or without the token file, no credential is built. |
| `AWS_WEB_IDENTITY_TOKEN_FILE` | `TomAwsWebIdentityCredentials.fromEnvironment` | The file holding the web identity token, read again before each renewal. |
| `AWS_ROLE_SESSION_NAME` | `TomAwsWebIdentityCredentials.fromEnvironment` | The session name of the assumed role; default `tom-web-identity`. |
| `AWS_REGION` | `TomAwsWebIdentityCredentials.fromEnvironment` | The region whose STS endpoint is asked; default the global endpoint. |
| `AWS_DEFAULT_REGION` | `TomAwsWebIdentityCredentials.fromEnvironment` | The region when `AWS_REGION` is not set. |
| `AWS_PROFILE` | `TomAwsProfiles.profileNameOf` | The profile of the shared `~/.aws` files; default `default`. |

`TomAwsRoleCredentials.inContainer` answers whether one of the two container
endpoint variables is set; otherwise `TomAwsRoleCredentials` asks the EC2
instance metadata service.

## Azure

| Variable | Read by | Meaning |
| --- | --- | --- |
| `AZURE_FEDERATED_TOKEN_FILE` | `TomAzureWorkloadIdentityCredential.fromEnvironment` | The file holding the pod's federated token (AKS workload identity). |
| `AZURE_CLIENT_ID` | `TomAzureWorkloadIdentityCredential.fromEnvironment`, `TomAzureManagedIdentityCredential` | The application of the workload identity; for a managed identity, the user-assigned identity to use instead of the node pool's. |
| `AZURE_TENANT_ID` | `TomAzureWorkloadIdentityCredential.fromEnvironment` | The Entra ID tenant. |
| `AZURE_AUTHORITY_HOST` | `TomAzureWorkloadIdentityCredential.fromEnvironment` | The Entra ID authority; default the public cloud's. |
| `IDENTITY_ENDPOINT` | `TomAzureManagedIdentityCredential` | App Service's managed-identity endpoint; without it, the instance metadata endpoint `169.254.169.254`. |
| `IDENTITY_HEADER` | `TomAzureManagedIdentityCredential` | The header App Service requires on requests to `IDENTITY_ENDPOINT`. |

The workload identity credential needs the first three; without one of them
`fromEnvironment` answers `null`, and `TomAzureCredential.fromEnvironment`
tries the next credential of its chain.

## Google Cloud

| Variable | Read by | Meaning |
| --- | --- | --- |
| `GCE_METADATA_HOST` | `TomGoogleMetadataCredential` | The metadata server's host (an emulator, a test); default `metadata.google.internal`. |
