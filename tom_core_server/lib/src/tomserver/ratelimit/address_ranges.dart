/// Address ranges in CIDR notation, and the filters a server applies to the
/// client address before anything else: a deny list and an allow list.
///
/// ## A range
///
/// `10.0.0.0/8`, `2001:db8::/32`, or a bare address — the range of that one
/// address. An IPv4 address mapped into IPv6 (`::ffff:192.0.2.1`, how a
/// dual-stack socket reports an IPv4 peer) lies in the IPv4 ranges its IPv4
/// address lies in.
///
/// ## The filters
///
/// An address in a deny range is refused; when allow ranges are set, an
/// address outside all of them is refused too. Deny beats allow: an address in
/// both is refused, so an allow list of a whole network can carry exceptions.
library;

import 'dart:io';
import 'dart:typed_data';

import '../little_things/server_exception.dart';

/// A failure reading an address range or the address settings, keyed
/// `rate_limit.address.<condition>`.
class TomAddressRangeException extends TomServerException {
  /// A failure with [key] and [defaultUserMessage].
  TomAddressRangeException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
  });
}

/// An address range in CIDR notation, IPv4 or IPv6.
final class TomCidrRange {
  TomCidrRange._(this.text, this._network, this.prefixLength);

  /// The range [text] names: `<address>/<prefix length>`, or a bare address.
  ///
  /// Throws `rate_limit.address.invalid_range` for anything else — an
  /// unparsable address, or a prefix length outside 0–32 (IPv4) or 0–128
  /// (IPv6).
  factory TomCidrRange.parse(String text) {
    final t = text.trim();
    final slash = t.indexOf('/');
    final address = InternetAddress.tryParse(
      slash < 0 ? t : t.substring(0, slash),
    );
    final bits = address == null ? 0 : address.rawAddress.length * 8;
    final prefix = slash < 0 ? bits : int.tryParse(t.substring(slash + 1));
    if (address == null || prefix == null || prefix < 0 || prefix > bits) {
      throw TomAddressRangeException(
        'rate_limit.address.invalid_range',
        "'$text' is not an address range: expected an IPv4 or IPv6 address, "
            'optionally followed by /<prefix length>.',
        parameters: {'range': text},
      );
    }
    return TomCidrRange._(t, address.rawAddress, prefix);
  }

  /// The ranges [raw] names: a list of range texts, or `null` for none.
  ///
  /// Throws `rate_limit.address.invalid_range` naming [setting] for a value
  /// that is not a list, and for an entry that is no range.
  static List<TomCidrRange> parseAll(Object? raw, String setting) {
    if (raw == null) return const [];
    if (raw is! List) {
      throw TomAddressRangeException(
        'rate_limit.address.invalid_range',
        "'$setting' must be a list of address ranges, not a "
            '${raw.runtimeType}.',
        parameters: {'setting': setting},
      );
    }
    return [for (final entry in raw) TomCidrRange.parse('$entry')];
  }

  /// The range as written.
  final String text;

  /// The number of leading bits a member shares with the range.
  final int prefixLength;

  final Uint8List _network;

  /// Whether the range is an IPv6 range.
  bool get isIPv6 => _network.length == 16;

  /// Whether [address] lies in the range.
  bool contains(InternetAddress address) {
    var raw = address.rawAddress;
    if (raw.length == 16 && _network.length == 4 && _isMappedIPv4(raw)) {
      raw = raw.sublist(12);
    }
    if (raw.length != _network.length) return false;
    var left = prefixLength;
    for (var i = 0; i < raw.length && left > 0; i++) {
      final take = left >= 8 ? 8 : left;
      final mask = (0xff << (8 - take)) & 0xff;
      if ((raw[i] & mask) != (_network[i] & mask)) return false;
      left -= take;
    }
    return true;
  }

  /// Whether the address [text] lies in the range; an unparsable text lies in
  /// none.
  bool containsText(String text) {
    final address = InternetAddress.tryParse(text);
    return address != null && contains(address);
  }

  /// Whether [raw] is `::ffff:a.b.c.d`.
  static bool _isMappedIPv4(Uint8List raw) {
    for (var i = 0; i < 10; i++) {
      if (raw[i] != 0) return false;
    }
    return raw[10] == 0xff && raw[11] == 0xff;
  }

  @override
  String toString() => text;
}

/// Whether [address] lies in any of [ranges]; an unparsable address lies in
/// none.
bool tomAddressInRanges(String address, Iterable<TomCidrRange> ranges) {
  final parsed = InternetAddress.tryParse(address);
  return parsed != null && ranges.any((range) => range.contains(parsed));
}

/// How a server answers a request it refuses by its address.
enum TomAddressRefusal {
  /// The connection is closed without an answer — nothing tells the caller a
  /// server is there. Where the request cannot be taken over (a request not
  /// served from a socket), it is answered `403` instead.
  close,

  /// Answered `403 Forbidden`.
  forbidden;

  /// The refusal named [raw] (`close`, `forbidden`); [setting] names the
  /// setting in the error.
  static TomAddressRefusal parse(Object? raw, String setting) {
    for (final value in values) {
      if (value.name == '$raw'.toLowerCase()) return value;
    }
    throw TomAddressRangeException(
      'rate_limit.address.invalid_response',
      "'$setting' must be close or forbidden, not '$raw'.",
      parameters: {'setting': setting, 'value': '$raw'},
    );
  }
}

/// Why a request was refused by its address — the `reason` label of the
/// refusal metric.
enum TomAddressRefusalReason {
  /// The address is in a deny range.
  denied,

  /// Allow ranges are set and the address is in none.
  notAllowed,

  /// The address is blocked for exceeding a rate limit.
  blocked,
}

/// The deny and allow lists, checked before anything else a server does.
final class TomAddressFilters {
  /// Filters refusing [deny] and, when [allow] is not empty, everything
  /// outside it; a refusal is answered as [response] says.
  const TomAddressFilters({
    this.deny = const [],
    this.allow = const [],
    this.response = TomAddressRefusal.forbidden,
  });

  /// The `addressFilters` settings:
  ///
  /// ```yaml
  /// addressFilters:
  ///   deny: [203.0.113.0/24]       # refused
  ///   allow: [10.0.0.0/8, 2001:db8:1::/48] # when set, only these are served
  ///   response: forbidden           # or close
  /// ```
  factory TomAddressFilters.fromSettings(Object? raw) {
    if (raw is! Map) {
      throw TomAddressRangeException(
        'rate_limit.address.invalid_filters',
        "'rateLimits.addressFilters' must be a map, not a "
            '${raw.runtimeType}.',
      );
    }
    final unknown = raw.keys
        .map((k) => '$k')
        .where((k) => !const {'deny', 'allow', 'response'}.contains(k));
    if (unknown.isNotEmpty) {
      throw TomAddressRangeException(
        'rate_limit.address.invalid_filters',
        "Unknown 'rateLimits.addressFilters' settings: ${unknown.join(', ')}.",
        parameters: {'keys': unknown.join(', ')},
      );
    }
    return TomAddressFilters(
      deny: TomCidrRange.parseAll(
        raw['deny'],
        'rateLimits.addressFilters.deny',
      ),
      allow: TomCidrRange.parseAll(
        raw['allow'],
        'rateLimits.addressFilters.allow',
      ),
      response: raw['response'] == null
          ? TomAddressRefusal.forbidden
          : TomAddressRefusal.parse(
              raw['response'],
              'rateLimits.addressFilters.response',
            ),
    );
  }

  /// The ranges refused.
  final List<TomCidrRange> deny;

  /// The ranges served; empty for every address not denied.
  final List<TomCidrRange> allow;

  /// How a refused request is answered.
  final TomAddressRefusal response;

  /// Why [address] is refused, or `null` when it passes.
  ///
  /// An address that cannot be told (`null`) or parsed passes when no allow
  /// ranges are set and is refused when they are: an allow list admits only
  /// what it can place.
  TomAddressRefusalReason? refusalOf(String? address) {
    final parsed = address == null ? null : InternetAddress.tryParse(address);
    if (parsed == null) {
      return allow.isEmpty ? null : TomAddressRefusalReason.notAllowed;
    }
    if (deny.any((range) => range.contains(parsed))) {
      return TomAddressRefusalReason.denied;
    }
    if (allow.isNotEmpty && !allow.any((range) => range.contains(parsed))) {
      return TomAddressRefusalReason.notAllowed;
    }
    return null;
  }
}
