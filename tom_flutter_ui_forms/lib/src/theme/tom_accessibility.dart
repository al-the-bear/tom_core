/// The platform accessibility settings Tom widgets honour, and a tap target
/// that a screen reader can find and a finger can hit.
///
/// - **Reduced motion.** [TomAccessibility.motion] answers [Duration.zero]
///   when the platform asks for less motion (`MediaQuery.disableAnimations`:
///   iOS *Reduce Motion*, Android *Remove animations*, the browser's
///   `prefers-reduced-motion`), so a Tom widget's animation jumps to its end.
/// - **High contrast.** [TomAccessibility.highContrast] reads the platform's
///   setting (`MediaQuery.highContrast`); `TomThemeSpec.toHighContrastThemeData`
///   is the theme for it, every text pair at WCAG AAA.
/// - **Targets.** [TomTapTarget] makes a tappable area at least
///   [TomAccessibility.minTargetSize] (44 logical pixels, Apple's minimum and
///   the WCAG 2.2 *Target Size (Enhanced)* figure) in both directions and gives
///   it a semantics node: a button, enabled or not, labelled by what it shows
///   or by [TomTapTarget.semanticLabel].
library;

import 'package:flutter/widgets.dart';

/// The accessibility settings of the platform — see the library
/// documentation.
abstract final class TomAccessibility {
  /// The smallest side of a tap target, in logical pixels.
  static const double minTargetSize = 44;

  /// Whether the platform asks for less motion.
  static bool reduceMotion(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// Whether the platform asks for high contrast.
  static bool highContrast(BuildContext context) =>
      MediaQuery.maybeHighContrastOf(context) ?? false;

  /// [duration], or [Duration.zero] when the platform asks for less motion.
  static Duration motion(BuildContext context, Duration duration) =>
      reduceMotion(context) ? Duration.zero : duration;
}

/// A tappable area of at least [TomAccessibility.minTargetSize] in both
/// directions, announced as a button — see the library documentation.
class TomTapTarget extends StatelessWidget {
  /// A target around [child] that calls [onTap] (and [onLongPress]); `null`
  /// for both announces it disabled. [semanticLabel] labels it when its
  /// content says nothing a screen reader can read (an icon).
  const TomTapTarget({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.semanticLabel,
    this.button = true,
    this.behavior = HitTestBehavior.opaque,
  });

  /// What the target shows.
  final Widget child;

  /// What a tap does; `null` for none.
  final VoidCallback? onTap;

  /// What a long press does; `null` for none.
  final VoidCallback? onLongPress;

  /// The label read out, or `null` to read the content.
  final String? semanticLabel;

  /// Whether the target is announced as a button.
  final bool button;

  /// How the target is hit-tested.
  final HitTestBehavior behavior;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      button: button,
      enabled: onTap != null || onLongPress != null,
      label: semanticLabel,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: TomAccessibility.minTargetSize,
          minHeight: TomAccessibility.minTargetSize,
        ),
        child: GestureDetector(
          behavior: behavior,
          onTap: onTap,
          onLongPress: onLongPress,
          child: child,
        ),
      ),
    ),
  );
}
