import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

void main() {
  group('TomRecordingHttpClient', () {
    test('HC-01: answers from the handler and keeps every request', () async {
      var sent = 0;
      final client = TomRecordingHttpClient(
        (request) async => tomJsonResponse(
          request,
          jsonEncode({'path': request.url.path}),
          statusCode: 201,
        ),
      )..onSend = () => sent++;

      final first = await client.get(Uri.parse('http://test/a'));
      await client.post(Uri.parse('http://test/b'), body: '{}');

      expect(first.statusCode, 201);
      expect(jsonDecode(first.body), {'path': '/a'});
      expect([for (final r in client.requests) r.url.path], ['/a', '/b']);
      expect(client.lastRequest!.method, 'POST');
      expect(sent, 2);
    });

    test('HC-02: the factory hands out the one client', () {
      final client = TomRecordingHttpClient(
        (request) async => tomJsonResponse(request, '{}'),
      );
      final factory = TomRecordingHttpClientFactory(client);
      expect(factory.getClient(), same(client));
      expect(factory, isA<TomHttpClientAbstractFactory>());
      expect(client, isA<http.BaseClient>());
    });
  });
}
