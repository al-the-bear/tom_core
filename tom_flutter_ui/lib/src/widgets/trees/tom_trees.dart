import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../../widget_base/tom_family_base.dart';
import '../../widget_base/tom_construction_helpers.dart';
import '../../widget_base/tom_style_resolvers.dart';

/// Tom custom TreeView widget.
///
/// A simple tree view that renders a hierarchy of nodes with expand/collapse.
/// Adds ID, group, authorization, and resource resolution.
///
/// Each [TomTreeNode] in [nodes] can have children, forming a recursive tree.
class TomTreeView extends TomTreeBase {
  final List<TomTreeNode> nodes;
  final EdgeInsetsGeometry? padding;
  final double? indentation;
  final bool shrinkWrap;
  final ScrollPhysics? physics;

  // Pre-resolved resource values
  late final EdgeInsetsGeometry? _resolvedPadding;
  late final double _resolvedIndentation;
  late final bool _resolvedShrinkWrap;
  late final bool? _resolvedInitiallyExpanded;
  late final ScrollPhysics? _resolvedPhysics;

  TomTreeView({
    super.key,
    super.tomId,
    super.params,
    super.tomGroup,
    super.scope,
    super.authorizer,
    super.uiStateController,
    required this.nodes,
    this.padding,
    this.indentation,
    this.shrinkWrap = false,
    this.physics,
  }) {
    _resolvedPadding = padding ?? TomCtr.edgeInsets(basePath, 'padding');
    _resolvedIndentation =
        indentation ?? TomCtr.doubleVal(basePath, 'indentation') ?? 24.0;
    _resolvedShrinkWrap = TomCtr.boolVal(basePath, 'shrinkWrap') ?? shrinkWrap;
    _resolvedInitiallyExpanded = TomCtr.boolVal(basePath, 'initiallyExpanded');
    _resolvedPhysics = physics ?? _resolveScrollPhysics('physics');
  }

  @override
  Widget buildContent(BuildContext context) {
    return ListView(
      padding: _resolvedPadding,
      shrinkWrap: _resolvedShrinkWrap,
      physics: _resolvedPhysics,
      children: [
        for (final node in nodes)
          _TomTreeNodeWidget(
            node: node,
            depth: 0,
            indentation: _resolvedIndentation,
            initiallyExpandedDefault: _resolvedInitiallyExpanded,
          ),
      ],
    );
  }

  ScrollPhysics? _resolveScrollPhysics(String suffix) {
    return TomStyleResolvers.resolveScrollPhysics(basePath, suffix);
  }
}

/// Data model for a tree node used by [TomTreeView].
class TomTreeNode {
  final Widget title;
  final Widget? leading;
  final Widget? trailing;
  final List<TomTreeNode> children;
  final bool? initiallyExpanded;
  final VoidCallback? onTap;

  TomTreeNode({
    required this.title,
    this.leading,
    this.trailing,
    this.children = const [],
    this.initiallyExpanded,
    this.onTap,
  });
}

class _TomTreeNodeWidget extends StatefulWidget {
  final TomTreeNode node;
  final int depth;
  final double indentation;
  final bool? initiallyExpandedDefault;

  const _TomTreeNodeWidget({
    required this.node,
    required this.depth,
    required this.indentation,
    this.initiallyExpandedDefault,
  });

  @override
  State<_TomTreeNodeWidget> createState() => _TomTreeNodeWidgetState();
}

class _TomTreeNodeWidgetState extends State<_TomTreeNodeWidget> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded =
        widget.node.initiallyExpanded ??
        widget.initiallyExpandedDefault ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final hasChildren = node.children.isNotEmpty;
    final indent = widget.depth * widget.indentation;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () {
            if (hasChildren) {
              setState(() => _expanded = !_expanded);
            }
            node.onTap?.call();
          },
          child: Padding(
            padding: EdgeInsetsDirectional.only(start: indent),
            child: Row(
              children: [
                if (hasChildren)
                  Icon(
                    _expanded ? Icons.expand_more : Icons.chevron_right,
                    size: 20,
                  )
                else
                  const SizedBox(width: 20),
                if (node.leading != null) ...[
                  node.leading!,
                  const SizedBox(width: 8),
                ],
                Expanded(child: node.title),
                if (node.trailing != null) node.trailing!,
              ],
            ),
          ),
        ),
        if (_expanded && hasChildren)
          for (final child in node.children)
            _TomTreeNodeWidget(
              node: child,
              depth: widget.depth + 1,
              indentation: widget.indentation,
              initiallyExpandedDefault: widget.initiallyExpandedDefault,
            ),
      ],
    );
  }
}

// =============================================================================
// Section II: Additional Tree Widgets
// =============================================================================

/// Tom wrapper for [TreeSliver].
///
/// High-performance sliver-based tree with lazy loading. Auth per tree node;
/// modern tree for large datasets.
class TomTreeSliver<T> extends TomTreeBase {
  final List<TreeSliverNode<T>> tree;
  final TreeSliverNodeBuilder treeNodeBuilder;
  final TreeSliverRowExtentBuilder treeRowExtentBuilder;
  final TreeSliverController? controller;
  final TreeSliverNodeCallback? onNodeToggle;
  final AnimationStyle? toggleAnimationStyle;
  final TreeSliverIndentationType indentation;
  final bool? addAutomaticKeepAlives;
  final bool? addRepaintBoundaries;
  final bool? addSemanticIndexes;

  // Pre-resolved resource values
  late final bool _resolvedAddAutomaticKeepAlives;
  late final bool _resolvedAddRepaintBoundaries;
  late final bool _resolvedAddSemanticIndexes;

  TomTreeSliver({
    super.key,
    super.tomId,
    super.params,
    super.tomGroup,
    super.scope,
    super.authorizer,
    super.uiStateController,
    required this.tree,
    TreeSliverNodeBuilder treeNodeBuilder = TreeSliver.defaultTreeNodeBuilder,
    this.treeRowExtentBuilder = TreeSliver.defaultTreeRowExtentBuilder,
    this.controller,
    TreeSliverNodeCallback? onNodeToggle,
    this.toggleAnimationStyle,
    this.indentation = TreeSliverIndentationType.standard,
    this.addAutomaticKeepAlives,
    this.addRepaintBoundaries,
    this.addSemanticIndexes,
  }) : treeNodeBuilder = ScopeCapture(scope: scope).wrap3(treeNodeBuilder),
       onNodeToggle = ScopeCapture(scope: scope).wrap1n(onNodeToggle) {
    _resolvedAddAutomaticKeepAlives =
        addAutomaticKeepAlives ??
        TomCtr.boolVal(basePath, 'addAutomaticKeepAlives') ??
        true;
    _resolvedAddRepaintBoundaries =
        addRepaintBoundaries ??
        TomCtr.boolVal(basePath, 'addRepaintBoundaries') ??
        true;
    _resolvedAddSemanticIndexes =
        addSemanticIndexes ??
        TomCtr.boolVal(basePath, 'addSemanticIndexes') ??
        true;
  }

  @override
  bool get buildsSliver => true;

  @override
  Widget buildContent(BuildContext context) {
    return TreeSliver<T>(
      tree: tree,
      treeNodeBuilder: treeNodeBuilder,
      treeRowExtentBuilder: treeRowExtentBuilder,
      controller: controller,
      onNodeToggle: onNodeToggle,
      toggleAnimationStyle: toggleAnimationStyle,
      indentation: indentation,
      addAutomaticKeepAlives: _resolvedAddAutomaticKeepAlives,
      addRepaintBoundaries: _resolvedAddRepaintBoundaries,
      addSemanticIndexes: _resolvedAddSemanticIndexes,
    );
  }
}
