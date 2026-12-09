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
