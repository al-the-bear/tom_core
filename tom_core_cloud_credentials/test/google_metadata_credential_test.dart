// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The metadata server's token of the workload's service account, against a
/// fake metadata server named by `GCE_METADATA_HOST`: fetched with the
/// `Metadata-Flavor` header, cached until a minute before it expires,
/// renewed after; a refusal, an answer without a token and an unreachable
/// server named.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';

void main() {
  late HttpServer server;
  late String host;
  var fetches = 0;
  var status = 200;
  var body = '';

  setUp(() async {
    fetches = 0;
    status = 200;
    body = '';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    host = '127.0.0.1:${server.port}';
    server.listen((request) async {
      final r = request.response;
      if (request.headers.value('metadata-flavor') != 'Google' ||
          request.uri.path !=
              '/computeMetadata/v1/instance/service-accounts/default/token') {
        r.statusCode = 403;
      } else {
        fetches++;
        r.statusCode = status;
        r.write(
          body.isNotEmpty
              ? body
              : jsonEncode({
                  'access_token': 'demo-token-$fetches',
                  'expires_in': 3600,
                  'token_type': 'Bearer',
                }),
        );
      }
      await r.close();
    });
  });
  tearDown(() => server.close(force: true));

  test('the token is fetched, cached and renewed a minute before it '
      'expires', () async {
    var now = DateTime.utc(2026, 12, 16, 10);
    final c = TomGoogleMetadataCredential(
      environment: {'GCE_METADATA_HOST': host},
      clock: () => now,
    );
    expect(c.host, host);
    expect(await c.token(), 'demo-token-1');
    expect(await c.source(), 'demo-token-1');
    expect(fetches, 1);
    now = now.add(const Duration(minutes: 59, seconds: 30));
    expect(await c.token(), 'demo-token-2');
    c.close();
  });

  test(
    'a refusal, an answer without a token and no server are named',
    () async {
      status = 403;
      final refused = TomGoogleMetadataCredential(
        environment: {'GCE_METADATA_HOST': host},
      );
      await expectLater(
        refused.token(),
        throwsA(
          isA<TomCloudCredentialException>().having(
            (e) => e.key,
            'key',
            'cloud_credentials.gcp_metadata.refused',
          ),
        ),
      );
      status = 200;
      body = '{"token_type": "Bearer"}';
      await expectLater(
        refused.token(),
        throwsA(
          isA<TomCloudCredentialException>().having(
            (e) => e.key,
            'key',
            'cloud_credentials.gcp_metadata.malformed',
          ),
        ),
      );
      refused.close();
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final closed = '127.0.0.1:${probe.port}';
      await probe.close();
      final none = TomGoogleMetadataCredential(
        environment: {'GCE_METADATA_HOST': closed},
      );
      await expectLater(
        none.token(),
        throwsA(
          isA<TomCloudCredentialException>().having(
            (e) => e.key,
            'key',
            'cloud_credentials.gcp_metadata.unreachable',
          ),
        ),
      );
      expect(
        TomGoogleMetadataCredential().host,
        TomGoogleMetadataCredential.defaultMetadataHost,
      );
    },
  );
}
