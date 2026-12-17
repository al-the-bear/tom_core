/// A Merkle log: an append-only list of leaves under tom_crypto's RFC 9162
/// [TomMerkleTree], kept in a [TomMerkleLogStore] — in memory, in a file, or
/// in the system table `tom_merkle_leaf` (`TomSqlMerkleLogStore`) — and
/// answering its tree head, inclusion proofs and consistency proofs for every
/// size it has reached, and signed tree heads with any audit anchor signer.
///
/// The hash chain of an audit sink proves that the trail is internally
/// consistent; a Merkle log lets a *client* prove more without reading the
/// trail: that one record is in it (an inclusion proof against a signed root)
/// and that the log only ever grew (a consistency proof between two signed
/// roots). A client keeps the heads it verified in tom_crypto's
/// `TomTreeHeadBook`, which turns a rewritten log or a log showing two clients
/// two histories into a `TomSplitViewException`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'audit_anchor.dart';
import 'audit_sink.dart';

/// One leaf of a [TomMerkleLog]: its position, its data, and an optional
/// lookup [key] (an audit record's id).
class TomMerkleLeaf {
  /// Leaf [index] holding [data], findable by [key].
  TomMerkleLeaf({required this.index, required List<int> data, this.key})
    : data = Uint8List.fromList(data);

  /// Its position in the log, from 0.
  final int index;

  /// The leaf's data, hashed as `SHA-256(0x00 || data)`.
  final Uint8List data;

  /// The lookup key, or `null`.
  final String? key;

  /// Its leaf hash.
  Uint8List get hash => TomMerkleTree.leafHash(data);
}

/// Where a [TomMerkleLog]'s leaves live.
///
/// Positions are claimed, never overwritten: [append] writes leaf `index`
/// only while the store holds exactly `index` leaves, so two writers sharing
/// a store each find out which of them took a position.
abstract class TomMerkleLogStore {
  /// The hashes of the leaves from [from] on, in order.
  Future<List<Uint8List>> leafHashes({int from = 0});

  /// Stores [leaf] at its index when the store holds exactly that many
  /// leaves; `false` when another writer has taken the position.
  Future<bool> append(TomMerkleLeaf leaf);

  /// The leaf at [index], or `null`.
  Future<TomMerkleLeaf?> leaf(int index);

  /// The index of the first leaf stored under [key], or `null`.
  Future<int?> indexOfKey(String key);
}

/// A [TomMerkleLogStore] in this process.
class TomMemoryMerkleLogStore implements TomMerkleLogStore {
  final List<TomMerkleLeaf> _leaves = [];
  final Map<String, int> _keys = {};

  /// How many leaves it holds.
  int get length => _leaves.length;

  @override
  Future<List<Uint8List>> leafHashes({int from = 0}) async => [
    for (var i = from; i < _leaves.length; i++) _leaves[i].hash,
  ];

  @override
  Future<bool> append(TomMerkleLeaf leaf) async {
    if (leaf.index != _leaves.length) return false;
    _leaves.add(leaf);
    final key = leaf.key;
    if (key != null) _keys.putIfAbsent(key, () => leaf.index);
    return true;
  }

  @override
  Future<TomMerkleLeaf?> leaf(int index) async =>
      index >= 0 && index < _leaves.length ? _leaves[index] : null;

  @override
  Future<int?> indexOfKey(String key) async => _keys[key];
}

/// A [TomMerkleLogStore] in one file of one process: a JSON line per leaf
/// (`{"i": index, "k": key, "d": base64 data}`), appended and flushed.
///
/// A last line a crash cut short — no newline — is dropped when the file is
/// opened, so the log resumes at the last complete leaf.
class TomFileMerkleLogStore implements TomMerkleLogStore {
  /// A store in [file]; created on the first append.
  TomFileMerkleLogStore(this.file);

  /// The file.
  final File file;

  final TomMemoryMerkleLogStore _held = TomMemoryMerkleLogStore();
  Future<void>? _loaded;

  Future<void> _load() => _loaded ??= _read();

  Future<void> _read() async {
    if (!await file.exists()) return;
    var text = await file.readAsString();
    if (text.isNotEmpty && !text.endsWith('\n')) {
      text = text.substring(0, text.lastIndexOf('\n') + 1);
      await file.writeAsString(text, flush: true);
    }
    for (final line in const LineSplitter().convert(text)) {
      if (line.isEmpty) continue;
      final json = jsonDecode(line);
      if (json is! Map ||
          json['i'] is! int ||
          json['d'] is! String ||
          !await _held.append(
            TomMerkleLeaf(
              index: json['i'] as int,
              data: base64.decode(json['d'] as String),
              key: json['k'] as String?,
            ),
          )) {
        throw TomAuditException(
          'audit.merkle.file_corrupt',
          'Merkle log file ${file.path} holds a line that is no leaf in '
              'order: $line',
        );
      }
    }
  }

  @override
  Future<List<Uint8List>> leafHashes({int from = 0}) async {
    await _load();
    return _held.leafHashes(from: from);
  }

  @override
  Future<bool> append(TomMerkleLeaf leaf) async {
    await _load();
    if (leaf.index != _held.length) return false;
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '${jsonEncode({'i': leaf.index, 'k': ?leaf.key, 'd': base64.encode(leaf.data)})}\n',
      mode: FileMode.append,
      flush: true,
    );
    return _held.append(leaf);
  }

  @override
  Future<TomMerkleLeaf?> leaf(int index) async {
    await _load();
    return _held.leaf(index);
  }

  @override
  Future<int?> indexOfKey(String key) async {
    await _load();
    return _held.indexOfKey(key);
  }
}

/// An append-only Merkle log over a [TomMerkleLogStore].
///
/// The tree's leaf hashes are held in memory and read again from the store
/// before every answer, so a log whose store several nodes share answers what
/// every node appended. Appends of one log are serialized in this process; a
/// position another node took is retried at the next one.
class TomMerkleLog {
  /// The log [logId] in [store] (in this process by default), its heads
  /// stamped by [clock].
  TomMerkleLog({
    required this.logId,
    TomMerkleLogStore? store,
    DateTime Function()? clock,
  }) : store = store ?? TomMemoryMerkleLogStore(),
       _clock = clock ?? tomNow;

  /// The log's name in its tree heads.
  final String logId;

  /// Where the leaves live.
  final TomMerkleLogStore store;

  final DateTime Function() _clock;
  final TomMerkleTree _tree = TomMerkleTree();
  Future<void> _appending = Future.value();

  /// Reads the leaves other writers appended since the last read.
  Future<void> refresh() async {
    for (final hash in await store.leafHashes(from: _tree.size)) {
      _tree.appendLeafHash(hash);
    }
  }

  /// How many leaves the log holds.
  Future<int> size() async {
    await refresh();
    return _tree.size;
  }

  /// Appends a leaf of [data], findable by [key]; answers it with its index.
  Future<TomMerkleLeaf> append(List<int> data, {String? key}) {
    final done = _appending.then((_) => _append(data, key));
    _appending = done.then<void>((_) {}, onError: (Object _) {});
    return done;
  }

  Future<TomMerkleLeaf> _append(List<int> data, String? key) async {
    while (true) {
      await refresh();
      final leaf = TomMerkleLeaf(index: _tree.size, data: data, key: key);
      if (await store.append(leaf)) {
        _tree.appendLeafHash(leaf.hash);
        return leaf;
      }
    }
  }

  /// The tree head at [treeSize] leaves (default all), stamped now.
  Future<TomTreeHead> head({int? treeSize}) async {
    await refresh();
    final n = _checkSize(treeSize ?? _tree.size);
    return TomTreeHead(
      logId: logId,
      treeSize: n,
      rootHash: _tree.rootHash(n),
      timestamp: _clock(),
    );
  }

  /// The current tree head signed by [signer] — any audit anchor signer:
  /// RSA, Ed25519, ML-DSA-65 or the composite.
  Future<TomSignedTreeHead> signedHead(TomAuditAnchorSigner signer) async =>
      TomSignedTreeHead.sign(
        await head(),
        keyId: signer.keyId,
        signer: (payload) async => signer.sign(payload),
      );

  /// The inclusion proof of leaf [index] in the tree of [treeSize] leaves
  /// (default all).
  Future<List<Uint8List>> inclusionProof(int index, {int? treeSize}) async {
    await refresh();
    final n = _checkSize(treeSize ?? _tree.size);
    if (index < 0 || index >= n) {
      throw TomAuditException(
        'audit.merkle.index_out_of_range',
        'Leaf $index is not in the tree of $n leaves.',
      );
    }
    return _tree.inclusionProof(index, n);
  }

  /// The consistency proof between the trees of [first] and [second]
  /// (default all) leaves.
  Future<List<Uint8List>> consistencyProof(int first, {int? second}) async {
    await refresh();
    final m = _checkSize(second ?? _tree.size);
    if (first < 0 || first > m) {
      throw TomAuditException(
        'audit.merkle.size_out_of_range',
        'Tree size $first is not between 0 and $m.',
      );
    }
    return _tree.consistencyProof(first, m);
  }

  /// The leaf at [index], or `null`.
  Future<TomMerkleLeaf?> leaf(int index) => store.leaf(index);

  /// The first leaf stored under [key], or `null`.
  Future<TomMerkleLeaf?> leafByKey(String key) async {
    final index = await store.indexOfKey(key);
    return index == null ? null : store.leaf(index);
  }

  int _checkSize(int treeSize) {
    if (treeSize < 0 || treeSize > _tree.size) {
      throw TomAuditException(
        'audit.merkle.size_out_of_range',
        'Tree size $treeSize is not between 0 and ${_tree.size}.',
      );
    }
    return treeSize;
  }

  /// Whether [sth]'s signature verifies under a key [verifier] knows: the
  /// server-side check of a signed head, for any anchor key. A client without
  /// the server checks a key signature with `TomSignedTreeHead.verifyWith`.
  static Future<bool> verifyTreeHead(
    TomSignedTreeHead sth,
    TomAuditAnchorVerifier verifier,
  ) async {
    try {
      return await verifier.verifyPayload(
        sth.keyId,
        sth.signedPayload,
        sth.signature,
      );
    } on Object {
      return false;
    }
  }
}
