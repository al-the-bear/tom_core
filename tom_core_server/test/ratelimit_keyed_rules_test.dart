/// Rate-limit rules that refuse without blocking the address
/// (`blocks: false`), rules keyed by a part of the request the application
/// names (`TomRateLimitScope.key`), path prefixes on both, and the
/// configuration reading them.
library;

import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

/// A connection seen from [address], as shelf's adapter records it.
class _Connection implements HttpConnectionInfo {
  _Connection(String address) : remoteAddress = InternetAddress(address);

  @override
  final InternetAddress remoteAddress;

  @override
  int get remotePort => 40000;

  @override
  int get localPort => 8080;
}

Request _request(
  String address, {
  String path = '/v1/pair/x',
  Map<String, String> headers = const {},
}) => Request(
  'GET',
  Uri.parse('http://localhost$path'),
  headers: headers,
  context: {TomClientAddress.connectionInfoKey: _Connection(address)},
);

/// A clock a test moves by hand.
class _Clock {
  DateTime now = DateTime.utc(2030, 1, 1, 12);
  DateTime call() => now;
}

void main() {
  late _Clock clock;
  late Handler handler;

  Handler pipeline(List<TomRateLimitRule> rules) {
    TomRateLimits.install(
      TomRateLimits(
        rules: rules,
        limiter: TomMemoryRateLimiter(clock: clock.call),
        blocks: TomAddressBlocks(
          clock: clock.call,
          response: TomAddressRefusal.forbidden,
        ),
      ),
    );
    return const Pipeline()
        .addMiddleware(tomAddressGuardMiddleware())
        .addMiddleware(tomRateLimitMiddleware())
        .addHandler((_) => Response.ok('served'));
  }

  setUp(() => clock = _Clock());
  tearDown(TomRateLimits.reset);

  test('RK-01: a blocks: false address rule answers 429 and never blocks; '
      'a blocking rule beside it still does', () async {
    handler = pipeline([
      TomRateLimitRule(
        name: 'pairing',
        scope: TomRateLimitScope.address,
        limit: 2,
        window: const Duration(hours: 1),
        pathPrefixes: const ['/v1/pair/'],
        blocks: false,
      ),
      TomRateLimitRule(
        name: 'burst',
        scope: TomRateLimitScope.address,
        limit: 2,
        window: const Duration(minutes: 1),
        pathPrefixes: const ['/v1/link/'],
      ),
    ]);
    const address = '198.51.100.9';
    for (var i = 0; i < 2; i++) {
      expect((await handler(_request(address))).statusCode, 200);
    }
    for (var i = 0; i < 3; i++) {
      final refused = await handler(_request(address));
      expect(refused.statusCode, 429);
      expect(await refused.readAsString(), contains('rate_limit.exceeded'));
    }
    expect(await TomRateLimits.current!.blocks!.list(), isEmpty);
    expect(
      (await handler(_request(address, path: '/v1/link/a'))).statusCode,
      200,
      reason: 'other paths serve the address: it is not blocked',
    );
    clock.now = clock.now.add(const Duration(hours: 2));
    expect(
      (await handler(_request(address))).statusCode,
      200,
      reason: 'served again once the window allows',
    );

    // The blocking rule on /v1/link/: over it, the address is blocked.
    await handler(_request(address, path: '/v1/link/b'));
    await handler(_request(address, path: '/v1/link/b'));
    expect(
      (await handler(_request(address, path: '/v1/link/c'))).statusCode,
      429,
    );
    expect((await TomRateLimits.current!.blocks!.list()).single.rule, 'burst');
    expect((await handler(_request(address))).statusCode, 403);
  });

  test('RK-02: the default: an address rule blocks, a principal, API key or '
      'key rule does not', () {
    TomRateLimitRule rule(TomRateLimitScope scope) => TomRateLimitRule(
      name: scope.name,
      scope: scope,
      limit: 1,
      window: const Duration(seconds: 1),
      keyOf: scope == TomRateLimitScope.key ? (_) => 'k' : null,
    );
    expect(rule(TomRateLimitScope.address).blocks, isTrue);
    expect(rule(TomRateLimitScope.principal).blocks, isFalse);
    expect(rule(TomRateLimitScope.apiKey).blocks, isFalse);
    expect(rule(TomRateLimitScope.key).blocks, isFalse);
  });

  test(
    'RK-03: a keyed rule counts per key and skips requests without one',
    () async {
      handler = pipeline([
        TomRateLimitRule(
          name: 'puts',
          scope: TomRateLimitScope.key,
          limit: 2,
          window: const Duration(minutes: 1),
          pathPrefixes: const ['/v1/mailbox/'],
          keyOf: TomRateLimitRule.headerKey('x-instance-token'),
        ),
        TomRateLimitRule(
          name: 'recipient',
          scope: TomRateLimitScope.key,
          limit: 1,
          window: const Duration(minutes: 1),
          // A path segment as the key: /v1/inbox/<recipient>.
          keyOf: (request) {
            final segments = request.url.pathSegments;
            return segments.length == 3 && segments[1] == 'inbox'
                ? segments[2]
                : null;
          },
        ),
      ]);
      Request put(String? token, {String address = '198.51.100.1'}) => _request(
        address,
        path: '/v1/mailbox/put',
        headers: {'x-instance-token': ?token},
      );
      // Token A from two addresses: one count.
      expect((await handler(put('tok-a'))).statusCode, 200);
      expect(
        (await handler(put('tok-a', address: '198.51.100.2'))).statusCode,
        200,
      );
      expect((await handler(put('tok-a'))).statusCode, 429);
      // Token B has its own count.
      expect((await handler(put('tok-b'))).statusCode, 200);
      // No token: not counted at all.
      for (var i = 0; i < 5; i++) {
        expect((await handler(put(null))).statusCode, 200);
      }
      // A keyed refusal blocks nothing.
      expect(await TomRateLimits.current!.blocks!.list(), isEmpty);

      // The path segment key.
      expect(
        (await handler(
          _request('198.51.100.3', path: '/v1/inbox/r1'),
        )).statusCode,
        200,
      );
      expect(
        (await handler(
          _request('198.51.100.4', path: '/v1/inbox/r1'),
        )).statusCode,
        429,
      );
      expect(
        (await handler(
          _request('198.51.100.3', path: '/v1/inbox/r2'),
        )).statusCode,
        200,
      );
    },
  );

  test('RK-04: a key reaches the counters only as its SHA-256', () {
    final rule = TomRateLimitRule(
      name: 'puts',
      scope: TomRateLimitScope.key,
      limit: 1,
      window: const Duration(seconds: 1),
      keyOf: TomRateLimitRule.headerKey('x-instance-token'),
    );
    final limits = TomRateLimits(rules: [rule]);
    final bucket = limits.bucketOf(
      rule,
      _request('198.51.100.1', headers: {'x-instance-token': 'secret-token'}),
    )!;
    expect(bucket, startsWith('puts|k:'));
    expect(bucket, isNot(contains('secret-token')));
    expect(bucket.length, 'puts|k:'.length + 64);
  });

  test('RK-05: a key rule without a key is refused', () {
    expect(
      () => TomRateLimitRule(
        name: 'nokey',
        scope: TomRateLimitScope.key,
        limit: 1,
        window: const Duration(seconds: 1),
      ),
      throwsA(
        isA<TomRateLimitException>().having(
          (e) => e.key,
          'key',
          'rate_limit.config.invalid_rule',
        ),
      ),
    );
  });

  group('the rateLimits configuration', () {
    TomRateLimits? read(List<Map<String, Object?>> rules) =>
        TomRateLimits.fromConfiguration(
          TomServerConfigResourceProvider.from({
            'rateLimits': {'rules': rules},
          }),
        );

    test('RK-06: reads blocks: false and a key rule by header', () async {
      final limits = read([
        {
          'name': 'pairing',
          'per': 'address',
          'limit': 20,
          'windowSeconds': 3600,
          'paths': ['/v1/pair/'],
          'blocks': false,
        },
        {'name': 'burst', 'per': 'address', 'limit': 10, 'windowSeconds': 1},
        {
          'name': 'puts',
          'per': 'key',
          'header': 'X-Instance-Token',
          'limit': 600,
          'windowSeconds': 3600,
        },
      ])!;
      final [pairing, burst, puts] = limits.rules;
      expect(pairing.blocks, isFalse);
      expect(pairing.pathPrefixes, ['/v1/pair/']);
      expect(burst.blocks, isTrue);
      expect(puts.scope, TomRateLimitScope.key);
      expect(puts.blocks, isFalse);
      expect(
        puts.keyOf!(
          _request('198.51.100.1', headers: {'x-instance-token': 't-1'}),
        ),
        't-1',
      );
      expect(puts.keyOf!(_request('198.51.100.1')), isNull);
    });

    test('RK-07: a key rule without a header, or blocks that is no boolean, '
        'is refused by name', () {
      Matcher refused(String key) => throwsA(
        isA<TomRateLimitException>().having((e) => e.key, 'key', key),
      );
      expect(
        () => read([
          {'name': 'k', 'per': 'key', 'limit': 1, 'windowSeconds': 1},
        ]),
        refused('rate_limit.config.invalid_rule'),
      );
      expect(
        () => read([
          {
            'name': 'b',
            'per': 'address',
            'limit': 1,
            'windowSeconds': 1,
            'blocks': 'no',
          },
        ]),
        refused('rate_limit.config.invalid_rule'),
      );
      expect(TomRateLimitScope.parse('key'), TomRateLimitScope.key);
    });
  });
}
