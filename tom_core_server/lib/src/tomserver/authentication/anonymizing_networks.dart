/// Whether an IP address belongs to an anonymizing network — a Tor exit node,
/// a known VPN or proxy — for the sign-in policies' risk signals.
///
/// The lists are fetched once for the cluster by a job
/// ([TomAnonymizingNetworks.refreshJobDefinition]) through the outbound HTTP
/// client (`TomResilientClient`, with the installed proxy and address guard),
/// or imported offline ([TomAnonymizingNetworks.import]); either way they are
/// kept in a blob store every node reads. Each node holds them in memory and
/// reads the store again at most every [TomAnonymizingNetworks.reloadInterval],
/// so a lookup never waits on the network.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../file_storage/blob_store.dart';
import 'ip_location.dart';

/// What kind of anonymizing network a list names.
enum TomAnonymizingNetworkKind {
  /// Tor exit nodes.
  tor,

  /// VPN endpoints.
  vpn,

  /// Open or commercial proxies.
  proxy,

  /// Hosting and data-centre ranges.
  hosting;

  /// The kind named [name]; `proxy` for an unknown one.
  static TomAnonymizingNetworkKind parse(String? name) =>
      values.asNameMap()[name] ?? proxy;
}

/// One list to fetch: its [name] (a key, e.g. `tor-exits`), its [kind] and
/// the [uri] answering it as text — one address or CIDR range per line,
/// `#` starting a comment (the Tor Project's bulk exit list,
/// `https://check.torproject.org/torbulkexitlist`, is that shape).
class TomAnonymizingNetworkSource {
  /// A source.
  const TomAnonymizingNetworkSource({
    required this.name,
    required this.kind,
    required this.uri,
  });

  /// The list's name.
  final String name;

  /// What the list names.
  final TomAnonymizingNetworkKind kind;

  /// Where it is fetched from.
  final Uri uri;
}

/// An address found on a list: which list and what kind of network.
class TomAnonymizingNetworkHit {
  /// A hit.
  const TomAnonymizingNetworkHit(this.list, this.kind);

  /// The list's name.
  final String list;

  /// What the list names.
  final TomAnonymizingNetworkKind kind;

  @override
  String toString() => 'TomAnonymizingNetworkHit($list, ${kind.name})';
}

/// A list in memory: its ranges per address family, sorted and merged, so a
/// lookup is a binary search.
class TomAnonymizingNetworkList {
  TomAnonymizingNetworkList._(
    this.name,
    this.kind,
    this.fetchedAt,
    this.entryCount,
    this._v4,
    this._v6,
  );

  /// Parses [text]: one address or CIDR range per line, `#` starting a
  /// comment; a line that is neither is skipped.
  factory TomAnonymizingNetworkList.parse(
    String name,
    TomAnonymizingNetworkKind kind,
    String text, {
    DateTime? fetchedAt,
  }) {
    final v4 = <(BigInt, BigInt)>[];
    final v6 = <(BigInt, BigInt)>[];
    var count = 0;
    for (final raw in const LineSplitter().convert(text)) {
      final hash = raw.indexOf('#');
      final line = (hash < 0 ? raw : raw.substring(0, hash)).trim();
      if (line.isEmpty) continue;
      final range = _rangeOf(line.split(RegExp(r'[\s,;]')).first);
      if (range == null) continue;
      count++;
      (range.$3 ? v4 : v6).add((range.$1, range.$2));
    }
    return TomAnonymizingNetworkList._(
      name,
      kind,
      (fetchedAt ?? tomNow()).toUtc(),
      count,
      _merged(v4),
      _merged(v6),
    );
  }

  /// The list's name.
  final String name;

  /// What it names.
  final TomAnonymizingNetworkKind kind;

  /// When it was fetched or imported.
  final DateTime fetchedAt;

  /// How many addresses and ranges it was read from.
  final int entryCount;

  final List<(BigInt, BigInt)> _v4;
  final List<(BigInt, BigInt)> _v6;

  /// Whether [address] is on the list.
  bool contains(String address) {
    final parsed = InternetAddress.tryParse(address.trim());
    if (parsed == null) return false;
    var raw = parsed.rawAddress;
    var ranges = raw.length == 4 ? _v4 : _v6;
    // An IPv4 address written as IPv4-mapped IPv6 is looked up as IPv4.
    if (raw.length == 16 && _isMapped(raw)) {
      raw = Uint8List.sublistView(raw, 12);
      ranges = _v4;
    }
    final value = _integer(raw);
    var low = 0;
    var high = ranges.length - 1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      final (start, end) = ranges[mid];
      if (value < start) {
        high = mid - 1;
      } else if (value > end) {
        low = mid + 1;
      } else {
        return true;
      }
    }
    return false;
  }
}

/// Whether [raw] (16 bytes) is an IPv4-mapped IPv6 address, `::ffff:a.b.c.d`.
bool _isMapped(Uint8List raw) {
  for (var i = 0; i < 10; i++) {
    if (raw[i] != 0) return false;
  }
  return raw[10] == 0xff && raw[11] == 0xff;
}

/// [raw] as one unsigned integer.
BigInt _integer(List<int> raw) {
  var value = BigInt.zero;
  for (final byte in raw) {
    value = (value << 8) | BigInt.from(byte);
  }
  return value;
}

/// The first and last address of [text] (an address or CIDR range) and
/// whether it is IPv4; `null` for anything else.
(BigInt, BigInt, bool)? _rangeOf(String text) {
  final slash = text.indexOf('/');
  final address = InternetAddress.tryParse(
    slash < 0 ? text : text.substring(0, slash),
  );
  if (address == null) return null;
  var raw = address.rawAddress;
  var bits = raw.length * 8;
  var prefix = bits;
  if (slash >= 0) {
    final parsed = int.tryParse(text.substring(slash + 1));
    if (parsed == null || parsed < 0 || parsed > bits) return null;
    prefix = parsed;
  }
  if (raw.length == 16 && _isMapped(raw)) {
    raw = Uint8List.sublistView(raw, 12);
    prefix = prefix < 96 ? 0 : prefix - 96;
    bits = 32;
  }
  final host = bits - prefix;
  final mask = (BigInt.one << host) - BigInt.one;
  final start = _integer(raw) & ~mask;
  return (start, start | mask, raw.length == 4);
}

List<(BigInt, BigInt)> _merged(List<(BigInt, BigInt)> ranges) {
  ranges.sort((a, b) => a.$1.compareTo(b.$1));
  final merged = <(BigInt, BigInt)>[];
  for (final range in ranges) {
    if (merged.isNotEmpty && range.$1 <= merged.last.$2 + BigInt.one) {
      final last = merged.removeLast();
      merged.add((last.$1, range.$2 > last.$2 ? range.$2 : last.$2));
    } else {
      merged.add(range);
    }
  }
  return List.unmodifiable(merged);
}

/// The anonymizing-network lists of the installation, installed as a bean
/// ([resolve]).
///
/// [refresh] fetches every [sources] list through [client] and writes it to
/// [store] under `<prefix><name>.txt` with an index `<prefix>index.json` — run
/// once for the cluster by [refreshJobDefinition]; [import] writes a list
/// obtained otherwise (an air-gapped installation). [lookup] answers from the
/// lists in this node's memory, read from [store] by [load] and again at most
/// every [reloadInterval].
class TomAnonymizingNetworks {
  /// The lists of [sources], kept in [store].
  TomAnonymizingNetworks({
    required this.store,
    this.sources = const [],
    http.Client? client,
    this.prefix = 'anonymizing-networks/',
    this.reloadInterval = const Duration(minutes: 10),
  }) : _client = client;

  /// The store the lists are kept in, which every node reads.
  final TomBlobStore store;

  /// The lists [refresh] fetches.
  final List<TomAnonymizingNetworkSource> sources;

  /// The key prefix of the lists in [store].
  final String prefix;

  /// How often a lookup reads the store again.
  final Duration reloadInterval;

  final http.Client? _client;
  http.Client? _defaultClient;
  List<TomAnonymizingNetworkList> _lists = const [];
  DateTime? _loadedAt;

  /// The installed lists, or `null`.
  static TomAnonymizingNetworks? resolve() {
    final installed = TomBean.getBeanByType(TomAnonymizingNetworks);
    return installed is TomAnonymizingNetworks ? installed : null;
  }

  /// The lists in this node's memory.
  List<TomAnonymizingNetworkList> get lists => _lists;

  /// The first list [address] is on, or `null`. Reads the store again when
  /// the lists in memory are older than [reloadInterval]; a store that does
  /// not answer keeps them, logged.
  Future<TomAnonymizingNetworkHit?> lookup(String address) async {
    final loaded = _loadedAt;
    if (loaded == null ||
        TomClock.system.now().difference(loaded) >= reloadInterval) {
      try {
        await load();
      } on TomException catch (e) {
        _loadedAt = TomClock.system.now();
        tomLog.warn('The anonymizing-network lists could not be read: $e');
      }
    }
    for (final list in _lists) {
      if (list.contains(address)) {
        return TomAnonymizingNetworkHit(list.name, list.kind);
      }
    }
    return null;
  }

  /// Whether [address] is on any list.
  Future<bool> isAnonymizing(String address) async =>
      await lookup(address) != null;

  /// Reads every list of the store's index into memory.
  Future<void> load() async {
    final index = await _index();
    final lists = <TomAnonymizingNetworkList>[];
    for (final entry in index.values) {
      final name = entry['name'] as String;
      if (!await store.exists(_keyOf(name))) continue;
      lists.add(
        TomAnonymizingNetworkList.parse(
          name,
          TomAnonymizingNetworkKind.parse(entry['kind'] as String?),
          await _read(_keyOf(name)),
          fetchedAt: DateTime.tryParse('${entry['fetchedAt']}'),
        ),
      );
    }
    _lists = List.unmodifiable(lists);
    _loadedAt = TomClock.system.now();
  }

  /// Fetches every source and writes it to the store; answers how many
  /// entries each list holds. A source that fails is logged and keeps what
  /// the store held; the others are written.
  Future<Map<String, int>> refresh() async {
    final counts = <String, int>{};
    final client = _client ?? (_defaultClient ??= TomResilientClient());
    for (final source in sources) {
      try {
        final response = await client.get(source.uri);
        if (response.statusCode != 200) {
          tomLog.warn(
            'The anonymizing-network list ${source.name} answered '
            '${response.statusCode}; the stored list is kept.',
          );
          continue;
        }
        counts[source.name] = await import(
          source.name,
          source.kind,
          response.body,
        );
      } on Exception catch (e) {
        tomLog.warn(
          'The anonymizing-network list ${source.name} could not be '
          'fetched; the stored list is kept: $e',
        );
      }
    }
    return counts;
  }

  /// Writes [text] as the list [name] of [kind] to the store (an offline
  /// import, or what [refresh] fetched) and reads it into this node's memory;
  /// answers how many entries it holds.
  Future<int> import(
    String name,
    TomAnonymizingNetworkKind kind,
    String text,
  ) async {
    final list = TomAnonymizingNetworkList.parse(name, kind, text);
    await store.put(
      key: _keyOf(name),
      bytes: Stream.value(utf8.encode(text)),
      mediaType: 'text/plain',
    );
    final index = await _index();
    index[name] = {
      'name': name,
      'kind': kind.name,
      'fetchedAt': list.fetchedAt.toIso8601String(),
      'entries': list.entryCount,
    };
    await store.put(
      key: '${prefix}index.json',
      bytes: Stream.value(utf8.encode(jsonEncode(index))),
      mediaType: 'application/json',
    );
    _lists = List.unmodifiable([
      for (final held in _lists)
        if (held.name != name) held,
      list,
    ]);
    return list.entryCount;
  }

  /// A job running [refresh] on [schedule] (default: every six hours), once
  /// for the cluster ([TomScheduler]).
  TomJobDefinition refreshJobDefinition({
    String name = 'tom.authentication.anonymizing_networks.refresh',
    TomSchedule? schedule,
  }) => TomJobDefinition(
    name: name,
    schedule: schedule ?? TomIntervalSchedule(const Duration(hours: 6)),
    body: (_) => _TomAnonymizingNetworksRefresh(this),
    missedWindowPolicy: TomMissedWindowPolicy.runOnce,
  );

  String _keyOf(String name) => '$prefix$name.txt';

  Future<Map<String, Map<String, Object?>>> _index() async {
    final key = '${prefix}index.json';
    if (!await store.exists(key)) return {};
    final decoded = jsonDecode(await _read(key));
    if (decoded is! Map) return {};
    return {
      for (final e in decoded.entries)
        if (e.value is Map)
          '${e.key}': (e.value as Map).cast<String, Object?>(),
    };
  }

  Future<String> _read(String key) async {
    final bytes = <int>[];
    await for (final chunk in store.get(key)) {
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }
}

class _TomAnonymizingNetworksRefresh extends TomCommand {
  _TomAnonymizingNetworksRefresh(this._networks);

  final TomAnonymizingNetworks _networks;

  @override
  Future<Object?> execute() => _networks.refresh();
}

/// The risk signals of an address in one call, for a sign-in policy: where it
/// is (from the installed [TomIpLocations]) and whether it is on an
/// anonymizing-network list (the installed [TomAnonymizingNetworks]).
class TomAddressSignals {
  /// The signals of [address].
  const TomAddressSignals(this.address, this.location, this.anonymizing);

  /// The address.
  final String address;

  /// Where it is, or `null` (no service installed, or nothing known).
  final TomIpLocation? location;

  /// The list it is on, or `null`.
  final TomAnonymizingNetworkHit? anonymizing;

  /// Reads the signals of [address] from the installed services.
  static Future<TomAddressSignals> of(String address) async {
    TomIpLocation? location;
    try {
      location = await TomIpLocations.resolve()?.locate(address);
    } on TomIpLocationException catch (e) {
      tomLog.warn('No location for $address: $e');
    }
    return TomAddressSignals(
      address,
      location,
      await TomAnonymizingNetworks.resolve()?.lookup(address),
    );
  }
}
