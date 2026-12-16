// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The role credentials of an ECS task and an EC2 instance, against a fake
/// of each endpoint: fetched, cached until five minutes before they expire,
/// renewed after; a missing role, an unreachable endpoint, a refusal and an
/// answer without JSON named.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';

void main() {
  late HttpServer server;
  late Uri base;
  var fetches = 0;
  var role = 'demo-role';
  var expires = DateTime.utc(2026, 12, 16, 12);

  setUp(() async {
    fetches = 0;
    role = 'demo-role';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((request) async {
      final r = request.response;
      final path = request.uri.path;
      Map<String, Object?> creds() => {
        'AccessKeyId': 'AKIADEMO$fetches',
        'SecretAccessKey': 'demo-secret',
        'Token': 'demo-session-token',
        'Expiration': expires.toIso8601String(),
      };
      if (path == '/latest/api/token' && request.method == 'PUT') {
        r.write('demo-imds-token');
      } else if (request.headers.value('x-aws-ec2-metadata-token') !=
              'demo-imds-token' &&
          path.startsWith('/latest/meta-data')) {
        r.statusCode = 401;
      } else if (path == '/latest/meta-data/iam/security-credentials/') {
        r.write(role);
      } else if (path ==
          '/latest/meta-data/iam/security-credentials/demo-role') {
        fetches++;
        r.write(jsonEncode(creds()));
      } else if (path == '/v2/credentials/refused') {
        r.statusCode = 403;
      } else if (path == '/v2/credentials/garbled') {
        r.write('not json');
      } else if (path == '/v2/credentials/task') {
        fetches++;
        r.write(jsonEncode(creds()));
      } else {
        r.statusCode = 404;
      }
      await r.close();
    });
  });
  tearDown(() => server.close(force: true));

  test('an instance\'s role credentials through IMDSv2, cached until five '
      'minutes before they expire', () async {
    var now = DateTime.utc(2026, 12, 16, 11);
    final source = TomAwsRoleCredentials(
      metadataEndpoint: base,
      clock: () => now,
    );
    final first = await source.current();
    expect(first.accessKeyId, 'AKIADEMO1');
    expect(first.sessionToken, 'demo-session-token');
    expect((await source.current()).accessKeyId, 'AKIADEMO1');
    expect(fetches, 1);
    now = DateTime.utc(2026, 12, 16, 11, 56);
    expect((await source.current()).accessKeyId, 'AKIADEMO2');
    source.close();
  });

  test('a task\'s role credentials through the container endpoint', () async {
    final source = TomAwsRoleCredentials(
      environment: {
        'AWS_CONTAINER_CREDENTIALS_RELATIVE_URI': '/v2/credentials/task',
      },
      containerEndpoint: base,
      clock: () => DateTime.utc(2026, 12, 16, 11),
    );
    expect(
      TomAwsRoleCredentials.inContainer({
        'AWS_CONTAINER_CREDENTIALS_RELATIVE_URI': '/x',
      }),
      isTrue,
    );
    expect((await source.source()).accessKeyId, 'AKIADEMO1');
    source.close();
  });

  test('no role, and no endpoint, are named', () async {
    role = '';
    final noRole = TomAwsRoleCredentials(metadataEndpoint: base);
    await expectLater(
      noRole.current(),
      throwsA(
        isA<TomCloudCredentialException>().having(
          (e) => e.key,
          'key',
          'cloud_credentials.aws_role.no_role',
        ),
      ),
    );
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final closed = Uri.parse('http://127.0.0.1:${probe.port}');
    await probe.close();
    final none = TomAwsRoleCredentials(metadataEndpoint: closed);
    await expectLater(
      none.current(),
      throwsA(
        isA<TomCloudCredentialException>().having(
          (e) => e.key,
          'key',
          'cloud_credentials.aws_role.unreachable',
        ),
      ),
    );
  });

  test('a refused request and an answer without JSON are named', () async {
    for (final (path, key) in [
      ('/v2/credentials/refused', 'cloud_credentials.aws_role.refused'),
      ('/v2/credentials/garbled', 'cloud_credentials.aws_role.malformed'),
    ]) {
      final source = TomAwsRoleCredentials(
        environment: {'AWS_CONTAINER_CREDENTIALS_RELATIVE_URI': path},
        containerEndpoint: base,
      );
      await expectLater(
        source.current(),
        throwsA(
          isA<TomCloudCredentialException>().having((e) => e.key, 'key', key),
        ),
        reason: path,
      );
      source.close();
    }
  });
}
