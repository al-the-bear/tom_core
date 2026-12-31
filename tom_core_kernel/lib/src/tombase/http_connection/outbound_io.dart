/// Outbound connections on `dart:io`: a forward proxy and an address guard
/// for the framework's outgoing HTTP calls.
///
/// [TomOutboundConnections.install] puts both behind
/// [TomOutboundHttp.clientFactory], so every [TomResilientClient] made
/// without an inner client — the framework's own calls — connects through
/// them. A server installs them from its `httpClient` configuration:
///
/// ```yaml
/// httpClient:
///   proxy:
///     url: http://proxy.internal:3128
///     noProxy: [localhost, .svc.cluster.local, 10.0.0.0/8]
///     username: secret:vault:kv/proxy#user      # resolved by TomSecrets
///     password: secret:vault:kv/proxy#password
///   addressGuard:
///     enabled: true
///     allow: [10.20.0.0/16]
/// ```
///
/// ## The proxy
///
/// Plain `http` goes to the proxy as an absolute-form request, `https`
/// through a `CONNECT` tunnel, with `Proxy-Authorization: Basic` when the
/// proxy has credentials. A host in [TomOutboundProxy.noProxy] — a name, a
/// `.domain` suffix, an address or a CIDR range, or `*` — is reached
/// directly.
///
/// ## The address guard
///
/// [TomAddressGuard] refuses a connection to a loopback, private, link-local,
/// unique-local, unspecified or multicast address, or a cloud metadata
/// service, unless an allow entry covers it. It checks every address the
/// host resolves to, then connects to the checked address itself, so a name
/// that resolves differently a moment later (DNS rebinding) cannot reach
/// another one; TLS still verifies the certificate against the host name.
/// Every connection is checked, so every redirect is: each redirect target
/// opens a connection of its own. Through a proxy the target host is
/// resolved and checked here before the tunnel is asked for; the proxy
/// resolves it again on its side.
library;

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' show Client;
import 'package:http/io_client.dart';

import 'resilience.dart';

// =============================================================================
// PROXY
// =============================================================================

/// A forward proxy for outgoing calls.
class TomOutboundProxy {
  /// A proxy at [url] (`http://host:port`), reached directly for the hosts
  /// [noProxy] names, with [username] and [password] when it asks for them.
  TomOutboundProxy({
    required this.url,
    List<String> noProxy = const [],
    this.username,
    this.password,
  }) : noProxy = List.unmodifiable(noProxy) {
    if (!url.isScheme('http') || url.host.isEmpty) {
      throw TomHttpResilienceException(
        'http.client.config.invalid',
        "The proxy URL must be http://host:port, not '$url'.",
        parameters: {'key': 'proxy.url'},
      );
    }
    if ((username == null) != (password == null)) {
      throw TomHttpResilienceException(
        'http.client.config.invalid',
        'A proxy takes a username and a password, or neither.',
        parameters: {'key': 'proxy'},
      );
    }
  }

  /// The proxy's URL.
  final Uri url;

  /// The hosts reached directly: a name (`localhost`), a domain and its
  /// subdomains (`.svc.cluster.local` or `svc.cluster.local`), an address,
  /// a CIDR range (`10.0.0.0/8`), or `*` for every host.
  final List<String> noProxy;

  /// The proxy's user, or `null`.
  final String? username;

  /// The proxy's password, or `null`.
  final String? password;

  /// The proxy of a configuration [map]: `url`, `noProxy` (a list), and
  /// `username` / `password` (secret references, resolved before the
  /// configuration is read). `null` or a map without `url`: no proxy.
  ///
  /// Throws `http.client.config.invalid` for a value of the wrong shape.
  static TomOutboundProxy? fromConfiguration(Object? map) {
    if (map == null || map == false) return null;
    if (map is! Map) {
      throw TomHttpResilienceException(
        'http.client.config.invalid',
        "The HTTP client setting 'proxy' must be a map.",
        parameters: {'key': 'proxy'},
      );
    }
    final url = map['url'];
    if (url == null) return null;
    final noProxy = map['noProxy'];
    if (noProxy != null && noProxy is! List) {
      throw TomHttpResilienceException(
        'http.client.config.invalid',
        "The HTTP client setting 'proxy.noProxy' must be a list.",
        parameters: {'key': 'proxy.noProxy'},
      );
    }
    final parsed = Uri.tryParse('$url');
    if (parsed == null) {
      throw TomHttpResilienceException(
        'http.client.config.invalid',
        "The proxy URL must be http://host:port, not '$url'.",
        parameters: {'key': 'proxy.url'},
      );
    }
    return TomOutboundProxy(
      url: parsed,
      noProxy: [for (final e in noProxy as List? ?? const []) '$e'],
      username: map['username']?.toString(),
      password: map['password']?.toString(),
    );
  }

  /// Whether [uri]'s host is reached directly.
  bool bypasses(Uri uri) {
    final host = uri.host.toLowerCase();
    final address = InternetAddress.tryParse(host);
    for (final raw in noProxy) {
      final entry = raw.trim().toLowerCase();
      if (entry.isEmpty) continue;
      if (entry == '*') return true;
      if (entry.contains('/')) {
        final range = TomAddressRange.tryParse(entry);
        if (range != null && address != null && range.contains(address)) {
          return true;
        }
        continue;
      }
      final domain = entry.startsWith('.') ? entry.substring(1) : entry;
      if (host == domain || host.endsWith('.$domain')) return true;
    }
    return false;
  }

  /// The `findProxy` answer for [uri]: `DIRECT`, or `PROXY [user:pass@]h:p`.
  String findProxy(Uri uri) {
    if (bypasses(uri)) return 'DIRECT';
    final port = url.hasPort ? url.port : 80;
    final credentials = username == null ? '' : '$username:$password@';
    return 'PROXY $credentials${url.host}:$port';
  }
}

// =============================================================================
// ADDRESS GUARD
// =============================================================================

/// An address range: an address and a prefix length.
class TomAddressRange {
  TomAddressRange._(this._bytes, this.prefixLength, this.text);

  final List<int> _bytes;

  /// The prefix length in bits.
  final int prefixLength;

  /// The range as written.
  final String text;

  /// The range [text] — `10.0.0.0/8`, `fd00::/8`, or one address — or `null`
  /// when it is none.
  static TomAddressRange? tryParse(String text) {
    final slash = text.indexOf('/');
    final address = InternetAddress.tryParse(
      slash < 0 ? text : text.substring(0, slash),
    );
    if (address == null) return null;
    final bits = address.rawAddress.length * 8;
    final prefix = slash < 0 ? bits : int.tryParse(text.substring(slash + 1));
    if (prefix == null || prefix < 0 || prefix > bits) return null;
    return TomAddressRange._(address.rawAddress, prefix, text);
  }

  /// Whether [address] lies in the range (an IPv4-mapped IPv6 address as its
  /// IPv4 address).
  bool contains(InternetAddress address) {
    final raw = _ipv4Mapped(address.rawAddress) ?? address.rawAddress;
    if (raw.length != _bytes.length) return false;
    var left = prefixLength;
    for (var i = 0; left > 0; i++, left -= 8) {
      final mask = left >= 8 ? 0xff : (0xff << (8 - left)) & 0xff;
      if ((raw[i] & mask) != (_bytes[i] & mask)) return false;
    }
    return true;
  }

  @override
  String toString() => text;
}

List<int>? _ipv4Mapped(List<int> raw) {
  if (raw.length != 16) return null;
  for (var i = 0; i < 10; i++) {
    if (raw[i] != 0) return null;
  }
  if (raw[10] != 0xff || raw[11] != 0xff) return null;
  return raw.sublist(12);
}

/// Refuses outgoing connections to addresses inside the deployment's own
/// network — see the library documentation.
///
/// Refused, unless [allow] covers the address:
///
/// | Kind | Ranges |
/// | ---- | ------ |
/// | loopback | `127.0.0.0/8`, `::1` |
/// | private | `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `100.64.0.0/10` (carrier-grade NAT) |
/// | link-local | `169.254.0.0/16`, `fe80::/10` |
/// | unique-local | `fc00::/7` |
/// | metadata | `169.254.169.254`, `169.254.170.2`, `169.254.170.23`, `fd00:ec2::254`, `fd00:ec2::23`, and the names `metadata.google.internal`, `metadata.goog`, `metadata` |
/// | unspecified | `0.0.0.0/8`, `::` |
/// | multicast | `224.0.0.0/4`, `ff00::/8` |
///
/// A metadata service is refused even when [allow] covers its range: it is
/// allowed only by naming its address exactly.
class TomAddressGuard {
  /// A guard refusing the ranges above, except what [allow] (addresses and
  /// CIDR ranges) covers. [lookup] resolves a host name (tests replace it).
  TomAddressGuard({
    List<String> allow = const [],
    Future<List<InternetAddress>> Function(String host)? lookup,
  }) : allow = List.unmodifiable([
         for (final entry in allow) _range(entry, 'addressGuard.allow'),
       ]),
       _lookup = lookup ?? InternetAddress.lookup;

  /// The addresses and ranges let through although refused otherwise.
  final List<TomAddressRange> allow;

  final Future<List<InternetAddress>> Function(String host) _lookup;

  /// The metadata services' host names.
  static const Set<String> metadataHosts = {
    'metadata.google.internal',
    'metadata.goog',
    'metadata',
  };

  static final List<TomAddressRange> _metadata = [
    for (final a in const [
      '169.254.169.254',
      '169.254.170.2',
      '169.254.170.23',
      'fd00:ec2::254',
      'fd00:ec2::23',
    ])
      TomAddressRange.tryParse(a)!,
  ];

  static final List<(String, TomAddressRange)> _refused = [
    for (final (kind, ranges) in const [
      ('loopback', ['127.0.0.0/8', '::1/128']),
      (
        'private',
        ['10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '100.64.0.0/10'],
      ),
      ('link-local', ['169.254.0.0/16', 'fe80::/10']),
      ('unique-local', ['fc00::/7']),
      ('unspecified', ['0.0.0.0/8', '::/128']),
      ('multicast', ['224.0.0.0/4', 'ff00::/8']),
    ])
      for (final r in ranges) (kind, TomAddressRange.tryParse(r)!),
  ];

  /// The guard of a configuration [map] — `enabled` (default `true` when the
  /// map is given) and `allow` (a list) — or `null` when it is off.
  ///
  /// Throws `http.client.config.invalid` for a value of the wrong shape.
  static TomAddressGuard? fromConfiguration(Object? map) {
    if (map == null || map == false) return null;
    if (map == true) return TomAddressGuard();
    if (map is! Map) {
      throw TomHttpResilienceException(
        'http.client.config.invalid',
        "The HTTP client setting 'addressGuard' must be a map, true or false.",
        parameters: {'key': 'addressGuard'},
      );
    }
    if (map['enabled'] == false) return null;
    final allow = map['allow'];
    if (allow != null && allow is! List) {
      throw TomHttpResilienceException(
        'http.client.config.invalid',
        "The HTTP client setting 'addressGuard.allow' must be a list.",
        parameters: {'key': 'addressGuard.allow'},
      );
    }
    return TomAddressGuard(
      allow: [for (final e in allow as List? ?? const []) '$e'],
    );
  }

  static TomAddressRange _range(String entry, String key) {
    final range = TomAddressRange.tryParse(entry.trim());
    if (range == null) {
      throw TomHttpResilienceException(
        'http.client.config.invalid',
        "'$entry' is no address or CIDR range ($key).",
        parameters: {'key': key, 'value': entry},
      );
    }
    return range;
  }

  /// Why [address] is refused (`loopback`, `private`, `metadata`, ...), or
  /// `null` when it is not.
  String? refusalOf(InternetAddress address) {
    if (_metadata.any((m) => m.contains(address))) {
      return _allowsExactly(address) ? null : 'metadata';
    }
    for (final (kind, range) in _refused) {
      if (range.contains(address)) {
        return allow.any((a) => a.contains(address)) ? null : kind;
      }
    }
    return null;
  }

  /// Whether an allow entry names [address] itself (a single address).
  bool _allowsExactly(InternetAddress address) => allow.any(
    (a) => a.prefixLength == a._bytes.length * 8 && a.contains(address),
  );

  /// The addresses [host] resolves to, every one checked. Throws
  /// [TomHttpResilienceException] `http.client.address_refused` when one is
  /// refused or [host] names a metadata service.
  Future<List<InternetAddress>> resolve(String host) async {
    final name = host.toLowerCase();
    if (metadataHosts.contains(name) &&
        !_metadata.any((m) => allow.any((a) => a.text == m.text))) {
      throw _refusedException(host, name, 'metadata');
    }
    final literal = InternetAddress.tryParse(
      name.startsWith('[') && name.endsWith(']')
          ? name.substring(1, name.length - 1)
          : name,
    );
    final addresses = literal != null ? [literal] : await _lookup(host);
    for (final address in addresses) {
      final reason = refusalOf(address);
      if (reason != null) {
        throw _refusedException(host, address.address, reason);
      }
    }
    return addresses;
  }

  static TomHttpResilienceException _refusedException(
    String host,
    String address,
    String reason,
  ) => TomHttpResilienceException(
    'http.client.address_refused',
    'The connection to $host was refused: $address is a $reason address.',
    parameters: {'host': host, 'address': address, 'reason': reason},
  );

  /// The connection factory of an [HttpClient] guarded by this guard (TLS
  /// with [context] for a direct `https` connection).
  Future<ConnectionTask<Socket>> Function(Uri, String?, int?)
  connectionFactory({SecurityContext? context}) =>
      (uri, proxyHost, proxyPort) async {
        final addresses = await resolve(uri.host);
        if (proxyHost != null) {
          return Socket.startConnect(proxyHost, proxyPort!);
        }
        final port = uri.hasPort
            ? uri.port
            : (uri.isScheme('https') ? 443 : 80);
        final socket = () async {
          final plain = await Socket.connect(addresses.first, port);
          if (!uri.isScheme('https')) return plain;
          return SecureSocket.secure(plain, host: uri.host, context: context);
        }();
        return ConnectionTask.fromSocket(socket, () {
          unawaited(socket.then((s) => s.destroy(), onError: (_) {}));
        });
      };
}

// =============================================================================
// CONNECTIONS
// =============================================================================

/// The proxy and address guard of the isolate's outgoing calls, and the
/// clients built with them — see the library documentation.
abstract final class TomOutboundConnections {
  static TomOutboundProxy? _proxy;
  static TomAddressGuard? _guard;

  /// The proxy every call goes through, or `null`.
  static TomOutboundProxy? get proxy => _proxy;

  /// The guard every call is checked by, or `null` when it is off.
  static TomAddressGuard? get addressGuard => _guard;

  /// Sets [proxy] and [addressGuard] and installs a
  /// [TomOutboundHttp.clientFactory] building [client]s with them (or the
  /// platform's client when both are `null`).
  static void install({
    TomOutboundProxy? proxy,
    TomAddressGuard? addressGuard,
  }) {
    _proxy = proxy;
    _guard = addressGuard;
    TomOutboundHttp.clientFactory = proxy == null && addressGuard == null
        ? null
        : client;
  }

  /// Applies the `proxy` and `addressGuard` keys of an `httpClient`
  /// configuration [map] with [install]. Throws `http.client.config.invalid`
  /// for a value of the wrong shape, before anything is applied.
  static void configure(Object? map) {
    if (map is! Map) {
      throw TomHttpResilienceException(
        'http.client.config.invalid',
        'The HTTP client settings must be a map.',
      );
    }
    final proxy = TomOutboundProxy.fromConfiguration(map['proxy']);
    final guard = TomAddressGuard.fromConfiguration(map['addressGuard']);
    install(proxy: proxy, addressGuard: guard);
  }

  /// An [HttpClient] going through [proxy] and checked by [guard] — the
  /// installed ones unless given ([TomAddressGuard] for a stricter one, as
  /// the webhook transport passes; [useInstalledGuard] `false` with a `null`
  /// [guard] for none). [context] is the TLS context (a client certificate).
  static HttpClient httpClient({
    SecurityContext? context,
    TomAddressGuard? guard,
    bool useInstalledGuard = true,
  }) {
    final client = HttpClient(context: context);
    final proxy = _proxy;
    if (proxy != null) client.findProxy = proxy.findProxy;
    final effective = guard ?? (useInstalledGuard ? _guard : null);
    if (effective != null) {
      client.connectionFactory = effective.connectionFactory(context: context);
    }
    return client;
  }

  /// A `package:http` client over [httpClient].
  static Client client({
    SecurityContext? context,
    TomAddressGuard? guard,
    bool useInstalledGuard = true,
  }) => IOClient(
    httpClient(
      context: context,
      guard: guard,
      useInstalledGuard: useInstalledGuard,
    ),
  );

  /// Forgets the proxy and guard and the installed factory. For tests.
  static void reset() => install();
}
