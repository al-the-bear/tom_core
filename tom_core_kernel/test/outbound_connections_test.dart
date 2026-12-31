/// Outbound connections on dart:io: calls through a forward proxy (plain
/// requests in absolute form, `https` through a `CONNECT` tunnel, the no-proxy
/// list, proxy credentials), and the address guard (metadata, loopback and
/// private addresses refused after resolution and on every redirect, the
/// allow list, TLS to the checked address), against a test proxy and test
/// servers.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_kernel/tom_core_kernel_io.dart';

/// A forward proxy on raw sockets: absolute-form requests are forwarded to
/// their host, `CONNECT` opens a tunnel. It records each request head.
class _Proxy {
  _Proxy._(this._server);

  static Future<_Proxy> start() async {
    final proxy = _Proxy._(await ServerSocket.bind('127.0.0.1', 0));
    proxy._server.listen(proxy._handle);
    return proxy;
  }

  final ServerSocket _server;

  /// The request lines received, in order.
  final List<String> requestLines = [];

  /// The `Proxy-Authorization` header of each request, or `null`.
  final List<String?> authorizations = [];

  int get port => _server.port;

  Future<void> close() => _server.close();

  void _handle(Socket client) {
    final buffer = <int>[];
    late StreamSubscription<List<int>> subscription;
    subscription = client.listen((data) async {
      buffer.addAll(data);
      final end = _headEnd(buffer);
      if (end < 0) return;
      subscription.pause();
      final head = latin1.decode(buffer.sublist(0, end));
      final rest = buffer.sublist(end + 4);
      final lines = head.split('\r\n');
      requestLines.add(lines.first);
      authorizations.add(
        lines
            .skip(1)
            .where((l) => l.toLowerCase().startsWith('proxy-authorization:'))
            .map((l) => l.substring(l.indexOf(':') + 1).trim())
            .firstOrNull,
      );
      final [method, target, version] = lines.first.split(' ');
      final Socket upstream;
      if (method == 'CONNECT') {
        final colon = target.lastIndexOf(':');
        upstream = await Socket.connect(
          target.substring(0, colon),
          int.parse(target.substring(colon + 1)),
        );
        client.add(
          latin1.encode('HTTP/1.1 200 Connection established\r\n\r\n'),
        );
        upstream.add(rest);
      } else {
        final url = Uri.parse(target);
        upstream = await Socket.connect(url.host, url.port);
        final headers = lines
            .skip(1)
            .where((l) => !l.toLowerCase().startsWith('proxy-'))
            .join('\r\n');
        upstream
          ..add(
            latin1.encode(
              '$method ${url.path.isEmpty ? '/' : url.path} $version\r\n'
              '$headers\r\n\r\n',
            ),
          )
          ..add(rest);
      }
      upstream.listen(
        client.add,
        onDone: () => client.destroy(),
        onError: (_) => client.destroy(),
      );
      subscription
        ..onData(upstream.add)
        ..onDone(() => upstream.destroy())
        ..resume();
    }, onError: (_) => client.destroy());
  }

  static int _headEnd(List<int> bytes) {
    for (var i = 0; i + 3 < bytes.length; i++) {
      if (bytes[i] == 13 &&
          bytes[i + 1] == 10 &&
          bytes[i + 2] == 13 &&
          bytes[i + 3] == 10) {
        return i;
      }
    }
    return -1;
  }
}

/// A server answering every request with [handler]; counts requests.
class _Server {
  _Server._(this.server);

  static Future<_Server> plain(
    Object address,
    FutureOr<void> Function(HttpRequest) handler,
  ) async {
    final s = _Server._(await HttpServer.bind(address, 0));
    s.server.listen((request) async {
      s.requests++;
      await handler(request);
    });
    return s;
  }

  static Future<_Server> secure(
    FutureOr<void> Function(HttpRequest) handler,
  ) async {
    final context = SecurityContext()
      ..useCertificateChain('test/fixtures/outbound/server.pem')
      ..usePrivateKey('test/fixtures/outbound/server.key');
    final s = _Server._(
      await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, context),
    );
    s.server.listen((request) async {
      s.requests++;
      await handler(request);
    });
    return s;
  }

  final HttpServer server;
  int requests = 0;

  int get port => server.port;

  Future<void> close() => server.close(force: true);
}

Future<void> _ok(HttpRequest request) async {
  request.response.write('hello');
  await request.response.close();
}

SecurityContext _trustingTestCa() =>
    SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificates('test/fixtures/outbound/ca.pem');

Matcher _refused(String reason) => throwsA(
  isA<TomHttpResilienceException>()
      .having((e) => e.key, 'key', 'http.client.address_refused')
      .having((e) => e.parameters?['reason'], 'reason', reason),
);

void main() {
  setUpAll(() {
    final server = TomX509Certificate.fromPem(
      File('test/fixtures/outbound/server.pem').readAsStringSync(),
    );
    if (server.notAfter.isBefore(DateTime.now().toUtc())) {
      fail(
        'test/fixtures/outbound/server.pem expired on ${server.notAfter}: '
        'run make_fixtures.sh in that folder.',
      );
    }
  });

  tearDown(() {
    TomOutboundConnections.reset();
    TomHttpResilience.reset();
  });

  group('the forward proxy', () {
    test('OUT-1: a plain call goes to the proxy in absolute form, with its '
        'credentials', () async {
      final proxy = await _Proxy.start();
      addTearDown(proxy.close);
      final target = await _Server.plain(InternetAddress.loopbackIPv4, _ok);
      addTearDown(target.close);
      TomOutboundConnections.install(
        proxy: TomOutboundProxy(
          url: Uri.parse('http://127.0.0.1:${proxy.port}'),
          username: 'svc',
          password: 's3cret',
        ),
      );
      final client = TomResilientClient();
      addTearDown(client.close);
      final response = await client.get(
        Uri.parse('http://127.0.0.1:${target.port}/hello'),
      );
      expect(response.body, 'hello');
      expect(proxy.requestLines.single, startsWith('GET http://127.0.0.1:'));
      expect(
        proxy.authorizations.single,
        'Basic ${base64.encode(utf8.encode('svc:s3cret'))}',
      );
      expect(target.requests, 1);
    });

    test('OUT-2: an https call goes through a CONNECT tunnel; TLS ends at '
        'the target', () async {
      final proxy = await _Proxy.start();
      addTearDown(proxy.close);
      final target = await _Server.secure(_ok);
      addTearDown(target.close);
      TomOutboundConnections.install(
        proxy: TomOutboundProxy(
          url: Uri.parse('http://127.0.0.1:${proxy.port}'),
        ),
      );
      final client = TomResilientClient(
        TomOutboundConnections.client(context: _trustingTestCa()),
      );
      addTearDown(client.close);
      final response = await client.get(
        Uri.parse('https://localhost:${target.port}/'),
      );
      expect(response.body, 'hello');
      expect(
        proxy.requestLines.single,
        'CONNECT localhost:${target.port} HTTP/1.1',
      );
    });

    test('OUT-3: a host on the no-proxy list is reached directly', () async {
      final proxy = await _Proxy.start();
      addTearDown(proxy.close);
      final target = await _Server.plain(InternetAddress.loopbackIPv4, _ok);
      addTearDown(target.close);
      final settings = TomOutboundProxy(
        url: Uri.parse('http://127.0.0.1:${proxy.port}'),
        noProxy: ['127.0.0.0/8', '.svc.cluster.local', 'localhost'],
      );
      TomOutboundConnections.install(proxy: settings);
      final client = TomResilientClient();
      addTearDown(client.close);
      await client.get(Uri.parse('http://127.0.0.1:${target.port}/'));
      expect(proxy.requestLines, isEmpty);
      expect(
        settings.bypasses(Uri.parse('http://db.svc.cluster.local/')),
        isTrue,
      );
      expect(settings.bypasses(Uri.parse('http://svc.cluster.local/')), isTrue);
      expect(settings.bypasses(Uri.parse('http://example.com/')), isFalse);
      expect(
        settings.findProxy(Uri.parse('https://example.com/')),
        'PROXY 127.0.0.1:${proxy.port}',
      );
    });
  });

  group('the address guard', () {
    test('OUT-4: a metadata service is refused, by address and by name, '
        'before anything is sent', () async {
      final client = TomResilientClient(
        TomOutboundConnections.client(guard: TomAddressGuard()),
      );
      addTearDown(client.close);
      await expectLater(
        client.get(Uri.parse('http://169.254.169.254/latest/meta-data/')),
        _refused('metadata'),
      );
      await expectLater(
        client.get(Uri.parse('http://metadata.google.internal/')),
        _refused('metadata'),
      );
      await expectLater(
        client.get(Uri.parse('http://[fd00:ec2::254]/')),
        _refused('metadata'),
      );
    });

    test('OUT-5: a redirect to 127.0.0.1 is refused, though the first hop '
        'was allowed', () async {
      final final_ = await _Server.plain(InternetAddress.loopbackIPv4, _ok);
      addTearDown(final_.close);
      final _Server first;
      try {
        first = await _Server.plain(InternetAddress.loopbackIPv6, (r) async {
          r.response
            ..statusCode = 302
            ..headers.set('location', 'http://127.0.0.1:${final_.port}/');
          await r.response.close();
        });
      } on SocketException {
        markTestSkipped('no IPv6 loopback here');
        return;
      }
      addTearDown(first.close);
      final client = TomResilientClient(
        TomOutboundConnections.client(guard: TomAddressGuard(allow: ['::1'])),
      );
      addTearDown(client.close);
      await expectLater(
        client.get(Uri.parse('http://[::1]:${first.port}/start')),
        _refused('loopback'),
      );
      expect(first.requests, 1, reason: 'the allowed first hop was called');
      expect(final_.requests, 0, reason: 'the redirect target never was');
    });

    test('OUT-6: every resolved address is checked; the allow list lets '
        'ranges through but a metadata address only by name', () async {
      final guard = TomAddressGuard(
        lookup: (host) async => [
          InternetAddress('93.184.215.14'),
          InternetAddress('10.1.2.3'),
        ],
      );
      await expectLater(guard.resolve('mixed.example'), _refused('private'));
      expect(guard.refusalOf(InternetAddress('8.8.8.8')), isNull);
      expect(guard.refusalOf(InternetAddress('::ffff:127.0.0.1')), 'loopback');
      expect(guard.refusalOf(InternetAddress('192.168.1.1')), 'private');
      expect(guard.refusalOf(InternetAddress('fe80::1')), 'link-local');
      expect(guard.refusalOf(InternetAddress('fd12::1')), 'unique-local');
      expect(guard.refusalOf(InternetAddress('0.0.0.0')), 'unspecified');
      expect(guard.refusalOf(InternetAddress('100.64.0.1')), 'private');
      final allowing = TomAddressGuard(
        allow: ['10.20.0.0/16', '169.254.0.0/16'],
      );
      expect(allowing.refusalOf(InternetAddress('10.20.1.1')), isNull);
      expect(allowing.refusalOf(InternetAddress('10.30.1.1')), 'private');
      expect(allowing.refusalOf(InternetAddress('169.254.10.10')), isNull);
      expect(
        allowing.refusalOf(InternetAddress('169.254.169.254')),
        'metadata',
        reason: 'a range does not let the metadata service through',
      );
      expect(
        TomAddressGuard(
          allow: ['169.254.169.254'],
        ).refusalOf(InternetAddress('169.254.169.254')),
        isNull,
      );
    });

    test('OUT-7: a direct https call connects to the checked address and '
        'verifies the certificate against the host name', () async {
      final target = await _Server.secure(_ok);
      addTearDown(target.close);
      final guard = TomAddressGuard(
        allow: ['127.0.0.1', '::1'],
        lookup: (host) async => [InternetAddress.loopbackIPv4],
      );
      final client = TomResilientClient(
        TomOutboundConnections.client(context: _trustingTestCa(), guard: guard),
      );
      addTearDown(client.close);
      final response = await client.get(
        Uri.parse('https://localhost:${target.port}/'),
      );
      expect(response.body, 'hello');
    });

    test('OUT-8: the installed guard reaches every client made without an '
        'inner one', () async {
      TomOutboundConnections.install(addressGuard: TomAddressGuard());
      final client = TomResilientClient();
      addTearDown(client.close);
      await expectLater(
        client.get(Uri.parse('http://127.0.0.1:9/')),
        _refused('loopback'),
      );
      TomOutboundConnections.reset();
      expect(TomOutboundHttp.clientFactory, isNull);
    });
  });

  group('configuration', () {
    test('OUT-9: proxy and addressGuard are read from the httpClient map; '
        'a wrong shape is refused before anything is installed', () {
      TomOutboundConnections.configure({
        'proxy': {
          'url': 'http://proxy.internal:3128',
          'noProxy': ['localhost'],
          'username': 'u',
          'password': 'p',
        },
        'addressGuard': {
          'enabled': true,
          'allow': ['10.20.0.0/16'],
        },
      });
      expect(TomOutboundConnections.proxy!.url.host, 'proxy.internal');
      expect(
        TomOutboundConnections.proxy!.findProxy(Uri.parse('https://x.io/')),
        'PROXY u:p@proxy.internal:3128',
      );
      expect(
        TomOutboundConnections.addressGuard!.allow.single.text,
        '10.20.0.0/16',
      );
      expect(TomOutboundHttp.clientFactory, isNotNull);

      Matcher invalid = throwsA(
        isA<TomHttpResilienceException>().having(
          (e) => e.key,
          'key',
          'http.client.config.invalid',
        ),
      );
      expect(
        () => TomOutboundConnections.configure({
          'proxy': {'url': 'https://proxy.internal'},
        }),
        invalid,
      );
      expect(
        () => TomOutboundConnections.configure({
          'proxy': {'url': 'http://p:1', 'username': 'only'},
        }),
        invalid,
      );
      expect(
        () => TomOutboundConnections.configure({
          'addressGuard': {
            'allow': ['not-an-address'],
          },
        }),
        invalid,
      );
      expect(
        TomOutboundConnections.proxy!.url.host,
        'proxy.internal',
        reason: 'a refused configuration installs nothing',
      );
      TomOutboundConnections.configure({'addressGuard': false});
      expect(TomOutboundHttp.clientFactory, isNull);
    });
  });

  test('OUT-10: http.Client stays usable as an inner client', () async {
    final target = await _Server.plain(InternetAddress.loopbackIPv4, _ok);
    addTearDown(target.close);
    final client = TomResilientClient(http.Client());
    addTearDown(client.close);
    expect(
      (await client.get(Uri.parse('http://127.0.0.1:${target.port}/'))).body,
      'hello',
    );
  });
}
