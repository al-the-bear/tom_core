/// The durable job queue on a file: [TomFileJobStore].
///
/// `dart:io` only, so it is exported by `tom_core_kernel_io.dart` and not by
/// the platform-neutral barrel; the contract it fulfils, [TomJobStore], and
/// the in-memory store it extends are in `job_store.dart`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:tom_basics/tom_basics.dart';

import '../little_things/atomic_file.dart';
import 'file_lease_lock.dart';
import 'job_store.dart';
import 'lease_lock.dart';

// =============================================================================
// FILE-BACKED STORE
// =============================================================================

/// A [TomJobStore] that mirrors the queue to a JSON file on every mutation.
///
/// Constructing it reloads whatever the previous process left behind, so a
/// scheduler pointed at the same path resumes with its pending runs intact and
/// its in-flight runs visible as expired leases. That is the whole of the
/// durability requirement met without a database — which matters, because
/// `tom_core_kernel` deliberately has no persistence layer.
///
/// Writes are synchronous, flushed and *atomic*: the new queue is staged in a
/// sibling file and renamed over the target, so an interrupted write leaves the
/// previous queue rather than a truncated one. That is not a refinement but the
/// difference between losing one mutation and losing the whole queue — the file
/// is rewritten whole each time, and [_load] can only discard a queue it
/// cannot parse.
///
/// The queue is small (one record per window, purged once terminal), so
/// rewriting it whole is cheaper than the bookkeeping an append-only journal
/// would need to compact.
///
/// ## Shared by several stores
///
/// Several stores may point at one file — scheduler processes on one host, or
/// on a shared mount, or isolates in one process — and they then share one
/// queue. Every operation takes an exclusive file mutex (a [TomFileLeaseLock]
/// on the sibling directory `<path>.lock`), **re-reads the file**, applies
/// itself, writes the file back if it changed anything, and releases the
/// mutex. So a claim is atomic across every store on the file: a run is claimed
/// by exactly one of them, and a run one store completed is completed for all.
///
/// Each store's own copy of the queue is therefore only a working copy,
/// refreshed at the start of every operation, and never the truth. That is
/// the whole difference from its superclass, and the reason neither half is
/// optional: a store that read the file once and then mirrored its own copy to
/// it would overwrite every other store's writes and act on runs they had
/// already completed.
///
/// The mutex is a lease, 30 seconds long, so a process that dies while holding
/// it — in the middle of one operation, which takes milliseconds — blocks its
/// peers for at most that long before one of them takes it over. A holder
/// *paused* for longer than that mid-operation could still write a stale queue
/// over a newer one, the hazard every lease carries; the operation is short
/// enough that this needs a stall of half a minute inside it.
///
/// The claim being atomic does not make the lease lock redundant for a
/// scheduler: it is still what enforces `allowOverlap` across nodes, and it is
/// what fences a node paused past its lease.
///
/// The filesystem must make exclusive create and rename atomic between the
/// processes sharing it — true of local filesystems and of well-behaved network
/// ones; see [TomFileLeaseLock].
class TomFileJobStore extends TomMemoryJobStore {
  /// The file the queue is mirrored to and reloaded from.
  final File file;

  /// The mutex every operation holds — see "Shared by several stores".
  final TomFileLeaseLock _mutex;

  /// Distinguishes this store's operations from every other's as mutex
  /// owners. A fresh owner per operation (see [_exclusively]) is what makes two
  /// concurrent operations of one store exclude each other as well: a lease
  /// lock re-grants a live lease to its own owner.
  final String _ownerPrefix;

  int _operations = 0;

  /// Set by [onMutated] during an operation, so the file is written once, at
  /// its end, and only when the operation changed something.
  bool _changed = false;

  /// The mutex resource inside the `<path>.lock` directory.
  static const String _mutexResource = 'queue';

  /// How long a dead holder can keep the mutex from its peers.
  static const Duration _mutexTtl = Duration(seconds: 30);

  /// Creates a store backed by [path], loading any previously persisted runs.
  ///
  /// Writes to [path] if — and only if — what it finds there is damaged: the
  /// unreadable content is moved to [_corruptPath] and whatever could be
  /// salvaged is written back. That is the one case where constructing a store
  /// has an effect on disk, and it is deliberate. A salvage that lived only in
  /// memory would be undone by the next restart, and the original has just been
  /// renamed away, so not rewriting would lose the runs a second time.
  TomFileJobStore(String path)
    : file = File(path),
      _mutex = TomFileLeaseLock('$path.lock'),
      _ownerPrefix =
          '$pid-${Random.secure().nextInt(1 << 32).toRadixString(16)}' {
    _load();
  }

  @override
  void onMutated() => _changed = true;

  /// Runs [operation] against the file's current queue, holding the mutex.
  ///
  /// Re-reads the file first, because this store's copy may be stale — another
  /// store may have written since — and writes it back at the end if the
  /// operation changed anything. A read-only operation leaves the file alone.
  Future<T> _exclusively<T>(Future<T> Function() operation) async {
    final owner = '$_ownerPrefix#${_operations++}';
    var wait = const Duration(milliseconds: 1);
    TomLease? lease;
    while ((lease = await _mutex.acquire(_mutexResource, owner, _mutexTtl)) ==
        null) {
      await Future<void>.delayed(wait);
      if (wait < const Duration(milliseconds: 32)) wait *= 2;
    }
    try {
      _load();
      _changed = false;
      final result = await operation();
      if (_changed) _persist();
      return result;
    } finally {
      _changed = false;
      await _mutex.release(lease!);
    }
  }

  @override
  Future<void> enqueue(TomJobRun run) => _exclusively(() => super.enqueue(run));

  @override
  Future<TomJobRun?> findRun(String id) =>
      _exclusively(() => super.findRun(id));

  @override
  Future<TomJobRun?> findWindow(
    String jobName,
    DateTime scheduledFor, {
    String? tenant,
  }) => _exclusively(
    () => super.findWindow(jobName, scheduledFor, tenant: tenant),
  );

  @override
  Future<DateTime?> lastWindow(String jobName, {String? tenant}) =>
      _exclusively(() => super.lastWindow(jobName, tenant: tenant));

  @override
  Future<List<TomJobClaim>> claimDue(
    DateTime now,
    String owner, {
    int limit = 16,
    bool Function(TomJobRun run)? accept,
  }) => _exclusively(
    () => super.claimDue(now, owner, limit: limit, accept: accept),
  );

  @override
  Future<void> release(TomJobClaim claim) =>
      _exclusively(() => super.release(claim));

  @override
  Future<void> markStarted(TomJobClaim claim, DateTime now) =>
      _exclusively(() => super.markStarted(claim, now));

  @override
  Future<void> renewClaim(TomJobClaim claim, DateTime now) =>
      _exclusively(() => super.renewClaim(claim, now));

  @override
  Future<bool> saveCheckpoint(
    TomJobClaim claim,
    Map<String, Object?>? checkpoint,
  ) => _exclusively(() => super.saveCheckpoint(claim, checkpoint));

  @override
  Future<void> complete(TomJobClaim claim, DateTime now) =>
      _exclusively(() => super.complete(claim, now));

  @override
  Future<void> fail(
    TomJobClaim claim,
    String error,
    DateTime now, {
    DateTime? retryAt,
  }) => _exclusively(() => super.fail(claim, error, now, retryAt: retryAt));

  @override
  Future<List<TomJobRun>> recoverAbandoned(
    DateTime now,
    Duration leaseTimeout, {
    bool Function(String jobName)? requestsRecovery,
  }) => _exclusively(
    () => super.recoverAbandoned(
      now,
      leaseTimeout,
      requestsRecovery: requestsRecovery,
    ),
  );

  @override
  Future<List<TomJobRun>> all() => _exclusively(() => super.all());

  @override
  Future<List<TomJobBacklog>> backlog(DateTime now) =>
      _exclusively(() => super.backlog(now));

  @override
  Future<int> cancelTenantRuns(String tenant, DateTime now) =>
      _exclusively(() => super.cancelTenantRuns(tenant, now));

  @override
  Future<int> purgeTenant(String tenant) =>
      _exclusively(() => super.purgeTenant(tenant));

  @override
  Future<int> purgeFinished(DateTime before) =>
      _exclusively(() => super.purgeFinished(before));

  @override
  Future<void> pauseJob(String jobName, DateTime now) =>
      _exclusively(() => super.pauseJob(jobName, now));

  @override
  Future<void> resumeJob(String jobName) =>
      _exclusively(() => super.resumeJob(jobName));

  @override
  Future<Map<String, DateTime>> pausedJobs() =>
      _exclusively(() => super.pausedJobs());

  /// Where damaged content is moved so the next [_persist] cannot overwrite the
  /// evidence of what was lost.
  ///
  /// One fixed name, so a queue that keeps being corrupted does not litter the
  /// directory. The cost is that a second corruption overwrites the first, and
  /// [_recoverFrom] says so explicitly when it happens — silently discarding
  /// the evidence would repeat the very fault this quarantine exists to fix.
  String get _corruptPath => '${file.path}.corrupt';

  /// Reads runs from [file] if it exists, leaving the queue empty when the file
  /// is missing, empty, or not the queue object (a `runs` array beside a `paused` map).
  ///
  /// A record that fails to decode is skipped rather than aborting the load: a
  /// single corrupt entry must not stop the scheduler from starting, since
  /// starting is how the rest of the queue gets drained. For the same reason
  /// this method never throws — the store is built during startup wiring, so a
  /// throw here would turn a past crash into a boot failure, taking down the
  /// process the durable queue exists to protect.
  ///
  /// What it does not do is stay quiet. Every unreadable state degrades to
  /// "carry on with what could be salvaged, and say what was lost", because an
  /// empty queue and a destroyed queue otherwise look identical at startup.
  void _load() {
    if (!file.existsSync()) {
      // Also the reload of a queue another store has not written yet — or one
      // somebody deleted — so what memory held before is not kept.
      replaceAll(const []);
      return;
    }

    final String raw;
    try {
      raw = file.readAsStringSync();
    } catch (error) {
      // Unreadable bytes (permissions, invalid UTF-8) — nothing to salvage.
      _recoverFrom('could not be read ($error)');
      return;
    }
    // A zero-byte file is what a create-then-crash leaves behind. It holds no
    // runs, but nothing was lost either, so it is not corruption.
    if (raw.trim().isEmpty) {
      replaceAll(const []);
      return;
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (error) {
      _recoverFrom('could not be read (invalid JSON: $error)');
      return;
    }
    if (decoded is! Map ||
        decoded['runs'] is! List ||
        (decoded['paused'] != null && decoded['paused'] is! Map)) {
      _recoverFrom(
        'could not be read (expected an object with a "runs" array and a '
        '"paused" object, got ${decoded.runtimeType})',
      );
      return;
    }

    final paused = <String, DateTime>{};
    var skipped = 0;
    for (final MapEntry(:key, :value)
        in (decoded['paused'] as Map? ?? {}).entries) {
      final since = value is String ? DateTime.tryParse(value) : null;
      if (key is String && since != null) {
        paused[key] = since;
      } else {
        skipped++;
      }
    }

    final runs = <TomJobRun>[];
    for (final entry in decoded['runs'] as List) {
      if (entry is! Map) {
        skipped++;
        continue;
      }
      try {
        runs.add(TomJobRun.fromJson(Map<String, Object?>.from(entry)));
      } catch (_) {
        skipped++;
      }
    }
    final purgedSuccesses = <TomJobRun>[];
    for (final entry in decoded['purgedSuccesses'] as List? ?? const []) {
      if (entry is! Map) {
        skipped++;
        continue;
      }
      try {
        purgedSuccesses.add(
          TomJobRun.fromJson(Map<String, Object?>.from(entry)),
        );
      } catch (_) {
        skipped++;
      }
    }
    replaceAll(runs, paused, purgedSuccesses);
    if (skipped > 0) {
      // Partial corruption presents as a shorter queue, which reads exactly
      // like a queue that had been drained. Count what was dropped.
      _recoverFrom(
        'contained $skipped unreadable ${skipped == 1 ? 'entry' : 'entries'} '
        'which were dropped (${runs.length} runs recovered)',
      );
    }
  }

  /// Reports the loss described by [detail], moves the damaged file aside to
  /// [_corruptPath], and writes whatever was salvaged back to [file].
  ///
  /// Called only after the salvaged runs are already in the queue, since the
  /// rewrite persists exactly what [snapshotSync] holds.
  void _recoverFrom(String detail) {
    // Checked before the rename, which overwrites without complaint.
    final replaced = File(_corruptPath).existsSync();
    String outcome;
    try {
      // rename, not delete: the unreadable content is the only surviving record
      // of what was queued, and it is worth more than the disk space.
      file.renameSync(_corruptPath);
      outcome = 'its previous content was moved to $_corruptPath';
      if (replaced) {
        outcome = '$outcome, replacing the evidence of an earlier corruption';
      }
    } catch (error) {
      // Say why. "Could not be moved aside" on its own leaves the reader unable
      // to tell a permissions problem from a full disk.
      outcome = 'its previous content could not be moved aside ($error)';
    }
    try {
      _persist();
    } catch (error) {
      outcome =
          '$outcome, and the salvaged runs could not be written back ($error)';
    }
    _report('Job queue file ${file.path} $detail; $outcome');
  }

  /// Logs [message] as an error — the channel an operator actually watches.
  ///
  /// Never throws. The store is constructed during startup wiring, and a broken
  /// log output must not be what stops the scheduler from starting: reporting a
  /// recoverable loss cannot be allowed to become an unrecoverable one.
  ///
  /// `tomLog` already guards the sink it writes to, so the catch below is not
  /// what makes the common case safe. It is here because "loading never throws"
  /// is this store's own contract, and resting that on another package's
  /// internal `try` would make a refactor there a boot failure here.
  void _report(String message) {
    try {
      // Collapsed to one line: a decoder's complaint carries the offending text
      // and its caret on separate lines, and an error split over four lines is
      // one a reader cannot grep for.
      tomLog.error(message.replaceAll(RegExp(r'\s+'), ' ').trim());
    } catch (_) {
      // Nothing left to report to.
    }
  }

  /// Writes the current queue to [file], creating parent directories as needed
  /// and flushing so the bytes reach disk before returning.
  ///
  /// The write is atomic — see [tomWriteFileAtomically]. It has to be: the
  /// queue is rewritten whole on every mutation, and [_load] can do nothing
  /// with a truncated queue but discard it. An overwrite interrupted by a kill
  /// or a full disk would therefore not lose *a* run, it would lose the entire
  /// durable queue, silently, at the next start.
  void _persist() {
    final encoded = jsonEncode({
      'runs': [for (final run in snapshotSync()) run.toJson()],
      'paused': {
        for (final MapEntry(:key, :value) in pausedSync().entries)
          key: value.toIso8601String(),
      },
      'purgedSuccesses': [
        for (final run in purgedSuccessesSync()) run.toJson(),
      ],
    });
    tomWriteFileAtomically(file, encoded);
  }
}
