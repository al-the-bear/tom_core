/// How a protocol binding ([TomApiBinding]) answers: the `Accept` it can
/// serve (`406`), the `If-Match` it reads (`412`), the success it answers with
/// (`200`, `201` with a `Location`, `204`, an `ETag`), and the status of the
/// operation's errors on it.
///
/// The endpoint pipeline mounts each binding of a registry endpoint as a
/// second route to the operation's handler and asks this library at the
/// points where a binding differs from the operation contract; everything
/// else — access, transaction, audit, quorum, rate limits — runs as it does
/// for the operation. See `doc/endpoints.md`, *Protocol bindings*.
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../little_things/error_response.dart';
import '../little_things/server_exception.dart';
import '../object_persistence/crud_repository.dart';
import 'endpoint_annotation.dart';
import 'endpoint_pipeline.dart';

/// The request-context key under which the pipeline keeps a binding's
/// `If-Match` once read ([TomIfMatch]).
const String tomBindingIfMatchContextKey = 'tom.binding.ifMatch';

/// A binding refusing a request before the operation runs: `406` when the
/// caller accepts nothing the binding produces
/// (`endpoint_pipeline.binding.not_acceptable`), `412` for an `If-Match` the
/// binding cannot read as one version
/// (`endpoint_pipeline.binding.if_match_unreadable`).
class TomBindingRefusalException extends TomServerException {
  /// A refusal with its [httpStatus].
  TomBindingRefusalException(
    super.key,
    super.defaultUserMessage, {
    required this.status,
    super.parameters,
  });

  /// The status the refusal answers with.
  final int status;

  @override
  int get httpStatus => status;
}

/// What an `If-Match` header says to a binding.
///
/// Absent ([TomIfMatch.absent]): no precondition. `*` ([any]): the resource
/// must exist, which the operation decides; no version is written into the
/// request. One strong tag (`"3"`): the [version] the operation's optimistic
/// locking compares. Anything else — a weak tag, several tags, a tag that is
/// not quoted — is [unreadable]: no single version can be compared, so the
/// precondition cannot hold and the binding answers `412` without calling the
/// operation.
class TomIfMatch {
  /// No `If-Match` was sent.
  static const TomIfMatch absent = TomIfMatch._(present: false);

  const TomIfMatch._({
    required this.present,
    this.any = false,
    this.unreadable = false,
    this.version,
  });

  /// Whether the request carried an `If-Match`.
  final bool present;

  /// Whether it was `*`.
  final bool any;

  /// Whether it named no single strong version.
  final bool unreadable;

  /// The version it named: an `int` for a numeric tag, else its text.
  final Object? version;

  /// Reads [header], the request's `If-Match` value.
  static TomIfMatch parse(String? header) {
    if (header == null) return absent;
    final value = header.trim();
    if (value == '*') return const TomIfMatch._(present: true, any: true);
    final strong = RegExp(r'^"([^"]*)"$').firstMatch(value);
    if (strong == null) {
      return const TomIfMatch._(present: true, unreadable: true);
    }
    final tag = strong[1]!;
    return TomIfMatch._(present: true, version: int.tryParse(tag) ?? tag);
  }

  /// The `If-Match` the pipeline read for [request], [absent] when none.
  static TomIfMatch of(Request request) =>
      request.context[tomBindingIfMatchContextKey] as TomIfMatch? ?? absent;
}

/// The response conventions of a [TomApiBinding].
abstract final class TomBindingResponses {
  /// The key of the `406` a binding answers when the request's `Accept`
  /// admits nothing it produces.
  static const String notAcceptableKey =
      'endpoint_pipeline.binding.not_acceptable';

  /// The key of the `412` a binding answers for an `If-Match` it cannot read
  /// as one version.
  static const String ifMatchUnreadableKey =
      'endpoint_pipeline.binding.if_match_unreadable';

  /// Whether an `Accept` header [accept] admits [produces]: no header, or a
  /// media range of quality above zero matching it — `*/*`, its type with
  /// `/*`, or the type itself (parameters are not compared).
  static bool accepts(String? accept, TomMimeType produces) {
    if (accept == null || accept.trim().isEmpty) return true;
    final type = produces.primaryType.toLowerCase();
    final subtype = produces.subType.toLowerCase();
    for (final range in accept.split(',')) {
      final parts = range.split(';');
      final media = parts.first.trim().toLowerCase();
      if (media.isEmpty) continue;
      var quality = 1.0;
      for (final parameter in parts.skip(1)) {
        final pair = parameter.split('=');
        if (pair.length == 2 && pair.first.trim().toLowerCase() == 'q') {
          quality = double.tryParse(pair.last.trim()) ?? 0;
        }
      }
      if (quality <= 0) continue;
      if (media == '*/*' || media == '$type/*' || media == '$type/$subtype') {
        return true;
      }
    }
    return false;
  }

  /// The refusal of a binding before its operation runs, or `null` when the
  /// request may go on: `406` when [request]'s `Accept` admits nothing
  /// [binding] produces, `412` when [ifMatch] is unreadable.
  static TomBindingRefusalException? refusalFor(
    TomApiBinding binding,
    Request request,
    TomIfMatch ifMatch,
  ) {
    if (!accepts(request.headers['accept'], binding.produces)) {
      return TomBindingRefusalException(
        notAcceptableKey,
        'This resource is served as ${binding.produces.toHeaderValue()}, '
        'which the request does not accept.',
        status: 406,
        parameters: {'produces': binding.produces.toHeaderValue()},
      );
    }
    if (binding.ifMatchField != null && ifMatch.unreadable) {
      return TomBindingRefusalException(
        ifMatchUnreadableKey,
        'The If-Match names no single strong entity tag.',
        status: 412,
      );
    }
    return null;
  }

  /// The success response of [binding] for the operation's [result].
  ///
  /// [rendered] is the result as the pipeline rendered it (`null` for an
  /// operation without a result); its fields fill the `Location` and the
  /// `ETag`. [headers] are the operation's fixed response headers.
  static Response success(
    TomApiBinding binding,
    Object? result,
    String? rendered,
    Request request, {
    Map<String, String> headers = const {},
  }) {
    final fields = _fieldsOf(rendered);
    final created = binding.created?.call(result) ?? false;
    final status = created ? 201 : binding.status;
    final answer = <String, Object>{...headers};
    final etag = binding.etagField == null ? null : fields[binding.etagField];
    if (etag != null) answer['etag'] = '"$etag"';
    if (status == 201) {
      answer['location'] = fillTemplate(
        binding.location!,
        fields,
        request.params,
      );
    }
    if (status == 204 || rendered == null) {
      return Response(status == 204 ? 204 : status, headers: answer);
    }
    answer[TomHeader.contentType] = binding.produces.toHeaderValue();
    return Response(
      status,
      body: rendered,
      headers: answer,
      encoding: Encoding.getByName(binding.produces.charset),
    );
  }

  /// [template] with each `{name}` capture filled from [fields], then from
  /// [parameters] (the request's path parameters), each value escaped as one
  /// path segment.
  ///
  /// Throws [TomEndpointHandlerException]
  /// (`endpoint_pipeline.binding.location_unfilled`)
  /// for a capture neither names: a `201` without its location would tell the
  /// caller it created something it cannot find.
  static String fillTemplate(
    String template,
    Map<String, Object?> fields,
    Map<String, String> parameters,
  ) => template.replaceAllMapped(RegExp(r'\{([^{}]+)\}'), (match) {
    final name = match[1]!;
    final raw = parameters[name];
    final value =
        fields[name] ??
        (raw == null ? null : TomEndpointHandler.decodePathParameter(raw));
    if (value == null) {
      throw TomEndpointHandlerException(
        'endpoint_pipeline.binding.location_unfilled',
        'The location $template names {$name}, which neither the result nor '
            'the request carries.',
        parameters: {'location': template, 'capture': name},
      );
    }
    return Uri.encodeComponent('$value');
  });

  static Map<String, Object?> _fieldsOf(String? rendered) {
    if (rendered == null || rendered.isEmpty) return const {};
    try {
      final decoded = jsonDecode(rendered);
      return decoded is Map<String, Object?> ? decoded : const {};
    } on FormatException {
      return const {};
    }
  }
}

/// The error handler of a binding's route: [binding]'s statuses first, then
/// the operation's own handler ([operation]).
///
/// Before the operation's handler is asked: an error key the binding maps
/// ([TomApiBinding.statusByErrorKey]) answers that status; a
/// [TomOptimisticLockException] — the version moved — answers `412` when the
/// request carried an `If-Match` and `409` when it did not; a
/// [TomBindingRefusalException] answers its own status. Every answer is in the
/// format the request asks for, which on a binding answering problem+json is
/// always a problem document.
class TomBindingErrorHandler extends TomErrorHandler {
  /// The handler of [binding]'s route, delegating to [operation].
  const TomBindingErrorHandler(this.binding, this.operation);

  /// The binding.
  final TomApiBinding binding;

  /// The operation's error handler.
  final TomErrorHandler operation;

  /// The binding's status for [error] on [request], or `null` when the
  /// operation's handler decides.
  int? statusFor(Object error, Request request) {
    if (error is TomException) {
      final mapped = binding.statusByErrorKey[error.key];
      if (mapped != null) return mapped;
    }
    if (error is TomOptimisticLockException) {
      return TomIfMatch.of(request).present ? 412 : 409;
    }
    if (error is TomBindingRefusalException) return error.httpStatus;
    return null;
  }

  @override
  Response handleInvocationError(
    Object error,
    StackTrace stacktrace,
    Request r,
  ) {
    final status = statusFor(error, r);
    return status == null
        ? operation.handleInvocationError(error, stacktrace, r)
        : tomErrorResponse(error, status: status, request: r);
  }

  @override
  Response handleConversionError(
    Object error,
    StackTrace stacktrace,
    Request r,
    Object? result,
  ) => operation.handleConversionError(error, stacktrace, r, result);

  @override
  Response handleUnknownResultTypeError(
    Object error,
    StackTrace stacktrace,
    Request r,
    Object? result,
  ) => operation.handleUnknownResultTypeError(error, stacktrace, r, result);

  @override
  Response handleErrorDefault(
    Object error,
    StackTrace stacktrace,
    Request r,
    Object? result,
  ) => operation.handleErrorDefault(error, stacktrace, r, result);
}
