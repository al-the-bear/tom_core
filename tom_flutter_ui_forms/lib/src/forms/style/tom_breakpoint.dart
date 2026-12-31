library;

/// Named breakpoint values shared across the form system (and the rest of
/// the app, if you want). App authors can retune the breakpoint ladder once,
/// early at startup, and have every `@bp.mobile` / `@bp.tablet` /
/// `@bp.desktop` resource key and every programmatic reference follow that
/// retuning.
///
/// The thresholds are exposed as **read-only getters** and mutated only
/// through [configure] — a single, named entry point — rather than as
/// free-floating public mutable statics. This keeps the "retune at startup"
/// capability while making every change go through one obvious channel (no
/// accidental `TomBreakpoint.mobile = …` reassignment scattered across the
/// codebase).
///
/// ```dart
/// void main() {
///   TomBreakpoint.configure(mobile: 560, tablet: 960, desktop: 1280);
///   runApp(...);
/// }
/// ```
///
/// In resources, both numeric keys and named keys are accepted side-by-
/// side:
///
/// ```jsonc
/// "@bp": {
///   "mobile":  { ... },   //  → TomBreakpoint.mobile
///   "tablet":  { ... },   //  → TomBreakpoint.tablet
///   "desktop": { ... },   //  → TomBreakpoint.desktop
///   "1600":    { ... }    //  literal
/// }
/// ```
///
/// The highest `minWidth <= available width` wins; named and literal
/// entries compete in the same pool after name resolution.
///
/// ## One scale for the whole package
///
/// The ladder is also the form-factor scale of the advanced container layout:
/// `AclDeviceContext.resolveFormFactor` answers *phone* below [mobile],
/// *tablet* from [mobile] to below [tablet], and *desktop* from [tablet] on.
/// With the defaults that is 600 / 1,024, and one [configure] call moves the
/// form styling's `@bp` entries and the layout's form factors together.
class TomBreakpoint {
  static const double _defaultMobile = 600;
  static const double _defaultTablet = 1024;
  static const double _defaultDesktop = 1200;

  static double _mobile = _defaultMobile;
  static double _tablet = _defaultTablet;
  static double _desktop = _defaultDesktop;

  /// Minimum width (in logical pixels) at which the layout is considered
  /// "mobile". Default: `600` — where the layout's *tablet* form factor
  /// starts; narrower is a phone.
  static double get mobile => _mobile;

  /// Minimum width at which the layout is considered "tablet".
  /// Default: `1024` — where the layout's *desktop* form factor starts.
  static double get tablet => _tablet;

  /// Minimum width at which the layout is considered "desktop".
  /// Default: `1200`.
  static double get desktop => _desktop;

  /// Retunes the breakpoint ladder. The single supported mutation path —
  /// call once early at startup. Only the thresholds passed (non-`null`) are
  /// changed; the rest keep their current value.
  static void configure({double? mobile, double? tablet, double? desktop}) {
    if (mobile != null) _mobile = mobile;
    if (tablet != null) _tablet = tablet;
    if (desktop != null) _desktop = desktop;
  }

  /// Restores the default ladder (`600` / `1024` / `1200`). Intended for
  /// tests so breakpoint state cannot leak between cases.
  static void reset() {
    _mobile = _defaultMobile;
    _tablet = _defaultTablet;
    _desktop = _defaultDesktop;
  }

  /// Resolves a named key to its current numeric breakpoint value. Returns
  /// `null` for unrecognised names, which callers should treat as "skip
  /// this entry".
  static double? resolve(String name) {
    switch (name.toLowerCase()) {
      case 'mobile':
        return mobile;
      case 'tablet':
        return tablet;
      case 'desktop':
        return desktop;
      default:
        return null;
    }
  }

  /// The canonical list of named breakpoints, in ascending-default order.
  /// Used by the resource overlay to know which named keys to probe.
  static const List<String> names = ['mobile', 'tablet', 'desktop'];
}
