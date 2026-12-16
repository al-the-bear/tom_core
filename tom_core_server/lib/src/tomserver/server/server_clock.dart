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
import '../file_storage/blob_store.dart';
import '../file_storage/blob_store_registry.dart';
import '../file_storage/conditional_object_store.dart';
import 'object_clock_setting_store.dart';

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

  /// Builds the clock [configuration] asks for — honouring its setting only
  /// when `testSupport` is on — and installs it as `TomClock.current`.
  ///
  /// The setting is kept in the clock file `testClockFile`, or, when
  /// `testClockObject` names one, in that object of the installation's object
  /// storage ([objectStore]) — for nodes that share no volume. Over object
  /// storage the clock is changed through its `...Async` methods.
  ///
  /// Returns the clock, so a test-support operation can set and advance it
  /// (`TomClock.current` answers the same instance). [TomServer.start] calls
  /// this unless the application installed a clock of its own.
  static TomControllableClock install(
    TomBaseServerConfiguration configuration,
  ) {
    final object = configuration.testClockObject.trim();
    final where = object.isEmpty
        ? configuration.testClockFile
        : 'object storage ($object)';
    final clock = TomControllableClock(
      store: object.isEmpty
          ? TomFileClockSettingStore(configuration.testClockFile)
          : objectStore(
              object,
              // Without test support the object is only looked for, once a
              // minute — not read from object storage every second.
              refreshEvery: configuration.testSupport
                  ? const Duration(seconds: 1)
                  : const Duration(minutes: 1),
            ),
      enabled: configuration.testSupport,
      onIgnoredSetting: (setting) => reportIgnoredSetting(setting, where),
      // The object store keeps its own copy and refreshes it in the
      // background; the clock reads that copy on every time read.
      refreshEvery: object.isEmpty ? const Duration(seconds: 1) : Duration.zero,
      // Likewise its copy is what an ignored setting is looked for in.
      ignoredCheckEvery: object.isEmpty
          ? const Duration(minutes: 1)
          : Duration.zero,
    );
    TomClock.current = clock;
    if (clock.enabled) {
      tomLog.warn(
        'Test support is enabled: the clock follows the clock setting in '
        '$where.',
      );
    }
    return clock;
  }

  /// The clock setting store over the object `testClockObject` names:
  /// `<store>:<key>` — a blob store registered under `<store>`
  /// (`TomBlobStoreInfo`) — or `<key>` alone in the default store. The store
  /// is looked up at first use and must be a [TomConditionalObjectStore]
  /// (`s3`, `memory`); any other is refused with
  /// `storage.clock_object.not_conditional`.
  static TomObjectClockSettingStore objectStore(
    String testClockObject, {
    Duration refreshEvery = const Duration(seconds: 1),
  }) {
    final colon = testClockObject.indexOf(':');
    final storeName = colon < 0 ? null : testClockObject.substring(0, colon);
    final key = colon < 0
        ? testClockObject
        : testClockObject.substring(colon + 1);
    return TomObjectClockSettingStore(
      key: key,
      refreshEvery: refreshEvery,
      objects: () {
        final store = storeName == null
            ? TomBlobStoreInfo.defaultStore
            : TomBlobStoreInfo.storeNamed(storeName);
        if (store is TomConditionalObjectStore) {
          return store as TomConditionalObjectStore;
        }
        throw TomStorageException(
          'storage.clock_object.not_conditional',
          'The clock setting object $testClockObject is in a blob store that '
              'cannot write conditionally (${store.runtimeType}); use an s3 '
              'or memory store.',
          parameters: {
            'object': testClockObject,
            'store': '${store.runtimeType}',
          },
        );
      },
    );
  }

  /// Raises the alert and the audit entry for a clock setting found at [path]
  /// — the clock file, or the object in object storage — in an installation
  /// that does not enable test support.
  ///
  /// The alert is an error in the log, which operations alerting reads, and
  /// the counter `tom_test_clock_ignored` (`tom_test_clock_ignored_total` in
  /// Prometheus). The audit entry is a failed `execute` on [auditTarget] by
  /// the system, written after the time read that found the file, so a read
  /// never waits for the audit sink; a sink that fails is logged.
  static void reportIgnoredSetting(TomClockSetting setting, String path) {
    final detail =
        'A clock setting was found at $path, setting the clock to '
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
