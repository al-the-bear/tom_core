/// AWS Signature Version 4, held to the published test vectors.
///
/// The algorithm is published with official examples, so the signer is
/// verified against them rather than against a live endpoint.
library;

import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';

/// Credentials from AWS's own signing examples.
const TomAwsCredentials _exampleCredentials = TomAwsCredentials(
  accessKeyId: 'AKIAIOSFODNN7EXAMPLE',
  secretAccessKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
);

void main() {
  group('TomAwsV4Signer', () {
    test('derives the published signing key', () {
      // AWS docs, "Examples of how to derive a signing key": the one vector
      // that isolates the key derivation from the request canonicalisation.
      const signer = TomAwsV4Signer(
        credentials: TomAwsCredentials(
          accessKeyId: 'AKIDEXAMPLE',
          secretAccessKey: 'wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY',
        ),
        region: 'us-east-1',
        service: 'iam',
      );
      final hex = [
        for (final b in signer.signingKey('20120215'))
          b.toRadixString(16).padLeft(2, '0'),
      ].join();
      expect(
        hex,
        'f4780e2d9f65fa895f9c67b32ce1baf0b0d8a43505a000a1a9e090d414db404d',
      );
    });

    test('signs the published S3 GET Object example', () {
      // AWS docs, "Signature Calculations … Transferring Payload in a Single
      // Chunk", Example: GET Object. Every input is fixed — including the
      // timestamp, which is why [signedHeaders] takes one.
      const signer = TomAwsV4Signer(
        credentials: _exampleCredentials,
        region: 'us-east-1',
      );
      final headers = signer.signedHeaders(
        method: 'GET',
        uri: Uri.parse('https://examplebucket.s3.amazonaws.com/test.txt'),
        headers: const {'range': 'bytes=0-9'},
        payloadHash: TomAwsV4Signer.emptyPayloadHash,
        now: DateTime.utc(2013, 5, 24),
      );
      expect(headers['x-amz-date'], '20130524T000000Z');
      expect(headers['host'], 'examplebucket.s3.amazonaws.com');
      expect(
        headers['authorization'],
        'AWS4-HMAC-SHA256 '
        'Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, '
        'SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, '
        'Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c603'
        '6bdb41',
      );
    });

    test('carries a session token into the signed headers', () {
      const signer = TomAwsV4Signer(
        credentials: TomAwsCredentials(
          accessKeyId: 'id',
          secretAccessKey: 'secret',
          sessionToken: 'token-value',
        ),
        region: 'eu-central-1',
      );
      final headers = signer.signedHeaders(
        method: 'GET',
        uri: Uri.parse('https://s3.example.com/b/k'),
        headers: const {},
        payloadHash: TomAwsV4Signer.emptyPayloadHash,
      );
      expect(headers['x-amz-security-token'], 'token-value');
      expect(
        headers['authorization'],
        contains(
          'SignedHeaders=host;x-amz-content-sha256;'
          'x-amz-date;x-amz-security-token',
        ),
      );
    });

    test('canonicalises paths, queries and reserved characters', () {
      expect(
        TomAwsV4Signer.canonicalPath(Uri.parse('https://h/a/b c/d')),
        '/a/b%20c/d',
      );
      expect(TomAwsV4Signer.canonicalPath(Uri.parse('https://h')), '/');
      expect(
        TomAwsV4Signer.canonicalQuery(
          Uri.parse('https://h/k?uploadId=7&partNumber=2'),
        ),
        'partNumber=2&uploadId=7',
      );
      // An empty value still signs with its `=`, which is what `?uploads` is.
      expect(
        TomAwsV4Signer.canonicalQuery(Uri.parse('https://h/k?uploads=')),
        'uploads=',
      );
      // Stricter than Uri.encodeComponent, which leaves these alone.
      expect(TomAwsV4Signer.encodeRfc3986("a!*'()b"), 'a%21%2A%27%28%29b');
      expect(
        TomAwsV4Signer.hashPayload(const []),
        TomAwsV4Signer.emptyPayloadHash,
      );
    });

    test('a repeated query parameter signs every value, in order', () {
      // SigV4 canonicalises *every* parameter, sorted by name and then by
      // value. Reading `uri.queryParameters` — a `Map<String, String>` — keeps
      // only the last value of a repeated name, so `?x=2&x=1` would be signed
      // over `x=1` alone while both were sent, and the store would answer
      // SignatureDoesNotMatch with nothing in this module able to say why.
      //
      // Latent rather than live: no request this store issues repeats a name.
      // It is pinned because `canonicalQuery` is a public static documented as
      // a SigV4 implementation, so the caller who first repeats one will be
      // someone signing a request this module never makes.
      expect(
        TomAwsV4Signer.canonicalQuery(Uri.parse('https://h/k?x=2&x=1')),
        'x=1&x=2',
      );

      // Sorted by value, not left in the order they were written — which is
      // the half of the rule a single repeated pair cannot distinguish, since
      // `x=1&x=2` is both the sorted order and the insertion order above.
      expect(
        TomAwsV4Signer.canonicalQuery(Uri.parse('https://h/k?b=1&a=2&a=1')),
        'a=1&a=2&b=1',
      );

      // An empty value is a value: it sorts first and keeps its `=`. This is
      // the case a naive rewrite drops — and dropping it would break every
      // multipart upload, whose initiate call is `?uploads` and nothing else.
      expect(
        TomAwsV4Signer.canonicalQuery(Uri.parse('https://h/k?x=1&x=')),
        'x=&x=1',
      );

      // Encoded before being compared, so the sort is over the bytes the
      // server re-derives rather than over what Dart decoded them into.
      expect(
        TomAwsV4Signer.canonicalQuery(Uri.parse('https://h/k?x=b%20c&x=b!')),
        'x=b%20c&x=b%21',
      );
    });
  });
}
