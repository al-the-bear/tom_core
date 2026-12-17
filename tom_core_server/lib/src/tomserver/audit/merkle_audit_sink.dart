/// The audit trail backed by a Merkle log: every entry a sink stores is also a
/// leaf of a [TomMerkleLog], so a client proves that a record is in the trail
/// and that the trail was never rewritten — against tree heads the server
/// signed — without reading the trail.
library;

import 'dart:async';
import 'dart:convert';

import 'audit_anchor.dart';
import 'audit_record.dart';
import 'audit_sink.dart';
import 'merkle_log.dart';

/// A [TomAuditSink] that stores each entry in [inner] and appends it to
/// [log] as a leaf: the entry's JSON (`TomAuditEntry.toJson`: index, chain
/// link, hash and record) as UTF-8, keyed by the record's id.
///
/// Installed in place of [inner] (`TomAuditTrail.install`), it is what the
/// audit log endpoints (`TomAuditLogService`) answer from, with [signer]
/// signing their tree heads. A write completes when both the entry and its
/// leaf are stored; one that fails to reach the log fails the write, as a
/// failed store would — the entry is in [inner] then and in no leaf, which
/// the consistency of [inner]'s chain with the log shows.
///
/// Writes are serialized, so the log's leaves follow the order of [inner]'s
/// entries.
class TomMerkleAuditSink implements TomAuditSink {
  /// A sink storing in [inner] and appending to [log], signing tree heads
  /// with [signer] when given.
  TomMerkleAuditSink(this.inner, this.log, {this.signer});

  /// Where the entries are stored.
  final TomAuditSink inner;

  /// The Merkle log every entry is a leaf of.
  final TomMerkleLog log;

  /// What signs the log's tree heads, or `null` for unsigned heads.
  final TomAuditAnchorSigner? signer;

  Future<void> _writing = Future.value();

  @override
  String get headHash => inner.headHash;

  @override
  int get entryCount => inner.entryCount;

  /// The bytes of [entry]'s leaf.
  static List<int> leafDataOf(TomAuditEntry entry) =>
      utf8.encode(jsonEncode(entry.toJson()));

  @override
  Future<TomAuditEntry> write(TomAuditRecord record) {
    final done = _writing.then((_) async {
      final entry = await inner.write(record);
      await log.append(leafDataOf(entry), key: record.id);
      return entry;
    });
    _writing = done.then<void>((_) {}, onError: (Object _) {});
    return done;
  }

  @override
  Future<void> close() async {
    await _writing;
    await inner.close();
  }
}
