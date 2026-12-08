import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

/// Rebuilds its subtree whenever the answers of
/// [TomAuthorization.resolveAuth] may have changed.
///
/// Tom widgets read their grades while they build — [TomAuthLayers.resolve],
/// `TomForm.authState`, `TomActionController.authState`, the list toolbars,
/// the advanced container layout — so after a sign-in, a sign-out, new roles
/// or a reloaded policy all it takes is a rebuild. The kernel announces such a
/// change with [TomAuthorization.refresh] (installing another
/// [TomAuthorization.adapter] refreshes too), and this widget turns the
/// announcement into that rebuild. Place it once, near the root:
///
/// ```dart
/// runApp(TomAuthorizationScope(child: MyApp()));
///
/// // after the session changes:
/// session.principal = signedIn;
/// TomAuthorization.refresh();
/// ```
///
/// **Every element below is rebuilt**, as a hot reload does, not only the
/// ones that depend on an inherited widget: a widget that reads a grade in
/// `build` does not register with anything, so there is nothing narrower to
/// notify. A refresh is rare (a sign-in, a role change), so the cost of one
/// full rebuild is paid seldom. A refresh that fires while the tree is being
/// built is applied after the frame.
///
/// A widget that keeps something derived from a grade outside its build
/// (a cache, a value computed in `initState`) depends on [revisionOf] and
/// recomputes when it changes.
class TomAuthorizationScope extends StatefulWidget {
  /// Rebuilds [child]'s subtree on every [TomAuthorization.refresh].
  const TomAuthorizationScope({super.key, required this.child});

  /// The subtree whose grades follow the authorization.
  final Widget child;

  /// The [TomAuthorization.revision] the nearest scope above [context] last
  /// built with, registering [context] to rebuild when it changes; without
  /// a scope, [TomAuthorization.revision] itself (and no registration).
  static int revisionOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_TomAuthorizationRevision>()
          ?.revision ??
      TomAuthorization.revision;

  @override
  State<TomAuthorizationScope> createState() => _TomAuthorizationScopeState();
}

class _TomAuthorizationScopeState extends State<TomAuthorizationScope> {
  int _revision = TomAuthorization.revision;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    TomAuthorization.addListener(_refreshed);
  }

  @override
  void dispose() {
    TomAuthorization.removeListener(_refreshed);
    super.dispose();
  }

  void _refreshed() {
    if (!mounted) return;
    // Why: refresh() may be called from a build (an adapter installed while
    // a widget builds); marking elements dirty then is an error, so the
    // rebuild waits for the end of the frame.
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      if (_scheduled) return;
      _scheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        _rebuild();
      });
      return;
    }
    _rebuild();
  }

  void _rebuild() {
    if (!mounted || _revision == TomAuthorization.revision) return;
    setState(() => _revision = TomAuthorization.revision);
    void markAll(Element element) {
      element.markNeedsBuild();
      element.visitChildren(markAll);
    }

    (context as Element).visitChildren(markAll);
  }

  @override
  Widget build(BuildContext context) =>
      _TomAuthorizationRevision(revision: _revision, child: widget.child);
}

/// Carries the revision the scope built with to [TomAuthorizationScope.revisionOf].
class _TomAuthorizationRevision extends InheritedWidget {
  const _TomAuthorizationRevision({
    required this.revision,
    required super.child,
  });

  final int revision;

  @override
  bool updateShouldNotify(_TomAuthorizationRevision oldWidget) =>
      revision != oldWidget.revision;
}
