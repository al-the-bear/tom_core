/// A worker command that carries the tenant across an isolate hop.
///
/// The tenant lives in the zone (`TomTenantContext`), and a zone does not
/// travel into a worker isolate. A command copied there runs in the worker's
/// own zone, so a tenant-owned body would find no tenant. Wrapping it in a
/// [TomTenantScopedCommand] re-enters the tenant where the command executes.
///
/// It lives here, beside the worker it is sent to, and not with the tenant
/// context: the context is part of what every user interface takes from the
/// kernel, and the worker pool is not.
library;

import '../context/tenant_context.dart';
import 'tom_worker.dart';

/// A [TomCommand] that runs [inner] inside [tenantId]'s context — wherever it
/// executes, including a worker isolate the command is copied into.
class TomTenantScopedCommand extends TomCommand {
  /// Wraps [inner] for [tenantId].
  TomTenantScopedCommand(this.tenantId, this.inner);

  /// The tenant the command runs for.
  final String tenantId;

  /// The work.
  final TomCommand inner;

  @override
  Future<Object?> execute() =>
      TomTenantContext.run(tenantId, () => inner.execute());
}
