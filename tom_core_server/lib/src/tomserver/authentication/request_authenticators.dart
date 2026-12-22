/// Request authenticators: an application whose protocol carries its own
/// credentials — a session token under its own `Authorization` scheme, a
/// bearer that is not a JWT this deployment issued, a signature over the
/// body — resolves the request's principal and tenant before any handler
/// runs, as the framework's own credentials do.
///
/// **Off until installed** ([TomRequestAuthenticators.install]). Then
/// `tomDefaultAuthenticationMiddleware` asks the installed authenticators,
/// in order, about a request nothing else authenticated — after the JWT (or
/// session cookie), the API key, the key-signed request and the client
/// certificate. The first that answers decides:
///
/// - **null** — the request carries none of its credentials; the next is
///   asked, and with none left the request goes on unauthenticated;
/// - [TomRequestAuthenticated] — its credentials verified: the request runs
///   as its principal, in its principal's tenant (through
///   `TomTenancy.resolveRequest`, as a token's tenant claim);
/// - [TomRequestAuthenticationRefused] — its credentials, but they do not
///   verify: the request is answered with the refusal's status and body
///   before any handler runs, so an application keeps its protocol's error
///   answers.
///
/// What a principal may then reach is the endpoint's access rule
/// (`@TomAuthenticatedAccess`, `@TomRoleAccess`) over the roles the
/// authenticator gave it; a request that stays unauthenticated is answered by
/// that check.
///
/// ## Which requests reach them
///
/// A request whose `Authorization` header is a JWT of this deployment is the
/// token's — authenticated, or (expired) kept for a refresh endpoint — and no
/// authenticator sees it. A header with another scheme, or a bearer that is
/// not a JWT this deployment issued, is no credential to the framework, so an
/// application's own scheme reaches its authenticator. A path an endpoint
/// claims for itself (`TomEndpointCredentials`) is the endpoint's.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

/// The body of a request, read once on demand and handed on unchanged: an
/// authenticator that verifies a signature over the body reads it here, and
/// the handler still reads the whole body.
final class TomRequestBody {
  /// The body of [request].
  TomRequestBody(Request request) : _request = request;

  final Request _request;
  Future<Uint8List>? _reading;
  Uint8List? _bytes;

  /// Whether the body has been read.
  bool get isRead => _bytes != null;

  /// The body's bytes (read on the first call, the same bytes afterwards).
  Future<Uint8List> bytes() => _reading ??= _request
      .read()
      .fold<BytesBuilder>(
        BytesBuilder(copy: false),
        (all, chunk) => all..add(chunk),
      )
      .then((all) => _bytes = all.takeBytes());

  /// The body as UTF-8 text.
  Future<String> text() async => utf8.decode(await bytes());

  /// [request] with the body as read, when it was read; else [request].
  /// The middleware hands this on to the handler.
  Request handOn(Request request) {
    final read = _bytes;
    return read == null ? request : request.change(body: read);
  }
}

/// What an authenticator answers about a request that carries its
/// credentials: [TomRequestAuthenticated] or [TomRequestAuthenticationRefused].
sealed class TomRequestAuthentication {
  const TomRequestAuthentication();
}

/// The credentials verified: the request runs as [principal], in
/// [principal]'s tenant.
final class TomRequestAuthenticated extends TomRequestAuthentication {
  /// The request is [principal]'s (its `tenant` the request's tenant).
  const TomRequestAuthenticated(this.principal);

  /// The principal, with its roles and tenant.
  final TomPrincipal principal;
}

/// The credentials are the authenticator's but do not verify: the request
/// is answered with [status] and [response]'s body before any handler runs.
final class TomRequestAuthenticationRefused extends TomRequestAuthentication {
  /// A refusal with [status], the error [errorKey] and [message] and the
  /// [details]. The body is [body] when given (the application's protocol
  /// error, any JSON value), else `{error, message, details?}`.
  const TomRequestAuthenticationRefused({
    this.status = 401,
    required this.errorKey,
    required this.message,
    this.details,
    this.body,
    this.headers = const {},
  });

  /// The HTTP status.
  final int status;

  /// The error key.
  final String errorKey;

  /// For people.
  final String message;

  /// More about the refusal, or null.
  final Map<String, Object?>? details;

  /// The body to answer with instead of the default (a JSON value), or null.
  final Object? body;

  /// Headers to answer with (e.g. `WWW-Authenticate`).
  final Map<String, String> headers;

  /// The answer.
  Response response() => Response(
    status,
    body: jsonEncode(
      body ?? {'error': errorKey, 'message': message, 'details': ?details},
    ),
    headers: {
      'x-tom-error': 'true',
      TomHeader.contentType: TomMimeType.json.toHeaderValue(),
      ...headers,
    },
  );
}

/// An application's authenticator of its own credentials.
abstract class TomRequestAuthenticator {
  /// Const constructor for implementations.
  const TomRequestAuthenticator();

  /// Null when [request] carries none of this authenticator's credentials;
  /// [TomRequestAuthenticated] when it does and they verify;
  /// [TomRequestAuthenticationRefused] when they are its but do not verify.
  /// [body] reads the body without consuming it.
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  );

  /// Whether an `Authorization` header of [scheme] (lower case, e.g. `tsm`,
  /// or `bearer` for a bearer that is not a JWT) is this authenticator's.
  /// Such a header is not logged as one the server cannot read. Default:
  /// none.
  bool readsAuthorizationScheme(String scheme) => false;
}

/// The installed authenticators, process-wide.
abstract final class TomRequestAuthenticators {
  static List<TomRequestAuthenticator> _current = const [];
  static List<TomRequestAuthenticator> _contributed = const [];

  /// The installed authenticators, in the order they are asked (empty:
  /// none): the application's ([install]), then those protocol features
  /// contributed ([contribute]).
  static List<TomRequestAuthenticator> get current =>
      _contributed.isEmpty ? _current : [..._current, ..._contributed];

  /// Installs [authenticators], asked in this order.
  static void install(List<TomRequestAuthenticator> authenticators) =>
      _current = List.unmodifiable(authenticators);

  /// Sets the authenticators protocol features contribute
  /// (`TomProtocolFeatures.install`), asked after the application's own:
  /// a feature claims its credentials this way, and an application installing
  /// its own does not remove them.
  static void contribute(List<TomRequestAuthenticator> authenticators) =>
      _contributed = List.unmodifiable(authenticators);

  /// Removes them, the contributed ones included.
  static void reset() {
    _current = const [];
    _contributed = const [];
  }

  /// Whether an installed authenticator reads an `Authorization` header of
  /// [scheme].
  static bool readsScheme(String scheme) =>
      current.any((a) => a.readsAuthorizationScheme(scheme.toLowerCase()));
}
