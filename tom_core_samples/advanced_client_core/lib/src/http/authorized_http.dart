/// The authenticated request decorator the app and admin API clients send
/// through: it attaches the stored bearer to every call and, when a token has
/// gone stale, transparently refreshes **once** and retries — so a
/// single expiry is invisible to the caller, but a genuinely dead session
/// surfaces as a typed error instead of looping.
///
/// The refresh/retry *decision* is not hand-coded here: it is the framework's
/// pluggable policy ([tomRunWithAuthRetry] in `tom_core_kernel`, G-AUTH-3). This
/// decorator only supplies the two client-specific seams the coordinator needs —
/// the [JsonTransport] that carries the call (so this stays unit-testable
/// against a fake) and a [TomAuthRefresher] backed by [AuthClient.refresh] that
/// re-mints the token pair. The bearer is read from [TomBearerAuthentication]
/// *fresh on every attempt*, so the retry automatically picks up the token the
/// refresh just stored, and a persistent expiry surfaces as the kernel's
/// [TomAuthExpiredException].
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'json_transport.dart';
import '../auth/auth_client.dart';

/// Adapts [AuthClient.refresh] to the kernel's [TomAuthRefresher] contract.
///
/// A successful renewal stored a fresh token pair, so the request is worth
/// retrying (`true`). A renewal the server refused for good (the session
/// ended — the client then holds no session) answers `false`, so the original
/// `401` stands. Any other failure throws [AuthClientException] from
/// [AuthClient.refresh] and propagates unchanged through
/// [tomRunWithAuthRetry].
class AuthClientRefresher implements TomAuthRefresher {
  /// Wraps [_authClient]'s refresh as the kernel's [TomAuthRefresher].
  AuthClientRefresher(this._authClient);

  final AuthClient _authClient;

  @override
  Future<bool> refresh() async {
    try {
      await _authClient.refresh();
      return true;
    } on AuthClientException catch (refused) {
      if (TomSessionClient.endsSession(refused.key) ||
          refused.key == 'auth.no_refresh_token') {
        return false;
      }
      rethrow;
    }
  }
}

/// Sends authenticated requests with bearer injection and the kernel's
/// refresh-once-on-expiry policy.
class AuthorizedHttp {
  final JsonTransport _transport;

  /// The refresher this decorator recovers a stale token with.
  ///
  /// Exposed so the byte half of the client
  /// ([AuthorizedFileTransferClient]) runs on the *same instance* rather than
  /// a second one of its own: one refresher over one [AuthClient] is what makes
  /// "the file client uses exactly one token path" a structural fact instead of
  /// a claim.
  final TomAuthRefresher refresher;

  /// Builds the decorator over the [JsonTransport] that carries the calls and
  /// the [authClient] used to refresh a stale token. The two may share one
  /// transport instance (the live wiring) or hold separate ones (tests).
  AuthorizedHttp(this._transport, AuthClient authClient)
    : refresher = AuthClientRefresher(authClient);

  /// The `Authorization` header for the current session, or an empty map when
  /// no one is logged in.
  ///
  /// The single definition of "how this client authenticates a request": the
  /// stored **authorization** token, read fresh so a post-refresh retry picks
  /// up the new one. Both halves of the client — JSON and bytes — send exactly
  /// this.
  static Map<String, String> authorizationHeader() {
    final token = TomBearerAuthentication.authorizationToken;
    return token == null ? const {} : {'Authorization': 'Bearer $token'};
  }

  /// Sends [method] to [uri] with [body] and [headers], injecting
  /// `Authorization: Bearer <authzToken>` from the stored session.
  ///
  /// Delegates the recovery decision to the kernel policy: on an expiry status
  /// (a `401` by default) it refreshes the token pair once (via
  /// [AuthClient.refresh]) and retries exactly once with the freshly stored
  /// bearer. A 2xx — or any non-expiry status (403/404/…) the API client must
  /// interpret itself — is returned as-is. An expiry that persists *after* the
  /// refresh+retry throws [TomAuthExpiredException]; a refresh that itself fails
  /// surfaces its own [AuthClientException].
  ///
  /// The server's step-up demand (`403`, `authentication.step_up.required`) is
  /// thrown as the kernel's typed [TomStepUpRequiredError], carrying what it
  /// asks for, so a screen runs the step-up and retries the operation.
  Future<HttpJsonResponse> send({
    required String method,
    required Uri uri,
    Map<String, String> headers = const {},
    String? body,
  }) async {
    final response = await tomRunWithAuthRetry<HttpJsonResponse>(
      send: () => _sendWithBearer(method, uri, headers, body),
      statusOf: (response) => response.statusCode,
      errorKeyOf: _errorKey,
      refresher: refresher,
    );
    if (response.statusCode == 403) {
      final demand = TomStepUpDemand.fromResponseBody(response.body);
      if (demand != null) throw TomStepUpRequiredError(demand);
    }
    return response;
  }

  /// Sends one request with the current stored bearer merged into [headers]
  /// (re-read each call so a post-refresh retry uses the new token). When no
  /// session is stored the call goes out unauthenticated and the server decides.
  Future<HttpJsonResponse> _sendWithBearer(
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) {
    final merged = <String, String>{...headers, ...authorizationHeader()};
    return _transport.send(
      method: method,
      uri: uri,
      headers: merged,
      body: body,
    );
  }

  /// The server's stable error key from a `{"error": "..."}` body, or null.
  String? _errorKey(HttpJsonResponse response) {
    try {
      final key = response.jsonObject['error'];
      return key is String ? key : null;
    } on FormatException {
      return null;
    }
  }
}
