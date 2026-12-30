/// The delivery of the saved audit questions, run as this server's jobs run.
///
/// The framework's [TomAuditReports.registerOn] registers a pass that calls
/// [TomAuditReports.deliverDue] in whatever zone the scheduler ticks in — the
/// boot zone, which holds no principal — so its records would carry `SYSTEM`,
/// and no capability would be asked. This server registers the pass itself,
/// under the framework's job name: the body enters [runAsOpsService] and asks
/// the gate for [auditReportDeliverEntitlement] before anything is delivered.
library;

import 'package:tom_core_server/tom_core_server.dart';

import '../ops_identity.dart';

/// Delivers the saved audit questions that fall due, as the ops service
/// account and under the ops capability gate.
class OpsAuditReportDelivery {
  /// Creates the delivery over [reports].
  const OpsAuditReportDelivery(this.reports);

  /// The framework service that answers and delivers the questions.
  final TomAuditReports reports;

  /// Asks the gate, then delivers every question that is due.
  ///
  /// Call it inside [runAsOpsService]; the job [registerOn] registers does.
  Future<List<TomAuditReportDelivery>> deliverDue() async {
    await requireOpsCapability(
      OpsCapabilities.deliverAuditReports,
      operation: 'OpsAuditReportDelivery',
      entitlement: auditReportDeliverEntitlement,
    );
    return reports.deliverDue();
  }

  /// Registers the delivery pass on [scheduler] every [every], under the
  /// framework's job name [TomAuditReports.jobName], with a body that runs
  /// [deliverDue] as the ops service account.
  TomJobDefinition registerOn(
    TomScheduler scheduler, {
    Duration every = const Duration(minutes: 1),
  }) {
    final definition = TomJobDefinition(
      name: TomAuditReports.jobName,
      schedule: TomIntervalSchedule(every),
      body: (run) => _OpsAuditReportDeliveryCommand(this),
    );
    scheduler.register(definition);
    return definition;
  }
}

class _OpsAuditReportDeliveryCommand extends TomCommand {
  _OpsAuditReportDeliveryCommand(this._delivery);

  final OpsAuditReportDelivery _delivery;

  @override
  Future<Object?> execute() => runAsOpsService(() async {
    final deliveries = await _delivery.deliverDue();
    return {
      'delivered': deliveries.where((d) => d.succeeded).length,
      'failed': deliveries.where((d) => !d.succeeded).length,
    };
  });
}
