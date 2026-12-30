/// Everything the ops server *is* at run time, assembled in one place.
///
/// ## Why there is no `TomServer` here
///
/// The other two servers of this suite boot an HTTP listener and the isolate
/// stays alive because a socket is bound. This one has no endpoints — its whole
/// surface is the clock — so what keeps it alive is [TomScheduler]'s tick timer
/// and the anchor publisher's. That is not a lesser kind of server; it is the
/// shape a back-office process actually has, and giving it a health port it does
/// not serve would be a listener nobody calls.
///
/// ## Why one object owns all four things
///
/// The scheduler, the outbox, the anchor publisher and the audit sink have
/// entangled lifetimes: the sink must be installed before any job body runs (or
/// the first pass's mutations go unrecorded), and it must be *un*installed after
/// the last one has stopped (or the trail's own writes race a closing
/// connection). Four independent `start()` calls in a `main` are four chances to
/// get that order wrong, and the ordering constraint would live only in a
/// comment. [OpsRuntime.start] and [OpsRuntime.close] are that order, written
/// once and exercised by every test that boots the runtime.
///
/// ## Two schedulers, deliberately
///
/// [scheduler] runs the four declared jobs, the framework's anchor
/// verification and the audit-report delivery; [TomMessageOutbox] owns a second,
/// private one for delivery. They share the *store* — both queues are rows in
/// `tom_job_run` — but not the driver, because their tick rates differ by two
/// orders of magnitude: a cron job is due at most once an hour, a queued message
/// is due now. Folding delivery into the job scheduler would mean either ticking
/// the cron evaluator every fifteen seconds or making a queued message wait for
/// the next minute boundary.
library;

import 'dart:io';

import 'package:tom_core_server/tom_core_server.dart';

import 'jobs/digest_service.dart';
import 'jobs/ops_jobs.dart';
import 'jobs/report_service.dart';
import 'jobs/audit_report_delivery.dart';
import 'jobs/blob_sweep_service.dart';
import 'jobs/retention_service.dart';
import 'ops_anchoring.dart';
import 'ops_identity.dart';
import 'ops_texts.dart';

/// How often the job scheduler looks for due work.
///
/// A minute, not a second. The finest schedule here is the audit-report
/// delivery's one-minute interval, and every other job is cron-scheduled at
/// hour granularity, so a finer tick would buy nothing but a query per second
/// against a table whose rows change a few times an hour.
const Duration opsTickInterval = Duration(minutes: 1);

/// How often the outbox looks for queued messages.
const Duration opsOutboxTickInterval = Duration(seconds: 15);

/// The assembled ops server.
class OpsRuntime {
  /// Creates a runtime over already-built collaborators.
  ///
  /// Public so a test can substitute a memory job store, a memory transport and
  /// a memory export store without a database in sight; [OpsRuntime.production]
  /// is what the boot calls.
  OpsRuntime({
    required this.scheduler,
    required this.outbox,
    required this.anchoring,
    required this.auditSink,
    this.nodes,
    this.auditReports,
  });

  /// Builds the production arrangement over the registered `app_db`.
  ///
  /// [nodeId] identifies this process in `tom_scheduler_node` and, more
  /// importantly, in `tom_lease.owner` — two ops processes with one id would
  /// each accept the other's lease as its own, which is the one way to lose the
  /// single-fire guarantee while every table still looks correct.
  ///
  /// [transport] is where digests actually go. There is no default: a mail path
  /// chosen silently is a mail path nobody checked, and the two sensible sample
  /// answers (write `.eml` files, or discard) differ by whether the operator can
  /// read the output.
  ///
  /// [auditDatasource] is the audit trail's own credential (`audit_db`): the
  /// trail is written and read through it, with `requireWriteOnce`, so it must
  /// be a user that may INSERT and SELECT `tom_audit_trail` and may not UPDATE
  /// or DELETE it — never [datasource]'s, which can rewrite everything it can
  /// read. The sink refuses to open on anything else.
  factory OpsRuntime.production({
    required TomDataSource datasource,
    required TomDataSource auditDatasource,
    required String nodeId,
    required TomMessageTransport transport,
    required Directory anchorDirectory,
    TomRecipient? digestSender,
    bool anchorStoreIsIndependent = false,
  }) {
    // `createSchema: false` throughout: the tables come from migration [100],
    // which runs before this is built. A framework component quietly creating
    // its own table would mean the schema exists in two places — the migration
    // chain and a start-up side effect — and the schema-convergence test could
    // no longer tell which one the running server used.
    // Text first, and installed rather than held: the bundles are read off disk
    // here, at boot, so a missing or malformed one stops the server instead of
    // surfacing at 06:00 as a blank digest. Installing it as the bean is what
    // lets every service that renders text find it without being handed it.
    OpsTexts.install();

    final nodes = TomSqlSchedulerNodes(
      datasource,
      nodeId: nodeId,
      createSchema: false,
    );
    final store = TomSqlJobStore(datasource, createSchema: false, nodes: nodes);
    final lock = TomSqlLeaseLock(datasource, createSchema: false);

    final auditSink = TomSqlAuditSink(
      auditDatasource,
      writer: opsAuditWriter,
      createSchema: false,
      // The chain is only worth verifying if the rows cannot be edited, and
      // `requireWriteOnce` is what asks the database to say so at start-up
      // rather than letting a permissive grant be discovered during an
      // investigation.
      requireWriteOnce: true,
    );

    final scheduler = TomScheduler(
      store: store,
      dispatcher: const TomInlineJobDispatcher(),
      ownerId: nodeId,
      lock: lock,
      tickInterval: opsTickInterval,
      onAlert: _logAlert,
    );

    final outbox = TomMessageOutbox(
      router: TomMessageRouter([transport]),
      // The same durable queue the jobs use. An outbox on a memory store loses
      // exactly the messages queuing exists to protect — and this deployment
      // already has a `tom_job_run` table, so durability here costs nothing but
      // naming it.
      store: store,
      lock: lock,
      tickInterval: opsOutboxTickInterval,
      onAlert: _logAlert,
    );

    // The saved audit questions the app server's `/audit-reports` API keeps
    // are delivered here: this is the process with the scheduler, the outbox
    // and the export store. The questions table and the trail are `app_db`'s
    // ([100], [101]); the trail is read across every writer, the app server's
    // and this process's alike.
    final reportExports = TomBlobExportStore.named(
      null,
      keyPrefix: opsAuditReportKeyPrefix,
    );
    final auditReports = TomAuditReports(
      view: TomAuditView(TomSqlAuditTrailSource(datasource)),
      questions: TomSqlAuditQuestionStore(datasource, createSchema: false),
      exports: TomExportService(store: reportExports),
      email: TomExportEmailDelivery(
        store: reportExports,
        outbox: outbox,
        from: digestSender,
      ),
    );

    final anchoring = OpsAnchoring.toDirectory(
      anchorDirectory,
      sink: auditSink,
      independentOfServer: anchorStoreIsIndependent,
    );

    return OpsRuntime(
      scheduler: scheduler,
      outbox: outbox,
      auditSink: auditSink,
      nodes: nodes,
      auditReports: auditReports,
      anchoring: anchoring,
    )..registerServices(
      retention: OpsRetentionService(store: const RepositoryRetentionStore()),
      digest: OpsDigestService(
        audience: const RepositoryDigestAudience(),
        // The service, not the outbox: the digest must have no way to write a
        // subject line. `OpsTexts.install()` above reads `assets/text_*.yaml`
        // at boot, so a missing or malformed bundle stops the server rather
        // than being discovered at 06:00 as a blank mail — and the service is
        // built with no `texts` argument, because it reads the bean that
        // install put there. That is the framework's wiring rather than this
        // sample's: any other service rendering text resolves the same set.
        email: TomEmailService(outbox: outbox),
        sender: digestSender,
      ),
      report: OpsReportService(
        source: const RepositoryReportSource(),
        exports: TomExportService(
          store: TomBlobExportStore.named(null, keyPrefix: opsExportKeyPrefix),
        ),
      ),
      // Resolved and *checked* here rather than at 04:00 on Sunday: the sweep
      // is a property of the database backend, so a deployment that repoints
      // its `files` store elsewhere would otherwise keep a scheduled no-op that
      // reports success every week.
      blobSweep: OpsBlobSweepService.configured(),
      // What the framework's hourly `tom.audit.anchorVerification` checks: this
      // server's chain, read back from `tom_audit_trail`, against the anchors
      // the publisher writes.
      anchorMonitor: anchoring.monitor(read: auditSink.readAll),
    );
  }

  /// Drives the four declared jobs, the framework's anchor verification and,
  /// when [auditReports] is set, the audit-report delivery.
  final TomScheduler scheduler;

  /// Delivers what the digest queues.
  final TomMessageOutbox outbox;

  /// Publishes the audit head on its own timer — not a job. See
  /// `ops_anchoring.dart`.
  final OpsAnchoring anchoring;

  /// Where audit records go while this runtime is started.
  final TomAuditSink auditSink;

  /// The cluster roll call, when this runtime has one.
  final TomSqlSchedulerNodes? nodes;

  /// Delivers the saved audit questions that fall due, when this runtime does;
  /// [start] registers its pass on [scheduler].
  final TomAuditReports? auditReports;

  /// Publishes the four services under the names the job classes resolve,
  /// and the [anchorMonitor] under `tomAuditAnchorMonitorBean`, where the
  /// framework's anchor-verification job resolves it.
  ///
  /// Separate from the constructor because the job classes cannot be handed
  /// collaborators — they are built per run by `newInstance('', const [])` —
  /// so the bean locator is the only channel, and a test that wants a fake
  /// retention store registers it through this same door the production wiring
  /// uses.
  void registerServices({
    required OpsRetentionService retention,
    required OpsDigestService digest,
    required OpsReportService report,
    required OpsBlobSweepService blobSweep,
    OpsAnchorMonitor? anchorMonitor,
  }) {
    TomBean<OpsRetentionService>.withName(opsRetentionServiceBean, retention);
    TomBean<OpsDigestService>.withName(opsDigestServiceBean, digest);
    TomBean<OpsReportService>.withName(opsReportServiceBean, report);
    TomBean<OpsBlobSweepService>.withName(opsBlobSweepServiceBean, blobSweep);
    if (anchorMonitor != null) {
      TomBean<TomAuditAnchorMonitor>.withName(
        tomAuditAnchorMonitorBean,
        anchorMonitor,
      );
    }
  }

  /// Installs the trail, registers the declared jobs, and starts everything.
  ///
  /// The order is the point:
  ///
  ///  1. the audit sink is installed **first**, so nothing that follows can
  ///     mutate or refuse without leaving a record — and a SQL sink is opened
  ///     there, so a credential that could rewrite the trail stops the start
  ///     (`audit.sql.not_write_once`) rather than the first job;
  ///  2. the deployment principal is installed **before any job may fire**, or
  ///     the meet would degrade to "the actor's grade alone" for the first
  ///     window and nothing would say so;
  ///  3. jobs are registered, which validates every declaration — a malformed
  ///     one throws here, at boot, naming the class;
  ///  4. the timers start.
  Future<List<TomJobDefinition>> start() async {
    TomAuditTrail.install(auditSink);
    // A SQL sink opens lazily, on its first write — which would let a
    // credential that may rewrite the trail start the server, anchor an empty
    // chain and fail only when the first job records something. Opened here,
    // a refusal (`audit.sql.not_write_once`) stops the start instead, and the
    // first anchor pins the head the table actually holds.
    if (auditSink case final TomSqlAuditSink sqlSink) await sqlSink.open();
    installOpsDeploymentPrincipal();
    final definitions = [
      ...TomScheduledJobs.registerAll(scheduler),
      // Not `TomAuditReports.registerOn`: that body runs in the tick's zone,
      // with no principal and no gate. See `audit_report_delivery.dart`.
      if (auditReports case final reports?)
        OpsAuditReportDelivery(reports).registerOn(scheduler),
    ];
    await scheduler.start();
    outbox.start();
    await anchoring.start();
    return definitions;
  }

  /// Undoes [start] in reverse, then drains the trail and anchors where it
  /// stopped.
  ///
  /// Read [start]'s list bottom-up and this is it:
  ///
  ///  1. the anchor **schedule** stops (its publication is step 7 — see below);
  ///  2. the outbox stops, then
  ///  3. the scheduler — the reverse of the order they were started in. Both
  ///     queues are rows in `tom_job_run`, so whatever was in flight is still
  ///     there at the next boot and neither order loses work; what the reverse
  ///     buys is one sequence to remember instead of two. `registerAll` needs
  ///     no step of its own: the registry is scheduler state, and the event
  ///     subscriptions that reach outside it are cancelled by
  ///     [TomScheduler.close];
  ///  4. the deployment principal is cleared;
  ///  5. the trail is uninstalled, so nothing new reaches the sink.
  ///
  /// Then two steps that reverse nothing and must follow all five:
  ///
  ///  6. the sink is **drained**, so what did reach it is stored;
  ///  7. the final anchor is published, so the head it was drained to is
  ///     pinned.
  ///
  /// Clearing the principal (4) is not housekeeping. [TomServerPrincipal] is
  /// *process*-global while this object is not, so a closed runtime that left
  /// its cap standing would hand the deployment's licence to whatever ran next
  /// — in a test process, the next suite; in production, anything that outlives
  /// the shutdown. Like the trail it lives on the process rather than on this
  /// object, so discarding the runtime does not take it back; it has to be
  /// handed back by name.
  ///
  /// Uninstalling before the schedulers had stopped would let an in-flight
  /// run's final mutation go unrecorded — the one record most worth having,
  /// because it is the one that happened during a shutdown. Draining is the
  /// other half of that promise: a record the sink has accepted but not yet
  /// written is still in its queue, and [TomAuditSink.close] stores it before
  /// it completes. Awaiting it here is what lets the caller exit knowing the
  /// trail is complete rather than merely closed.
  ///
  /// Anchoring is therefore the one thing whose reversal is **split**, and that
  /// is not tidiness. An anchor is a claim about a *position*, so one taken
  /// before the drain would pin the head as it stood before the records the
  /// drain went on to store — and those records would end up outside the
  /// anchored range, which is the one place a truncation is invisible. So the
  /// timer goes off at (1), where a strict reversal puts it and where it can no
  /// longer pin a head about to move, and the publication waits until (7),
  /// mirroring the immediate anchor [OpsAnchoring.start] takes once everything
  /// is up.
  Future<void> close() async {
    anchoring.stop();
    await outbox.close();
    await scheduler.close();
    TomServerPrincipal.clear();
    TomAuditTrail.uninstall();
    await auditSink.close();
    await anchoring.close();
  }

  /// One line per scheduler alert.
  ///
  /// Alerts are the losing side of arbitration and the exhausted retry budget —
  /// facts that are otherwise invisible, because a job that never ran logs
  /// nothing at all.
  static void _logAlert(TomJobAlert alert) => tomLog.warn(
    'ops scheduler: ${alert.kind.name} on ${alert.jobName}'
    '${alert.error == null ? '' : ' — ${alert.error}'}',
  );
}
