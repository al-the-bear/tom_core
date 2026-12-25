/// Rate limiting by address: CIDR ranges (IPv4, IPv6, edge masks), the deny
/// and allow lists, trusted proxies as ranges, the escalating blocks, their
/// configuration, and the address guard — outside authentication in a running
/// server.
library;

import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.dart';
import 'fixtures/reflection_fixture.reflection.dart';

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

Request _request(String address, {Map<String, String> headers = const {}}) =>
    Request(
      'GET',
      Uri.parse('http://localhost/api/items'),
      headers: headers,
      context: {TomClientAddress.connectionInfoKey: _Connection(address)},
    );

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

/// A clock a test moves by hand.
class _Clock {
  DateTime now = DateTime.utc(2030, 1, 1, 12);
  DateTime call() => now;
}

/// The value of [metric] summed over the points carrying [labels].
Future<double> _count(
  String metric, [
  Map<String, String> labels = const {},
]) async {
  var total = 0.0;
  for (final family in await TomMetrics.registry.collect()) {
    if (family.name != metric) continue;
    for (final point in family.points) {
      if (labels.entries.every((e) => point.labels[e.key] == e.value)) {
        total += point.value;
      }
    }
  }
  return total;
}

class _ServerConfig extends TomBaseServerConfiguration {
  _ServerConfig(this.authenticated) : super([]) {
    noSsl = true;
    host = '127.0.0.1';
    isolateCount = 1;
    port = 0;
    // Stands in for authentication: records every request it sees.
    authenticationMiddleware = (inner) => (request) {
      authenticated.add(request.url.path);
      return inner(request);
    };
  }

  final List<String> authenticated;

  @override
  void setValues(Map<String, Object?> values) {}
}

void main() {
  setUpAll(initializeReflection);

  group('TomCidrRange', () {
    test('IPv4: a network and its edges', () {
      final range = TomCidrRange.parse('192.0.2.0/24');
      expect(range.containsText('192.0.2.0'), isTrue);
      expect(range.containsText('192.0.2.255'), isTrue);
      expect(range.containsText('192.0.3.0'), isFalse);
      expect(range.containsText('192.0.1.255'), isFalse);
      expect(range.isIPv6, isFalse);
    });

    test('a mask that is not on a byte boundary', () {
      final range = TomCidrRange.parse('10.0.0.8/29');
      expect(range.containsText('10.0.0.8'), isTrue);
      expect(range.containsText('10.0.0.15'), isTrue);
      expect(range.containsText('10.0.0.7'), isFalse);
      expect(range.containsText('10.0.0.16'), isFalse);
    });

    test('/0 is everything of its family, /32 one address', () {
      final all = TomCidrRange.parse('0.0.0.0/0');
      expect(all.containsText('255.255.255.255'), isTrue);
      expect(all.containsText('::1'), isFalse, reason: 'another family');
      final one = TomCidrRange.parse('198.51.100.7/32');
      expect(one.containsText('198.51.100.7'), isTrue);
      expect(one.containsText('198.51.100.6'), isFalse);
      final bare = TomCidrRange.parse('198.51.100.7');
      expect(bare.prefixLength, 32);
      expect(bare.containsText('198.51.100.8'), isFalse);
    });

    test('IPv6: a network, a single address, /0 and /128', () {
      final range = TomCidrRange.parse('2001:db8::/32');
      expect(range.isIPv6, isTrue);
      expect(range.containsText('2001:db8:ffff::1'), isTrue);
      expect(range.containsText('2001:db9::1'), isFalse);
      expect(TomCidrRange.parse('fd00::/8').containsText('fdff::1'), isTrue);
      expect(TomCidrRange.parse('::/0').containsText('::1'), isTrue);
      final one = TomCidrRange.parse('2001:db8::1/128');
      expect(one.containsText('2001:db8::1'), isTrue);
      expect(one.containsText('2001:db8::2'), isFalse);
      expect(
        TomCidrRange.parse('2001:db8::/33').containsText('2001:db8:8000::'),
        isFalse,
        reason: 'the 33rd bit set',
      );
    });

    test('an IPv4 address mapped into IPv6 lies in its IPv4 ranges', () {
      final range = TomCidrRange.parse('192.0.2.0/24');
      expect(range.containsText('::ffff:192.0.2.9'), isTrue);
      expect(range.containsText('::ffff:192.0.3.9'), isFalse);
    });

    test('text that is no range is refused; text no address lies in none', () {
      for (final bad in [
        'nonsense',
        '10.0.0.0/33',
        '2001:db8::/129',
        '10.0.0.0/-1',
        '10.0.0.0/x',
        '',
      ]) {
        expect(
          () => TomCidrRange.parse(bad),
          _throwsKey('rate_limit.address.invalid_range'),
          reason: bad,
        );
      }
      expect(
        () => TomCidrRange.parseAll('10.0.0.0/8', 'x'),
        _throwsKey('rate_limit.address.invalid_range'),
      );
      expect(TomCidrRange.parse('10.0.0.0/8').containsText('ten'), isFalse);
    });
  });

  group('TomAddressFilters', () {
    test('a deny range is refused, the rest served', () {
      final filters = TomAddressFilters(
        deny: [TomCidrRange.parse('203.0.113.0/24')],
      );
      expect(filters.refusalOf('203.0.113.9'), TomAddressRefusalReason.denied);
      expect(filters.refusalOf('198.51.100.9'), isNull);
      expect(filters.refusalOf(null), isNull);
      expect(filters.refusalOf('not an address'), isNull);
    });

    test('allow ranges serve only what they contain', () {
      final filters = TomAddressFilters(
        allow: [
          TomCidrRange.parse('10.0.0.0/8'),
          TomCidrRange.parse('fd00::/8'),
        ],
      );
      expect(filters.refusalOf('10.1.2.3'), isNull);
      expect(filters.refusalOf('fd12::1'), isNull);
      expect(
        filters.refusalOf('198.51.100.9'),
        TomAddressRefusalReason.notAllowed,
      );
      expect(filters.refusalOf(null), TomAddressRefusalReason.notAllowed);
      expect(
        filters.refusalOf('not an address'),
        TomAddressRefusalReason.notAllowed,
      );
    });

    test('deny beats allow', () {
      final filters = TomAddressFilters(
        allow: [TomCidrRange.parse('10.0.0.0/8')],
        deny: [TomCidrRange.parse('10.6.6.0/24')],
      );
      expect(filters.refusalOf('10.6.6.6'), TomAddressRefusalReason.denied);
      expect(filters.refusalOf('10.6.7.6'), isNull);
    });

    test('are read from their settings; a wrong shape is refused', () {
      final filters = TomAddressFilters.fromSettings({
        'deny': ['203.0.113.0/24'],
        'allow': ['10.0.0.0/8'],
        'response': 'close',
      });
      expect(filters.deny.single.text, '203.0.113.0/24');
      expect(filters.allow.single.text, '10.0.0.0/8');
      expect(filters.response, TomAddressRefusal.close);
      expect(
        TomAddressFilters.fromSettings(const {}).response,
        TomAddressRefusal.forbidden,
      );
      for (final (bad, key) in [
        ('deny', 'rate_limit.address.invalid_filters'),
        ({'block': []}, 'rate_limit.address.invalid_filters'),
        ({'response': 'drop'}, 'rate_limit.address.invalid_response'),
        (
          {
            'deny': ['10.0.0.0/40'],
          },
          'rate_limit.address.invalid_range',
        ),
      ]) {
        expect(
          () => TomAddressFilters.fromSettings(bad),
          _throwsKey(key),
          reason: '$bad',
        );
      }
    });
  });

  group('trusted proxies as ranges', () {
    test('a peer in a trusted range has its X-Forwarded-For read', () {
      final proxies = [
        TomCidrRange.parse('10.0.0.0/8'),
        TomCidrRange.parse('fd00::/8'),
      ];
      expect(
        TomClientAddress.of(
          _request('10.20.30.40', headers: {'x-forwarded-for': '198.51.100.9'}),
          trustedProxies: proxies,
        ),
        '198.51.100.9',
      );
      expect(
        TomClientAddress.of(
          _request(
            'fd00::5',
            headers: {
              'x-forwarded-for': '6.6.6.6, 2001:db8::9, 10.1.1.1, fd00::7',
            },
          ),
          trustedProxies: proxies,
        ),
        '2001:db8::9',
        reason: 'every proxy of a trusted range is skipped from the right',
      );
    });

    test('a peer outside every trusted range is the client', () {
      expect(
        TomClientAddress.of(
          _request('11.0.0.1', headers: {'x-forwarded-for': '198.51.100.9'}),
          trustedProxies: [TomCidrRange.parse('10.0.0.0/8')],
        ),
        '11.0.0.1',
      );
    });
  });

  group('TomAddressBlockPolicy', () {
    test('24 hours, 48 hours, a week, then twice the one before', () {
      final policy = TomAddressBlockPolicy();
      expect(
        [for (var n = 1; n <= 5; n++) policy.durationOf(n)],
        const [
          Duration(hours: 24),
          Duration(hours: 48),
          Duration(days: 7),
          Duration(days: 14),
          Duration(days: 28),
        ],
      );
    });

    test('no block lasts longer than the maximum', () {
      final policy = TomAddressBlockPolicy(maximum: const Duration(days: 20));
      expect(policy.durationOf(4), const Duration(days: 14));
      expect(policy.durationOf(5), const Duration(days: 20));
      expect(policy.durationOf(500), const Duration(days: 20));
    });

    test('needs a positive duration and maximum', () {
      for (final build in [
        () => TomAddressBlockPolicy(durations: const []),
        () => TomAddressBlockPolicy(durations: const [Duration.zero]),
        () => TomAddressBlockPolicy(maximum: Duration.zero),
        () => TomAddressBlockPolicy(memory: const Duration(days: -1)),
      ]) {
        expect(build, _throwsKey('rate_limit.blocks.invalid_policy'));
      }
    });
  });

  group('TomAddressBlocks', () {
    late _Clock clock;
    late TomAddressBlocks blocks;

    setUp(() {
      clock = _Clock();
      blocks = TomAddressBlocks(clock: clock.call, cacheFor: Duration.zero);
    });

    test('the escalation sequence, and an address blocked already keeps its '
        'block', () async {
      const address = '198.51.100.9';
      final lengths = <Duration>[];
      for (var n = 1; n <= 4; n++) {
        final block = await blocks.block(address, rule: 'burst');
        expect(block.count, n);
        expect(block.rule, 'burst');
        lengths.add(block.until.difference(clock.now));
        // A second refusal while the block holds does not escalate it.
        final again = await blocks.block(address, rule: 'burst');
        expect(again.count, n);
        expect(await blocks.blockedUntil(address), block.until);
        clock.now = block.until;
        expect(await blocks.blockedUntil(address), isNull, reason: 'ended');
      }
      expect(lengths, const [
        Duration(hours: 24),
        Duration(hours: 48),
        Duration(days: 7),
        Duration(days: 14),
      ]);
    });

    test(
      'an address quiet longer than the memory starts again at the first',
      () async {
        const address = '2001:db8::9';
        final first = await blocks.block(address);
        clock.now = first.until;
        expect((await blocks.block(address)).count, 2);
        clock.now = clock.now.add(const Duration(days: 91));
        final fresh = await blocks.block(address);
        expect(fresh.count, 1);
        expect(fresh.rule, isNull, reason: "an operator's block");
      },
    );

    test('the address is keyed by its canonical text', () async {
      await blocks.block('2001:DB8:0:0::9');
      expect(await blocks.blockedUntil('2001:db8::9'), isNotNull);
      await blocks.block('::ffff:192.0.2.1');
      expect(await blocks.blockedUntil('192.0.2.1'), isNotNull);
      // An IPv4 octet with a leading zero is no address (Dart 3.14 refuses
      // it): an octal reader takes `010` for 8, so keying it as 10 would
      // name another caller than a proxy reading the same text.
      expect(TomAddressBlocks.keyOf('010.1.1.1'), isNull);
      expect(TomAddressBlocks.keyOf('10.1.1.1'), '10.1.1.1');
      expect(await blocks.blockedUntil('not an address'), isNull);
      expect(
        () => blocks.block('not an address'),
        _throwsKey('rate_limit.blocks.invalid_address'),
      );
    });

    test(
      'an operator lists and lifts blocks, counted in the metrics',
      () async {
        final blockedBefore = await _count(tomRateLimitBlocksMetric, {
          'rule': 'burst',
        });
        final liftedBefore = await _count(tomRateLimitBlockLiftsMetric);
        await blocks.block('198.51.100.1', rule: 'burst');
        clock.now = clock.now.add(const Duration(minutes: 1));
        await blocks.block('198.51.100.2', rule: 'burst');
        expect((await blocks.list()).map((b) => b.address), [
          '198.51.100.2',
          '198.51.100.1',
        ], reason: 'the latest first');
        expect(await blocks.lift('198.51.100.1'), isTrue);
        expect(await blocks.lift('198.51.100.1'), isFalse, reason: 'gone');
        expect(await blocks.blockedUntil('198.51.100.1'), isNull);
        expect(
          (await blocks.block('198.51.100.1')).count,
          1,
          reason: 'a lifted block does not escalate the next',
        );
        expect(
          await _count(tomRateLimitBlocksMetric, {'rule': 'burst'}),
          blockedBefore + 2,
        );
        expect(await _count(tomRateLimitBlockLiftsMetric), liftedBefore + 1);

        clock.now = clock.now.add(const Duration(days: 2));
        expect(await blocks.list(activeOnly: true), isEmpty);
        expect(await blocks.list(), hasLength(2), reason: 'still remembered');
        clock.now = clock.now.add(const Duration(days: 90));
        expect(await blocks.expire(), 2);
        expect(await blocks.list(), isEmpty);
      },
    );

    test('a node believes what it read for cacheFor', () async {
      final store = TomMemoryAddressBlockStore();
      final nodeA = TomAddressBlocks(store: store, clock: clock.call);
      final nodeB = TomAddressBlocks(store: store, clock: clock.call);
      expect(await nodeB.blockedUntil('198.51.100.3'), isNull);
      await nodeA.block('198.51.100.3');
      expect(
        await nodeB.blockedUntil('198.51.100.3'),
        isNull,
        reason: 'B read it a moment ago',
      );
      clock.now = clock.now.add(const Duration(seconds: 5));
      expect(await nodeB.blockedUntil('198.51.100.3'), isNotNull);
    });
  });

  group('the rateLimits configuration', () {
    test('reads ranges, filters and blocks', () {
      final limits = TomRateLimits.fromConfiguration(
        TomServerConfigResourceProvider.from({
          'rateLimits': {
            'trustedProxies': ['10.0.0.0/8', 'fd00::/8'],
            'rules': [
              {
                'name': 'burst',
                'per': 'address',
                'limit': 10,
                'windowSeconds': 1,
                'anonymousOnly': false,
              },
            ],
            'addressFilters': {
              'deny': ['203.0.113.0/24'],
            },
            'blocks': {
              'durationsHours': [1, 2],
              'rememberDays': 7,
              'maximumDays': 3,
              'response': 'forbidden',
              'cacheSeconds': 0,
            },
          },
        }),
      )!;
      expect(limits.trustedProxies.map((r) => r.text), [
        '10.0.0.0/8',
        'fd00::/8',
      ]);
      expect(limits.addressFilters!.deny.single.text, '203.0.113.0/24');
      final blocks = limits.blocks!;
      expect(blocks.policy.durations, const [
        Duration(hours: 1),
        Duration(hours: 2),
      ]);
      expect(blocks.policy.memory, const Duration(days: 7));
      expect(blocks.policy.maximum, const Duration(days: 3));
      expect(blocks.response, TomAddressRefusal.forbidden);
      expect(blocks.cacheFor, Duration.zero);
      expect(blocks.store, isA<TomMemoryAddressBlockStore>());
    });

    test('without them nothing is filtered or blocked; blocks default to the '
        "limiter's store and close the connection", () {
      final bare = TomRateLimits.fromConfiguration(
        TomServerConfigResourceProvider.from({
          'rateLimits': <String, Object>{},
        }),
      )!;
      expect(bare.addressFilters, isNull);
      expect(bare.blocks, isNull);
      final defaults = TomRateLimits.fromConfiguration(
        TomServerConfigResourceProvider.from({
          'rateLimits': {'blocks': <String, Object>{}},
        }),
      )!.blocks!;
      expect(defaults.response, TomAddressRefusal.close);
      expect(defaults.policy.durations, TomAddressBlockPolicy().durations);
      expect(defaults.cacheFor, const Duration(seconds: 5));
    });

    test('a wrong shape is refused by name', () {
      for (final (raw, key) in <(Object, String)>[
        ({'blocks': 'yes'}, 'rate_limit.blocks.invalid_settings'),
        (
          {
            'blocks': {'durations': []},
          },
          'rate_limit.blocks.invalid_settings',
        ),
        (
          {
            'blocks': {'durationsHours': []},
          },
          'rate_limit.blocks.invalid_settings',
        ),
        (
          {
            'blocks': {
              'durationsHours': ['soon'],
            },
          },
          'rate_limit.blocks.invalid_settings',
        ),
        (
          {
            'blocks': {'store': 'file'},
          },
          'rate_limit.blocks.invalid_settings',
        ),
        (
          {
            'blocks': {'store': 'sql'},
          },
          'rate_limit.config.missing_datasource',
        ),
        (
          {
            'blocks': {'response': 'drop'},
          },
          'rate_limit.address.invalid_response',
        ),
        (
          {
            'trustedProxies': ['10.0.0.300'],
          },
          'rate_limit.address.invalid_range',
        ),
      ]) {
        expect(
          () => TomRateLimits.fromConfiguration(
            TomServerConfigResourceProvider.from({'rateLimits': raw}),
          ),
          _throwsKey(key),
          reason: '$raw',
        );
      }
    });
  });

  group('the address guard', () {
    late _Clock clock;
    late List<String> reached;
    late Handler handler;

    setUp(() {
      clock = _Clock();
      reached = [];
      TomRateLimits.install(
        TomRateLimits(
          rules: [
            TomRateLimitRule(
              name: 'burst',
              scope: TomRateLimitScope.address,
              limit: 2,
              window: const Duration(minutes: 1),
              anonymousOnly: false,
            ),
          ],
          limiter: TomMemoryRateLimiter(clock: clock.call),
          addressFilters: TomAddressFilters(
            deny: [TomCidrRange.parse('203.0.113.0/24')],
          ),
          blocks: TomAddressBlocks(
            clock: clock.call,
            response: TomAddressRefusal.forbidden,
          ),
        ),
      );
      handler = const Pipeline()
          .addMiddleware(tomAddressGuardMiddleware())
          .addMiddleware(
            (inner) => (request) {
              reached.add('auth');
              return inner(request);
            },
          )
          .addMiddleware(tomRateLimitMiddleware())
          .addHandler((_) => Response.ok('served'));
    });

    tearDown(TomRateLimits.reset);

    test('refuses a denied address with 403, counted by reason', () async {
      final before = await _count(tomRateLimitAddressRefusalsMetric, {
        'reason': 'denied',
      });
      final response = await handler(_request('203.0.113.5'));
      expect(response.statusCode, 403);
      expect(
        await response.readAsString(),
        contains('rate_limit.address.refused'),
      );
      expect(reached, isEmpty, reason: 'refused before authentication');
      expect(
        await _count(tomRateLimitAddressRefusalsMetric, {'reason': 'denied'}),
        before + 1,
      );
    });

    test('an address over its rule is answered 429, then blocked before '
        'authentication until the block ends', () async {
      const address = '198.51.100.9';
      expect((await handler(_request(address))).statusCode, 200);
      expect((await handler(_request(address))).statusCode, 200);
      expect((await handler(_request(address))).statusCode, 429);
      expect(reached, hasLength(3));
      final blocked = await handler(_request(address));
      expect(blocked.statusCode, 403);
      expect(reached, hasLength(3), reason: 'never reached authentication');
      expect(
        (await TomRateLimits.current!.blocks!.list()).single.rule,
        'burst',
      );
      expect(
        (await handler(_request('198.51.100.10'))).statusCode,
        200,
        reason: 'another address is served',
      );
      clock.now = clock.now.add(const Duration(hours: 24));
      expect((await handler(_request(address))).statusCode, 200);
    });

    test('with no limits installed it lets everything through', () async {
      TomRateLimits.reset();
      expect((await handler(_request('203.0.113.5'))).statusCode, 200);
    });

    test('closes a hijackable connection without an answer', () async {
      TomRateLimits.install(
        TomRateLimits(
          addressFilters: TomAddressFilters(
            deny: [TomCidrRange.parse('203.0.113.0/24')],
            response: TomAddressRefusal.close,
          ),
        ),
      );
      var hijacked = false;
      final request = Request(
        'GET',
        Uri.parse('http://localhost/api/items'),
        context: {
          TomClientAddress.connectionInfoKey: _Connection('203.0.113.5'),
        },
        onHijack: (_) => hijacked = true,
      );
      await expectLater(handler(request), throwsA(isA<HijackException>()));
      expect(hijacked, isTrue);
      expect(reached, isEmpty);
    });
  });

  group('a running TomServer', () {
    final authenticated = <String>[];
    late HttpServer server;
    late HttpClient client;

    setUpAll(() async {
      TomBean.withType<FixtureApiServer>(FixtureApiServer());
      TomBean.withType<TomHealthServer>(TomHealthServer());
      TomBean.withType<FixtureAccessApiService>(FixtureAccessApiService());
      registerFixtureAccessApi();
      TomRateLimits.install(
        TomRateLimits(
          addressFilters: TomAddressFilters(
            deny: [TomCidrRange.parse('127.0.0.1')],
          ),
        ),
      );
      server = await TomServer(_ServerConfig(authenticated)).start();
      client = HttpClient();
    });

    tearDownAll(() async {
      client.close(force: true);
      await server.close(force: true);
      TomRateLimits.reset();
    });

    Future<int> status() async {
      final request = await client.get('127.0.0.1', server.port, '/health');
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    test('refuses a denied address before authentication', () async {
      expect(await status(), 403);
      expect(authenticated, isEmpty);
    });

    test('closes the connection when the filters say so', () async {
      TomRateLimits.install(
        TomRateLimits(
          addressFilters: TomAddressFilters(
            deny: [TomCidrRange.parse('127.0.0.0/8')],
            response: TomAddressRefusal.close,
          ),
        ),
      );
      await expectLater(
        status(),
        throwsA(anyOf(isA<HttpException>(), isA<SocketException>())),
      );
      expect(authenticated, isEmpty);
    });

    test('serves an address the filters admit', () async {
      TomRateLimits.install(
        TomRateLimits(
          addressFilters: TomAddressFilters(
            allow: [TomCidrRange.parse('127.0.0.0/8')],
          ),
        ),
      );
      expect(await status(), isNot(403));
      expect(authenticated, isNotEmpty);
    });
  });
}
