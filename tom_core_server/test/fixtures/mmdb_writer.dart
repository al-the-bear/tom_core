/// A minimal MaxMind DB (format 2.0) writer for the test databases of
/// `ip_location_test.dart`: an IPv6 search tree with IPv4 under `::/96`,
/// 24-bit records, the data section without pointers.
///
/// `test/fixtures/geo/build_test_mmdb.dart` writes the bundled files with it;
/// the suite reads those files, as an installation reads DB-IP Lite.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// One network and its record.
class MmdbNetwork {
  /// [cidr] (`192.0.2.0/24`, `2001:db8::/32`) holding [record].
  const MmdbNetwork(this.cidr, this.record);

  /// The network.
  final String cidr;

  /// Its record.
  final Map<String, Object?> record;
}

/// The file holding [networks], its metadata naming [databaseType].
Uint8List writeMmdb(
  List<MmdbNetwork> networks, {
  String databaseType = 'Tom-Test-City',
  int buildEpoch = 1798761600,
}) {
  // Nodes of the trie: each side holds a node index, -1 (empty), or
  // -(2 + data index).
  final nodes = <List<int>>[
    [-1, -1],
  ];
  final data = BytesBuilder();
  final offsets = <int>[];
  for (final network in networks) {
    final (bits, length) = _bitsOf(network.cidr);
    offsets.add(data.length);
    data.add(_encode(network.record));
    final marker = -(2 + offsets.length - 1);
    var node = 0;
    for (var i = 0; i < length; i++) {
      final bit = bits[i];
      if (i == length - 1) {
        nodes[node][bit] = marker;
        break;
      }
      var next = nodes[node][bit];
      if (next < 0) {
        nodes.add([-1, -1]);
        next = nodes.length - 1;
        nodes[node][bit] = next;
      }
      node = next;
    }
  }
  final nodeCount = nodes.length;
  final tree = BytesBuilder();
  for (final node in nodes) {
    for (final side in node) {
      final value = side >= 0
          ? side
          : side == -1
          ? nodeCount
          : nodeCount + 16 + offsets[-side - 2];
      tree.add([(value >> 16) & 0xff, (value >> 8) & 0xff, value & 0xff]);
    }
  }
  final out = BytesBuilder()
    ..add(tree.takeBytes())
    ..add(List.filled(16, 0))
    ..add(data.takeBytes())
    ..add([0xAB, 0xCD, 0xEF, ...ascii.encode('MaxMind.com')])
    ..add(
      _encode({
        'binary_format_major_version': 2,
        'binary_format_minor_version': 0,
        'build_epoch': buildEpoch,
        'database_type': databaseType,
        'description': {'en': 'Tom Core test database'},
        'ip_version': 6,
        'languages': ['en'],
        'node_count': nodeCount,
        'record_size': 24,
      }),
    );
  return out.takeBytes();
}

(List<int>, int) _bitsOf(String cidr) {
  final slash = cidr.indexOf('/');
  final address = InternetAddress(cidr.substring(0, slash));
  var prefix = int.parse(cidr.substring(slash + 1));
  var raw = address.rawAddress;
  if (raw.length == 4) {
    raw = Uint8List.fromList([...List.filled(12, 0), ...raw]);
    prefix += 96;
  }
  return (
    [for (var i = 0; i < 128; i++) (raw[i >> 3] >> (7 - (i & 7))) & 1],
    prefix,
  );
}

List<int> _encode(Object? value) {
  List<int> head(int type, int size) {
    final control = <int>[];
    int first(int bits) => type <= 7 ? (type << 5) | bits : bits;
    List<int> typeByte() => type <= 7 ? const [] : [type - 7];
    if (size < 29) {
      control.add(first(size));
      control.addAll(typeByte());
    } else if (size < 285) {
      control.add(first(29));
      control.addAll(typeByte());
      control.add(size - 29);
    } else {
      final rest = size - 285;
      control.add(first(30));
      control.addAll(typeByte());
      control.addAll([rest >> 8, rest & 0xff]);
    }
    return control;
  }

  List<int> unsigned(int value) {
    final bytes = <int>[];
    while (value > 0) {
      bytes.insert(0, value & 0xff);
      value >>= 8;
    }
    return bytes;
  }

  switch (value) {
    case String():
      final bytes = utf8.encode(value);
      return [...head(2, bytes.length), ...bytes];
    case double():
      final bytes = (ByteData(8)..setFloat64(0, value)).buffer.asUint8List();
      return [...head(3, 8), ...bytes];
    case bool():
      return head(14, value ? 1 : 0);
    case int() when value >= 0 && value < 0x100000000:
      final bytes = unsigned(value);
      return [...head(6, bytes.length), ...bytes];
    case int():
      final bytes = unsigned(value);
      return [...head(9, bytes.length), ...bytes];
    case List():
      return [...head(11, value.length), for (final e in value) ..._encode(e)];
    case Map():
      return [
        ...head(7, value.length),
        for (final e in value.entries) ...[
          ..._encode('${e.key}'),
          ..._encode(e.value),
        ],
      ];
    default:
      throw ArgumentError('cannot encode $value');
  }
}

/// A City record in the GeoIP2 / DB-IP layout.
Map<String, Object?> cityRecord({
  required String country,
  required String countryName,
  required String continent,
  String? subdivision,
  String? city,
  double? latitude,
  double? longitude,
  int? accuracyRadius,
  String? timeZone,
}) => {
  'continent': {'code': continent},
  'country': {
    'iso_code': country,
    'names': {'en': countryName},
  },
  if (subdivision != null)
    'subdivisions': [
      {
        'names': {'en': subdivision},
      },
    ],
  if (city != null)
    'city': {
      'names': {'en': city},
    },
  if (latitude != null)
    'location': {
      'latitude': latitude,
      'longitude': longitude,
      'accuracy_radius': ?accuracyRadius,
      'time_zone': ?timeZone,
    },
};
