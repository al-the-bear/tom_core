import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../widget_base/tom_observed_params.dart';
import 'tom_observation_set.dart';

/// Rebuilds what [builder] builds whenever an observable shown there changes.
///
/// A Tom widget reads its texts when it is constructed, with the `params` it
/// is given, so it shows a changed observable only when it is constructed
/// again. `TomObserving` does that: it runs [builder] and follows
///
/// - every [TomObservable] in the `params` of the Tom widgets [builder]
///   constructs — at the top level and inside plain maps and lists; a
///   `TomClass`, `TomList` or `TomMap` as a whole, since it notifies for its
///   members (see [TomObservedParams]);
/// - every entry of [observe], for what the texts read otherwise (a function
///   value `() => x` in `params` is not followed);
/// - [TomTextResourceProvider.appResourcesRevision], which every change of the
///   resource context (`TomResourceContext.setLocale`, `setTimeZone`,
///   `setApplication`, `setHierarchy`) and every bundle reload bumps, so a
///   language or time-zone switch shows at once.
///
/// ```dart
/// TomObserving(
///   builder: (context) => Column(children: [
///     TomText(tomId: 'orderTitleText', params: {'order': order}),
///     TomElevatedButton(tomId: 'payButton', params: {'total': order.total}),
///   ]),
/// )
/// ```
///
/// [builder] runs in the scope current when the `TomObserving` was
/// constructed, so the widgets it constructs resolve their ids as if they had
/// been constructed in its place. Only the widgets constructed during the
/// [builder] call are looked at, not those their own `build` constructs later.
///
/// After every build the followed set is compared with the previous one, so
/// an observable the builder no longer shows is let go; all are let go when
/// the widget leaves the tree. A notification that arrives while the tree is
/// being built is applied after the frame.
class TomObserving extends StatefulWidget {
  /// Rebuilds [builder]'s result whenever an observable it shows changes.
  TomObserving({super.key, required this.builder, this.observe = const []})
    : constructionScope = TomScope.current;

  /// Builds the widgets whose `params` are followed.
  final Widget Function(BuildContext context) builder;

  /// Further observables to follow, beside those in the `params`.
  final List<TomObservable> observe;

  /// The scope current when this widget was constructed; [builder] runs in
  /// it.
  final TomScope constructionScope;

  @override
  State<TomObserving> createState() => _TomObservingState();
}

class _TomObservingState extends State<TomObserving> implements TomObserver {
  late final TomObservationSet _observations = TomObservationSet(this);
  bool _scheduled = false;

  @override
  Widget build(BuildContext context) {
    final (child, shown) = widget.constructionScope.runInScope(
      () => TomObservedParams.collect(() => widget.builder(context)),
    );
    _observations.follow([
      ...shown,
      ...widget.observe,
      TomTextResourceProvider.appResourcesRevision,
    ]);
    return child;
  }

  @override
  void dispose() {
    _observations.release();
    super.dispose();
  }

  @override
  void onNotify(TomObservable observable) {
    if (!mounted) return;
    // Why: unlike TomObservingWidget, which lets a notification during a
    // build throw, this one follows the resource revision, which a widget may
    // bump while it builds (a locale or zone set on first build); the rebuild
    // then waits for the end of the frame.
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      if (_scheduled) return;
      _scheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        if (mounted) setState(() {});
      });
      return;
    }
    setState(() {});
  }
}
