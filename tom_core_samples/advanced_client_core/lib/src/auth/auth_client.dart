/// The auth server's `/auth/*` client: credential login, session renewal by
/// refresh token, and logout on the server, with token storage through
/// [TomBearerAuthentication].
///
/// Pure JSON↔DTO mapping lives in the contract DTOs ([LoginRequest]/
/// [LoginResult]); this client only sequences the HTTP call, maps a non-success
/// status to a typed [AuthClientException], and on success stores the returned
/// token pair so every following request can attach the bearer. Talking through
/// the [JsonTransport] seam keeps it testable against a fake — the integration
/// test points it at the live auth server, the unit tests at a canned transport.
library;

import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../http/json_transport.dart';
import '../http/registry_route.dart';

/// Raised when an auth request fails: rejected credentials (the server's 401) or
/// any other non-success status.
///
/// Carries the HTTP [statusCode] and, when the server sent one, its stable
/// error [key] (so a UI can branch on `auth.login.failed` etc. without parsing a
/// message). A rejected login deliberately never says *which* of username or
/// password was wrong — the server returns only the opaque key.
class AuthClientException extends TomException {
  /// The HTTP status that triggered this (0 when the failure was client-side,
  /// e.g. refresh without a stored token).
  final int statusCode;

  /// Whether the server is still willing to accept another attempt at the same
  /// pending second-factor challenge.
  ///
  /// When true, [AuthClient] has already stored the re-issued interim token, so
  /// the caller simply asks the user for another code and calls
  /// [AuthClient.submitSecondFactor] again — and
  /// `TomBearerAuthentication.pendingTwoFactorChallenge` reports how many
  /// attempts are left. When false the challenge is spent (wrong too often,
  /// lapsed, or never existed) and the caller must start again at [
  /// AuthClient.login].
  final bool canRetrySecondFactor;

  /// Builds the exception from the stable [key], a human [defaultUserMessage]
  /// and the originating [statusCode].
  AuthClientException(
    super.key,
    super.defaultUserMessage, {
    required this.statusCode,
    this.canRetrySecondFactor = false,
  });
}

/// Logs in, renews and logs out against the auth server, storing the token
/// pair and the session's refresh token in [TomBearerAuthentication] on
/// success.
class AuthClient {
  /// Base URL of the auth server, e.g. `http://localhost:8081` (no `/auth`
  /// suffix — the endpoint paths add it).
  final Uri baseUri;

  final JsonTransport _transport;
  final bool _decryptTokens;

  /// Builds the client against [baseUri].
  ///
  /// [transport] defaults to the live [HttpJsonTransport]; tests pass a fake.
  /// [decryptTokens] controls whether the stored authorization token's encrypted
  /// payload is decrypted locally — `false` for this Flutter-free sample, which
  /// treats the authorization token as an opaque bearer and reads identity from
  /// [LoginResult.user] and field grades from the app API, so no RSA key needs
  /// to be configured client-side.
  AuthClient(
    this.baseUri, {
    JsonTransport? transport,
    bool decryptTokens = false,
  }) : _transport = transport ?? HttpJsonTransport(),
       _decryptTokens = decryptTokens;

  /// Exchanges [request] credentials for the token pair, stores it, and returns
  /// the resolved [LoginResult]. Throws [AuthClientException] on a rejected
  /// login (401) or any other non-success status.
  ///
  /// When the account owes a second factor the returned result carries
  /// [LoginResult.requires2FA] and the stored pair is the *interim* one: it
  /// authenticates nothing, and [pendingChallenge] then describes what to ask
  /// the user for. Complete the login with [submitSecondFactor].
  Future<LoginResult> login(LoginRequest request) async {
    final response = await _send('authLogin', body: dtoToJsonString(request));
    final result = _requireLogin(response, 'auth.login.failed');
    _store(result);
    return result;
  }

  /// The challenge the stored interim token is waiting on, or `null` when there
  /// is no half-finished login.
  ///
  /// Read straight out of the token's public claims by the kernel, so the
  /// mechanism key, the displayable hint, the remaining attempts, the expiry and
  /// the mechanism's own `clientData` all come from one place — the client never
  /// tracks challenge state of its own that could drift from the server's.
  Tom2FAChallenge? get pendingChallenge =>
      TomBearerAuthentication.pendingTwoFactorChallenge;

  /// Answers [pendingChallenge] with [code] and, on success, stores and returns
  /// the completed token pair — the same one a 2FA-free login would have given.
  ///
  /// A refused code throws [AuthClientException]; when
  /// [AuthClientException.canRetrySecondFactor] is set, the re-issued interim
  /// token has *already been stored*, so retrying is just another call to this
  /// method with a new code.
  Future<LoginResult> submitSecondFactor(String code) async {
    final challengeToken = TomBearerAuthentication.authorizationToken;
    if (challengeToken == null) {
      throw AuthClientException(
        'auth.no_token',
        'No pending two-factor challenge — log in first.',
        statusCode: 0,
      );
    }
    final response = await _send(
      'authSecondFactor',
      body: dtoToJsonString(
        SecondFactorRequest(code: code, challengeToken: challengeToken),
      ),
    );
    if (!response.isSuccess) throw _secondFactorFailure(response);
    final result = dtoFromJson<LoginResult>(response.jsonObject);
    _store(result);
    return result;
  }

  /// Builds the exception for a refused second-factor pass — a wrong challenge
  /// answer or a wrong enrolment confirmation — first storing the re-issued
  /// interim token when the server offered one.
  ///
  /// Storing it is not a nicety: the attempt counter lives inside the token, so
  /// a client that kept retrying against its previous copy would never exhaust
  /// the challenge and would show the user the same "3 tries left" forever.
  /// Overwriting the stored token is how an honest client spends its attempts.
  /// (It is not a brute-force defence — a stateless server cannot detect the
  /// replay; the challenge expiry is what bounds that.)
  ///
  /// Shared by both passes because the retry contract is genuinely the same one:
  /// the server hands back the re-issued token under the same body key, and the
  /// caller's next move is another call with a new code either way. The server's
  /// own stable key (`login.error.2fa.*`) distinguishes which pass failed.
  AuthClientException _secondFactorFailure(HttpJsonResponse response) {
    final retryToken = _stringField(response, 'challengeToken');
    if (retryToken != null && retryToken.isNotEmpty) {
      TomBearerAuthentication.setTokens(retryToken, retryToken, _decryptTokens);
    }
    return AuthClientException(
      _errorKey(response) ?? 'auth.second_factor.failed',
      'Second factor rejected (HTTP ${response.statusCode}).',
      statusCode: response.statusCode,
      canRetrySecondFactor: retryToken != null && retryToken.isNotEmpty,
    );
  }

  /// The enrolment the stored interim token is offering, or `null` when there is
  /// no half-finished login waiting to set a factor up.
  ///
  /// Read out of the token's public claims by the kernel, exactly like
  /// [pendingChallenge]: the offered mechanisms, whether declining is allowed,
  /// what it costs, and — after [beginEnrolment] — the mechanism's own
  /// `clientData` all come from the one place the server signed. Its
  /// [Tom2FAPendingEnrolment.hasOffer] is what distinguishes "still choosing"
  /// from "chose, and here is the secret to show".
  Tom2FAPendingEnrolment? get pendingEnrolment =>
      TomBearerAuthentication.pendingTwoFactorEnrolment;

  /// Begins enrolling [type], one of `LoginResult.availableTwoFactorMethods`.
  ///
  /// On success the *new* interim token is stored, so [pendingEnrolment] then
  /// carries what the user must be shown. Throws [AuthClientException] when the
  /// mechanism was not offered on this token or the offer has lapsed.
  Future<LoginResult> beginEnrolment(String type) =>
      _enrolmentPass('authBeginEnrolment', type: type);

  /// Confirms the offer with [code] and completes the login.
  ///
  /// On success the stored pair is the real one — a confirmed enrolment issues
  /// the final tokens outright, with no further challenge, because deriving a
  /// code from the just-issued secret has already proved possession. A refused
  /// code throws with [AuthClientException.canRetrySecondFactor] set and the
  /// re-issued interim token already stored, so retrying is one more call here.
  Future<LoginResult> confirmEnrolment(String code) =>
      _enrolmentPass('authConfirmEnrolment', code: code);

  /// Declines a skippable offer and completes the login with no factor.
  ///
  /// Only meaningful when `LoginResult.twoFactorEnrolmentSkippable` (equivalently
  /// [Tom2FAPendingEnrolment.skippable]) was set; the server refuses otherwise,
  /// so a client that offers the affordance regardless achieves nothing.
  Future<LoginResult> skipEnrolment() => _enrolmentPass('authSkipEnrolment');

  /// The shape all three enrolment passes share: require a stored interim token,
  /// post it with the pass's one payload, store whatever comes back.
  ///
  /// Storing on success is what makes the passes chainable — begin hands back an
  /// interim token carrying the offer, and confirm needs *that* one, not the one
  /// login produced. It is the same reason [_secondFactorFailure] stores the
  /// re-issued token on the failure path.
  Future<LoginResult> _enrolmentPass(
    String endpointId, {
    String type = '',
    String code = '',
  }) async {
    final enrolmentToken = TomBearerAuthentication.authorizationToken;
    if (enrolmentToken == null) {
      throw AuthClientException(
        'auth.no_token',
        'No pending two-factor enrolment — log in first.',
        statusCode: 0,
      );
    }
    final response = await _send(
      endpointId,
      body: dtoToJsonString(
        TwoFactorEnrolmentRequest(
          type: type,
          code: code,
          enrolmentToken: enrolmentToken,
        ),
      ),
    );
    if (!response.isSuccess) throw _secondFactorFailure(response);
    final result = dtoFromJson<LoginResult>(response.jsonObject);
    _store(result);
    return result;
  }

  /// Fetches the public login resource bundle (`GET /auth/resources/login`),
  /// the screen texts both clients install before the sign-in screen builds.
  ///
  /// Public endpoint — no bearer is attached and no prior [login] is needed.
  /// Throws [AuthClientException] on any non-success status.
  Future<ResourceBundleDto> loginResources() async {
    final response = await _send('authLoginResources');
    if (!response.isSuccess) {
      throw AuthClientException(
        _errorKey(response) ?? 'auth.resources.failed',
        'Login resources request failed (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return dtoFromJson<ResourceBundleDto>(response.jsonObject);
  }

  /// Renews the server-side session by its refresh token
  /// ([TomBearerAuthentication.refreshToken]) and stores the new pair with the
  /// next refresh token — no sign-in again. The token presented is spent.
  ///
  /// Throws `auth.no_refresh_token` without a stored refresh token. A refusal
  /// that ends the session (`login.error.session.*`, e.g. a refresh token
  /// presented twice) clears the stored session before it throws, so the
  /// next request goes out unauthenticated and the user signs in again.
  Future<LoginResult> refresh() async {
    final refreshToken = TomBearerAuthentication.refreshToken;
    if (refreshToken == null) {
      throw AuthClientException(
        'auth.no_refresh_token',
        'No stored refresh token — log in first.',
        statusCode: 0,
      );
    }
    final response = await _send(
      'authRefresh',
      // The bearer names the session; it may have expired.
      headers: _optionalBearerHeader(),
      body: dtoToJsonString(RefreshRequest(refreshToken: refreshToken)),
    );
    if (!response.isSuccess) {
      final key = _errorKey(response);
      if (TomSessionClient.endsSession(key)) {
        TomBearerAuthentication.clearTokens();
      }
      throw AuthClientException(
        key ?? 'auth.refresh.failed',
        'Session renewal refused (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    final result = dtoFromJson<LoginResult>(response.jsonObject);
    _store(result);
    return result;
  }

  /// Logs out: ends the session on the server (`/auth/logout`), then discards
  /// the local token pair and refresh token so no later request carries them.
  /// The local discard happens even if the server call fails.
  Future<void> logout() async {
    try {
      if (TomBearerAuthentication.authorizationToken != null) {
        await _send('authLogout', headers: _bearerHeader());
      }
    } finally {
      // Drops the token pair *and* the cached principal — including a
      // half-finished 2FA login, so an abandoned challenge is not left lying
      // around for the next attempt to pick up.
      TomBearerAuthentication.clearTokens();
    }
  }

  /// Parses a successful login/refresh response or throws [AuthClientException]
  /// (using the server's error key when present, else [fallbackKey]).
  LoginResult _requireLogin(HttpJsonResponse response, String fallbackKey) {
    if (!response.isSuccess) {
      throw AuthClientException(
        _errorKey(response) ?? fallbackKey,
        'Auth request failed (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return dtoFromJson<LoginResult>(response.jsonObject);
  }

  /// Stores the token pair so subsequent requests can attach the bearer, and
  /// the session's refresh token when the server answered one (an interim
  /// result carries none and leaves it as it is).
  void _store(LoginResult result) {
    TomBearerAuthentication.setTokens(
      result.authToken,
      result.authzToken,
      _decryptTokens,
    );
    if (result.refreshToken.isNotEmpty) {
      TomBearerAuthentication.setRefreshToken(result.refreshToken);
    }
  }

  /// The `Authorization: Bearer <authzToken>` header when a token is stored,
  /// else none.
  Map<String, String> _optionalBearerHeader() {
    final token = TomBearerAuthentication.authorizationToken;
    return token == null ? const {} : {'Authorization': 'Bearer $token'};
  }

  /// The `Authorization: Bearer <authzToken>` header for an authenticated call,
  /// or throws when no session is stored.
  Map<String, String> _bearerHeader() {
    final token = TomBearerAuthentication.authorizationToken;
    if (token == null) {
      throw AuthClientException(
        'auth.no_token',
        'No stored authorization token — log in first.',
        statusCode: 0,
      );
    }
    return {'Authorization': 'Bearer $token'};
  }

  /// The server's stable error key from a `{"error": "..."}` body, or null.
  String? _errorKey(HttpJsonResponse response) =>
      _stringField(response, 'error');

  /// Reads a string [field] from the response body, or null when the body is not
  /// JSON or the field is absent or not a string.
  String? _stringField(HttpJsonResponse response, String field) {
    try {
      final value = response.jsonObject[field];
      return value is String ? value : null;
    } on FormatException {
      return null;
    }
  }

  /// Sends [endpointId]'s declared method to its declared route in `authApi`
  /// — the route the auth server answers on, never one spelled here — with
  /// optional [headers] and [body].
  Future<HttpJsonResponse> _send(
    String endpointId, {
    Map<String, String> headers = const {},
    String? body,
  }) {
    final route = registryRoute(authApi, endpointId, baseUri);
    return _transport.send(
      method: route.method,
      uri: route.uri,
      headers: headers,
      body: body,
    );
  }
}
