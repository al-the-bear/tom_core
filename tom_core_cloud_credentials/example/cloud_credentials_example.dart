// ignore_for_file: avoid_print
/// Signing an AWS request against the vector AWS publishes, what a Google
/// service-account credential refuses before it ever reaches the network,
/// and a workload's AWS identity proof refused by a server it was not made
/// for, before STS is asked.
///
/// Run with `dart run example/cloud_credentials_example.dart`. Every step
/// checks its own result and the run fails when one does not hold.
library;

import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';

void check(bool ok, String expectation) {
  if (!ok) throw StateError('example check failed: $expectation');
}

Future<void> main() async {
  // AWS's own example, "GET Object" with a byte range: every input is fixed,
  // the timestamp included, so the signature is the one AWS documents.
  const signer = TomAwsV4Signer(
    credentials: TomAwsCredentials(
      accessKeyId: 'AKIAIOSFODNN7EXAMPLE',
      secretAccessKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
    ),
    region: 'us-east-1',
  );
  final headers = signer.signedHeaders(
    method: 'GET',
    uri: Uri.parse('https://examplebucket.s3.amazonaws.com/test.txt'),
    headers: const {'range': 'bytes=0-9'},
    payloadHash: TomAwsV4Signer.emptyPayloadHash,
    now: DateTime.utc(2013, 5, 24),
  );
  print('x-amz-date:    ${headers['x-amz-date']}');
  print('authorization: ${headers['authorization']}');
  check(
    headers['authorization']!.endsWith(
      'Signature='
      'f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41',
    ),
    'the signature is the one AWS publishes',
  );

  // A credential source is a function asked for every request: here a fixed
  // pair, in production a role's refreshed temporary credentials.
  Future<TomAwsCredentials> source() async => signer.credentials;
  check(
    (await source()).accessKeyId == 'AKIAIOSFODNN7EXAMPLE',
    'a source answers the credentials to sign with',
  );

  // A key file that is not what Google issues is refused at once, permanently:
  // trying again cannot help.
  try {
    TomGoogleServiceAccountCredential.fromJson(
      '{"client_email": "bus@demo.iam.gserviceaccount.com"}',
      scope: TomGoogleServiceAccountCredential.cloudPlatformScope,
    );
    check(false, 'a key file without a private key is refused');
  } on TomCloudCredentialException catch (error) {
    print('refused:       ${error.key} (transient: ${error.isTransient})');
    check(
      error.key == 'cloud_credentials.service_account.bad_json' &&
          !error.isTransient,
      'the refusal is keyed and permanent',
    );
  }
  // A workload proves its AWS identity with a signed, unsent
  // GetCallerIdentity request naming the server it is meant for. Another
  // server refuses it before asking STS, and so does this one once the
  // request is older than its window.
  final proof = TomAwsIdentityProof.create(
    credentials: signer.credentials,
    serverId: 'vault.example',
    now: DateTime.utc(2026, 12, 17, 10),
  );
  Future<String> reason(String serverId, DateTime now) async {
    final verifier = TomAwsCallerIdentityVerifier(
      serverId: serverId,
      clock: () => now,
    );
    try {
      await verifier.verify(proof);
      return 'accepted';
    } on TomWorkloadIdentityException catch (error) {
      return error.reason;
    }
  }

  final otherServer = await reason(
    'billing.example',
    DateTime.utc(2026, 12, 17, 10),
  );
  final tooLate = await reason('vault.example', DateTime.utc(2026, 12, 17, 11));
  print('another server: $otherServer, an hour later: $tooLate');
  check(otherServer == 'server_id', 'a proof for another server is refused');
  check(tooLate == 'expired', 'a proof outside its window is refused');
  print('all checks hold');
}
