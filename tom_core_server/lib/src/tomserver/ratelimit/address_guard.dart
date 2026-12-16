/// The address guard: the outermost layer of a server, which refuses a request
/// by its address before anything else sees it — an address the installed
/// filters deny, or one the installed blocks hold blocked.
library;

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../little_things/error_response.dart';
import 'address_blocks.dart';
import 'address_ranges.dart';
// Through the module path, as sql_rate_limiter.dart imports it: the bare
// file name reads as a key of the rate_limit error family to the key census.
import '../ratelimit/rate_limit.dart';

/// The middleware that refuses a request by its address before anything else
/// sees it: an address the installed [TomRateLimits.addressFilters] deny, or
/// one its [TomRateLimits.blocks] hold blocked.
///
/// The **outermost** layer of a `TomServer`'s pipeline, so a refused request
/// is never authenticated, logged or measured — only counted in
/// [tomRateLimitAddressRefusalsMetric]. A no-op while no limits, filters or
/// blocks are installed.
///
/// A refusal is answered as configured: `403`, or the connection closed
/// without an answer ([TomAddressRefusal.close]). A block store that cannot
/// be read lets the request through, with a warning: a database outage must
/// not take every caller down with it.
Middleware tomAddressGuardMiddleware() =>
    (innerHandler) => (request) async {
      final limits = TomRateLimits.current;
      final filters = limits?.addressFilters;
      final blocks = limits?.blocks;
      if (limits == null || (filters == null && blocks == null)) {
        return innerHandler(request);
      }
      final address = TomClientAddress.of(
        request,
        trustedProxies: limits.trustedProxies,
      );
      final reason = filters?.refusalOf(address);
      if (reason != null) {
        return _refuseByAddress(request, reason, filters!.response);
      }
      if (blocks != null && address != null) {
        DateTime? until;
        try {
          until = await blocks.blockedUntil(address);
        } on TomException catch (e) {
          tomLog.warn('Reading the address blocks failed; serving: $e');
        }
        if (until != null) {
          return _refuseByAddress(
            request,
            TomAddressRefusalReason.blocked,
            blocks.response,
          );
        }
      }
      return innerHandler(request);
    };

/// Counts and answers a request refused for [reason].
Response _refuseByAddress(
  Request request,
  TomAddressRefusalReason reason,
  TomAddressRefusal response,
) {
  TomMetrics.registry
      .counter(
        tomRateLimitAddressRefusalsMetric,
        help: 'Requests refused by their address, by reason.',
      )
      .add(1, {'reason': reason.name});
  if (response == TomAddressRefusal.close && request.canHijack) {
    // Throws shelf's HijackException, which the server adapter takes as
    // "handled": the socket is closed and nothing is written.
    request.hijack((channel) => channel.sink.close());
  }
  return tomErrorResponse(
    TomRateLimitException(
      'rate_limit.address.refused',
      'Requests from this address are not served.',
      clientThrow: true,
    ),
    status: 403,
    request: request,
  );
}
