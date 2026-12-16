/// The framework's clock in a server: [TomServerClock].
///
/// Every installation runs the same clock, a [TomControllableClock] over the
/// clock file `testClockFile`. Where the configuration enables test support
/// (`testSupport`) the clock answers what the file sets — every node of a test
/// installation reads the same file, on a volume they share. Anywhere else it
/// answers the actual time, and a clock file found there is an operations
/// alert and an audit entry: someone put it where it has no business.
library;

import 'dart:async';

import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_kernel/tom_core_kernel_io.dart';

import '../audit/audit_record.dart';
import '../audit/audit_trail.dart';
import '../configuration/base_server_configuration.dart';

/// Installs and reports on the clock of a server.
abstract final class TomServerClock {
  /// The audit target of an entry about the clock file.
  static const String auditTarget = 'test-clock';

  /// The counter of clock files found where test support is off.
  static TomCounter get _ignored => TomMetrics.registry.counter(
    'tom_test_clock_ignored',
    help:
        'Clock files found and ignored because the installation does not '
        'enable test support.',
  );

  /// Builds the clock [configuration] asks for — honouring the clock file
  /// only when `testSupport` is on — and installs it as `TomClock.current`.
  ///
  /// Returns the clock, so a test-support operation can set and advance it
  /// (`TomClock.current` answers the same instance). [TomServer.start] calls
  /// this unless the application installed a clock of its own.
  static TomControllableClock install(
    TomBaseServerConfiguration configuration,
  ) {
    final path = configuration.testClockFile;
    final clock = TomControllableClock(
      store: TomFileClockSettingStore(path),
      enabled: configuration.testSupport,
      onIgnoredSetting: (setting) => reportIgnoredSetting(setting, path),
    );
    TomClock.current = clock;
    if (clock.enabled) {
      tomLog.warn(
        'Test support is enabled: the clock follows the clock file $path.',
      );
    }
    return clock;
  }

  /// Raises the alert and the audit entry for a clock file found at [path]
  /// in an installation that does not enable test support.
  ///
  /// The alert is an error in the log, which operations alerting reads, and
  /// the counter `tom_test_clock_ignored` (`tom_test_clock_ignored_total` in
  /// Prometheus). The audit entry is a failed `execute` on [auditTarget] by
  /// the system, written after the time read that found the file, so a read
  /// never waits for the audit sink; a sink that fails is logged.
  static void reportIgnoredSetting(TomClockSetting setting, String path) {
    final detail =
        'A clock file was found at $path, setting the clock to '
        '${setting.at.toIso8601String()} '
        '(${setting.frozen ? 'frozen' : 'running'}), in an installation that '
        'does not enable test support. It is ignored: the clock answers the '
        'actual time.';
    tomLog.error('Operations alert: $detail');
    _ignored.add(1);
    scheduleMicrotask(() async {
      try {
        await TomAuditTrail.recordAction(
          action: TomAuditAction.execute,
          target: auditTarget,
          targetKey: path,
          outcome: TomAuditOutcome.failed,
          detail: detail,
          actor: TomAuditActor.system,
        );
      } on Object catch (error) {
        tomLog.error('The ignored clock file could not be audited: $error');
      }
    });
  }
}
