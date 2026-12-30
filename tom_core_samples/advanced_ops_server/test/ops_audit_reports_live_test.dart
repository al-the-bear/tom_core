/// The audit-report delivery against the sample's own trail, and the
/// production runtime that schedules it.
///
/// The first test runs the framework's [TomAuditReports.deliverDue] over
/// `app_db`'s `tom_audit_trail` and a question saved in its
/// `tom_audit_question` ([101]) — the export stored in the blob store and the
/// mail queued on a memory outbox. The framework's suites prove the module over
/// memory stores and a test database; what only this deployment can show is the
/// module over the tables its migration chain built, beside the trail its other
/// jobs write.
///
/// The second builds [OpsRuntime.production] over the same database, as the
/// boot does, starts it and checks what it registers: the four jobs, the
/// framework's anchor verification with the ops monitor to run it over, and
/// the audit-report delivery under the framework's job name. The delivery pass
/// itself, run through the scheduler as the ops service account, is
/// `ops_jobs_test.dart`'s and `ops_audit_report_delivery_test.dart`'s.
///
/// **Skips rather than fails when `app_db` is unreachable**;
/// `tool/run_ops_integration.sh` boots the database, applies `[100]` and
/// `[101]`, and treats a skip as a failure.
library;

import 'dart:convert';
import 'dart:io';

import 'package:advanced_ops_server/advanced_ops_server.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'support/live_database.dart';

void main() {
  setUpAll(bootstrapLiveDatabase);

  test('a saved question is delivered as a CSV of the trail, and the delivery '
      'is in the trail too', () async {
    if (liveDatabaseUnavailable()) return;
    final datasource = TomDataSourceInfo.getDataSourceInfo('app_db')!
        .datasource;
    // A target no other suite writes, so the question's answer is exactly the
    // records this test put there however often it runs.
    final target = 'AuditReportsLive${DateTime.now().microsecondsSinceEpoch}';
    final sink = TomSqlAuditSink(
      datasource,
      writer: 'ops-audit-reports-live',
      createSchema: false,
    );
    for (final (key, outcome) in [
      ('r1', TomAuditOutcome.denied),
      ('r2', TomAuditOutcome.succeeded),
      ('r3', TomAuditOutcome.denied),
    ]) {
      await sink.write(
        TomAuditRecord(
          id: TomAuditTrail.newAuditRecordId(),
          timestamp: DateTime.now().toUtc(),
          actor: const TomAuditActor(username: 'mallory', userId: '99'),
          action: TomAuditAction.delete,
          target: target,
          targetKey: key,
          outcome: outcome,
        ),
      );
    }
    TomAuditTrail.install(sink);
    addTearDown(() async {
      TomAuditTrail.uninstall();
      await sink.close();
    });

    final transport = TomMemoryMessageTransport();
    final outbox = TomMessageOutbox(
      router: TomMessageRouter([transport]),
      store: TomMemoryJobStore(),
    );
    addTearDown(outbox.close);
    final exports = TomBlobExportStore.named(
      null,
      keyPrefix: opsAuditReportKeyPrefix,
    );
    final questions = TomSqlAuditQuestionStore(datasource, createSchema: false);
    final reports = TomAuditReports(
      view: TomAuditView(TomSqlAuditTrailSource(datasource)),
      questions: questions,
      exports: TomExportService(store: exports),
      email: TomExportEmailDelivery(store: exports, outbox: outbox),
      texts: OpsTexts.resources(),
    );

    expect(await reports.writers(), contains('ops-audit-reports-live'));

    final saved = await reports.save(
      'audrey',
      TomAuditQuestion(
        id: '',
        name: 'Denied deletes',
        owner: '',
        filter: TomAuditQuestionFilter.fromJson({
          'target': target,
          'outcome': 'denied',
        }),
        recipients: const ['audrey@example.com'],
      ),
    );
    addTearDown(() => questions.remove(saved.id));
    await reports.deliverSoon('audrey', saved.id);

    final done = await reports.deliverDue();
    final mine = done.singleWhere((d) => d.question.id == saved.id);
    expect(mine.succeeded, isTrue, reason: '${mine.error}');
    expect(mine.recordCount, 2);

    await outbox.tick();
    final mail = transport.sent.single;
    expect(mail.subject, 'Audit report: Denied deletes');
    final csv = utf8.decode(mail.attachments.single.bytes);
    expect(csv, contains('r1'));
    expect(csv, contains('r3'));
    expect(csv, isNot(contains(',r2,')));

    final after = (await questions.find(saved.id))!;
    expect(after.lastDeliveredAt, isNotNull);
    expect(after.nextDeliveryAt, isNull, reason: 'no schedule: delivered once');

    final delivery = await TomAuditView(TomSqlAuditTrailSource(datasource))
        .query(TomAuditQuery(target: 'TomAuditQuestion', targetKey: saved.id));
    expect(
      delivery.entries.single.entry.record.outcome,
      TomAuditOutcome.succeeded,
    );
  });

  test('the production runtime registers every pass and the anchor monitor '
      'over the live database', () async {
    if (liveDatabaseUnavailable()) return;
    final datasource = TomDataSourceInfo.getDataSourceInfo('app_db')!
        .datasource;
    final anchors = await (Directory(
      '${Directory.current.path}/build',
    )..createSync(recursive: true)).createTemp('ops_anchors_');
    addTearDown(() => anchors.delete(recursive: true));

    final runtime = OpsRuntime.production(
      datasource: datasource,
      auditDatasource: TomDataSourceInfo.getDataSourceInfo('audit_db')!
          .datasource,
      nodeId: 'ops-audit-reports-live',
      transport: TomMemoryMessageTransport(),
      anchorDirectory: anchors,
    );
    final definitions = await runtime.start();
    addTearDown(runtime.close);

    expect(definitions.map((d) => d.name).toSet(), {
      opsPurgeJobName,
      opsReportJobName,
      opsDigestJobName,
      opsBlobSweepJobName,
      tomAuditAnchorVerificationJobName,
      TomAuditReports.jobName,
    });
    expect(
      TomBean<TomAuditAnchorMonitor>.fromName(tomAuditAnchorMonitorBean).get(),
      isA<OpsAnchorMonitor>(),
    );
    // The sink writes and reads the trail as `audit_writer`, which the
    // compose stack's `app-db-audit-writer` service creates with INSERT and
    // SELECT only — so it opens under `requireWriteOnce`, and the chain the
    // publisher anchored at start verifies clean: the check the hourly job
    // runs.
    final report = await TomBean<TomAuditAnchorMonitor>.fromName(
      tomAuditAnchorMonitorBean,
    ).get().verifyAll();
    expect(report.checks.single.writer, opsAuditWriter);
    expect(report.isClean, isTrue, reason: '$report');
    final sink = runtime.auditSink as TomSqlAuditSink;
    expect(sink.writeOnceCheck!.updatesBlocked, isTrue);
  });

  test('the trail is write-once only through audit_writer: the application\'s '
      'credential is refused, audit_db is accepted', () async {
    if (liveDatabaseUnavailable()) return;
    TomSqlAuditSink sinkOver(String datasource) => TomSqlAuditSink(
      TomDataSourceInfo.getDataSourceInfo(datasource)!.datasource,
      writer: 'ops-write-once-live',
      createSchema: false,
      requireWriteOnce: true,
    );

    // `app` owns the database: it may UPDATE and DELETE the trail, so a sink
    // that requires write-once refuses it — the refusal production would give.
    final overApp = sinkOver('app_db');
    await expectLater(
      overApp.open(),
      throwsA(
        isA<TomAuditException>().having(
          (e) => e.key,
          'key',
          'audit.sql.not_write_once',
        ),
      ),
    );

    final overAudit = sinkOver('audit_db');
    addTearDown(overAudit.close);
    await overAudit.open();
    expect(overAudit.writeOnceCheck!.grantsUpdate, isFalse);
    expect(overAudit.writeOnceCheck!.grantsDelete, isFalse);
  });
}
