/// The bridge from the kernel's observables to Flutter rebuilds.
///
/// A kernel [TomObservable] notifies its observers when it changes; a Flutter
/// widget shows a change when it builds again. This unit connects the two:
///
/// - [TomObserving] — rebuilds what its builder builds whenever an observable
///   in the `params` of the Tom widgets it constructs changes, or one named in
///   `observe`, or the resource context (language, time zone). The way to make
///   a whole subtree follow its model.
/// - [TomObservingWidget] — rebuilds a builder when one observable notifies,
///   for a subtree that is not made of Tom widgets with `params`; its state,
///   [TomObservingWidgetState], holds the registration.
/// - [TomValueListenableObserver] — adapts an observable to Flutter's
///   `ValueListenable`, for `ValueListenableBuilder` and `AnimatedBuilder`.
///
/// `TomObsText` (in `widgets`) is a `TomText` that follows its own `params`.
///
/// Prose: `doc/observing.md`.
library;

// not-exported: tom_observation_set.dart — the registration logic
// TomObservingWidget and TomObserving share (follow exactly a set of
// observables, let go of the rest); an implementation detail of the two.

export 'tom_observing.dart';
export 'tom_observing_widget.dart';
export 'tom_value_listenable_observer.dart';
