/// Where an IP address is: its country and approximate place, from a local
/// database file in the MaxMind DB format (MMDB) — DB-IP Lite, which an
/// installation ships, or a replacement of the same format it mounts.
///
/// No lookup makes a network call: [TomMmdbReader] reads the file into memory
/// and answers from it, and [TomMmdbIpLocations] loads it again when the file
/// changes, without a restart. The sign-in policies read it through
/// `TomSignInAttempt.location` for the address of the request.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../little_things/server_exception.dart';

/// A MaxMind DB file could not be read, or an address could not be parsed.
class TomIpLocationException extends TomServerException {
  /// An exception with [key].
  TomIpLocationException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
  });
}

/// Where an address is, as the database answers it. Every field the database
/// does not carry is `null`.
class TomIpLocation {
  /// A location.
  const TomIpLocation({
    this.countryCode,
    this.countryName,
    this.continentCode,
    this.subdivision,
    this.city,
    this.latitude,
    this.longitude,
    this.accuracyRadiusKm,
    this.timeZone,
  });

  /// The country's ISO 3166-1 alpha-2 code, e.g. `DE`.
  final String? countryCode;

  /// The country's English name.
  final String? countryName;

  /// The continent's code, e.g. `EU`.
  final String? continentCode;

  /// The first subdivision's English name (a state or region).
  final String? subdivision;

  /// The city's English name.
  final String? city;

  /// The approximate latitude.
  final double? latitude;

  /// The approximate longitude.
  final double? longitude;

  /// The radius around the coordinates the address is likely within, in
  /// kilometres, when the database says.
  final int? accuracyRadiusKm;

  /// The IANA time zone, when the database says.
  final String? timeZone;

  /// A location from a record of the GeoIP2 / DB-IP City layout: `country`,
  /// `continent`, `subdivisions`, `city`, `location`.
  factory TomIpLocation.fromRecord(Map<String, Object?> record) {
    Map<String, Object?>? map(Object? value) =>
        value is Map ? value.cast<String, Object?>() : null;
    String? name(Map<String, Object?>? of) {
      final names = map(of?['names']);
      final english = names?['en'];
      return english is String ? english : null;
    }

    final country = map(record['country']) ?? map(record['registered_country']);
    final subdivisions = record['subdivisions'];
    final location = map(record['location']);
    double? number(Object? value) => value is num ? value.toDouble() : null;
    final radius = location?['accuracy_radius'];
    return TomIpLocation(
      countryCode: country?['iso_code'] as String?,
      countryName: name(country),
      continentCode: map(record['continent'])?['code'] as String?,
      subdivision: subdivisions is List && subdivisions.isNotEmpty
          ? name(map(subdivisions.first))
          : null,
      city: name(map(record['city'])),
      latitude: number(location?['latitude']),
      longitude: number(location?['longitude']),
      accuracyRadiusKm: radius is num ? radius.toInt() : null,
      timeZone: location?['time_zone'] as String?,
    );
  }

  @override
  String toString() =>
      'TomIpLocation(${[countryCode, subdivision, city].whereType<String>().join(' / ')})';
}

/// The metadata of a MaxMind DB file.
class TomMmdbMetadata {
  /// Metadata read from the file.
  const TomMmdbMetadata({
    required this.nodeCount,
    required this.recordSize,
    required this.ipVersion,
    required this.databaseType,
    required this.buildEpoch,
    required this.languages,
    required this.description,
  });

  /// The number of nodes of the search tree.
  final int nodeCount;

  /// The size of a record in bits: 24, 28 or 32.
  final int recordSize;

  /// 4 or 6: the addresses the tree holds.
  final int ipVersion;

  /// The database type, e.g. `DBIP-City-Lite`.
  final String databaseType;

  /// When the database was built.
  final DateTime buildEpoch;

  /// The languages of its names.
  final List<String> languages;

  /// Its descriptions by language.
  final Map<String, String> description;
}

/// A MaxMind DB file in memory (format 2.0): the search tree over the
/// address bits, and the data section its records point to.
class TomMmdbReader {
  TomMmdbReader._(this._bytes, this.metadata, this._treeSize, this._ipv4Start);

  /// Reads [bytes], a whole MaxMind DB file; throws `ip_location.mmdb.invalid`
  /// when they are not one.
  factory TomMmdbReader.fromBytes(Uint8List bytes) {
    final metadataStart = _metadataStart(bytes);
    if (metadataStart == null) {
      throw _invalid('the metadata marker is missing');
    }
    final raw = _Decoder(bytes, metadataStart).decode(metadataStart);
    if (raw is! Map) throw _invalid('the metadata is not a map');
    final meta = raw.cast<String, Object?>();
    int integer(String key) {
      final value = meta[key];
      if (value is int) return value;
      if (value is BigInt) return value.toInt();
      throw _invalid('the metadata lacks $key');
    }

    final major = integer('binary_format_major_version');
    if (major != 2) throw _invalid('format version $major is not 2');
    final recordSize = integer('record_size');
    if (![24, 28, 32].contains(recordSize)) {
      throw _invalid('record size $recordSize');
    }
    final description = meta['description'];
    final languages = meta['languages'];
    final metadata = TomMmdbMetadata(
      nodeCount: integer('node_count'),
      recordSize: recordSize,
      ipVersion: integer('ip_version'),
      databaseType: '${meta['database_type'] ?? ''}',
      buildEpoch: DateTime.fromMillisecondsSinceEpoch(
        integer('build_epoch') * 1000,
        isUtc: true,
      ),
      languages: languages is List
          ? List.unmodifiable(languages.map((e) => '$e'))
          : const [],
      description: description is Map
          ? Map.unmodifiable(description.map((k, v) => MapEntry('$k', '$v')))
          : const {},
    );
    final treeSize = metadata.recordSize * 2 ~/ 8 * metadata.nodeCount;
    if (treeSize + 16 > metadataStart) {
      throw _invalid('the search tree runs past the data section');
    }
    final reader = TomMmdbReader._(bytes, metadata, treeSize, 0);
    return TomMmdbReader._(
      bytes,
      metadata,
      treeSize,
      metadata.ipVersion == 6 ? reader._ipv4StartNode() : 0,
    );
  }

  /// Reads the file at [path].
  static Future<TomMmdbReader> open(String path) async =>
      TomMmdbReader.fromBytes(await File(path).readAsBytes());

  final Uint8List _bytes;

  /// The file's metadata.
  final TomMmdbMetadata metadata;

  final int _treeSize;
  final int _ipv4Start;

  static final List<int> _marker = [
    0xAB, 0xCD, 0xEF, //
    ...ascii.encode('MaxMind.com'),
  ];

  /// The record the database holds for [address] — an IPv4 or IPv6 address
  /// in text — or `null` when it holds none. Throws
  /// `ip_location.address.invalid` for text that is no address.
  Object? lookup(String address) {
    final parsed = InternetAddress.tryParse(address.trim());
    if (parsed == null) {
      throw TomIpLocationException(
        'ip_location.address.invalid',
        'The address is not an IP address.',
        parameters: {'address': address},
      );
    }
    final raw = parsed.rawAddress;
    if (raw.length == 16 && metadata.ipVersion == 4) return null;
    var node = raw.length == 4 ? _ipv4Start : 0;
    final bits = raw.length * 8;
    final nodeCount = metadata.nodeCount;
    for (var i = 0; i < bits && node < nodeCount; i++) {
      final bit = (raw[i >> 3] >> (7 - (i & 7))) & 1;
      node = _record(node, bit);
    }
    if (node == nodeCount) return null;
    if (node < nodeCount) return null;
    final offset = node - nodeCount - 16;
    return _Decoder(_bytes, _treeSize + 16).decode(_treeSize + 16 + offset);
  }

  /// The node an IPv4 address starts at in an IPv6 tree: 96 zero bits in.
  int _ipv4StartNode() {
    var node = 0;
    for (var i = 0; i < 96 && node < metadata.nodeCount; i++) {
      node = _record(node, 0);
    }
    return node;
  }

  int _record(int node, int side) {
    final b = _bytes;
    switch (metadata.recordSize) {
      case 24:
        final at = node * 6 + side * 3;
        return (b[at] << 16) | (b[at + 1] << 8) | b[at + 2];
      case 28:
        final at = node * 7;
        if (side == 0) {
          return ((b[at + 3] & 0xF0) << 20) |
              (b[at] << 16) |
              (b[at + 1] << 8) |
              b[at + 2];
        }
        return ((b[at + 3] & 0x0F) << 24) |
            (b[at + 4] << 16) |
            (b[at + 5] << 8) |
            b[at + 6];
      default:
        final at = node * 8 + side * 4;
        return (b[at] << 24) | (b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3];
    }
  }

  static int? _metadataStart(Uint8List bytes) {
    final from = bytes.length - _marker.length;
    final stop = bytes.length > 128 * 1024 ? bytes.length - 128 * 1024 : 0;
    for (var at = from; at >= stop; at--) {
      var match = true;
      for (var i = 0; i < _marker.length; i++) {
        if (bytes[at + i] != _marker[i]) {
          match = false;
          break;
        }
      }
      if (match) return at + _marker.length;
    }
    return null;
  }

  static TomIpLocationException _invalid(String why) => TomIpLocationException(
    'ip_location.mmdb.invalid',
    'The file is not a MaxMind DB: $why.',
    parameters: {'reason': why},
  );
}

/// Decodes the data section of a MaxMind DB file, whose pointers are offsets
/// from [_base].
class _Decoder {
  _Decoder(this._bytes, this._base);

  final Uint8List _bytes;
  final int _base;
  int _at = 0;

  Object? decode(int offset) {
    _at = offset;
    return _value();
  }

  Object? _value() {
    final control = _bytes[_at++];
    var type = control >> 5;
    if (type == 1) {
      final target = _pointer(control);
      final saved = _at;
      _at = _base + target;
      final value = _value();
      _at = saved;
      return value;
    }
    if (type == 0) type = 7 + _bytes[_at++];
    final size = _size(control & 0x1f);
    switch (type) {
      case 2:
        return utf8.decode(_take(size));
      case 3:
        return ByteData.sublistView(_take(8)).getFloat64(0);
      case 4:
        return Uint8List.fromList(_take(size));
      case 5 || 6 || 8:
        var value = 0;
        for (final byte in _take(size)) {
          value = (value << 8) | byte;
        }
        if (type == 8 && size == 4 && value & 0x80000000 != 0) {
          value -= 0x100000000;
        }
        return value;
      case 9 || 10:
        var value = BigInt.zero;
        for (final byte in _take(size)) {
          value = (value << 8) | BigInt.from(byte);
        }
        return value.isValidInt ? value.toInt() : value;
      case 7:
        final map = <String, Object?>{};
        for (var i = 0; i < size; i++) {
          final key = _value();
          map['$key'] = _value();
        }
        return map;
      case 11:
        return [for (var i = 0; i < size; i++) _value()];
      case 14:
        return size != 0;
      case 15:
        return ByteData.sublistView(_take(4)).getFloat32(0);
      default:
        throw TomMmdbReader._invalid('data type $type');
    }
  }

  int _pointer(int control) {
    final ss = (control >> 3) & 3;
    final vvv = control & 7;
    int next(int n) {
      var value = 0;
      for (var i = 0; i < n; i++) {
        value = (value << 8) | _bytes[_at++];
      }
      return value;
    }

    return switch (ss) {
      0 => (vvv << 8) | next(1),
      1 => ((vvv << 16) | next(2)) + 2048,
      2 => ((vvv << 24) | next(3)) + 526336,
      _ => next(4),
    };
  }

  int _size(int size) {
    if (size < 29) return size;
    if (size == 29) return 29 + _bytes[_at++];
    if (size == 30) return 285 + ((_bytes[_at++] << 8) | _bytes[_at++]);
    return 65821 +
        ((_bytes[_at++] << 16) | (_bytes[_at++] << 8) | _bytes[_at++]);
  }

  Uint8List _take(int n) {
    final slice = Uint8List.sublistView(_bytes, _at, _at + n);
    _at += n;
    return slice;
  }
}

/// Where IP addresses are, as the installation answers it; installed as a
/// bean. [TomMmdbIpLocations] is the reference.
abstract interface class TomIpLocations {
  /// Where [address] is, or `null` when the database holds nothing for it.
  Future<TomIpLocation?> locate(String address);

  /// The installed service, or `null`.
  static TomIpLocations? resolve() {
    final installed = TomBean.getBeanByType(TomIpLocations);
    return installed is TomIpLocations ? installed : null;
  }
}

/// [TomIpLocations] over the MaxMind DB file at [path] — DB-IP Lite
/// (`dbip-city-lite-<yyyy>-<mm>.mmdb`, CC BY 4.0) or a replacement of the same
/// format mounted in its place. The file is read into memory; at most every
/// [checkInterval] a lookup compares the file's modification time and size
/// with those it was read at and reads it again when either changed, so a
/// replaced file is used without a restart. A file that cannot be read keeps
/// the copy in memory and is logged.
class TomMmdbIpLocations implements TomIpLocations {
  /// Locations from the file at [path].
  TomMmdbIpLocations(
    this.path, {
    this.checkInterval = const Duration(seconds: 30),
  });

  /// The MaxMind DB file.
  final String path;

  /// How often a lookup checks whether the file changed.
  final Duration checkInterval;

  TomMmdbReader? _reader;
  DateTime? _modified;
  int? _size;
  DateTime? _checkedAt;

  /// The metadata of the file in memory, or `null` before the first load.
  TomMmdbMetadata? get metadata => _reader?.metadata;

  /// Reads the file now. Throws `ip_location.mmdb.invalid` when it is no
  /// MaxMind DB, `ip_location.mmdb.missing` when there is none.
  Future<void> reload() async {
    final file = File(path);
    if (!await file.exists()) {
      throw TomIpLocationException(
        'ip_location.mmdb.missing',
        'The IP location database file does not exist.',
        parameters: {'path': path},
      );
    }
    final stat = await file.stat();
    _reader = TomMmdbReader.fromBytes(await file.readAsBytes());
    _modified = stat.modified;
    _size = stat.size;
    _checkedAt = TomClock.system.now();
  }

  @override
  Future<TomIpLocation?> locate(String address) async {
    await _current();
    final record = _reader!.lookup(address);
    return record is Map
        ? TomIpLocation.fromRecord(record.cast<String, Object?>())
        : null;
  }

  Future<void> _current() async {
    if (_reader == null) return reload();
    final now = TomClock.system.now();
    if (_checkedAt != null && now.difference(_checkedAt!) < checkInterval) {
      return;
    }
    _checkedAt = now;
    try {
      final stat = await File(path).stat();
      if (stat.type == FileSystemEntityType.notFound) return;
      if (stat.modified != _modified || stat.size != _size) await reload();
    } on TomException catch (e) {
      tomLog.warn('The IP location database could not be read again: $e');
    }
  }
}
