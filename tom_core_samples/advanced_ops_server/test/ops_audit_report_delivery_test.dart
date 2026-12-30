/// The audit-report delivery as this server registers it: under the ops
/// capability gate and as the ops service account.
///
/// The framework's own registration would run [TomAuditReports.deliverDue] in
/// the scheduler's zone, which holds no principal, so each delivery record
/// would name `SYSTEM`. These tests drive the pass through the job
/// [OpsAuditReportDelivery.registerOn] registers — the scheduler's own
/// dispatch, not a call made from inside [runAsOpsService] by the test — and
/// read the actor off the record it writes.
///
/// Connection-free: memory trail, question store, export store and outbox.
library;

import 'package:advanced_ops_server/advanced_ops_server.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

void main() {
  late TomMemoryAuditSink trail;
  late TomMemoryAuditQuestionStore questions;
  late TomMessageOutbox outbox;
  late TomAuditReports reports;
  late DateTime now;

  setUp(() async {
    trail = TomMemoryAuditSink();
    TomAuditTrail.install(trail);
    TomServerPrincipal.clear();
    installOpsDeploymentPrincipal();
    now = DateTime.utc(2026, 11, 9, 6);
    final exportStore = TomMemoryExportStore();
    outbox = TomMessageOutbox(
      router: TomMessageRouter([TomMemoryMessageTransport()]),
      store: TomMemoryJobStore(),
    );
    questions = TomMemoryAuditQuestionStore();
    reports = TomAuditReports(
      view: TomAuditView(
        TomMemoryAuditTrailSource({'app': TomMemoryAuditSink()}),
      ),
      questions: questions,
      exports: TomExportService(store: exportStore),
      email: TomExportEmailDelivery(
        store: exportStore,
        outbox: outbox,
        from: TomRecipient('audit@example.com'),
      ),
      texts: OpsTexts.resources(),
      clock: () => now,
    );
  });

  tearDown(() async {
    TomServerPrincipal.clear();
    TomAuditTrail.uninstall();
    await outbox.close();
  });

  /// Saves a question for `audrey` and marks it for the next pass.
  Future<TomAuditQuestion> dueQuestion() async {
    final saved = await reports.save(
      'audrey',
      TomAuditQuestion(
        id: '',
        name: 'Denied actions',
        owner: '',
        filter: TomAuditQuestionFilter(outcome: TomAuditOutcome.denied),
        recipients: const ['audrey@example.com'],
      ),
    );
    await reports.deliverSoon('audrey', saved.id);
    trail.clear();
    return saved;
  }

  test('the registered pass delivers as the ops service account', () async {
    final saved = await dueQuestion();
    final scheduler = TomScheduler(
      store: TomMemoryJobStore(),
      dispatcher: const TomInlineJobDispatcher(),
      ownerId: 'test-node',
      clock: () => now,
    );
    addTearDown(scheduler.close);

    final definition = OpsAuditReportDelivery(reports).registerOn(scheduler);
    expect(definition.name, TomAuditReports.jobName);

    // The first pass only takes the schedule's bearings; the window that falls
    // due after it is the one that runs.
    await scheduler.runDue();
    now = now.add(const Duration(minutes: 2));
    final runs = await scheduler.runDue();
    expect(runs.map((r) => r.state), contains(TomJobRunState.succeeded));

    final delivery = trail.records.singleWhere(
      (r) => r.target == 'TomAuditQuestion' && r.targetKey == saved.id,
    );
    expect(delivery.outcome, TomAuditOutcome.succeeded);
    expect(delivery.actor.username, opsServiceUsername);
  });

  test('a deployment not licensed for delivery delivers nothing', () async {
    final saved = await dueQuestion();
    TomServerPrincipal.install(
      TomPrincipal(
        user: TomUser(id: opsServiceUserId, username: 'unlicensed'),
        aci: TomAccessControlInformation(
          entitlements: [
            for (final e in opsDeploymentEntitlements)
              if (e != auditReportDeliverEntitlement) e,
          ],
        ),
        authenticated: true,
      ),
    );

    await expectLater(
      runAsOpsService(() => OpsAuditReportDelivery(reports).deliverDue()),
      throwsA(isA<TomPermanentJobFailure>()),
    );
    expect(trail.records.where((r) => r.target == 'TomAuditQuestion'), isEmpty);
    final denied = trail.records.single;
    expect(denied.outcome, TomAuditOutcome.denied);
    expect(denied.target, 'OpsAuditReportDelivery');
    expect(denied.actor.username, opsServiceUsername);
    expect((await questions.find(saved.id))!.lastDeliveredAt, isNull);
  });
}
