// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// AKS workload identity: the federated token the cluster projects into a pod,
/// exchanged at a fake Entra ID for a token of the pod's own identity; the
/// token reused until shortly before it expires, the projected file read again
/// for every exchange; the default chain preferring it over the managed
/// identity, whose user-assigned client id `AZURE_CLIENT_ID` selects.
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

/// The variables AKS workload identity injects into a pod.
const Map<String, String> _aks = {
  'AZURE_FEDERATED_TOKEN_FILE':
      '/var/run/secrets/azure/tokens/azure-identity-token',
  'AZURE_CLIENT_ID': 'app-of-the-pod',
  'AZURE_TENANT_ID': 'contoso',
  'AZURE_AUTHORITY_HOST': 'https://login.microsoftonline.com/',
};

const String _jwtBearer =
    'urn:ietf:params:oauth:client-assertion-type:jwt-bearer';

void main() {
  test('AW-01: the projected token is exchanged for one of the pod\'s '
      'identity, reused until shortly before it expires, and the file is '
      'read again for every exchange', () async {
    var now = DateTime.utc(2026, 12, 23, 12);
    var projected = 'projected-1';
    final reads = <String>[];
    final seen = <http.Request>[];
    final credential = TomAzureWorkloadIdentityCredential.fromEnvironment(
      _aks,
      readFile: (path) async {
        reads.add(path);
        return '$projected\n';
      },
      clock: () => now,
    )!;
    final client = MockClient((request) async {
      seen.add(request);
      return _json({
        'access_token': 'entra-${seen.length}',
        'expires_in': 3600,
      });
    });

    expect(await credential.token(client), 'entra-1');
    expect(
      seen.single.url.toString(),
      'https://login.microsoftonline.com/contoso/oauth2/v2.0/token',
    );
    expect(seen.single.method, 'POST');
    expect(seen.single.bodyFields, {
      'grant_type': 'client_credentials',
      'client_id': 'app-of-the-pod',
      'client_assertion_type': _jwtBearer,
      'client_assertion': 'projected-1',
      'scope': tomAzureKeyVaultScope,
    });

    now = now.add(const Duration(minutes: 50));
    expect(await credential.token(client), 'entra-1');
    expect(reads, hasLength(1), reason: 'a cached token reads no file');

    // The kubelet rotated the projected token.
    projected = 'projected-2';
    now = now.add(const Duration(minutes: 6));
    expect(await credential.token(client), 'entra-2');
    expect(seen.last.bodyFields['client_assertion'], 'projected-2');
    expect(reads, [
      _aks['AZURE_FEDERATED_TOKEN_FILE'],
      _aks['AZURE_FEDERATED_TOKEN_FILE'],
    ]);

    credential.invalidate();
    expect(await credential.token(client), 'entra-3');
  });

  test('AW-02: without the token file, the client id or the tenant there is '
      'no workload identity; the authority host is optional and may lack '
      'its trailing slash', () async {
    for (final missing in [
      'AZURE_FEDERATED_TOKEN_FILE',
      'AZURE_CLIENT_ID',
      'AZURE_TENANT_ID',
    ]) {
      final env = Map.of(_aks)..remove(missing);
      expect(
        TomAzureWorkloadIdentityCredential.fromEnvironment(env),
        isNull,
        reason: missing,
      );
      expect(
        TomAzureWorkloadIdentityCredential.fromEnvironment({
          ...env,
          missing: '',
        }),
        isNull,
        reason: '$missing empty',
      );
    }
    final defaulted = TomAzureWorkloadIdentityCredential.fromEnvironment(
      Map.of(_aks)..remove('AZURE_AUTHORITY_HOST'),
    )!;
    expect(
      defaulted.authorityHost.toString(),
      'https://login.microsoftonline.com/',
    );
    final sovereign = TomAzureWorkloadIdentityCredential.fromEnvironment({
      ..._aks,
      'AZURE_AUTHORITY_HOST': 'https://login.microsoftonline.us',
    }, readFile: (_) async => 'projected')!;
    late Uri asked;
    await sovereign.token(
      MockClient((request) async {
        asked = request.url;
        return _json({'access_token': 'x', 'expires_in': 3600});
      }),
    );
    expect(
      asked.toString(),
      'https://login.microsoftonline.us/contoso/oauth2/v2.0/token',
    );
  });

  test(
    'AW-03: the default chain prefers workload identity; without it, the '
    'managed identity, the user-assigned one AZURE_CLIENT_ID names',
    () async {
      final pod = TomAzureCredential.fromEnvironment(
        _aks,
        resource: 'https://storage.azure.com',
        readFile: (_) async => 'projected',
      );
      expect(pod, isA<TomAzureWorkloadIdentityCredential>());
      expect(
        (pod as TomAzureWorkloadIdentityCredential).scope,
        'https://storage.azure.com/.default',
      );

      final node = TomAzureCredential.fromEnvironment({
        'AZURE_CLIENT_ID': 'user-assigned',
      });
      expect(node, isA<TomAzureManagedIdentityCredential>());
      late http.Request seen;
      await node.token(
        MockClient((request) async {
          seen = request;
          return _json({'access_token': 'mi', 'expires_in': 3600});
        }),
      );
      expect(seen.url.host, '169.254.169.254');
      expect(seen.url.queryParameters['client_id'], 'user-assigned');
      expect(seen.url.queryParameters['resource'], tomAzureKeyVaultResource);
      expect(seen.headers['Metadata'], 'true');

      final systemIdentity = TomAzureCredential.fromEnvironment(const {});
      expect(
        (systemIdentity as TomAzureManagedIdentityCredential).clientId,
        isNull,
      );
      expect(
        TomAzureManagedIdentityCredential(
          clientId: 'given',
          environment: const {'AZURE_CLIENT_ID': 'other'},
        ).clientId,
        'given',
        reason: 'a client id the caller names wins over the variable',
      );
      expect(
        tomAzureScopeOf('https://vault.azure.net/'),
        tomAzureKeyVaultScope,
      );
    },
  );

  test('AW-04: an unreadable or empty token file is a permanent failure; a '
      'refused exchange is the token failure', () async {
    Matcher unreadable() => throwsA(
      isA<TomCloudCredentialException>()
          .having(
            (e) => e.key,
            'key',
            'cloud_credentials.azure.federated_token_unreadable',
          )
          .having((e) => e.isTransient, 'isTransient', false),
    );
    final never = MockClient((_) async => fail('no exchange without a token'));
    await expectLater(
      TomAzureWorkloadIdentityCredential.fromEnvironment(
        _aks,
        readFile: (_) async => throw const FileSystemException('gone'),
      )!.token(never),
      unreadable(),
    );
    await expectLater(
      TomAzureWorkloadIdentityCredential.fromEnvironment(
        _aks,
        readFile: (_) async => '  \n',
      )!.token(never),
      unreadable(),
    );
    await expectLater(
      TomAzureWorkloadIdentityCredential.fromEnvironment(
        _aks,
        readFile: (_) async => 'projected',
      )!.token(
        MockClient((_) async => _json({'error': 'invalid_client'}, 401)),
      ),
      throwsA(
        isA<TomCloudCredentialException>()
            .having((e) => e.key, 'key', 'cloud_credentials.azure.token_failed')
            .having((e) => e.isTransient, 'isTransient', false),
      ),
    );
  });

  test('AW-05: a pod\'s token through the default chain from a fake Entra ID '
      'over HTTP, the token read from a file on disk', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dir = await Directory.systemTemp.createTemp('tom_azure_wi_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final tokenFile = File('${dir.path}/azure-identity-token')
      ..writeAsStringSync('projected-on-disk');
    final asked = <Map<String, String>>[];
    server.listen((request) async {
      final body = Uri.splitQueryString(
        await utf8.decoder.bind(request).join(),
      );
      asked.add({'path': request.uri.path, ...body});
      final ok =
          request.uri.path == '/contoso/oauth2/v2.0/token' &&
          body['client_assertion'] == 'projected-on-disk' &&
          body['client_assertion_type'] == _jwtBearer;
      request.response
        ..statusCode = ok ? 200 : 400
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode(
            ok
                ? {
                    'access_token': 'token-of-app-of-the-pod',
                    'expires_in': 3599,
                  }
                : {'error': 'invalid_request'},
          ),
        );
      await request.response.close();
    });

    final credential = TomAzureCredential.fromEnvironment({
      ..._aks,
      'AZURE_FEDERATED_TOKEN_FILE': tokenFile.path,
      'AZURE_AUTHORITY_HOST': 'http://127.0.0.1:${server.port}/',
    });
    final client = http.Client();
    addTearDown(client.close);
    expect(await credential.token(client), 'token-of-app-of-the-pod');
    expect(asked.single['client_id'], 'app-of-the-pod');
    expect(asked.single['scope'], tomAzureKeyVaultScope);
  });
}
