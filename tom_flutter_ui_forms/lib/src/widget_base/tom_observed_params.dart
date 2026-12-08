import 'dart:async';
import 'dart:collection';

import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

/// Collects the observables in the `params` of the Tom widgets constructed
/// inside [collect], so `TomObserving` can follow what its builder shows.
///
/// Every Tom widget constructor that takes `params` calls [report] with them;
/// outside a [collect] call that does nothing. Inside one, the observables
/// among the values are gathered: a [TomObservable] at the top level, or
/// inside a plain [Map] or [Iterable] (recursively). A [TomClass], `TomList`
/// or `TomMap` is gathered as a whole, without looking inside it: it notifies
/// for its members itself. A function value (`() => x`) is not followed.
///
/// Only constructors that run during the [collect] call report: a widget
/// constructed later by another widget's `build` is outside it.
class TomObservedParams {
  TomObservedParams._();

  static final Object _zoneKey = Object();

  /// Reports [params] to the collector of the current zone, if there is one.
  static void report(Map<String, Object?>? params) {
    if (params == null || params.isEmpty) return;
    final collector = Zone.current[_zoneKey];
    if (collector is _Collector) collector.add(params);
  }

  /// Runs [body] and answers its result with the observables the `params`
  /// reported meanwhile, by identity, in the order first reported.
  static (T, Set<TomObservable>) collect<T>(T Function() body) {
    final collector = _Collector();
    final result = runZoned(body, zoneValues: {_zoneKey: collector});
    return (result, collector.observables);
  }
}

class _Collector {
  final Set<TomObservable> observables = LinkedHashSet.identity();

  /// The plain maps and lists already walked: a value reachable twice (or
  /// through itself) is walked once.
  final Set<Object> _walked = HashSet.identity();

  void add(Map<String, Object?> params) => _walk(params);

  void _walk(Object? value) {
    switch (value) {
      case TomObservable():
        observables.add(value);
      case Map():
        if (_walked.add(value)) value.values.forEach(_walk);
      case Iterable() when value is! String:
        if (_walked.add(value)) value.forEach(_walk);
      default:
        break;
    }
  }
}
