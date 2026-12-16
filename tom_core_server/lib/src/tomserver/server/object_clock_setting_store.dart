/// The clock's setting in object storage: [TomObjectClockSettingStore].
library;

import 'dart:async';
import 'dart:convert';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../file_storage/conditional_object_store.dart';

/// A [TomClockSettingStore] in one object of the installation's object
/// storage — for a test installation whose nodes share no volume.
///
/// **Reading.** A time read cannot wait for object storage, so [read] answers
/// the setting this store last read and, when that is older than
/// [refreshEvery] (one second), starts reading the object again in the
/// background; the next read after it finishes answers it. A set or advance
/// on another node is therefore seen here within [refreshEvery] and one
/// round trip. [refresh] reads at once and completes when it has.
///
/// **Writing.** Only asynchronously: the clock's `setAsync`, `advanceAsync`,
/// `freezeAsync`, `resumeAsync` and `resetAsync` go through [updateAsync],
/// which reads the object with its version, applies the change and writes it
/// back only if it is still that version (`putConditional`). A write that lost
/// to another node's is retried against that node's setting, so two nodes
/// advancing at once both advance. The synchronous [update] throws
/// `clock.error.asynchronous_store`.
///
/// A reset writes `{"cleared": true}` rather than deleting the object, so the
/// reset is a conditional write like every other change.
class TomObjectClockSettingStore extends TomClockSettingStore {
  /// The store keeping the setting at [key] of the object store [objects]
  /// answers — resolved at first use, so the store may be configured after
  /// the clock is built (a server's blob stores are).
  TomObjectClockSettingStore({
    required TomConditionalObjectStore Function() objects,
    required this.key,
    this.refreshEvery = const Duration(seconds: 1),
    this.maxAttempts = 20,
    TomClock? actual,
  }) : _objects = objects,
       actual = actual ?? TomClock.system;

  final TomConditionalObjectStore Function() _objects;

  /// The object's key.
  final String key;

  /// How old the setting read last may be before a [read] reads again.
  final Duration refreshEvery;

  /// How many times a write that lost to another writer is tried again.
  final int maxAttempts;

  /// The actual time, for [refreshEvery].
  final TomClock actual;

  TomClockSetting? _setting;
  DateTime? _readAt;
  Future<void>? _refreshing;
  Object? _lastFailure;

  /// The object store, resolved once.
  late final TomConditionalObjectStore objects = _objects();

  @override
  TomClockSetting? read() {
    final readAt = _readAt;
    final now = actual.now();
    if (_refreshing == null &&
        (readAt == null || now.difference(readAt).abs() >= refreshEvery)) {
      _readAt = now;
      unawaited(refresh());
    }
    return _setting;
  }

  /// Reads the object now; completes when the setting is read. A failure is
  /// logged once and leaves the setting read last in place.
  Future<void> refresh() {
    return _refreshing ??= () async {
      try {
        final versioned = await objects.getVersioned(key);
        _setting = _decode(versioned?.bytes);
        _lastFailure = null;
      } on Object catch (error) {
        if ('$error' != '$_lastFailure') {
          tomLog.warn(
            'The clock could not read its setting object $key: '
            '$error',
          );
        }
        _lastFailure = error;
      } finally {
        _readAt = actual.now();
        _refreshing = null;
      }
    }();
  }

  @override
  TomClockSetting? update(
    TomClockSetting? Function(TomClockSetting? current) change,
  ) {
    // throws-outside-family: kernel protocol — the clock's own key for a
    // store that writes only asynchronously, which the clock documents.
    throw TomClockException.asynchronousStore('object storage ($key)');
  }

  @override
  Future<TomClockSetting?> updateAsync(
    TomClockSetting? Function(TomClockSetting? current) change,
  ) async {
    for (var attempt = 1; ; attempt++) {
      final versioned = await objects.getVersioned(key);
      final next = change(_decode(versioned?.bytes));
      final bytes = utf8.encode(
        jsonEncode(next?.toJson() ?? const {'cleared': true}),
      );
      try {
        if (versioned == null) {
          await objects.putConditional(
            key,
            bytes,
            ifAbsent: true,
            mediaType: 'application/json',
          );
        } else {
          await objects.putConditional(
            key,
            bytes,
            ifMatch: versioned.etag,
            mediaType: 'application/json',
          );
        }
      } on Object catch (error) {
        if (TomConditionalObjectStore.isLostRace(error) &&
            attempt < maxAttempts) {
          continue;
        }
        rethrow;
      }
      _setting = next;
      _readAt = actual.now();
      return next;
    }
  }

  /// The setting of an object's bytes; `null` for no object or a cleared one.
  static TomClockSetting? _decode(List<int>? bytes) {
    if (bytes == null) return null;
    final json = jsonDecode(utf8.decode(bytes));
    if (json is Map && json['cleared'] == true) return null;
    return TomClockSetting.fromJson(json);
  }
}
