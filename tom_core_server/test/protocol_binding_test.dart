/// One operation served by its contract and as a resource: the fixture's
/// `saveThing` at `POST /fixture-things/saveThing` and, through its
/// [TomApiBinding], at `PUT /v1/things/{id}` — `201` with a `Location` when it
/// created the thing, `204` when it replaced it, the version as the `ETag`,
/// `If-Match` compared by the operation (`412`), `406` on an unacceptable
/// `Accept`, problem+json errors — with the operation's access, audit and rate
/// limits on both routes.
library;

import 'dart:async';
import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.dart';
import 'fixtures/reflection_fixture.reflection.dart';

Request _request(
  String method,
  String path, {
  Object? body,
  Map<String, String> headers = const {},
}) => Request(
  method,
  Uri.parse('http://localhost$path'),
  body: body == null ? null : jsonEncode(body),
  headers: {'content-type': 'application/json', ...headers},
  context: {TomRequestLogInfo.contextName: TomRequestLogInfo()},
);

T _asWriter<T>(T Function() body, {List<String> roles = const []}) => runZoned(
  body,
  zoneValues: {
    TomPrincipal: TomPrincipal(
      user: TomUser(id: '1', username: 'writer'),
      authenticated: true,
      aci: TomAccessControlInformation(
        roles: roles.isEmpty ? ['fixture-things-writer'] : roles,
      ),
    ),
  },
);

Future<Map<String, Object?>> _json(Response response) async =>
    jsonDecode(await response.readAsString()) as Map<String, Object?>;

void main() {
  late Router router;

  setUpAll(() {
    initializeReflection();
    registerFixtureAccessApi();
  });

  setUp(() {
    TomBean.resetBeanContext();
    FixtureThingsService.things.clear();
    FixtureThingsService.calls = 0;
    router = TomEndpointRouting().initializeRouter();
  });

  tearDown(() {
    TomBean.resetBeanContext();
    TomRateLimits.reset();
    TomAuditTrail.uninstall();
  });

  Future<Response> put(
    String id,
    String name, {
    Map<String, String> headers = const {},
    List<String> roles = const [],
  }) => _asWriter(
    () => router.call(
      _request('PUT', '/v1/things/$id', body: {'name': name}, headers: headers),
    ),
    roles: roles,
  );

  test('PB-0: a path capture is bound percent-decoded; one that is not valid '
      'percent-encoding is taken as written', () {
    expect(TomEndpointHandler.decodePathParameter('t%201'), 't 1');
    expect(TomEndpointHandler.decodePathParameter('a%2Fb'), 'a/b');
    expect(TomEndpointHandler.decodePathParameter('plain'), 'plain');
    expect(TomEndpointHandler.decodePathParameter('50%'), '50%');
  });

  test('PB-0b: a Location capture neither the result nor the request names '
      'is refused under endpoint_pipeline.binding.location_unfilled', () {
    expect(
      TomBindingResponses.fillTemplate(
        '/v1/things/{id}/{part}',
        {'id': 'a b'},
        const {'part': 'x%2Fy'},
      ),
      '/v1/things/a%20b/x%2Fy',
    );
    expect(
      () => TomBindingResponses.fillTemplate('/v1/{missing}', {}, const {}),
      throwsA(
        isA<TomEndpointHandlerException>().having(
          (e) => e.key,
          'key',
          'endpoint_pipeline.binding.location_unfilled',
        ),
      ),
    );
  });

  group('the operation contract', () {
    test('PB-1: POST /fixture-things/saveThing answers the result in a 200, '
        'with no Location or ETag', () async {
      final response = await _asWriter(
        () => router.call(
          _request(
            'POST',
            '/fixture-things/saveThing',
            body: {'id': 'a', 'name': 'Anvil'},
          ),
        ),
      );
      expect(response.statusCode, 200);
      expect(response.headers['location'], isNull);
      expect(response.headers['etag'], isNull);
      final body = await _json(response);
      expect(body['id'], 'a');
      expect(body['created'], isTrue);
    });
  });

  group('the PUT binding', () {
    test('PB-2: creating answers 201 with the Location, the ETag and the '
        'result', () async {
      final response = await put('t 1', 'Teapot');
      expect(response.statusCode, 201);
      expect(response.headers['location'], '/v1/things/t%201');
      expect(response.headers['etag'], '"1"');
      expect(response.headers['content-type'], contains('application/json'));
      final body = await _json(response);
      expect(body['id'], 't 1', reason: 'the {id} capture binds the DTO');
      expect(body['name'], 'Teapot');
      expect(body['version'], 1);
    });

    test('PB-3: replacing with the current If-Match answers 204 with the next '
        'ETag and no body', () async {
      await put('t1', 'Teapot');
      final response = await put('t1', 'Kettle', headers: {'if-match': '"1"'});
      expect(response.statusCode, 204);
      expect(response.headers['etag'], '"2"');
      expect(response.headers['location'], isNull);
      expect(await response.readAsString(), isEmpty);
      expect(FixtureThingsService.things['t1'], ('Kettle', 2));
    });

    test('PB-4: a stale If-Match answers 412 as a problem document', () async {
      await put('t1', 'Teapot');
      await put('t1', 'Kettle', headers: {'if-match': '"1"'});
      final response = await put('t1', 'Pan', headers: {'if-match': '"1"'});
      expect(response.statusCode, 412);
      expect(response.headers['content-type'], tomProblemJsonMediaType);
      final body = await _json(response);
      expect(
        body['type'],
        'urn:tom:error:crud_repository.save.version_conflict',
      );
      expect(body['title'], 'Precondition Failed');
      expect(body['status'], 412);
      expect(FixtureThingsService.things['t1'], ('Kettle', 2));
    });

    test('PB-5: an If-Match naming no single strong tag answers 412 without '
        'calling the operation; * imposes no version', () async {
      await put('t1', 'Teapot');
      for (final ifMatch in ['W/"1"', '"1", "2"', '1']) {
        final calls = FixtureThingsService.calls;
        final response = await put('t1', 'Pan', headers: {'if-match': ifMatch});
        expect(response.statusCode, 412, reason: ifMatch);
        expect(
          (await _json(response))['errorKey'],
          TomBindingResponses.ifMatchUnreadableKey,
        );
        expect(FixtureThingsService.calls, calls, reason: ifMatch);
      }
      final any = await put('t1', 'Pan', headers: {'if-match': '*'});
      expect(any.statusCode, 204);
    });

    test('PB-6: an Accept admitting nothing the binding produces answers 406 '
        'as a problem document; a matching range is served', () async {
      for (final accept in ['text/html', 'application/json;q=0, text/*']) {
        final response = await put('t1', 'Teapot', headers: {'accept': accept});
        expect(response.statusCode, 406, reason: accept);
        expect(response.headers['content-type'], tomProblemJsonMediaType);
        expect(
          (await _json(response))['type'],
          'urn:tom:error:${TomBindingResponses.notAcceptableKey}',
        );
      }
      expect(FixtureThingsService.calls, 0);
      for (final accept in ['application/*', '*/*', 'application/json']) {
        FixtureThingsService.things.clear();
        final response = await put('t1', 'Teapot', headers: {'accept': accept});
        expect(response.statusCode, 201, reason: accept);
      }
    });

    test('PB-7: an error key the binding maps answers its status as a problem '
        'document', () async {
      final response = await put('t1', '');
      expect(response.statusCode, 422);
      expect(response.headers['content-type'], tomProblemJsonMediaType);
      expect(
        (await _json(response))['errorKey'],
        'fixture.things.name_missing',
      );
    });

    test('PB-8: a version conflict without an If-Match is a 409', () async {
      // The operation compares the version the body states; the caller sent
      // no precondition, so the conflict is not a failed one.
      await put('t1', 'Teapot');
      final response = await _asWriter(
        () => router.call(
          _request(
            'PUT',
            '/v1/things/t1',
            body: {'name': 'Pan', 'expectedVersion': 7},
          ),
        ),
      );
      expect(response.statusCode, 409);
    });
  });

  group('the operation\'s policies on both routes', () {
    test('PB-9: a caller the operation refuses gets the same bare 404 on '
        'both routes, and the operation does not run', () async {
      for (final request in [
        _request(
          'POST',
          '/fixture-things/saveThing',
          body: {'id': 'a', 'name': 'Anvil'},
        ),
        _request('PUT', '/v1/things/a', body: {'name': 'Anvil'}),
        _request(
          'PUT',
          '/v1/things/a',
          body: {'name': 'Anvil'},
          headers: {'accept': 'text/html', 'if-match': 'W/"1"'},
        ),
      ]) {
        final response = await _asWriter(
          () => router.call(request),
          roles: ['someone-else'],
        );
        expect(response.statusCode, 404);
        expect(response.headers['x-tom-error'], isNull);
        expect(
          await response.readAsString(),
          isNot(contains(tomEndpointAccessDeniedErrorKey)),
        );
      }
      expect(FixtureThingsService.calls, 0);
    });

    test('PB-10: the binding is mounted as a route of its own that shares the '
        'operation\'s access, transaction, audit and idempotency', () {
      final operation = TomEndpointRouting
          .routingInfo[(uri: '/fixture-things/saveThing', method: 'POST')]!;
      final binding = TomEndpointRouting
          .routingInfo[(uri: '/v1/things/{id}', method: 'PUT')]!;
      final a = operation.handler.metadata;
      final b = binding.handler.metadata;
      expect(b.binding, same(a.apiEndpoint!.bindings.single));
      expect(identical(b.operation, a.endpoint), isTrue);
      expect(identical(b.access, a.access), isTrue);
      expect(identical(b.transactionInfo, a.transactionInfo), isTrue);
      expect(identical(b.audited, a.audited), isTrue);
      expect(identical(b.idempotent, a.idempotent), isTrue);
      expect(b.problemJson, isTrue);
      expect(binding.handler.name, operation.handler.name);
      expect(
        identical(binding.handler.method, operation.handler.method),
        isTrue,
      );
    });

    test('PB-11: both routes write the same audit record', () async {
      final sink = TomMemoryAuditSink();
      TomAuditTrail.install(sink);
      await _asWriter(
        () => router.call(
          _request(
            'POST',
            '/fixture-things/saveThing',
            body: {'id': 'a', 'name': 'Anvil'},
          ),
        ),
      );
      await put('b', 'Bell');
      final targets = [for (final entry in sink.entries) entry.record.target];
      expect(targets, hasLength(2));
      expect(targets.first, targets.last);
    });

    test('PB-12: a rate limit on the operation\'s route limits the binding, '
        'and a request is counted once', () async {
      TomRateLimits.install(
        TomRateLimits(
          rules: [
            TomRateLimitRule(
              name: 'things',
              scope: TomRateLimitScope.principal,
              limit: 2,
              window: const Duration(minutes: 1),
              pathPrefixes: ['/fixture-things/'],
            ),
          ],
        ),
      );
      // The router alone runs no middleware: the operation's own route is
      // counted by the middleware in a server, so only the binding's
      // counting is seen here — two admitted, the third refused.
      expect((await put('a', 'Anvil')).statusCode, 201);
      expect((await put('b', 'Bell')).statusCode, 201);
      final refused = await put('c', 'Cup');
      expect(refused.statusCode, 429);
      expect(refused.headers['retry-after'], isNotNull);
      expect(refused.headers['content-type'], tomProblemJsonMediaType);
      expect(FixtureThingsService.things.keys, ['a', 'b']);
    });

    test('PB-13: a rule on the named operation answers the contract route in '
        "the operation's error arm, a 2xx with Retry-After, and the binding "
        "in its standard's 429", () async {
      TomRateLimits.install(
        TomRateLimits(
          rules: [
            TomRateLimitRule(
              name: 'save-thing',
              scope: TomRateLimitScope.principal,
              limit: 1,
              window: const Duration(minutes: 1),
              operations: ['saveThing'],
            ),
          ],
          operationRefusal: (refusal, request) => Response.ok(
            jsonEncode({
              'error': {
                'code': 'UAM-429-RATE-LIMITED',
                'retryAfter': refusal.decision.retryAfterSeconds,
              },
            }),
            headers: {
              'content-type': 'application/json',
              'Retry-After': '${refusal.decision.retryAfterSeconds}',
            },
          ),
        ),
      );
      Future<Response> post(String id) => _asWriter(
        () => router.call(
          _request(
            'POST',
            '/fixture-things/saveThing',
            body: {'id': id, 'name': 'Anvil'},
          ),
        ),
      );
      expect((await post('a')).statusCode, 200);
      final refused = await post('b');
      expect(refused.statusCode, 200);
      final body = await _json(refused);
      final error = body['error'] as Map<String, Object?>;
      expect(error['code'], 'UAM-429-RATE-LIMITED');
      expect(error['retryAfter'], greaterThan(0));
      expect(refused.headers['retry-after'], '${error['retryAfter']}');
      // The binding reaches the same operation, counted under the same rule,
      // and answers as its standard does.
      final viaBinding = await put('c', 'Cup');
      expect(viaBinding.statusCode, 429);
      expect(viaBinding.headers['retry-after'], isNotNull);
      expect(viaBinding.headers['content-type'], tomProblemJsonMediaType);
      expect(FixtureThingsService.things.keys, ['a']);
    });
  });
}
