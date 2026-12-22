/// The protocol-feature extension point: a feature's routes mounted after the
/// endpoints, its authenticators asked after the application's, its
/// transport started with the server — and the basic non-HTTP transport
/// ([TomJsonLineTransport]) reaching an operation through the server's whole
/// pipeline, refused as HTTP refuses it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.dart';
import 'fixtures/reflection_fixture.reflection.dart';

/// A feature with one route, one authenticator and one path item.
class _HelloFeature extends TomProtocolFeature {
  _HelloFeature([this.name = 'hello']);

  @override
  final String name;

  int started = 0;
  int stopped = 0;

  @override
  void mountRoutes(Router router) =>
      router.get('/hello', (Request _) => Response.ok('hello'));

  @override
  List<TomRequestAuthenticator> get authenticators => const [_HelloAuth()];

  @override
  Map<String, Map<String, Object?>> get openApiPaths => const {
    '/hello': {
      'get': {
        'operationId': 'hello',
        'responses': {
          '200': {'description': 'Hello.'},
        },
      },
    },
  };

  @override
  Future<void> start(TomProtocolTransportContext context) async => started++;

  @override
  Future<void> stop() async => stopped++;
}

class _HelloAuth extends TomRequestAuthenticator {
  const _HelloAuth();

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async => null;

  @override
  bool readsAuthorizationScheme(String scheme) => scheme == 'hello';
}

class _AppAuth extends TomRequestAuthenticator {
  const _AppAuth();

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async => null;
}

/// A server configuration whose authentication admits `Bearer writer` as a
/// holder of the things API's role, and nobody else.
class _ServerConfig extends TomBaseServerConfiguration {
  _ServerConfig() : super([]) {
    noSsl = true;
    host = '127.0.0.1';
    isolateCount = 1;
    port = 0;
    authenticationMiddleware = (inner) => (request) {
      final writer = request.headers['authorization'] == 'Bearer writer';
      return runZoned(
        () => inner(request),
        zoneValues: {
          TomPrincipal: TomPrincipal(
            user: TomUser(id: '1', username: writer ? 'writer' : 'anonymous'),
            authenticated: writer,
            aci: TomAccessControlInformation(
              roles: writer ? ['fixture-things-writer'] : const [],
            ),
          ),
        },
      );
    };
  }

  @override
  void setValues(Map<String, Object?> values) {}
}

void main() {
  setUpAll(() {
    initializeReflection();
    registerFixtureAccessApi();
  });

  tearDown(() {
    TomProtocolFeatures.reset();
    TomRequestAuthenticators.reset();
    TomBean.resetBeanContext();
  });

  group('TomProtocolFeatures', () {
    test('PF-1: a feature\'s routes are mounted after the endpoints', () async {
      TomProtocolFeatures.install([_HelloFeature()]);
      final router = TomEndpointRouting().initializeRouter();
      final response = await router.call(
        Request('GET', Uri.parse('http://localhost/hello')),
      );
      expect(response.statusCode, 200);
      expect(await response.readAsString(), 'hello');
    });

    test('PF-2: its authenticators are asked after the application\'s, and '
        'an application installing its own keeps them', () {
      TomProtocolFeatures.install([_HelloFeature()]);
      TomRequestAuthenticators.install(const [_AppAuth()]);
      expect(TomRequestAuthenticators.current, [
        isA<_AppAuth>(),
        isA<_HelloAuth>(),
      ]);
      expect(TomRequestAuthenticators.readsScheme('Hello'), isTrue);
      TomProtocolFeatures.reset();
      expect(TomRequestAuthenticators.current, [isA<_AppAuth>()]);
      expect(TomRequestAuthenticators.readsScheme('hello'), isFalse);
    });

    test('PF-3: two features of one name are refused under '
        'protocol_feature.install.duplicate_name', () {
      expect(
        () => TomProtocolFeatures.install([_HelloFeature(), _HelloFeature()]),
        throwsA(
          isA<TomServerException>().having(
            (e) => e.key,
            'key',
            'protocol_feature.install.duplicate_name',
          ),
        ),
      );
      expect(TomProtocolFeatures.current, isEmpty);
    });

    test('PF-4: startAll and stopAll run every feature\'s transport', () async {
      final a = _HelloFeature('a');
      final b = _HelloFeature('b');
      TomProtocolFeatures.install([a, b]);
      await TomProtocolFeatures.startAll(
        TomProtocolTransportContext((_) => Response.ok('')),
      );
      await TomProtocolFeatures.stopAll();
      expect([a.started, a.stopped, b.started, b.stopped], [1, 1, 1, 1]);
    });
  });

  group('TomJsonLineTransport', () {
    late HttpServer server;
    late TomJsonLineTransport transport;
    late Socket socket;
    late StreamIterator<String> answers;

    setUp(() async {
      FixtureThingsService.things.clear();
      transport = TomJsonLineTransport();
      TomProtocolFeatures.install([transport]);
      server = await TomServer(_ServerConfig()).start();
      socket = await Socket.connect('127.0.0.1', transport.boundPort!);
      answers = StreamIterator(
        socket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter()),
      );
    });

    tearDown(() async {
      await answers.cancel();
      socket.destroy();
      await TomProtocolFeatures.stopAll();
      await server.close(force: true);
    });

    Future<Map<String, Object?>> call(Object request) async {
      socket.writeln(request is String ? request : jsonEncode(request));
      await socket.flush();
      expect(await answers.moveNext(), isTrue);
      return jsonDecode(answers.current) as Map<String, Object?>;
    }

    test('PF-5: a call reaches the operation through the server\'s pipeline '
        'and answers its status and body', () async {
      final answer = await call({
        'id': 7,
        'api': fixtureThingsApiId,
        'operation': 'saveThing',
        'token': 'writer',
        'body': {'id': 'x', 'name': 'Xylophone'},
      });
      expect(answer['id'], 7);
      expect(answer['status'], 200);
      expect((answer['body'] as Map)['created'], isTrue);
      expect(FixtureThingsService.things['x'], ('Xylophone', 1));
    });

    test(
      'PF-6: a caller the operation refuses gets the 404 HTTP gives it',
      () async {
        final answer = await call({
          'api': fixtureThingsApiId,
          'operation': 'saveThing',
          'body': {'id': 'x', 'name': 'Xylophone'},
        });
        expect(answer['status'], 404);
        expect(FixtureThingsService.things, isEmpty);
      },
    );

    test('PF-7: a malformed line or an unknown operation is answered, and '
        'the connection stays open', () async {
      expect((await call('not json'))['status'], 400);
      expect((await call({'id': 1, 'api': 'x'}))['status'], 400);
      final unknown = await call({'id': 2, 'api': 'nope', 'operation': 'x'});
      expect(unknown['status'], 404);
      expect(unknown['error'], 'apis.api.not_found');
      final ok = await call({
        'api': fixtureThingsApiId,
        'operation': 'saveThing',
        'token': 'writer',
        'body': {'id': 'y', 'name': 'Yo-yo'},
      });
      expect(ok['status'], 200);
    });
  });
}
