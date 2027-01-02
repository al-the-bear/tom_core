/// The IP location service over a MaxMind DB file, the anonymizing-network
/// lists, and both read by a sign-in policy for the client address behind the
/// trusted proxies.
///
/// The databases are `test/fixtures/geo/*.mmdb`, written by
/// `test/fixtures/geo/build_test_mmdb.dart`.
library;

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';
import 'fixtures/reflection_fixture.reflection.dart';

const _city = 'test/fixtures/geo/tom-test-city.mmdb';
const _replaced = 'test/fixtures/geo/tom-test-city-replaced.mmdb';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

class _Connection implements HttpConnectionInfo {
  _Connection(this.address);

  final String address;

  @override
  InternetAddress get remoteAddress => InternetAddress(address);

  @override
  int get remotePort => 40000;

  @override
  int get localPort => 443;
}

Request _request(String peer, {Map<String, String> headers = const {}}) =>
    Request(
      'POST',
      Uri.parse('https://id.example.test/login'),
      headers: headers,
      context: {TomClientAddress.connectionInfoKey: _Connection(peer)},
    );

class _Service implements TomAuthenticationService {
  @override
  Future<TomAuthenticationInfo> authenticateUser(
    TomAuthenticationData a,
  ) async => TomAuthenticationInfo(
    TomPrincipal(
      authenticated: true,
      user: TomUser(id: '1', username: 'alice'),
      aci: TomAccessControlInformation(roles: const ['user']),
    ),
    TomAccessControlDefinition(),
  );
}

/// Blocks an anonymizing network and a country other than [allowed],
/// keeping what it read.
class _RiskPolicy implements TomSignInPolicy {
  final List<TomAddressSignals?> seen = [];
  String allowed = 'GB';

  @override
  Future<TomSignInDecision> decide(TomSignInAttempt attempt) async {
    final signals = await attempt.addressSignals();
    seen.add(signals);
    if (signals?.anonymizing != null) {
      return const TomSignInBlocked('anonymizing network');
    }
    final country = signals?.location?.countryCode;
    if (country != null && country != allowed) {
      return TomSignInBlocked('new country $country');
    }
    return const TomSignInAllowed();
  }
}

void main() {
  group('TomMmdbReader', () {
    late TomMmdbReader reader;
    setUpAll(() async => reader = await TomMmdbReader.open(_city));

    test('IL-1: the metadata is read', () {
      expect(reader.metadata.databaseType, 'Tom-Test-City');
      expect(reader.metadata.ipVersion, 6);
      expect(reader.metadata.recordSize, 24);
      expect(reader.metadata.languages, ['en']);
      expect(reader.metadata.description['en'], 'Tom Core test database');
      expect(reader.metadata.buildEpoch, DateTime.utc(2027));
    });

    test('IL-2: an IPv4 and an IPv6 address answer country and place', () {
      final london = TomIpLocation.fromRecord(
        (reader.lookup('81.2.69.142')! as Map).cast<String, Object?>(),
      );
      expect(london.countryCode, 'GB');
      expect(london.countryName, 'United Kingdom');
      expect(london.continentCode, 'EU');
      expect(london.subdivision, 'England');
      expect(london.city, 'London');
      expect(london.latitude, closeTo(51.5142, 1e-9));
      expect(london.longitude, closeTo(-0.0931, 1e-9));
      expect(london.accuracyRadiusKm, 10);
      expect(london.timeZone, 'Europe/London');

      final berlin = TomIpLocation.fromRecord(
        (reader.lookup('2001:db8:1::42')! as Map).cast<String, Object?>(),
      );
      expect(berlin.countryCode, 'DE');
      expect(berlin.city, 'Berlin');

      final sweden = TomIpLocation.fromRecord(
        (reader.lookup('89.160.20.128')! as Map).cast<String, Object?>(),
      );
      expect(sweden.city, 'Linköping');
      expect(sweden.subdivision, 'Östergötland');
    });

    test('IL-3: an address the database does not hold answers null; text '
        'that is no address is refused', () {
      expect(reader.lookup('192.0.2.1'), isNull);
      expect(reader.lookup('2001:db8:2::1'), isNull);
      expect(
        () => reader.lookup('not-an-address'),
        _throwsKey('ip_location.address.invalid'),
      );
    });

    test('IL-4: a file that is no MaxMind DB is refused', () {
      expect(
        () => TomMmdbReader.fromBytes(File('pubspec.yaml').readAsBytesSync()),
        _throwsKey('ip_location.mmdb.invalid'),
      );
    });
  });

  group('TomMmdbIpLocations', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('tom_ip_location_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('IL-5: country and place, and a country-only record', () async {
      final locations = TomMmdbIpLocations(_city);
      final london = await locations.locate('81.2.69.7');
      expect(london!.countryCode, 'GB');
      expect(london.city, 'London');
      final australia = await locations.locate('203.0.113.9');
      expect(australia!.countryCode, 'AU');
      expect(australia.city, isNull);
      expect(australia.latitude, isNull);
      expect(await locations.locate('192.0.2.1'), isNull);
      expect(locations.metadata!.databaseType, 'Tom-Test-City');
    });

    test('IL-6: a replaced file is used without a restart', () async {
      final mounted = File('${dir.path}/dbip-city-lite.mmdb');
      File(_city).copySync(mounted.path);
      mounted.setLastModifiedSync(DateTime(2027, 1, 1, 10));
      final locations = TomMmdbIpLocations(
        mounted.path,
        checkInterval: Duration.zero,
      );
      expect((await locations.locate('81.2.69.7'))!.city, 'London');

      // A replacement of the same format mounted over it.
      final incoming = File('${dir.path}/incoming.mmdb');
      File(_replaced).copySync(incoming.path);
      incoming.renameSync(mounted.path);
      mounted.setLastModifiedSync(DateTime(2027, 1, 1, 11));
      final paris = await locations.locate('81.2.69.7');
      expect(paris!.countryCode, 'FR');
      expect(paris.city, 'Paris');
      expect(paris.accuracyRadiusKm, 20);
    });

    test('IL-7: within the check interval the file is not read again; a '
        'broken replacement keeps the copy in memory', () async {
      final mounted = File('${dir.path}/city.mmdb');
      File(_city).copySync(mounted.path);
      final locations = TomMmdbIpLocations(mounted.path);
      expect((await locations.locate('81.2.69.7'))!.city, 'London');
      File(_replaced).copySync(mounted.path);
      mounted.setLastModifiedSync(DateTime(2030));
      expect(
        (await locations.locate('81.2.69.7'))!.city,
        'London',
        reason: 'checked at most every 30 seconds',
      );

      final eager = TomMmdbIpLocations(
        mounted.path,
        checkInterval: Duration.zero,
      );
      expect((await eager.locate('81.2.69.7'))!.city, 'Paris');
      mounted.writeAsStringSync('not a database');
      expect((await eager.locate('81.2.69.7'))!.city, 'Paris');
    });

    test('IL-8: a missing file is refused', () {
      expect(
        TomMmdbIpLocations('${dir.path}/none.mmdb').locate('81.2.69.7'),
        _throwsKey('ip_location.mmdb.missing'),
      );
    });
  });

  group('TomAnonymizingNetworks', () {
    const torList = '''
# Tor bulk exit list
185.220.101.4
185.220.101.5
2a0b:f4c2::/40
''';

    test('AN-1: an address on a loaded exit-node list is anonymizing; '
        'ranges and IPv4-mapped addresses are read', () async {
      final networks = TomAnonymizingNetworks(store: TomMemoryBlobStore());
      expect(
        await networks.import(
          'tor-exits',
          TomAnonymizingNetworkKind.tor,
          torList,
        ),
        3,
      );
      await networks.import(
        'vpn',
        TomAnonymizingNetworkKind.vpn,
        '198.51.100.0/24 # a VPN provider\nnot an address\n',
      );
      final hit = await networks.lookup('185.220.101.4');
      expect(hit!.list, 'tor-exits');
      expect(hit.kind, TomAnonymizingNetworkKind.tor);
      expect(await networks.isAnonymizing('185.220.101.6'), isFalse);
      expect(await networks.isAnonymizing('2a0b:f4c2:1::1'), isTrue);
      expect(await networks.isAnonymizing('::ffff:185.220.101.5'), isTrue);
      expect(
        (await networks.lookup('198.51.100.200'))!.kind,
        TomAnonymizingNetworkKind.vpn,
      );
      expect(await networks.isAnonymizing('81.2.69.7'), isFalse);
      expect(await networks.isAnonymizing('garbage'), isFalse);
    });

    test('AN-2: the cluster job fetches the lists into the store, and each '
        'node reads them from there', () async {
      final store = TomMemoryBlobStore();
      final fetched = <Uri>[];
      final client = MockClient((request) async {
        fetched.add(request.url);
        return request.url.path.endsWith('torbulkexitlist')
            ? http.Response(torList, 200)
            : http.Response('unavailable', 503);
      });
      final sources = [
        TomAnonymizingNetworkSource(
          name: 'tor-exits',
          kind: TomAnonymizingNetworkKind.tor,
          uri: Uri.parse('https://check.torproject.org/torbulkexitlist'),
        ),
        TomAnonymizingNetworkSource(
          name: 'vpn',
          kind: TomAnonymizingNetworkKind.vpn,
          uri: Uri.parse('https://feeds.example.test/vpn.txt'),
        ),
      ];
      final fetcher = TomAnonymizingNetworks(
        store: store,
        sources: sources,
        client: client,
      );
      final job = fetcher.refreshJobDefinition();
      expect(job.name, 'tom.authentication.anonymizing_networks.refresh');
      expect(job.schedule, isA<TomIntervalSchedule>());
      final counts = await job
          .body(
            TomJobRun(
              id: 'run-1',
              jobName: job.name,
              scheduledFor: DateTime.utc(2027),
              runAt: DateTime.utc(2027),
            ),
          )
          .execute();
      expect(counts, {'tor-exits': 3}, reason: 'the failing feed is skipped');
      expect(fetched, hasLength(2));

      // Another node: nothing fetched, the lists read from the shared store.
      final node = TomAnonymizingNetworks(store: store, sources: sources);
      expect(await node.isAnonymizing('185.220.101.5'), isTrue);
      expect(node.lists.single.name, 'tor-exits');
      expect(node.lists.single.entryCount, 3);
    });

    test('AN-3: a failed refresh keeps the stored list; lists are read again '
        'after the reload interval', () async {
      final store = TomMemoryBlobStore();
      final writer = TomAnonymizingNetworks(store: store);
      await writer.import('tor-exits', TomAnonymizingNetworkKind.tor, torList);
      final node = TomAnonymizingNetworks(
        store: store,
        reloadInterval: Duration.zero,
        sources: [
          TomAnonymizingNetworkSource(
            name: 'tor-exits',
            kind: TomAnonymizingNetworkKind.tor,
            uri: Uri.parse('https://check.torproject.org/torbulkexitlist'),
          ),
        ],
        client: MockClient((_) async => throw const SocketException('down')),
      );
      expect(await node.refresh(), isEmpty);
      expect(await node.isAnonymizing('185.220.101.4'), isTrue);

      await writer.import(
        'tor-exits',
        TomAnonymizingNetworkKind.tor,
        '203.0.113.50\n',
      );
      expect(await node.isAnonymizing('185.220.101.4'), isFalse);
      expect(await node.isAnonymizing('203.0.113.50'), isTrue);
    });
  });

  group('the sign-in policy reads the client address', () {
    final server = TomAuthenticationServer();
    late TomAuthenticationService saved;
    late _RiskPolicy policy;

    setUpAll(() {
      initializeReflection();
      installTestJwtConfiguration();
    });

    setUp(() async {
      saved = TomAuthenticationServer.globalSettingUserAuthenticationService;
      TomAuthenticationServer.globalSettingUserAuthenticationService =
          _Service();
      TomBean.resetBeanContext();
      policy = _RiskPolicy();
      TomBean.withType<TomSignInPolicy>(policy);
      TomBean.withType<TomIpLocations>(TomMmdbIpLocations(_city));
      final networks = TomAnonymizingNetworks(store: TomMemoryBlobStore());
      await networks.import(
        'tor-exits',
        TomAnonymizingNetworkKind.tor,
        '185.220.101.4\n',
      );
      TomBean.withType<TomAnonymizingNetworks>(networks);
      TomRateLimits.install(
        TomRateLimits(trustedProxies: [TomCidrRange.parse('10.0.0.0/8')]),
      );
    });

    tearDown(() {
      TomAuthenticationServer.globalSettingUserAuthenticationService = saved;
      TomRateLimits.reset();
      TomBean.resetBeanContext();
    });

    Future<TomAuthenticationResult> signInFrom(Request request) => runZoned(
      () => server.authenticatePass1(
        TomAuthenticationMessage()
          ..client = 'web'
          ..userName = 'alice'
          ..password = 's3cret'
          ..application = 'console'
          ..process = 'login'
          ..clientLanguage = 'en'
          ..clientCountry = 'GB'
          ..clientTimezone = 'UTC',
      ),
      zoneValues: {Request: request},
    );

    test('IL-9: behind a configured proxy the forwarded address is the '
        'client\'s: its country and place reach the policy', () async {
      final result = await signInFrom(
        _request('10.0.0.2', headers: {'x-forwarded-for': '81.2.69.7'}),
      );
      expect(result.error, isEmpty);
      final signals = policy.seen.single!;
      expect(signals.address, '81.2.69.7');
      expect(signals.location!.countryCode, 'GB');
      expect(signals.location!.city, 'London');
      expect(signals.anonymizing, isNull);
    });

    test('IL-10: an unconfigured proxy\'s header is ignored: the peer is the '
        'client', () async {
      await signInFrom(
        _request('203.0.113.9', headers: {'x-forwarded-for': '81.2.69.7'}),
      );
      final signals = policy.seen.single!;
      expect(signals.address, '203.0.113.9');
      expect(signals.location!.countryCode, 'AU');
    });

    test('IL-11: an address on an exit-node list is reported as anonymizing '
        'and the policy blocks the sign-in', () async {
      final result = await signInFrom(
        _request('10.0.0.2', headers: {'x-forwarded-for': '185.220.101.4'}),
      );
      expect(result.error, 'login.error.signin.blocked');
      expect(
        policy.seen.single!.anonymizing!.kind,
        TomAnonymizingNetworkKind.tor,
      );
    });

    test('IL-12: without an address there are no signals', () async {
      const attempt = TomSignInAttempt(
        stage: TomSignInStage.signIn,
        username: 'alice',
      );
      expect(await attempt.addressSignals(), isNull);
      TomBean.resetBeanContext();
      final bare = await TomAddressSignals.of('81.2.69.7');
      expect(bare.location, isNull, reason: 'no location service installed');
      expect(bare.anonymizing, isNull);
    });
  });
}
