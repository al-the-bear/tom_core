/// The client side of a server-side session: renewal by refresh token, the
/// sign-out on the server, and the step-up demand as a typed signal.
///
/// A server keeping sessions (tom_core_server's `TomSessions`) answers a sign-in
/// with a token pair and a refresh token. [TomSessionClient] keeps that refresh
/// token beside the pair ([TomBearerAuthentication.refreshToken]), renews the
/// pair through the server's refresh before the access token expires and
/// whenever an authorized request is refused as expired (it is a
/// [TomAuthRefresher]), stores the next refresh token with each answer, and
/// drops the session when the server refuses the renewal
/// (`login.error.session.*` — a reused token ended it). [TomSessionClient.logout]
/// ends the session on the server before it forgets the tokens.
///
/// How the calls reach the server is the application's: it implements
/// [TomSessionTransport] over its HTTP client.
library;

import 'dart:convert';

import '../http_connection/auth_retry.dart';
import '../little_things/exception_base.dart';
import 'authentication_authorization.dart';
import 'bearer_authentication.dart';

/// How a [TomSessionClient] reaches the server's session endpoints.
abstract interface class TomSessionTransport {
  /// Presents [refreshToken] to the server's refresh and answers its result:
  /// a new pair and the next refresh token, or a failed result whose
  /// `error` is the server's key.
  Future<TomAuthenticationResult> refresh(String refreshToken);

  /// Signs out on the server: ends the session the stored token names.
  Future<void> logout();
}

/// What a [TomSessionClient.refresh] did.
enum TomSessionRenewal {
  /// A new pair and the next refresh token were stored.
  renewed,

  /// There was no refresh token to present: nothing changed.
  noRefreshToken,

  /// The server refused the renewal for good (`login.error.session.*`): the
  /// session is over and the tokens were cleared.
  sessionEnded,
}

/// Renews a server-side session and signs out of it; see the library
/// documentation.
class TomSessionClient implements TomAuthRefresher {
  /// A client reaching the server through [transport]; the stored pair is
  /// decrypted on storage when [decryptTokens].
  TomSessionClient(this.transport, {this.decryptTokens = false});

  /// The server's session endpoints.
  final TomSessionTransport transport;

  /// Whether a stored pair's encrypted payload is decrypted.
  final bool decryptTokens;

  /// The keys a renewal is refused with when the session is over: the
  /// server's `login.error.session.*`.
  static const String sessionErrorPrefix = 'login.error.session.';

  /// Whether [errorKey] says the session is over.
  static bool endsSession(String? errorKey) =>
      errorKey != null && errorKey.startsWith(sessionErrorPrefix);

  /// Stores a sign-in's [result]: the pair, and its refresh token.
  void store(TomAuthenticationResult result) {
    TomBearerAuthentication.setTokens(
      result.authenticationToken,
      result.authorizationToken,
      decryptTokens,
    );
    if (result.refreshToken.isNotEmpty) {
      TomBearerAuthentication.setRefreshToken(result.refreshToken);
    }
  }

  /// Renews the session by its refresh token ([TomSessionRenewal]).
  ///
  /// The token presented is spent whatever the answer: the next one is
  /// stored with the new pair. A refusal that ends the session clears the
  /// tokens; any other failure throws a [TomSessionClientException] with the
  /// server's key and leaves the tokens as they are.
  Future<TomSessionRenewal> renew() async {
    final refreshToken = TomBearerAuthentication.refreshToken;
    if (refreshToken == null) return TomSessionRenewal.noRefreshToken;
    final result = await transport.refresh(refreshToken);
    if (result.error.isNotEmpty) {
      if (endsSession(result.error)) {
        TomBearerAuthentication.clearTokens();
        return TomSessionRenewal.sessionEnded;
      }
      throw TomSessionClientException(
        result.error,
        'The session could not be renewed (${result.error}).',
      );
    }
    store(result);
    return TomSessionRenewal.renewed;
  }

  /// [TomAuthRefresher]: renews after an authorized request was refused as
  /// expired; `true` when a new pair was stored and the request is worth
  /// retrying.
  @override
  Future<bool> refresh() async => await renew() == TomSessionRenewal.renewed;

  /// Renews when the stored access token expires within [before]
  /// ([TomBearerAuthentication.renewalDue]); answers what it did, or `null`
  /// when no renewal was due.
  Future<TomSessionRenewal?> renewIfDue({
    Duration before = const Duration(minutes: 1),
  }) async {
    if (!TomBearerAuthentication.renewalDue(before: before)) return null;
    return renew();
  }

  /// Signs out: ends the session on the server, then forgets the tokens —
  /// also when the server could not be told.
  Future<void> logout() async {
    try {
      if (TomBearerAuthentication.authorizationToken != null) {
        await transport.logout();
      }
    } finally {
      TomBearerAuthentication.clearTokens();
    }
  }
}

/// A renewal the server refused for a reason other than the session's end.
class TomSessionClientException extends TomException {
  /// The refusal, keyed by the server's error key.
  TomSessionClientException(super.key, super.defaultUserMessage);
}

/// The server's step-up demand (`authentication.step_up.required`), as a
/// client reads it from an error response: the operation needs a fresher or
/// stronger authentication. A screen answers it with a step-up — the server's
/// `beginStepUp`, then the second factor's pass 2 — and retries the
/// operation.
class TomStepUpDemand {
  /// A demand for [acr] within [maxAge].
  const TomStepUpDemand({this.acr, this.maxAge});

  /// The error key of the demand.
  static const String errorKey = 'authentication.step_up.required';

  /// The authentication context class asked for, or `null`.
  final String? acr;

  /// How recent the authentication must be, or `null`.
  final Duration? maxAge;

  /// The demand an error response carries — its framework envelope's
  /// `errorKey` and the `details` beside it — or `null` when [body] is no
  /// step-up demand.
  static TomStepUpDemand? fromResponseBody(String? body) {
    if (body == null || body.isEmpty) return null;
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return null;
    }
    if (decoded is! Map || decoded['errorKey'] != errorKey) return null;
    final details = decoded['details'];
    final acr = details is Map ? details['acr'] : null;
    final maxAge = details is Map ? details['maxAge'] : null;
    return TomStepUpDemand(
      acr: acr is String ? acr : null,
      maxAge: maxAge is int ? Duration(seconds: maxAge) : null,
    );
  }

  @override
  String toString() =>
      'TomStepUpDemand(acr: $acr, maxAge: ${maxAge?.inSeconds}s)';
}

/// Thrown by a client when the server demanded a step-up: carries the
/// [demand], so a screen can run the step-up and retry.
class TomStepUpRequiredError extends TomException {
  /// The demand.
  TomStepUpRequiredError(this.demand)
    : super(TomStepUpDemand.errorKey, 'This operation needs a step-up.');

  /// What the server asked for.
  final TomStepUpDemand demand;
}
