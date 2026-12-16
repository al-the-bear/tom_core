/// The lease lock over a shared directory: [TomFileLeaseLock].
///
/// `dart:io` only, so it is exported by `tom_core_kernel_io.dart` and not by
/// the platform-neutral barrel; [TomLeaseLock] and [TomMemoryLeaseLock] are in
/// `lease_lock.dart`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tom_basics/tom_basics.dart';

import 'lease_lock.dart';
import 'lease_record.dart';
import 'schedule.dart';

// =============================================================================
// FILE-BACKED LOCK
// =============================================================================

/// A [TomLeaseLock] that coordinates **separate processes** through a shared
/// directory.
///
/// ## How it is atomic
///
/// One primitive carries the whole design: `File.createSync(exclusive: true)`
/// is `O_EXCL`, so it fails if the path already exists. That is an atomic
/// test-and-set shared by every process on the filesystem. (`Directory
/// .createSync` is **not** usable for this — it succeeds silently on an
/// existing directory, so the classic mkdir-mutex idiom does not port to Dart.)
///
/// The trick is *what* gets created. Each resource owns a directory, and each
/// acquisition writes a file named after its own fencing token:
///
/// ```text
/// <root>/<encoded resource>/3.lease
/// ```
///
/// Taking over a lapsed lease at token 3 means creating `4.lease` exclusively.
/// Every contender computes the same next token, so exactly one create wins and
/// the rest are refused by the kernel. Nothing is ever deleted from under a
/// reader, and — the property that matters — **the resource is never briefly
/// absent**, so no late arrival can mistake a takeover in progress for a free
/// resource and claim it in parallel.
///
/// A design that instead renames the stale record aside and re-creates it has
/// exactly that hole: between the rename and the create the resource looks
/// untaken, and a node arriving in that window wins it legitimately, alongside
/// the node doing the takeover. Versioned names close the window by never
/// opening it.
///
/// Superseded records are pruned once two newer ones exist, so a resource costs
/// two small files however many times it changes hands. Per-*run* resources are
/// dropped outright by [forget], since a run id never recurs.
///
/// ## What it assumes
///
/// A filesystem where exclusive-create and rename are atomic between the
/// processes sharing it. That is true for a local filesystem and for a
/// well-behaved network filesystem, but network filesystems vary and some cache
/// aggressively enough to break it. Where the deployment already has a database,
/// a database-backed lock is the safer substrate; this one exists so that a
/// file-backed queue has a lock in its own failure domain.
///
/// Clocks are compared across nodes only through expiry timestamps, so the TTL
/// must comfortably exceed the fleet's worst clock skew.
class TomFileLeaseLock extends TomLeaseLock {
  /// The directory lease records live in, one file per resource.
  final Directory directory;

  /// The clock. Injectable so tests can expire leases without waiting.
  final DateTime Function() clock;

  /// Creates a lock over [path], creating the directory if it is missing.
  TomFileLeaseLock(String path, {DateTime Function()? clock})
    : directory = Directory(path),
      clock = clock ?? tomSystemNow {
    directory.createSync(recursive: true);
  }

  @override
  Future<TomLease?> acquire(String resource, String owner, Duration ttl) async {
    final now = clock();
    _directoryFor(resource).createSync(recursive: true);
    final current = _scan(resource);

    // Never held: token 1 is up for grabs.
    if (current == null) return _claim(resource, 1, owner, ttl, now);

    final record = current.record;
    if (record == null) {
      // Unreadable. Either an acquirer caught between its exclusive create and
      // its first write — microseconds — or a genuinely corrupt record. Age
      // tells them apart, and only the old one may be stepped over.
      if (!_isAbandoned(_fileFor(resource, current.token), ttl)) return null;
      return _claim(resource, current.token + 1, owner, ttl, now);
    }

    final held = record.lease;
    if (held != null && record.isHeldAt(now)) {
      if (held.owner != owner) return null;
      // Our own live lease: rewrite this same version with a later expiry. A
      // new token here would invalidate the lease we are already working under.
      return _write(
        _fileFor(resource, current.token),
        resource,
        owner,
        ttl,
        now,
        token: current.token,
      );
    }
    return _claim(resource, current.token + 1, owner, ttl, now);
  }

  @override
  Future<TomLease?> renew(TomLease lease, Duration ttl) async {
    final now = clock();
    final current = _scan(lease.resource);
    // A higher version exists, so this lease was taken over while we worked.
    if (current == null || current.token != lease.token) return null;
    final record = current.record;
    final held = record?.lease;
    if (record == null || held == null) return null;
    if (held.owner != lease.owner || held.token != lease.token) return null;
    if (!record.isHeldAt(now)) return null;
    return _write(
      _fileFor(lease.resource, current.token),
      lease.resource,
      lease.owner,
      ttl,
      now,
      token: held.token,
    );
  }

  @override
  Future<void> release(TomLease lease) async {
    final current = _scan(lease.resource);
    if (current == null || current.token != lease.token) return;
    final held = current.record?.lease;
    if (held == null) return;
    if (held.owner != lease.owner || held.token != lease.token) return;
    // The record is marked free rather than deleted, so it still answers "who
    // had it last, and did they leave cleanly?" — the question an operator asks
    // first when a job stops running.
    _writeRecord(
      _fileFor(lease.resource, current.token),
      TomLeaseRecord(lease: held, released: true),
    );
  }

  @override
  Future<TomLeaseInfo> inspect(String resource) async {
    final record = _scan(resource)?.record;
    if (record == null) return TomLeaseInfo.free(resource);
    return TomLeaseInfo(
      resource: resource,
      lease: record.lease,
      isHeld: record.isHeldAt(clock()),
      wasReleased: record.released,
    );
  }

  @override
  Future<void> forget(TomOneShotResource resource) async {
    final dir = _directoryFor(resource);
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Losing the race to delete a directory nobody will consult again is not
      // worth failing the caller over.
    }
  }

  // ---------------------------------------------------------------------------
  // PRIMITIVES
  // ---------------------------------------------------------------------------

  /// Grants [token] on [resource] to [owner], or `null` if a peer got there.
  ///
  /// The exclusive create *is* the arbitration: every contender computes the
  /// same next token, and the kernel picks the one winner.
  TomLease? _claim(
    String resource,
    int token,
    String owner,
    Duration ttl,
    DateTime now,
  ) {
    final file = _fileFor(resource, token);
    if (!_createExclusively(file)) return null;
    final lease = _write(file, resource, owner, ttl, now, token: token);
    _pruneBelow(resource, token - 1);
    return lease;
  }

  /// The highest-numbered record for [resource], or `null` if there is none.
  ///
  /// [record] is `null` when that file exists but cannot be read — the
  /// mid-create and corrupt cases, which the caller separates by age.
  ({int token, TomLeaseRecord? record})? _scan(String resource) {
    final List<FileSystemEntity> entries;
    try {
      entries = _directoryFor(resource).listSync(followLinks: false);
    } on FileSystemException {
      return null;
    }
    var highest = 0;
    for (final entry in entries) {
      final token = _tokenOf(entry.path);
      if (token != null && token > highest) highest = token;
    }
    if (highest == 0) return null;
    return (token: highest, record: _readFrom(_fileFor(resource, highest)));
  }

  /// Drops records below [oldest], keeping the current one and its predecessor.
  ///
  /// The predecessor is kept deliberately: a reader that listed the directory a
  /// moment before a takeover is about to read the version it saw, and pulling
  /// that file out from under it would turn a clean "somebody else holds this"
  /// into an unreadable record.
  void _pruneBelow(String resource, int oldest) {
    if (oldest <= 1) return;
    final List<FileSystemEntity> entries;
    try {
      entries = _directoryFor(resource).listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final entry in entries) {
      final token = _tokenOf(entry.path);
      if (token != null && token < oldest) _deleteQuietly(File(entry.path));
    }
  }

  /// Atomically creates [file], returning whether this caller created it.
  bool _createExclusively(File file) {
    try {
      file.createSync(exclusive: true);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// Whether an unreadable record is old enough that its writer must be gone.
  ///
  /// The window between exclusive-create and the first write is microseconds; a
  /// record still unreadable a whole TTL later was left by a process that died
  /// inside that window.
  ///
  /// Measured against the **real** clock rather than [clock]: this asks how long
  /// a file has physically existed, and a filesystem timestamp is only
  /// comparable with wall time. An injected clock would compare a simulated
  /// instant with a real one and get an arbitrary answer.
  bool _isAbandoned(File file, Duration ttl) {
    try {
      return tomSystemNow().difference(file.lastModifiedSync()) > ttl;
    } on FileSystemException {
      // It vanished under us — let the exclusive create decide.
      return true;
    }
  }

  TomLease _write(
    File file,
    String resource,
    String owner,
    Duration ttl,
    DateTime now, {
    required int token,
  }) {
    final lease = TomLease(
      resource: resource,
      owner: owner,
      token: token,
      acquiredAt: now,
      expiresAt: now.add(ttl),
    );
    _writeRecord(file, TomLeaseRecord(lease: lease, released: false));
    return lease;
  }

  void _writeRecord(File file, TomLeaseRecord record) {
    file.writeAsStringSync(jsonEncode(record.toJson()), flush: true);
  }

  TomLeaseRecord? _readFrom(File file) {
    try {
      final raw = file.readAsStringSync();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return TomLeaseRecord.fromJson(Map<String, Object?>.from(decoded));
    } catch (_) {
      // Missing, half-written or corrupt. The caller decides what that means;
      // here it is simply "no readable record".
      return null;
    }
  }

  void _deleteQuietly(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException {
      // A superseded record left behind is harmless: nothing consults it once a
      // higher token exists. Failing the acquisition over it would be worse.
    }
  }

  /// The token encoded in a record's file name, or `null` if it is not one.
  int? _tokenOf(String path) {
    final name = path.split(Platform.pathSeparator).last;
    if (!name.endsWith(_recordSuffix)) return null;
    return int.tryParse(name.substring(0, name.length - _recordSuffix.length));
  }

  /// The directory holding every record for [resource].
  ///
  /// Resource names come from job names and run ids, which may contain
  /// characters a filesystem will not take, so the name is encoded rather than
  /// used raw. Giving each resource its own directory also keeps [_scan] to a
  /// two-entry listing however many resources the lock coordinates.
  Directory _directoryFor(String resource) {
    if (resource.isEmpty) {
      throw TomScheduleException(
        'schedule.lease.unnamed_resource',
        'A lease resource name must not be empty.',
      );
    }
    final safe = base64Url.encode(utf8.encode(resource)).replaceAll('=', '');
    return Directory('${directory.path}${Platform.pathSeparator}$safe');
  }

  /// The record file for one [token] of [resource].
  File _fileFor(String resource, int token) => File(
    '${_directoryFor(resource).path}${Platform.pathSeparator}'
    '$token$_recordSuffix',
  );

  static const String _recordSuffix = '.lease';
}
