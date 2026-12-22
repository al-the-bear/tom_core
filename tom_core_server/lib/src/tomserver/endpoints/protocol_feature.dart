/// The protocol-feature extension point: a standard protocol a server speaks
/// (OIDC, SCIM, JWKS, SAML — or one that is not HTTP at all) as one feature
/// that mounts its routes, claims its credentials, contributes its paths to
/// the OpenAPI document and, when it has a transport of its own, starts and
/// stops it with the server.
///
/// A feature is installed with [TomProtocolFeatures.install] before the server
/// starts. The router mounts its routes after the annotated endpoints; its
/// [TomProtocolFeature.authenticators] are asked after the application's own
/// ([TomRequestAuthenticators]); `tom_core_openapi` merges its
/// [TomProtocolFeature.openApiPaths] into the generated document; and
/// `TomServer.start` hands it the server's whole pipeline
/// ([TomProtocolTransportContext]) once the socket is bound, so a transport of
/// its own reaches the server's operations through the same address guard,
/// authentication, rate limits, access checks, transactions and audit as an
/// HTTP request does. [TomJsonLineTransport] is the basic non-HTTP one.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../authentication/request_authenticators.dart';
import 'endpoint_pipeline.dart';

/// One standard protocol a server speaks; see the library documentation.
///
/// Every hook has a default that does nothing, so a feature overrides only
/// what it has: an HTTP protocol its routes, an authenticator and its paths;
/// a transport of its own [start] and [stop].
abstract class TomProtocolFeature {
  /// Const constructor for implementations.
  const TomProtocolFeature();

  /// The feature's name, unique among the installed features (`scim`,
  /// `oidc`, `jsonl`).
  String get name;

  /// Mounts the feature's HTTP routes on [router], after the annotated
  /// endpoints: a route an endpoint already mounted is the endpoint's.
  void mountRoutes(Router router) {}

  /// The authenticators of the feature's credentials, asked after the
  /// application's own: how a feature claims the requests that carry its
  /// credentials (a request authenticator answers `null` for a request that
  /// carries none of them).
  List<TomRequestAuthenticator> get authenticators => const [];

  /// The feature's routes as OpenAPI path items (path to item), merged into
  /// the generated document. A path an endpoint already describes is refused
  /// there, as two endpoints on one route are.
  Map<String, Map<String, Object?>> get openApiPaths => const {};

  /// Starts the feature's own transport, once the server's socket is bound;
  /// [context] reaches the server's operations. Default: none.
  Future<void> start(TomProtocolTransportContext context) async {}

  /// Stops the feature's own transport, when the server shuts down. Default:
  /// none.
  Future<void> stop() async {}
}

/// The installed protocol features, process-wide.
abstract final class TomProtocolFeatures {
  static List<TomProtocolFeature> _current = const [];

  /// The installed features, in the order they were installed.
  static List<TomProtocolFeature> get current => _current;

  /// Installs [features], replacing those installed before, and contributes
  /// their authenticators to [TomRequestAuthenticators].
  ///
  /// Throws [TomEndpointPipelineException]
  /// (`protocol_feature.install.duplicate_name`)
  /// when two features share a name.
  static void install(List<TomProtocolFeature> features) {
    final names = <String>{};
    for (final feature in features) {
      if (!names.add(feature.name)) {
        throw TomEndpointPipelineException(
          'protocol_feature.install.duplicate_name',
          'Two protocol features are named ${feature.name}.',
          parameters: {'name': feature.name},
        );
      }
    }
    _current = List.unmodifiable(features);
    TomRequestAuthenticators.contribute([
      for (final feature in features) ...feature.authenticators,
    ]);
  }

  /// Removes them, and the authenticators they contributed.
  static void reset() {
    _current = const [];
    TomRequestAuthenticators.contribute(const []);
  }

  /// Mounts every feature's routes on [router]; the endpoint router calls it.
  static void mountAll(Router router) {
    for (final feature in _current) {
      feature.mountRoutes(router);
      tomLog.info('mounted protocol feature ${feature.name}');
    }
  }

  /// Starts every feature's transport, in order; `TomServer.start` calls it
  /// once the socket is bound.
  static Future<void> startAll(TomProtocolTransportContext context) async {
    for (final feature in _current) {
      await feature.start(context);
    }
  }

  /// Stops every feature's transport, in reverse order; `TomServer.shutdown`
  /// calls it. A feature that fails to stop is logged and the others are
  /// stopped all the same.
  static Future<void> stopAll() async {
    for (final feature in _current.reversed) {
      try {
        await feature.stop();
      } on Object catch (error) {
        tomLog.warn('Stopping protocol feature ${feature.name} failed: $error');
      }
    }
  }
}

/// What a feature's own transport reaches the server through: the server's
/// whole request [handler], and [invoke], which calls a named operation of the
/// API registry through it.
class TomProtocolTransportContext {
  /// A context over [handler] — `TomServer.start` passes the pipeline it
  /// serves, so a transport's call is a request like any other.
  TomProtocolTransportContext(this.handler);

  /// The host the requests a transport makes are addressed to. Nothing
  /// resolves it: the request never leaves the process.
  static final Uri transportBase = Uri.parse('http://tom-transport.invalid');

  /// The server's request pipeline.
  final Handler handler;

  /// Calls operation [endpointId] of API [apiId] with [body] (encoded as JSON
  /// unless it is a `String`), through [handler]: the request goes to the
  /// operation's route with its method, [parameters] filling the route's
  /// captures and its mapped query parameters
  /// ([TomApiEndpoint.resolveUri]), [authorization] as its `Authorization`
  /// header, and [connectionInfo] — the transport's peer — where shelf keeps a
  /// connection's, so the address guard and the rate limits see it.
  ///
  /// Throws `apis.api.not_found` / `apis.endpoint.not_found` for an operation
  /// the registry does not hold.
  Future<TomOperationAnswer> invoke(
    String apiId,
    String endpointId, {
    Object? body,
    String? authorization,
    Map<String, Object?> parameters = const {},
    Map<String, String> headers = const {},
    HttpConnectionInfo? connectionInfo,
  }) async {
    final TomApiEndpoint endpoint = tomRemoteApis[apiId][endpointId];
    final request = Request(
      endpoint.method.name,
      endpoint.resolveUri(transportBase, parameters: parameters),
      body: body == null
          ? null
          : body is String
          ? body
          : jsonEncode(body),
      headers: {
        TomHeader.contentType: endpoint.consumes.toHeaderValue(),
        'authorization': ?authorization,
        ...headers,
      },
      context: {'shelf.io.connection_info': ?connectionInfo},
    );
    final response = await handler(request);
    return TomOperationAnswer(
      response.statusCode,
      response.headers,
      await response.readAsString(),
    );
  }
}

/// The answer to [TomProtocolTransportContext.invoke]: the status, headers and
/// body the operation answered with.
class TomOperationAnswer {
  /// An answer.
  const TomOperationAnswer(this.status, this.headers, this.body);

  /// The HTTP status.
  final int status;

  /// The response headers.
  final Map<String, String> headers;

  /// The body as text.
  final String body;

  /// The body decoded as JSON, `null` when it is empty or is not JSON.
  Object? get json {
    if (body.isEmpty) return null;
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }
}

/// The basic non-HTTP transport: JSON lines over TCP, one request per line,
/// one answer per line, each call a named operation of the API registry.
///
/// A request line is an object: `api` and `operation` (the API and endpoint
/// ids), optional `id` (echoed in the answer), `token` (sent as a bearer
/// token), `parameters` (the route's captures and query parameters) and
/// `body`. The answer is `{"id", "status", "body"}` — the operation's HTTP
/// status and its body decoded when it is JSON. A line that is not such an
/// object is answered `{"status": 400, "error": ...}` and the connection stays
/// open.
///
/// Every call runs through the server's pipeline
/// ([TomProtocolTransportContext.invoke]), so it is authenticated, limited,
/// checked, audited and transacted exactly as the operation is over HTTP; a
/// call the operation refuses is answered with the same `404`.
///
/// The transport has no TLS and binds to the loopback address by default:
/// it is for a co-located peer — a sidecar, a gateway that terminates the
/// real protocol — not for the open network.
class TomJsonLineTransport extends TomProtocolFeature {
  /// A transport on [port] of [address] (default: loopback; port 0 picks a
  /// free one, read back from [boundPort]).
  TomJsonLineTransport({this.port = 0, InternetAddress? address})
    : address = address ?? InternetAddress.loopbackIPv4;

  @override
  String get name => 'jsonl';

  /// The port asked for.
  final int port;

  /// The address bound to.
  final InternetAddress address;

  ServerSocket? _socket;
  final Set<Socket> _connections = {};

  /// The port the transport listens on once started, else `null`.
  int? get boundPort => _socket?.port;

  @override
  Future<void> start(TomProtocolTransportContext context) async {
    if (_socket != null) return;
    final socket = await ServerSocket.bind(address, port);
    _socket = socket;
    socket.listen((connection) => _serve(connection, context));
    tomLog.info(
      'JSON-line transport listening on ${address.address}:${socket.port}',
    );
  }

  @override
  Future<void> stop() async {
    final socket = _socket;
    _socket = null;
    await socket?.close();
    for (final connection in _connections.toList()) {
      connection.destroy();
    }
    _connections.clear();
  }

  void _serve(Socket connection, TomProtocolTransportContext context) {
    _connections.add(connection);
    final peer = _PeerInfo(connection);
    // One line at a time, answered in order: a caller pairs answers with
    // requests by position as well as by `id`.
    var pending = Future<void>.value();
    connection
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (line.trim().isEmpty) return;
            pending = pending.then((_) async {
              final answer = await answerLine(line, context, peer);
              connection.writeln(jsonEncode(answer));
            });
          },
          onDone: () => pending.whenComplete(() {
            _connections.remove(connection);
            connection.destroy();
          }),
          onError: (Object _) {
            _connections.remove(connection);
            connection.destroy();
          },
          cancelOnError: true,
        );
  }

  /// The answer to one request [line] from [peer]; public so a test can drive
  /// the protocol without a socket.
  static Future<Map<String, Object?>> answerLine(
    String line,
    TomProtocolTransportContext context, [
    HttpConnectionInfo? peer,
  ]) async {
    Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      return {'status': 400, 'error': 'The line is not JSON.'};
    }
    if (decoded is! Map ||
        decoded['api'] is! String ||
        decoded['operation'] is! String) {
      return {
        'id': ?(decoded is Map ? decoded['id'] : null),
        'status': 400,
        'error': 'A request names its api and operation.',
      };
    }
    final id = decoded['id'];
    final parameters = decoded['parameters'];
    final token = decoded['token'];
    try {
      final answer = await context.invoke(
        decoded['api'] as String,
        decoded['operation'] as String,
        body: decoded['body'],
        authorization: token is String ? 'Bearer $token' : null,
        parameters: parameters is Map
            ? parameters.cast<String, Object?>()
            : const {},
        connectionInfo: peer,
      );
      return {'id': ?id, 'status': answer.status, 'body': answer.json};
    } on TomException catch (error) {
      // An operation the registry does not hold: as a route nothing serves.
      return {'id': ?id, 'status': 404, 'error': error.key};
    }
  }
}

/// The transport peer as shelf's connection info, which the address guard
/// and the rate limits read.
class _PeerInfo implements HttpConnectionInfo {
  _PeerInfo(Socket socket)
    : remoteAddress = socket.remoteAddress,
      remotePort = socket.remotePort,
      localPort = socket.port;

  @override
  final InternetAddress remoteAddress;

  @override
  final int remotePort;

  @override
  final int localPort;
}
