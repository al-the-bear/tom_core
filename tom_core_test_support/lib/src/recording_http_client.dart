/// An HTTP client that answers from the test: [TomRecordingHttpClient].
library;

import 'dart:convert';

import 'package:http/http.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

/// A [BaseClient] that answers every request from [handler] and keeps every
/// request it was given, so a test can assert what went onto the wire.
///
/// It runs the exchange a module documents without a server: the handler
/// answers ([tomJsonResponse] builds the usual answer), and [requests] and
/// [lastRequest] say what was sent — a round trip that only checks the
/// decoded answer passes just as well when the request went to the wrong
/// place.
///
/// [TomRecordingHttpClientFactory] hands it to framework code that takes a
/// `TomHttpClientAbstractFactory` (a `TomServerChannel`, say).
class TomRecordingHttpClient extends BaseClient {
  /// A client answering with [handler].
  TomRecordingHttpClient(this.handler);

  /// Answers a request.
  final Future<StreamedResponse> Function(BaseRequest request) handler;

  /// The last request [send] was given, or `null` before the first.
  BaseRequest? lastRequest;

  /// Every request, in order.
  final List<BaseRequest> requests = [];

  /// Called after each request is recorded — for an exchange the caller does
  /// not await, the one point a test knows the send happened without polling.
  void Function()? onSend;

  @override
  Future<StreamedResponse> send(BaseRequest request) {
    lastRequest = request;
    requests.add(request);
    final answer = handler(request);
    onSend?.call();
    return answer;
  }
}

/// Hands framework code the one [TomRecordingHttpClient] under test.
class TomRecordingHttpClientFactory implements TomHttpClientAbstractFactory {
  /// A factory answering [client].
  TomRecordingHttpClientFactory(this.client);

  /// The client every [getClient] answers.
  final TomRecordingHttpClient client;

  @override
  TomRecordingHttpClient getClient() => client;
}

/// A [StreamedResponse] to [request] carrying [body] (UTF-8) with
/// [statusCode].
StreamedResponse tomJsonResponse(
  BaseRequest request,
  String body, {
  int statusCode = 200,
}) {
  final bytes = utf8.encode(body);
  return StreamedResponse(
    Stream<List<int>>.value(bytes),
    statusCode,
    contentLength: bytes.length,
    request: request,
  );
}
