/// A clock a test installation can set, freeze and advance:
/// [TomControllableClock].
///
/// The clock is the same service in every build. It answers the actual time
/// unless its [TomClockSettingStore] holds a [TomClockSetting] — a point in
/// time, frozen or running on from there — and it honours the store only where
/// the installation enables test support ([TomControllableClock.enabled]).
/// Anywhere else it answers the actual time, and a setting found in its store
/// is reported to [TomControllableClock.onIgnoredSetting] instead.
///
/// Between resets the clock never moves back: once set, a setting earlier than
/// the time the clock answers is refused, and so is a negative advance. The
/// first setting after a reset may name any time.
///
/// The store decides who shares the clock. [TomMemoryClockSettingStore] keeps
/// the setting in this isolate; `TomFileClockSettingStore`
/// (`tom_core_kernel_io.dart`) keeps it in a file, so every node of a test
/// installation that reads the same file — on a shared volume — answers the
/// same time.
library;

import 'package:tom_basics/tom_basics.dart';

import '../little_things/exception_base.dart';

/// What a [TomControllableClock] has been set to.
///
/// [at] is the time the clock answered when it was set; [setAt] the actual
/// time at that moment. A [frozen] clock answers [at] until it is set again; a
/// running one answers [at] plus the actual time passed since [setAt].
class TomClockSetting {
  /// A setting: the clock answered [at] when the actual time was [setAt].
  TomClockSetting({
    required DateTime at,
    required DateTime setAt,
    required this.frozen,
  }) : at = at.toUtc(),
       setAt = setAt.toUtc();

  /// Reads a setting written by [toJson].
  ///
  /// Throws [TomClockException] (`clock.error.malformed_setting`) for anything
  /// else.
  factory TomClockSetting.fromJson(Object? json) {
    if (json is Map) {
      final at = DateTime.tryParse('${json['at']}');
      final setAt = DateTime.tryParse('${json['setAt']}');
      final frozen = json['frozen'];
      if (at != null && setAt != null && frozen is bool) {
        return TomClockSetting(at: at, setAt: setAt, frozen: frozen);
      }
    }
    throw TomClockException(
      'clock.error.malformed_setting',
      'The clock setting is not one a TomControllableClock writes: $json',
      parameters: {'setting': '$json'},
    );
  }

  /// The time the clock answered when it was set, UTC.
  final DateTime at;

  /// The actual time when it was set, UTC.
  final DateTime setAt;

  /// Whether the clock stands still at [at].
  final bool frozen;

  /// The time this setting answers when the actual time is [actual].
  DateTime timeAt(DateTime actual) =>
      frozen ? at : at.add(actual.toUtc().difference(setAt));

  /// The setting as JSON, as [TomClockSetting.fromJson] reads it.
  Map<String, Object> toJson() => {
    'at': at.toIso8601String(),
    'setAt': setAt.toIso8601String(),
    'frozen': frozen,
  };

  @override
  bool operator ==(Object other) =>
      other is TomClockSetting &&
      other.at == at &&
      other.setAt == setAt &&
      other.frozen == frozen;

  @override
  int get hashCode => Object.hash(at, setAt, frozen);

  @override
  String toString() =>
      'TomClockSetting(${frozen ? 'frozen' : 'running'} from '
      '${at.toIso8601String()}, set at ${setAt.toIso8601String()})';
}

/// Where a [TomControllableClock] keeps its setting.
///
/// Both operations are synchronous: the clock reads the store on a time read,
/// and a time read cannot wait.
abstract class TomClockSettingStore {
  /// Allows const subclasses.
  const TomClockSettingStore();

  /// The setting stored, or `null` for none (the clock answers the actual
  /// time).
  TomClockSetting? read();

  /// Replaces the stored setting by what [change] makes of it — `null`
  /// removes it — as one step: a second writer of the same store waits.
  ///
  /// Returns what was stored. A store that can only write asynchronously
  /// (object storage) throws [TomClockException] `clock.error.asynchronous_store`
  /// here; the clock's `...Async` methods write through [updateAsync].
  TomClockSetting? update(
    TomClockSetting? Function(TomClockSetting? current) change,
  );

  /// [update], for a store that writes asynchronously: replaces the setting
  /// by what [change] makes of it as one step — [change] may be called again
  /// when another writer won — and completes with what was stored. A
  /// synchronous store answers [update]'s result.
  Future<TomClockSetting?> updateAsync(
    TomClockSetting? Function(TomClockSetting? current) change,
  ) async => update(change);
}

/// A [TomClockSettingStore] in memory: the setting of this isolate's clock.
class TomMemoryClockSettingStore extends TomClockSettingStore {
  /// An empty store.
  TomMemoryClockSettingStore();

  TomClockSetting? _setting;

  @override
  TomClockSetting? read() => _setting;

  @override
  TomClockSetting? update(
    TomClockSetting? Function(TomClockSetting? current) change,
  ) => _setting = change(_setting);
}

/// A failure of a [TomControllableClock]: the key names which.
///
/// - `clock.error.not_enabled` — a set, advance or reset of a clock whose
///   installation does not enable test support;
/// - `clock.error.backwards` — a setting earlier than the time the clock
///   answers, or a negative advance;
/// - `clock.error.malformed_setting` — a stored setting that is not one the
///   clock writes;
/// - `clock.error.asynchronous_store` — a synchronous change through a store
///   that writes only asynchronously; use the clock's `...Async` methods.
class TomClockException extends TomException {
  /// A clock failure under [key].
  TomClockException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.rootException,
  });

  /// `clock.error.asynchronous_store`: a synchronous change through a store
  /// that writes only asynchronously — what such a store's
  /// [TomClockSettingStore.update] throws.
  /// [store] names where the setting is kept, for the message.
  TomClockException.asynchronousStore(String store)
    : this(
        'clock.error.asynchronous_store',
        'The clock setting is kept in $store, which is written '
            'asynchronously: use the clock\'s setAsync, advanceAsync, '
            'freezeAsync, resumeAsync and resetAsync.',
        parameters: {'store': store},
      );
}

/// A clock a test installation can set, freeze and advance; the actual time
/// everywhere else.
///
/// Install it as the framework's clock — `TomClock.current = clock`, or
/// registered under `TomClock` in the bean locator — and every framework read
/// of the current time moves with it: token issue and expiry, second-factor
/// codes, lockout and rate-limit windows, cache lifetimes, the scheduler's
/// windows, audit time stamps. Real time passing (timeouts, lock staleness,
/// spans) keeps reading `TomClock.system`.
///
/// ```dart
/// final clock = TomControllableClock(enabled: true);
/// TomClock.current = clock;
/// clock.set(DateTime.utc(2030, 1, 1), frozen: true);
/// clock.advance(const Duration(days: 1)); // 2030-01-02, still frozen
/// clock.reset(); // the actual time again
/// ```
class TomControllableClock extends TomClock {
  /// A clock over [store] (default: in memory), honouring it only when
  /// [enabled].
  ///
  /// [actual] is the clock it answers without a setting and the one a
  /// setting runs on from — `TomClock.system` unless a test supplies another.
  /// [refreshEvery] is how long a setting read from the store is used before
  /// the store is read again (on a time read; a write on this clock refreshes
  /// at once). [ignoredCheckEvery] is how often a clock that is not
  /// [enabled] looks into its store for a setting to report to
  /// [onIgnoredSetting].
  TomControllableClock({
    TomClockSettingStore? store,
    this.enabled = false,
    this.onIgnoredSetting,
    TomClock? actual,
    this.refreshEvery = const Duration(seconds: 1),
    this.ignoredCheckEvery = const Duration(minutes: 1),
  }) : store = store ?? TomMemoryClockSettingStore(),
       actual = actual ?? TomClock.system;

  /// Where the setting is kept.
  final TomClockSettingStore store;

  /// Whether the installation enables test support: only then is a setting
  /// honoured, and only then may the clock be set, advanced or reset.
  final bool enabled;

  /// Told about a setting found in the store of a clock that is not
  /// [enabled] — once per setting found, so an operations alert and an audit
  /// entry are raised for it once, not on every time read.
  final void Function(TomClockSetting setting)? onIgnoredSetting;

  /// The actual time.
  final TomClock actual;

  /// How long a setting read from the store is used before it is read again.
  final Duration refreshEvery;

  /// How often a clock that is not [enabled] looks for a setting to report.
  final Duration ignoredCheckEvery;

  TomClockSetting? _setting;
  DateTime? _readAt;
  DateTime? _floor;
  TomClockSetting? _reported;
  Object? _lastReadFailure;

  /// The setting honoured now: `null` when the clock answers the actual time.
  TomClockSetting? get setting => enabled ? _current(actual.now()) : null;

  /// Whether the clock answers a time other than the actual one.
  bool get isSet => setting != null;

  @override
  DateTime now() {
    final real = actual.now();
    if (!enabled) {
      _lookForIgnoredSetting(real);
      return real;
    }
    final setting = _current(real);
    if (setting == null) {
      _floor = null;
      return real;
    }
    var time = setting.timeAt(real);
    // Never back between resets, even when the actual time is corrected
    // backwards under a running setting.
    final floor = _floor;
    if (floor != null && time.isBefore(floor)) time = floor;
    _floor = time;
    return time;
  }

  /// Sets the clock to [at] — standing still there when [frozen], running on
  /// from there otherwise.
  ///
  /// The first setting after a reset (or of a new clock) may name any time,
  /// earlier than the actual one too; once set, the clock does not move back
  /// until the next [reset].
  ///
  /// Throws [TomClockException] `clock.error.backwards` when the clock is set
  /// and [at] is before the time it answers, and `clock.error.not_enabled`
  /// when the installation does not enable test support.
  TomClockSetting set(DateTime at, {bool frozen = false}) =>
      _change('set', _setTo(at, frozen));

  /// [set], through a store that writes asynchronously too (object storage):
  /// completes once the setting is stored. On a synchronous store it is [set].
  Future<TomClockSetting> setAsync(DateTime at, {bool frozen = false}) =>
      _changeAsync('set', _setTo(at, frozen));

  /// Moves the clock forward by [by], frozen or running as it was; an
  /// unset clock is set running from the actual time plus [by].
  ///
  /// Throws [TomClockException] `clock.error.backwards` for a negative [by].
  TomClockSetting advance(Duration by) => _change('advance', _advancedBy(by));

  /// [advance], completing once the setting is stored. On a store several
  /// nodes write, two advances at once both apply.
  Future<TomClockSetting> advanceAsync(Duration by) =>
      _changeAsync('advance', _advancedBy(by));

  /// Stops the clock at the time it answers now.
  TomClockSetting freeze() => _change('freeze', _frozen(true));

  /// [freeze], completing once the setting is stored.
  Future<TomClockSetting> freezeAsync() =>
      _changeAsync('freeze', _frozen(true));

  /// Lets a frozen clock run on from the time it answers now.
  TomClockSetting resume() => _change('resume', _frozen(false));

  /// [resume], completing once the setting is stored.
  Future<TomClockSetting> resumeAsync() =>
      _changeAsync('resume', _frozen(false));

  /// Removes the setting: the clock answers the actual time again, which may
  /// be earlier than the time it answered — the one move back there is.
  void reset() {
    _requireEnabled('reset');
    store.update((_) => null);
    _afterReset();
  }

  /// [reset], completing once the store holds no setting.
  Future<void> resetAsync() async {
    _requireEnabled('reset');
    await store.updateAsync((_) => null);
    _afterReset();
  }

  void _afterReset() {
    _setting = null;
    _readAt = actual.now();
    _floor = null;
  }

  /// The change [set] makes.
  TomClockSetting Function(TomClockSetting?, DateTime) _setTo(
    DateTime at,
    bool frozen,
  ) => (current, real) {
    // The first setting after a reset may name any time — a test starts its
    // clock at the fixture's date; from then on the clock only moves forward
    // until the next reset.
    final before = current?.timeAt(real);
    if (before != null && at.isBefore(before)) {
      throw TomClockException(
        'clock.error.backwards',
        'The clock answers ${before.toIso8601String()}; it does not move '
            'back to ${at.toUtc().toIso8601String()} before a reset.',
        parameters: {
          'now': before.toIso8601String(),
          'requested': at.toUtc().toIso8601String(),
        },
      );
    }
    return TomClockSetting(at: at, setAt: real, frozen: frozen);
  };

  /// The change [advance] makes; refuses a negative [by] at once.
  TomClockSetting Function(TomClockSetting?, DateTime) _advancedBy(
    Duration by,
  ) {
    if (by.isNegative) {
      throw TomClockException(
        'clock.error.backwards',
        'A clock advances by a positive duration, not by $by.',
        parameters: {'by': '$by'},
      );
    }
    return (current, real) {
      final from = current?.timeAt(real) ?? real;
      return TomClockSetting(
        at: from.add(by),
        setAt: real,
        frozen: current?.frozen ?? false,
      );
    };
  }

  /// The change [freeze] (`true`) or [resume] (`false`) makes.
  TomClockSetting Function(TomClockSetting?, DateTime) _frozen(bool frozen) =>
      (current, real) => TomClockSetting(
        at: current?.timeAt(real) ?? real,
        setAt: real,
        frozen: frozen,
      );

  TomClockSetting _change(
    String operation,
    TomClockSetting Function(TomClockSetting? current, DateTime real) change,
  ) {
    _requireEnabled(operation);
    final written = store.update((current) => change(current, actual.now()))!;
    _setting = written;
    _readAt = actual.now();
    return written;
  }

  Future<TomClockSetting> _changeAsync(
    String operation,
    TomClockSetting Function(TomClockSetting? current, DateTime real) change,
  ) async {
    _requireEnabled(operation);
    // Each attempt reads the actual time anew: a store that retries a write
    // it lost to another node applies the change to that node's setting, at
    // the time of the retry.
    final written = (await store.updateAsync(
      (current) => change(current, actual.now()),
    ))!;
    _setting = written;
    _readAt = actual.now();
    return written;
  }

  void _requireEnabled(String operation) {
    if (enabled) return;
    throw TomClockException(
      'clock.error.not_enabled',
      'The clock is not controllable here: this installation does not enable '
          'test support, so it cannot $operation the clock.',
      parameters: {'operation': operation},
    );
  }

  /// The setting to answer with at [real], read from the store at most once
  /// per [refreshEvery].
  TomClockSetting? _current(DateTime real) {
    final readAt = _readAt;
    if (readAt == null || real.difference(readAt).abs() >= refreshEvery) {
      _readAt = real;
      try {
        _setting = store.read();
        _lastReadFailure = null;
      } on Object catch (error) {
        // A time read never fails: the clock keeps the setting it last read
        // and says once why it could not read a new one.
        if ('$error' != '$_lastReadFailure') {
          tomLog.warn('The clock could not read its setting: $error');
        }
        _lastReadFailure = error;
      }
    }
    return _setting;
  }

  void _lookForIgnoredSetting(DateTime real) {
    final report = onIgnoredSetting;
    if (report == null) return;
    final readAt = _readAt;
    if (readAt != null && real.difference(readAt).abs() < ignoredCheckEvery) {
      return;
    }
    _readAt = real;
    TomClockSetting? found;
    try {
      found = store.read();
    } on Object catch (error) {
      tomLog.warn('The clock could not look for an ignored setting: $error');
      return;
    }
    if (found == null) {
      _reported = null;
      return;
    }
    if (found == _reported) return;
    _reported = found;
    report(found);
  }
}
