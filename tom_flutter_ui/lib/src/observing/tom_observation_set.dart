import 'dart:collection';

import 'package:tom_core_kernel/tom_core_kernel.dart';

/// Keeps one [TomObserver] registered on exactly the observables it was last
/// told to [follow]: the registration logic `TomObservingWidget` and
/// `TomObserving` share.
///
/// Observables are held by identity, so an observable whose `==` compares
/// values (two `TomInt`s holding 3) is still followed as itself.
class TomObservationSet {
  /// A set registering [observer].
  TomObservationSet(this._observer);

  final TomObserver _observer;
  final Set<TomObservable> _followed = LinkedHashSet.identity();

  /// The observables followed now.
  Set<TomObservable> get followed => UnmodifiableSetView(_followed);

  /// Follows exactly [next]: registers on the new ones, deregisters from the
  /// ones no longer named, leaves the rest as they are.
  void follow(Iterable<TomObservable> next) {
    final wanted = LinkedHashSet<TomObservable>.identity()..addAll(next);
    for (final gone in _followed.where((o) => !wanted.contains(o)).toList()) {
      gone.removeObserver(_observer);
      _followed.remove(gone);
    }
    for (final added in wanted) {
      if (_followed.add(added)) added.addObserver(_observer);
    }
  }

  /// Deregisters from every observable followed.
  void release() => follow(const []);
}
