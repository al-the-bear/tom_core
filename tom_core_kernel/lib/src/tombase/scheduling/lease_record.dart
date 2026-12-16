/// The record a lease lock keeps per resource, shared by [TomMemoryLeaseLock]
/// and the file-backed lock of `file_lease_lock.dart`.
///
/// Internal: no barrel exports this library.
library;

import 'lease_lock.dart';

/// The stored shape of a lease: the lease itself plus whether it was released.
///
/// "Released" is recorded rather than represented by deleting the file, because
/// the file is also where the fencing token lives and the token must outlive
/// the lease that carried it.
class TomLeaseRecord {
  final TomLease? lease;
  final bool released;

  const TomLeaseRecord({required this.lease, required this.released});

  bool isHeldAt(DateTime now) {
    final current = lease;
    if (current == null || released) return false;
    return !current.isExpiredAt(now);
  }

  Map<String, Object?> toJson() => {
    'lease': lease?.toJson(),
    'released': released,
  };

  factory TomLeaseRecord.fromJson(Map<String, Object?> map) {
    final raw = map['lease'];
    return TomLeaseRecord(
      lease: raw is Map
          ? TomLease.fromJson(Map<String, Object?>.from(raw))
          : null,
      released: map['released'] == true,
    );
  }
}
