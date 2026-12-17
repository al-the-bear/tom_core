// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Azure credentials against a scripted Entra ID and managed-identity
/// endpoint: a token reused until shortly before it expires, the request
/// each credential makes, a scope or resource of the caller's choosing, and
/// the failures, transient or not.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

Matcher _failed({required bool transient}) => throwsA(
  isA<TomCloudCredentialException>()
      .having((e) => e.key, 'key', 'cloud_credentials.azure.token_failed')
      .having((e) => e.isTransient, 'isTransient', transient),
);

void main() {
  test('AZ-01: a client-secret token is reused until shortly before it '
      'expires', () async {
    var now = DateTime.utc(2026);
    var fetched = 0;
    late http.Request seen;
    final credential = TomAzureClientSecretCredential(
      tenantId: 't',
      clientId: 'c',
      clientSecret: 's',
      clock: () => now,
    );
    final client = MockClient((request) async {
      seen = request;
      fetched++;
      return _json({'access_token': 'tok-$fetched', 'expires_in': 3600});
    });
    expect(await credential.token(client), 'tok-1');
    expect(
      seen.url.toString(),
      'https://login.microsoftonline.com/t/oauth2/v2.0/token',
    );
    expect(seen.bodyFields, {
      'grant_type': 'client_credentials',
      'client_id': 'c',
      'client_secret': 's',
      'scope': tomAzureKeyVaultScope,
    });
    now = now.add(const Duration(minutes: 50));
    expect(await credential.token(client), 'tok-1');
    now = now.add(const Duration(minutes: 6));
    expect(await credential.token(client), 'tok-2');
    credential.invalidate();
    expect(await credential.token(client), 'tok-3');
  });

  test('AZ-02: another scope, and a short-lived token renewed at half its '
      'life', () async {
    var now = DateTime.utc(2026);
    var fetched = 0;
    final credential = TomAzureClientSecretCredential(
      tenantId: 't',
      clientId: 'c',
      clientSecret: 's',
      scope: 'https://storage.azure.com/.default',
      clock: () => now,
    );
    final client = MockClient((request) async {
      expect(request.bodyFields['scope'], 'https://storage.azure.com/.default');
      fetched++;
      return _json({'access_token': 'tok-$fetched', 'expires_in': 600});
    });
    await credential.token(client);
    now = now.add(const Duration(minutes: 4));
    expect(await credential.token(client), 'tok-1');
    now = now.add(const Duration(minutes: 2));
    expect(await credential.token(client), 'tok-2');
  });

  test('AZ-03: a managed identity asks the instance metadata endpoint, or '
      "App Service's", () async {
    late http.Request seen;
    final client = MockClient((request) async {
      seen = request;
      return _json({'access_token': 'mi', 'expires_on': '9999999999'});
    });
    await TomAzureManagedIdentityCredential(clientId: 'uai').token(client);
    expect(seen.url.host, '169.254.169.254');
    expect(seen.headers['metadata'], 'true');
    expect(seen.url.queryParameters['resource'], tomAzureKeyVaultResource);
    expect(seen.url.queryParameters['client_id'], 'uai');
    expect(seen.url.queryParameters['api-version'], '2018-02-01');
    await TomAzureManagedIdentityCredential(
      resource: 'https://management.azure.com/',
      environment: {
        'IDENTITY_ENDPOINT': 'http://localhost:42356/msi/token',
        'IDENTITY_HEADER': 'h',
      },
    ).token(client);
    expect(seen.url.port, 42356);
    expect(seen.headers['x-identity-header'], 'h');
    expect(seen.url.queryParameters['api-version'], '2019-08-01');
    expect(
      seen.url.queryParameters['resource'],
      'https://management.azure.com/',
    );
  });

  test('AZ-04: a static token is answered as it is', () async {
    final credential = TomAzureStaticTokenCredential('given');
    expect(await credential.token(MockClient((_) async => _json({}))), 'given');
    credential.invalidate();
  });

  test('AZ-05: refusals are permanent, 429, 5xx and an unreachable '
      'endpoint transient', () async {
    await expectLater(
      TomAzureManagedIdentityCredential().token(
        MockClient((_) async => _json({}, 400)),
      ),
      _failed(transient: false),
    );
    await expectLater(
      TomAzureManagedIdentityCredential().token(
        MockClient((_) async => _json({'token_type': 'Bearer'})),
      ),
      _failed(transient: false),
    );
    for (final status in [429, 503]) {
      await expectLater(
        TomAzureManagedIdentityCredential().token(
          MockClient((_) async => _json({}, status)),
        ),
        _failed(transient: true),
      );
    }
    await expectLater(
      TomAzureManagedIdentityCredential().token(
        MockClient((_) async => throw http.ClientException('down')),
      ),
      _failed(transient: true),
    );
  });
}
