import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart' show CupertinoTabBar;
import 'package:flutter/material.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

/// Builds one exported widget with a known [id] and [s]cope.
///
/// The return type is the contract, not a convenience. [TomWidgetSurface] is
/// what a Tom wrapper adds over the Flutter widget it delegates to, so a
/// wrapper that does not implement it **cannot be added to this map** — the
/// compiler refuses the entry. That is half the guard; the other half is
/// `widget_conformance_test.dart`, which refuses the *absence* of an entry.
/// [p] are the texts' parameters (`TomWidgetSurface.params`): every wrapper
/// takes them, so the registry can show that each renders its texts with
/// them.
typedef TomWidgetFactory =
    TomWidgetSurface Function(
      String id,
      TomScope? s, [
      Map<String, Object?>? p,
    ]);

/// Every widget `lib/src/widgets/` exports, and how to build one.
///
/// ## Why a written-out map and not reflection
///
/// Dart cannot construct a class by name without a mirror, and these wrappers
/// share no constructor signature: 130 take no required argument at all, and
/// the rest take between one and four — a child, a delegate, a callback, a
/// list of destinations. So the map is written out.
///
/// Written-out maps go stale, which is exactly why the test sits beside it.
/// `widget_conformance_test.dart` re-scans `lib/src/widgets/**.dart` for
/// class declarations and
/// asserts this key set is *precisely* that set. Add a wrapper and forget this
/// file and the suite names it; delete a wrapper and leave the entry behind
/// and the suite names that too. The map is hand-maintained but not
/// hand-trusted.
///
/// ## Why the arguments are the bare minimum
///
/// Each factory passes `tomId` and `scope`, plus whatever the constructor
/// marks `required` — nothing else. The conformance suite asserts the Tom
/// surface: identity, resource path, family, and the four-state authorization
/// resolution. All of that is decided at *construction*, from those two
/// arguments. Rendering is not in scope here and is covered by the
/// hand-written `testWidgets` files, which can afford to set a widget up
/// properly because there are a dozen of them rather than 291.
///
/// The required arguments are therefore inert stubs: a builder returning
/// `const SizedBox()`, an empty destination list, a zero `Duration`. These are
/// not placeholders awaiting something better. For a test that never pumps,
/// they are the correct arguments, and making them realistic would add
/// maintenance to this file without adding a single assertion to the suite.
final Map<String, TomWidgetFactory> widgetConformanceRegistry = {
  'TomAboutDialog': (id, s, [p]) =>
      TomAboutDialog(tomId: id, params: p, scope: s),
  'TomAboutListTile': (id, s, [p]) =>
      TomAboutListTile(tomId: id, params: p, scope: s),
  'TomAbsorbPointer': (id, s, [p]) =>
      TomAbsorbPointer(tomId: id, params: p, scope: s),
  'TomActionChip': (id, s, [p]) =>
      TomActionChip(tomId: id, params: p, scope: s),
  'TomAlertDialog': (id, s, [p]) =>
      TomAlertDialog(tomId: id, params: p, scope: s),
  'TomAlign': (id, s, [p]) => TomAlign(tomId: id, params: p, scope: s),
  'TomAnimatedAlign': (id, s, [p]) =>
      TomAnimatedAlign(tomId: id, params: p, scope: s),
  'TomAnimatedBuilder': (id, s, [p]) => TomAnimatedBuilder(
    tomId: id,
    params: p,
    scope: s,
    builder: (_, _) => const SizedBox(),
  ),
  'TomAnimatedContainer': (id, s, [p]) =>
      TomAnimatedContainer(tomId: id, params: p, scope: s),
  'TomAnimatedCrossFade': (id, s, [p]) => TomAnimatedCrossFade(
    tomId: id,
    params: p,
    scope: s,
    firstChild: const SizedBox(),
    secondChild: const SizedBox(),
    crossFadeState: CrossFadeState.showFirst,
  ),
  'TomAnimatedDefaultTextStyle': (id, s, [p]) => TomAnimatedDefaultTextStyle(
    tomId: id,
    params: p,
    scope: s,
    style: const TextStyle(),
    child: const SizedBox(),
  ),
  'TomAnimatedFractionallySizedBox': (id, s, [p]) =>
      TomAnimatedFractionallySizedBox(tomId: id, params: p, scope: s),
  'TomAnimatedIcon': (id, s, [p]) => TomAnimatedIcon(
    tomId: id,
    params: p,
    scope: s,
    icon: AnimatedIcons.add_event,
    progress: const AlwaysStoppedAnimation<double>(0),
  ),
  'TomAnimatedList': (id, s, [p]) => TomAnimatedList(
    tomId: id,
    params: p,
    scope: s,
    itemBuilder: (_, _, _) => const SizedBox(),
  ),
  'TomAnimatedOpacity': (id, s, [p]) =>
      TomAnimatedOpacity(tomId: id, params: p, scope: s),
  'TomAnimatedPadding': (id, s, [p]) =>
      TomAnimatedPadding(tomId: id, params: p, scope: s),
  'TomAnimatedPhysicalModel': (id, s, [p]) => TomAnimatedPhysicalModel(
    tomId: id,
    params: p,
    scope: s,
    shape: BoxShape.rectangle,
    child: const SizedBox(),
  ),
  'TomAnimatedPositioned': (id, s, [p]) => TomAnimatedPositioned(
    tomId: id,
    params: p,
    scope: s,
    duration: Duration.zero,
  ),
  'TomAnimatedPositionedDirectional': (id, s, [p]) =>
      TomAnimatedPositionedDirectional(
        tomId: id,
        params: p,
        scope: s,
        duration: Duration.zero,
      ),
  'TomAnimatedRotation': (id, s, [p]) =>
      TomAnimatedRotation(tomId: id, params: p, scope: s),
  'TomAnimatedScale': (id, s, [p]) =>
      TomAnimatedScale(tomId: id, params: p, scope: s),
  'TomAnimatedSize': (id, s, [p]) =>
      TomAnimatedSize(tomId: id, params: p, scope: s),
  'TomAnimatedSlide': (id, s, [p]) =>
      TomAnimatedSlide(tomId: id, params: p, scope: s),
  'TomAnimatedSwitcher': (id, s, [p]) =>
      TomAnimatedSwitcher(tomId: id, params: p, scope: s),
  'TomAppBar': (id, s, [p]) => TomAppBar(tomId: id, params: p, scope: s),
  'TomAspectRatio': (id, s, [p]) =>
      TomAspectRatio(tomId: id, params: p, scope: s, aspectRatio: 0),
  'TomAssetImage': (id, s, [p]) =>
      TomAssetImage(tomId: id, params: p, scope: s, name: 'x'),
  'TomAutocomplete': (id, s, [p]) => TomAutocomplete<int>(
    tomId: id,
    params: p,
    scope: s,
    optionsBuilder: _options,
  ),
  'TomBackButton': (id, s, [p]) =>
      TomBackButton(tomId: id, params: p, scope: s),
  'TomBackdropFilter': (id, s, [p]) => TomBackdropFilter(
    tomId: id,
    params: p,
    scope: s,
    filter: ImageFilter.blur(),
  ),
  'TomBadge': (id, s, [p]) => TomBadge(tomId: id, params: p, scope: s),
  'TomBanner': (id, s, [p]) => TomBanner(
    tomId: id,
    params: p,
    scope: s,
    location: BannerLocation.topStart,
  ),
  'TomBaseline': (id, s, [p]) => TomBaseline(
    tomId: id,
    params: p,
    scope: s,
    baselineType: TextBaseline.alphabetic,
  ),
  'TomBottomAppBar': (id, s, [p]) =>
      TomBottomAppBar(tomId: id, params: p, scope: s),
  'TomBottomNavigationBar': (id, s, [p]) =>
      TomBottomNavigationBar(tomId: id, params: p, scope: s, items: _navItems),
  'TomBottomSheet': (id, s, [p]) => TomBottomSheet(
    tomId: id,
    params: p,
    scope: s,
    onClosing: () {},
    builder: (_) => const SizedBox(),
  ),
  'TomBreadcrumb': (id, s, [p]) =>
      TomBreadcrumb(tomId: id, params: p, scope: s, items: const <Widget>[]),
  'TomCalendarDatePicker': (id, s, [p]) => TomCalendarDatePicker(
    tomId: id,
    params: p,
    scope: s,
    initialDate: DateTime(2026),
    firstDate: DateTime(2026),
    lastDate: DateTime(2026),
    onDateChanged: (_) {},
  ),
  'TomCard': (id, s, [p]) => TomCard(tomId: id, params: p, scope: s),
  'TomCarouselView': (id, s, [p]) => TomCarouselView(
    tomId: id,
    params: p,
    scope: s,
    children: const <Widget>[],
  ),
  'TomCenter': (id, s, [p]) => TomCenter(tomId: id, params: p, scope: s),
  'TomCheckbox': (id, s, [p]) =>
      TomCheckbox(tomId: id, params: p, scope: s, value: false),
  'TomCheckboxListTile': (id, s, [p]) =>
      TomCheckboxListTile(tomId: id, params: p, scope: s, value: false),
  'TomCheckboxMenuButton': (id, s, [p]) =>
      TomCheckboxMenuButton(tomId: id, params: p, scope: s),
  'TomCheckedPopupMenuItem': (id, s, [p]) =>
      TomCheckedPopupMenuItem<int>(tomId: id, params: p, scope: s),
  'TomChip': (id, s, [p]) => TomChip(tomId: id, params: p, scope: s),
  'TomChoiceChip': (id, s, [p]) =>
      TomChoiceChip(tomId: id, params: p, scope: s, selected: false),
  'TomCircleAvatar': (id, s, [p]) =>
      TomCircleAvatar(tomId: id, params: p, scope: s),
  'TomCircularProgressIndicator': (id, s, [p]) =>
      TomCircularProgressIndicator(tomId: id, params: p, scope: s),
  'TomClipOval': (id, s, [p]) => TomClipOval(tomId: id, params: p, scope: s),
  'TomClipPath': (id, s, [p]) => TomClipPath(tomId: id, params: p, scope: s),
  'TomClipRRect': (id, s, [p]) => TomClipRRect(tomId: id, params: p, scope: s),
  'TomClipRSuperellipse': (id, s, [p]) =>
      TomClipRSuperellipse(tomId: id, params: p, scope: s),
  'TomClipRect': (id, s, [p]) => TomClipRect(tomId: id, params: p, scope: s),
  'TomCloseButton': (id, s, [p]) =>
      TomCloseButton(tomId: id, params: p, scope: s),
  'TomColorFiltered': (id, s, [p]) => TomColorFiltered(
    tomId: id,
    params: p,
    scope: s,
    colorFilter: _colorFilter,
  ),
  'TomColoredBox': (id, s, [p]) =>
      TomColoredBox(tomId: id, params: p, scope: s),
  'TomColumn': (id, s, [p]) => TomColumn(tomId: id, params: p, scope: s),
  'TomConstrainedBox': (id, s, [p]) => TomConstrainedBox(
    tomId: id,
    params: p,
    scope: s,
    constraints: const BoxConstraints(),
  ),
  'TomConstraintsTransformBox': (id, s, [p]) => TomConstraintsTransformBox(
    tomId: id,
    params: p,
    scope: s,
    constraintsTransform: (c) => c,
  ),
  'TomContainer': (id, s, [p]) => TomContainer(tomId: id, params: p, scope: s),
  'TomCupertinoActionSheet': (id, s, [p]) =>
      TomCupertinoActionSheet(tomId: id, params: p, scope: s),
  'TomCupertinoActionSheetAction': (id, s, [p]) =>
      TomCupertinoActionSheetAction(
        tomId: id,
        params: p,
        scope: s,
        onPressed: () {},
        child: const SizedBox(),
      ),
  'TomCupertinoActivityIndicator': (id, s, [p]) =>
      TomCupertinoActivityIndicator(tomId: id, params: p, scope: s),
  'TomCupertinoAlertDialog': (id, s, [p]) =>
      TomCupertinoAlertDialog(tomId: id, params: p, scope: s),
  'TomCupertinoButton': (id, s, [p]) =>
      TomCupertinoButton(tomId: id, params: p, scope: s),
  'TomCupertinoCheckbox': (id, s, [p]) =>
      TomCupertinoCheckbox(tomId: id, params: p, scope: s, value: false),
  'TomCupertinoContextMenu': (id, s, [p]) => TomCupertinoContextMenu(
    tomId: id,
    params: p,
    scope: s,
    actions: const <Widget>[],
    child: const SizedBox(),
  ),
  'TomCupertinoContextMenuAction': (id, s, [p]) =>
      TomCupertinoContextMenuAction(
        tomId: id,
        params: p,
        scope: s,
        child: const SizedBox(),
      ),
  'TomCupertinoDatePicker': (id, s, [p]) => TomCupertinoDatePicker(
    tomId: id,
    params: p,
    scope: s,
    onDateTimeChanged: (_) {},
  ),
  'TomCupertinoDialogAction': (id, s, [p]) => TomCupertinoDialogAction(
    tomId: id,
    params: p,
    scope: s,
    child: const SizedBox(),
  ),
  'TomCupertinoExpansionTile': (id, s, [p]) => TomCupertinoExpansionTile(
    tomId: id,
    params: p,
    scope: s,
    child: const SizedBox(),
  ),
  'TomCupertinoFormRow': (id, s, [p]) => TomCupertinoFormRow(
    tomId: id,
    params: p,
    scope: s,
    child: const SizedBox(),
  ),
  'TomCupertinoFormSection': (id, s, [p]) => TomCupertinoFormSection(
    tomId: id,
    params: p,
    scope: s,
    children: const <Widget>[],
  ),
  'TomCupertinoLinearActivityIndicator': (id, s, [p]) =>
      TomCupertinoLinearActivityIndicator(tomId: id, params: p, scope: s),
  'TomCupertinoListSection': (id, s, [p]) =>
      TomCupertinoListSection(tomId: id, params: p, scope: s),
  'TomCupertinoListTile': (id, s, [p]) =>
      TomCupertinoListTile(tomId: id, params: p, scope: s),
  'TomCupertinoNavigationBar': (id, s, [p]) =>
      TomCupertinoNavigationBar(tomId: id, params: p, scope: s),
  'TomCupertinoNavigationBarBackButton': (id, s, [p]) =>
      TomCupertinoNavigationBarBackButton(tomId: id, params: p, scope: s),
  'TomCupertinoPageScaffold': (id, s, [p]) => TomCupertinoPageScaffold(
    tomId: id,
    params: p,
    scope: s,
    child: const SizedBox(),
  ),
  'TomCupertinoPicker': (id, s, [p]) => TomCupertinoPicker(
    tomId: id,
    params: p,
    scope: s,
    onSelectedItemChanged: (_) {},
    children: const <Widget>[],
  ),
  'TomCupertinoRadio': (id, s, [p]) =>
      TomCupertinoRadio<int>(tomId: id, params: p, scope: s, value: 0),
  'TomCupertinoScrollbar': (id, s, [p]) => TomCupertinoScrollbar(
    tomId: id,
    params: p,
    scope: s,
    child: const SizedBox(),
  ),
  'TomCupertinoSearchTextField': (id, s, [p]) =>
      TomCupertinoSearchTextField(tomId: id, params: p, scope: s),
  'TomCupertinoSegmentedControl': (id, s, [p]) =>
      TomCupertinoSegmentedControl<int>(
        tomId: id,
        params: p,
        scope: s,
        onValueChanged: (_) {},
        children: const <int, Widget>{},
      ),
  'TomCupertinoSlider': (id, s, [p]) =>
      TomCupertinoSlider(tomId: id, params: p, scope: s, value: 0),
  'TomCupertinoSlidingSegmentedControl': (id, s, [p]) =>
      TomCupertinoSlidingSegmentedControl<int>(
        tomId: id,
        params: p,
        scope: s,
        groupValue: 0,
        onValueChanged: (_) {},
        children: const <int, Widget>{},
      ),
  'TomCupertinoSliverNavigationBar': (id, s, [p]) =>
      TomCupertinoSliverNavigationBar(tomId: id, params: p, scope: s),
  'TomCupertinoSliverRefreshControl': (id, s, [p]) =>
      TomCupertinoSliverRefreshControl(tomId: id, params: p, scope: s),
  'TomCupertinoSwitch': (id, s, [p]) =>
      TomCupertinoSwitch(tomId: id, params: p, scope: s, value: false),
  'TomCupertinoTabBar': (id, s, [p]) =>
      TomCupertinoTabBar(tomId: id, params: p, scope: s, items: _navItems),
  'TomCupertinoTabScaffold': (id, s, [p]) => TomCupertinoTabScaffold(
    tomId: id,
    params: p,
    scope: s,
    tabBar: _tabBar(),
    tabBuilder: (_, _) => const SizedBox(),
  ),
  'TomCupertinoTabView': (id, s, [p]) =>
      TomCupertinoTabView(tomId: id, params: p, scope: s),
  'TomCupertinoTextField': (id, s, [p]) =>
      TomCupertinoTextField(tomId: id, params: p, scope: s),
  'TomCupertinoTextFormFieldRow': (id, s, [p]) =>
      TomCupertinoTextFormFieldRow(tomId: id, params: p, scope: s),
  'TomCupertinoTimerPicker': (id, s, [p]) => TomCupertinoTimerPicker(
    tomId: id,
    params: p,
    scope: s,
    onTimerDurationChanged: (_) {},
  ),
  'TomCustomMultiChildLayout': (id, s, [p]) => TomCustomMultiChildLayout(
    tomId: id,
    params: p,
    scope: s,
    delegate: _EmptyMultiChildDelegate(),
  ),
  'TomCustomPaint': (id, s, [p]) =>
      TomCustomPaint(tomId: id, params: p, scope: s),
  'TomCustomScrollView': (id, s, [p]) =>
      TomCustomScrollView(tomId: id, params: p, scope: s),
  'TomCustomSingleChildLayout': (id, s, [p]) => TomCustomSingleChildLayout(
    tomId: id,
    params: p,
    scope: s,
    delegate: _EmptySingleChildDelegate(),
  ),
  'TomDataTable': (id, s, [p]) => TomDataTable(
    tomId: id,
    params: p,
    scope: s,
    columns: _dataColumns,
    rows: const <DataRow>[],
  ),
  'TomDatePickerDialog': (id, s, [p]) => TomDatePickerDialog(
    tomId: id,
    params: p,
    scope: s,
    initialDate: DateTime(2026),
    firstDate: DateTime(2026),
    lastDate: DateTime(2026),
  ),
  'TomDateRangePickerDialog': (id, s, [p]) => TomDateRangePickerDialog(
    tomId: id,
    params: p,
    scope: s,
    firstDate: DateTime(2026),
    lastDate: DateTime(2026),
  ),
  'TomDecoratedBox': (id, s, [p]) => TomDecoratedBox(
    tomId: id,
    params: p,
    scope: s,
    decoration: const BoxDecoration(),
  ),
  'TomDecoratedSliver': (id, s, [p]) => TomDecoratedSliver(
    tomId: id,
    params: p,
    scope: s,
    sliver: const SizedBox(),
  ),
  'TomDefaultTextStyle': (id, s, [p]) => TomDefaultTextStyle(
    tomId: id,
    params: p,
    scope: s,
    style: const TextStyle(),
    child: const SizedBox(),
  ),
  'TomDialog': (id, s, [p]) => TomDialog(tomId: id, params: p, scope: s),
  'TomDismissible': (id, s, [p]) =>
      TomDismissible(tomId: id, params: p, scope: s, child: const SizedBox()),
  'TomDivider': (id, s, [p]) => TomDivider(tomId: id, params: p, scope: s),
  'TomDragTarget': (id, s, [p]) => TomDragTarget<int>(
    tomId: id,
    params: p,
    scope: s,
    builder: (_, _, _) => const SizedBox(),
  ),
  'TomDraggable': (id, s, [p]) => TomDraggable<int>(
    tomId: id,
    params: p,
    scope: s,
    feedback: const SizedBox(),
    child: const SizedBox(),
  ),
  'TomDraggableScrollableSheet': (id, s, [p]) => TomDraggableScrollableSheet(
    tomId: id,
    params: p,
    scope: s,
    builder: (_, _) => const SizedBox(),
  ),
  'TomDrawer': (id, s, [p]) => TomDrawer(tomId: id, params: p, scope: s),
  'TomDrawerHeader': (id, s, [p]) =>
      TomDrawerHeader(tomId: id, params: p, scope: s),
  'TomDropdownButton': (id, s, [p]) =>
      TomDropdownButton<int>(tomId: id, params: p, scope: s),
  'TomDropdownButtonFormField': (id, s, [p]) => TomDropdownButtonFormField<int>(
    tomId: id,
    params: p,
    scope: s,
    items: const <DropdownMenuItem<int>>[],
  ),
  'TomDropdownMenu': (id, s, [p]) => TomDropdownMenu<int>(
    tomId: id,
    params: p,
    scope: s,
    dropdownMenuEntries: _menuEntries,
  ),
  'TomDropdownMenuEntry': (id, s, [p]) =>
      TomDropdownMenuEntry<int>(tomId: id, params: p, scope: s, value: 0),
  'TomDropdownMenuFormField': (id, s, [p]) => TomDropdownMenuFormField<int>(
    tomId: id,
    params: p,
    scope: s,
    dropdownMenuEntries: _menuEntries,
  ),
  'TomDropdownMenuItem': (id, s, [p]) => TomDropdownMenuItem<int>(
    tomId: id,
    params: p,
    scope: s,
    child: const SizedBox(),
  ),
  'TomEditableText': (id, s, [p]) => TomEditableText(
    tomId: id,
    params: p,
    scope: s,
    controller: TextEditingController(),
    focusNode: FocusNode(),
    style: const TextStyle(),
    cursorColor: const Color(0xFF000000),
  ),
  'TomElevatedButton': (id, s, [p]) =>
      TomElevatedButton(tomId: id, params: p, scope: s),
  'TomExpandIcon': (id, s, [p]) =>
      TomExpandIcon(tomId: id, params: p, scope: s),
  'TomExpanded': (id, s, [p]) => TomExpanded(tomId: id, params: p, scope: s),
  'TomExpansionPanelList': (id, s, [p]) =>
      TomExpansionPanelList(tomId: id, params: p, scope: s),
  'TomExpansionTile': (id, s, [p]) =>
      TomExpansionTile(tomId: id, params: p, scope: s),
  'TomFadeInImage': (id, s, [p]) => TomFadeInImage(
    tomId: id,
    params: p,
    scope: s,
    placeholder: const AssetImage('x'),
    image: const AssetImage('x'),
  ),
  'TomFadeTransition': (id, s, [p]) => TomFadeTransition(
    tomId: id,
    params: p,
    scope: s,
    opacity: const AlwaysStoppedAnimation<double>(0),
  ),
  'TomFileImage': (id, s, [p]) =>
      TomFileImage(tomId: id, params: p, scope: s, filePath: 'x'),
  'TomFilledButton': (id, s, [p]) =>
      TomFilledButton(tomId: id, params: p, scope: s),
  'TomFilterChip': (id, s, [p]) =>
      TomFilterChip(tomId: id, params: p, scope: s, selected: false),
  'TomFittedBox': (id, s, [p]) => TomFittedBox(tomId: id, params: p, scope: s),
  'TomFlexible': (id, s, [p]) => TomFlexible(tomId: id, params: p, scope: s),
  'TomFlexibleSpaceBar': (id, s, [p]) =>
      TomFlexibleSpaceBar(tomId: id, params: p, scope: s),
  'TomFloatingActionButton': (id, s, [p]) =>
      TomFloatingActionButton(tomId: id, params: p, scope: s),
  'TomFlow': (id, s, [p]) =>
      TomFlow(tomId: id, params: p, scope: s, delegate: _EmptyFlowDelegate()),
  'TomFormClassic': (id, s, [p]) =>
      TomFormClassic(tomId: id, params: p, scope: s, child: const SizedBox()),
  'TomFractionalTranslation': (id, s, [p]) => TomFractionalTranslation(
    tomId: id,
    params: p,
    scope: s,
    translation: Offset.zero,
  ),
  'TomFractionallySizedBox': (id, s, [p]) =>
      TomFractionallySizedBox(tomId: id, params: p, scope: s),
  'TomFutureBuilder': (id, s, [p]) => TomFutureBuilder<int>(
    tomId: id,
    params: p,
    scope: s,
    builder: (_, _) => const SizedBox(),
  ),
  'TomGestureDetector': (id, s, [p]) =>
      TomGestureDetector(tomId: id, params: p, scope: s),
  'TomGridTile': (id, s, [p]) =>
      TomGridTile(tomId: id, params: p, scope: s, child: const SizedBox()),
  'TomGridTileBar': (id, s, [p]) =>
      TomGridTileBar(tomId: id, params: p, scope: s),
  'TomGridView': (id, s, [p]) => TomGridView(
    tomId: id,
    params: p,
    scope: s,
    gridDelegate: _gridDelegate,
    childrenDelegate: SliverChildListDelegate(const []),
  ),
  'TomHero': (id, s, [p]) =>
      TomHero(tomId: id, params: p, scope: s, tag: 0, child: const SizedBox()),
  'TomIcon': (id, s, [p]) => TomIcon(tomId: id, params: p, scope: s),
  'TomIconButton': (id, s, [p]) =>
      TomIconButton(tomId: id, params: p, scope: s),
  'TomIgnorePointer': (id, s, [p]) =>
      TomIgnorePointer(tomId: id, params: p, scope: s),
  'TomImage': (id, s, [p]) => TomImage(
    tomId: id,
    params: p,
    scope: s,
    imageProvider: const AssetImage('x'),
  ),
  'TomImageFiltered': (id, s, [p]) => TomImageFiltered(
    tomId: id,
    params: p,
    scope: s,
    imageFilter: ImageFilter.blur(),
  ),
  'TomImageIcon': (id, s, [p]) => TomImageIcon(tomId: id, params: p, scope: s),
  'TomIndexedStack': (id, s, [p]) =>
      TomIndexedStack(tomId: id, params: p, scope: s),
  'TomInk': (id, s, [p]) => TomInk(tomId: id, params: p, scope: s),
  'TomInkImage': (id, s, [p]) =>
      TomInkImage(tomId: id, params: p, scope: s, image: const AssetImage('x')),
  'TomInkResponse': (id, s, [p]) =>
      TomInkResponse(tomId: id, params: p, scope: s),
  'TomInkWell': (id, s, [p]) => TomInkWell(tomId: id, params: p, scope: s),
  'TomInputChip': (id, s, [p]) => TomInputChip(tomId: id, params: p, scope: s),
  'TomInputDatePickerFormField': (id, s, [p]) => TomInputDatePickerFormField(
    tomId: id,
    params: p,
    scope: s,
    initialDate: DateTime(2026),
    firstDate: DateTime(2026),
    lastDate: DateTime(2026),
  ),
  'TomInteractiveViewer': (id, s, [p]) => TomInteractiveViewer(
    tomId: id,
    params: p,
    scope: s,
    child: const SizedBox(),
  ),
  'TomIntrinsicHeight': (id, s, [p]) =>
      TomIntrinsicHeight(tomId: id, params: p, scope: s),
  'TomIntrinsicWidth': (id, s, [p]) =>
      TomIntrinsicWidth(tomId: id, params: p, scope: s),
  'TomLayoutBuilder': (id, s, [p]) => TomLayoutBuilder(
    tomId: id,
    params: p,
    scope: s,
    builder: (_, _) => const SizedBox(),
  ),
  'TomLicensePage': (id, s, [p]) =>
      TomLicensePage(tomId: id, params: p, scope: s),
  'TomLimitedBox': (id, s, [p]) =>
      TomLimitedBox(tomId: id, params: p, scope: s),
  'TomLinearProgressIndicator': (id, s, [p]) =>
      TomLinearProgressIndicator(tomId: id, params: p, scope: s),
  'TomListBody': (id, s, [p]) => TomListBody(tomId: id, params: p, scope: s),
  'TomListTile': (id, s, [p]) => TomListTile(tomId: id, params: p, scope: s),
  'TomListView': (id, s, [p]) => TomListView(tomId: id, params: p, scope: s),
  'TomListWheelScrollView': (id, s, [p]) => TomListWheelScrollView(
    tomId: id,
    params: p,
    scope: s,
    childDelegate: ListWheelChildListDelegate(children: const []),
  ),
  'TomListenableBuilder': (id, s, [p]) => TomListenableBuilder(
    tomId: id,
    params: p,
    scope: s,
    listenable: ValueNotifier<int>(0),
    builder: (_, _) => const SizedBox(),
  ),
  'TomLongPressDraggable': (id, s, [p]) => TomLongPressDraggable<int>(
    tomId: id,
    params: p,
    scope: s,
    feedback: const SizedBox(),
    child: const SizedBox(),
  ),
  'TomMaterial': (id, s, [p]) => TomMaterial(tomId: id, params: p, scope: s),
  'TomMaterialBanner': (id, s, [p]) => TomMaterialBanner(
    tomId: id,
    params: p,
    scope: s,
    content: const SizedBox(),
    actions: const <Widget>[],
  ),
  'TomMenuAcceleratorLabel': (id, s, [p]) =>
      TomMenuAcceleratorLabel(tomId: id, params: p, scope: s),
  'TomMenuAnchor': (id, s, [p]) => TomMenuAnchor(
    tomId: id,
    params: p,
    scope: s,
    menuChildren: const <Widget>[],
  ),
  'TomMenuBar': (id, s, [p]) =>
      TomMenuBar(tomId: id, params: p, scope: s, children: const <Widget>[]),
  'TomMenuItemButton': (id, s, [p]) =>
      TomMenuItemButton(tomId: id, params: p, scope: s),
  'TomModalBottomSheet': (id, s, [p]) => TomModalBottomSheet(
    tomId: id,
    params: p,
    scope: s,
    builder: (_) => const SizedBox(),
  ),
  'TomMouseRegion': (id, s, [p]) =>
      TomMouseRegion(tomId: id, params: p, scope: s),
  'TomNavigationBar': (id, s, [p]) => TomNavigationBar(
    tomId: id,
    params: p,
    scope: s,
    destinations: const <Widget>[],
  ),
  'TomNavigationDestination': (id, s, [p]) => TomNavigationDestination(
    tomId: id,
    params: p,
    scope: s,
    icon: const SizedBox(),
    label: 'x',
  ),
  'TomNavigationDrawer': (id, s, [p]) => TomNavigationDrawer(
    tomId: id,
    params: p,
    scope: s,
    children: const <Widget>[],
  ),
  'TomNavigationDrawerDestination': (id, s, [p]) =>
      TomNavigationDrawerDestination(
        tomId: id,
        params: p,
        scope: s,
        icon: const SizedBox(),
        label: const SizedBox(),
      ),
  'TomNavigationRail': (id, s, [p]) => TomNavigationRail(
    tomId: id,
    params: p,
    scope: s,
    destinations: _railDestinations,
  ),
  'TomNestedScrollView': (id, s, [p]) => TomNestedScrollView(
    tomId: id,
    params: p,
    scope: s,
    headerSliverBuilder: (_, _) => const <Widget>[],
    body: const SizedBox(),
  ),
  'TomNetworkImage': (id, s, [p]) =>
      TomNetworkImage(tomId: id, params: p, scope: s, src: 'x'),
  'TomObsText': (id, s, [p]) => TomObsText(tomId: id, params: p, scope: s),
  'TomOffstage': (id, s, [p]) => TomOffstage(tomId: id, params: p, scope: s),
  'TomOpacity': (id, s, [p]) => TomOpacity(tomId: id, params: p, scope: s),
  'TomOrientationBuilder': (id, s, [p]) => TomOrientationBuilder(
    tomId: id,
    params: p,
    scope: s,
    builder: (_, _) => const SizedBox(),
  ),
  'TomOutlinedButton': (id, s, [p]) =>
      TomOutlinedButton(tomId: id, params: p, scope: s),
  'TomOverflowBar': (id, s, [p]) =>
      TomOverflowBar(tomId: id, params: p, scope: s),
  'TomOverflowBox': (id, s, [p]) =>
      TomOverflowBox(tomId: id, params: p, scope: s),
  'TomPadding': (id, s, [p]) =>
      TomPadding(tomId: id, params: p, scope: s, padding: EdgeInsets.zero),
  'TomPageView': (id, s, [p]) =>
      TomPageView(tomId: id, params: p, scope: s, children: const <Widget>[]),
  'TomPaginatedDataTable': (id, s, [p]) => TomPaginatedDataTable(
    tomId: id,
    params: p,
    scope: s,
    columns: _dataColumns,
    source: _EmptyDataSource(),
  ),
  'TomPhysicalModel': (id, s, [p]) =>
      TomPhysicalModel(tomId: id, params: p, scope: s),
  'TomPhysicalShape': (id, s, [p]) => TomPhysicalShape(
    tomId: id,
    params: p,
    scope: s,
    clipper: _EmptyClipper(),
  ),
  'TomPinnedHeaderSliver': (id, s, [p]) => TomPinnedHeaderSliver(
    tomId: id,
    params: p,
    scope: s,
    child: const SizedBox(),
  ),
  'TomPopupMenuButton': (id, s, [p]) => TomPopupMenuButton<int>(
    tomId: id,
    params: p,
    scope: s,
    itemBuilder: (_) => const <PopupMenuEntry<int>>[],
  ),
  'TomPopupMenuDivider': (id, s, [p]) =>
      TomPopupMenuDivider(tomId: id, params: p, scope: s),
  'TomPopupMenuItem': (id, s, [p]) => TomPopupMenuItem<int>(
    tomId: id,
    params: p,
    scope: s,
    child: const SizedBox(),
  ),
  'TomPositioned': (id, s, [p]) =>
      TomPositioned(tomId: id, params: p, scope: s, child: const SizedBox()),
  'TomPositionedDirectional': (id, s, [p]) => TomPositionedDirectional(
    tomId: id,
    params: p,
    scope: s,
    child: const SizedBox(),
  ),
  'TomRadio': (id, s, [p]) =>
      TomRadio<int>(tomId: id, params: p, scope: s, value: 0),
  'TomRadioListTile': (id, s, [p]) =>
      TomRadioListTile<int>(tomId: id, params: p, scope: s, value: 0),
  'TomRadioMenuButton': (id, s, [p]) =>
      TomRadioMenuButton<int>(tomId: id, params: p, scope: s, value: 0),
  'TomRangeSlider': (id, s, [p]) => TomRangeSlider(
    tomId: id,
    params: p,
    scope: s,
    values: const RangeValues(0, 1),
  ),
  'TomRawChip': (id, s, [p]) => TomRawChip(tomId: id, params: p, scope: s),
  'TomRefreshIndicator': (id, s, [p]) => TomRefreshIndicator(
    tomId: id,
    params: p,
    scope: s,
    onRefresh: () async {},
    child: const SizedBox(),
  ),
  'TomRefreshProgressIndicator': (id, s, [p]) =>
      TomRefreshProgressIndicator(tomId: id, params: p, scope: s),
  'TomReorderableList': (id, s, [p]) => TomReorderableList(
    tomId: id,
    params: p,
    scope: s,
    childrenDelegate: SliverChildListDelegate(const []),
    onReorderItem: (_, _) {},
  ),
  'TomReorderableListView': (id, s, [p]) => TomReorderableListView(
    tomId: id,
    params: p,
    scope: s,
    onReorderItem: (_, _) {},
    children: const <Widget>[],
  ),
  'TomRichText': (id, s, [p]) => TomRichText(
    tomId: id,
    params: p,
    scope: s,
    text: const TextSpan(text: 'x'),
  ),
  'TomRotatedBox': (id, s, [p]) =>
      TomRotatedBox(tomId: id, params: p, scope: s),
  'TomRotationTransition': (id, s, [p]) => TomRotationTransition(
    tomId: id,
    params: p,
    scope: s,
    turns: const AlwaysStoppedAnimation<double>(0),
  ),
  'TomRow': (id, s, [p]) => TomRow(tomId: id, params: p, scope: s),
  'TomSafeArea': (id, s, [p]) =>
      TomSafeArea(tomId: id, params: p, scope: s, child: const SizedBox()),
  'TomScaffold': (id, s, [p]) => TomScaffold(tomId: id, params: p, scope: s),
  'TomScaleTransition': (id, s, [p]) => TomScaleTransition(
    tomId: id,
    params: p,
    scope: s,
    scale: const AlwaysStoppedAnimation<double>(0),
  ),
  'TomScrollbar': (id, s, [p]) =>
      TomScrollbar(tomId: id, params: p, scope: s, child: const SizedBox()),
  'TomSearchAnchor': (id, s, [p]) => TomSearchAnchor(
    tomId: id,
    params: p,
    scope: s,
    suggestionsBuilder: (_, _) => const <Widget>[],
  ),
  'TomSearchBar': (id, s, [p]) => TomSearchBar(tomId: id, params: p, scope: s),
  'TomSegmentedButton': (id, s, [p]) => TomSegmentedButton<int>(
    tomId: id,
    params: p,
    scope: s,
    segments: _segments,
    selected: const <int>{0},
  ),
  'TomSelectableRegion': (id, s, [p]) => TomSelectableRegion(
    tomId: id,
    params: p,
    scope: s,
    selectionControls: materialTextSelectionControls,
    child: const SizedBox(),
  ),
  'TomSelectableText': (id, s, [p]) =>
      TomSelectableText(tomId: id, params: p, scope: s),
  'TomSelectionArea': (id, s, [p]) =>
      TomSelectionArea(tomId: id, params: p, scope: s, child: const SizedBox()),
  'TomSensitiveContent': (id, s, [p]) => TomSensitiveContent(
    tomId: id,
    params: p,
    scope: s,
    child: const SizedBox(),
  ),
  'TomShaderMask': (id, s, [p]) =>
      TomShaderMask(tomId: id, params: p, scope: s, shaderCallback: _shader),
  'TomSimpleDialog': (id, s, [p]) =>
      TomSimpleDialog(tomId: id, params: p, scope: s),
  'TomSimpleDialogOption': (id, s, [p]) =>
      TomSimpleDialogOption(tomId: id, params: p, scope: s),
  'TomSingleChildScrollView': (id, s, [p]) =>
      TomSingleChildScrollView(tomId: id, params: p, scope: s),
  'TomSizedBox': (id, s, [p]) => TomSizedBox(tomId: id, params: p, scope: s),
  'TomSizedOverflowBox': (id, s, [p]) =>
      TomSizedOverflowBox(tomId: id, params: p, scope: s, size: Size.zero),
  'TomSlider': (id, s, [p]) =>
      TomSlider(tomId: id, params: p, scope: s, value: 0),
  'TomSliverAppBar': (id, s, [p]) =>
      TomSliverAppBar(tomId: id, params: p, scope: s),
  'TomSliverConstrainedCrossAxis': (id, s, [p]) =>
      TomSliverConstrainedCrossAxis(
        tomId: id,
        params: p,
        scope: s,
        sliver: const SizedBox(),
      ),
  'TomSliverCrossAxisExpanded': (id, s, [p]) => TomSliverCrossAxisExpanded(
    tomId: id,
    params: p,
    scope: s,
    sliver: const SizedBox(),
  ),
  'TomSliverCrossAxisGroup': (id, s, [p]) => TomSliverCrossAxisGroup(
    tomId: id,
    params: p,
    scope: s,
    slivers: const <Widget>[],
  ),
  'TomSliverFillRemaining': (id, s, [p]) =>
      TomSliverFillRemaining(tomId: id, params: p, scope: s),
  'TomSliverFillViewport': (id, s, [p]) => TomSliverFillViewport(
    tomId: id,
    params: p,
    scope: s,
    delegate: SliverChildListDelegate(const []),
  ),
  'TomSliverFixedExtentList': (id, s, [p]) => TomSliverFixedExtentList(
    tomId: id,
    params: p,
    scope: s,
    delegate: SliverChildListDelegate(const []),
  ),
  'TomSliverFloatingHeader': (id, s, [p]) => TomSliverFloatingHeader(
    tomId: id,
    params: p,
    scope: s,
    child: const SizedBox(),
  ),
  'TomSliverGrid': (id, s, [p]) => TomSliverGrid(
    tomId: id,
    params: p,
    scope: s,
    delegate: SliverChildListDelegate(const []),
    gridDelegate: _gridDelegate,
  ),
  'TomSliverList': (id, s, [p]) => TomSliverList(
    tomId: id,
    params: p,
    scope: s,
    delegate: SliverChildListDelegate(const []),
  ),
  'TomSliverMainAxisGroup': (id, s, [p]) => TomSliverMainAxisGroup(
    tomId: id,
    params: p,
    scope: s,
    slivers: const <Widget>[],
  ),
  'TomSliverOffstage': (id, s, [p]) => TomSliverOffstage(
    tomId: id,
    params: p,
    scope: s,
    sliver: const SizedBox(),
  ),
  'TomSliverOpacity': (id, s, [p]) => TomSliverOpacity(
    tomId: id,
    params: p,
    scope: s,
    sliver: const SizedBox(),
  ),
  'TomSliverPadding': (id, s, [p]) => TomSliverPadding(
    tomId: id,
    params: p,
    scope: s,
    sliver: const SizedBox(),
  ),
  'TomSliverPersistentHeader': (id, s, [p]) => TomSliverPersistentHeader(
    tomId: id,
    params: p,
    scope: s,
    delegate: _EmptyHeaderDelegate(),
  ),
  'TomSliverPrototypeExtentList': (id, s, [p]) => TomSliverPrototypeExtentList(
    tomId: id,
    params: p,
    scope: s,
    delegate: SliverChildListDelegate(const []),
    prototypeItem: const SizedBox(),
  ),
  'TomSliverReorderableList': (id, s, [p]) => TomSliverReorderableList(
    tomId: id,
    params: p,
    scope: s,
    itemBuilder: (_, _) => const SizedBox(),
    itemCount: 0,
    onReorderItem: (_, _) {},
  ),
  'TomSliverResizingHeader': (id, s, [p]) =>
      TomSliverResizingHeader(tomId: id, params: p, scope: s),
  'TomSliverSafeArea': (id, s, [p]) => TomSliverSafeArea(
    tomId: id,
    params: p,
    scope: s,
    sliver: const SizedBox(),
  ),
  'TomSliverToBoxAdapter': (id, s, [p]) =>
      TomSliverToBoxAdapter(tomId: id, params: p, scope: s),
  'TomSliverVariedExtentList': (id, s, [p]) => TomSliverVariedExtentList(
    tomId: id,
    params: p,
    scope: s,
    delegate: SliverChildListDelegate(const []),
    itemExtentBuilder: (_, _) => 1.0,
  ),
  'TomSliverVisibility': (id, s, [p]) => TomSliverVisibility(
    tomId: id,
    params: p,
    scope: s,
    sliver: const SizedBox(),
  ),
  'TomSnackBar': (id, s, [p]) => TomSnackBar(tomId: id, params: p, scope: s),
  'TomSnackBarAction': (id, s, [p]) =>
      TomSnackBarAction(tomId: id, params: p, scope: s, onPressed: () {}),
  'TomSpacer': (id, s, [p]) => TomSpacer(tomId: id, params: p, scope: s),
  'TomStack': (id, s, [p]) => TomStack(tomId: id, params: p, scope: s),
  'TomStatefulBuilder': (id, s, [p]) => TomStatefulBuilder(
    tomId: id,
    params: p,
    scope: s,
    builder: (_, _) => const SizedBox(),
  ),
  'TomStepper': (id, s, [p]) =>
      TomStepper(tomId: id, params: p, scope: s, steps: _steps),
  'TomStreamBuilder': (id, s, [p]) => TomStreamBuilder<int>(
    tomId: id,
    params: p,
    scope: s,
    builder: (_, _) => const SizedBox(),
  ),
  'TomSubmenuButton': (id, s, [p]) => TomSubmenuButton(
    tomId: id,
    params: p,
    scope: s,
    menuChildren: const <Widget>[],
  ),
  'TomSwitch': (id, s, [p]) =>
      TomSwitch(tomId: id, params: p, scope: s, value: false),
  'TomSwitchListTile': (id, s, [p]) =>
      TomSwitchListTile(tomId: id, params: p, scope: s, value: false),
  'TomTab': (id, s, [p]) => TomTab(tomId: id, params: p, scope: s, text: 'x'),
  'TomTabBar': (id, s, [p]) =>
      TomTabBar(tomId: id, params: p, scope: s, tabs: const <Widget>[]),
  'TomTabBarView': (id, s, [p]) =>
      TomTabBarView(tomId: id, params: p, scope: s, children: const <Widget>[]),
  'TomTabPageSelector': (id, s, [p]) =>
      TomTabPageSelector(tomId: id, params: p, scope: s),
  'TomTable': (id, s, [p]) => TomTable(tomId: id, params: p, scope: s),
  'TomTableCell': (id, s, [p]) => TomTableCell(tomId: id, params: p, scope: s),
  'TomText': (id, s, [p]) => TomText(tomId: id, params: p, scope: s),
  'TomTextButton': (id, s, [p]) =>
      TomTextButton(tomId: id, params: p, scope: s),
  'TomTextField': (id, s, [p]) => TomTextField(tomId: id, params: p, scope: s),
  'TomTextFormField': (id, s, [p]) =>
      TomTextFormField(tomId: id, params: p, scope: s),
  'TomTimePickerDialog': (id, s, [p]) => TomTimePickerDialog(
    tomId: id,
    params: p,
    scope: s,
    initialTime: const TimeOfDay(hour: 0, minute: 0),
  ),
  'TomToggleButtons': (id, s, [p]) => TomToggleButtons(
    tomId: id,
    params: p,
    scope: s,
    isSelected: const [false],
    children: const <Widget>[],
  ),
  'TomTooltip': (id, s, [p]) => TomTooltip(tomId: id, params: p, scope: s),
  'TomTransform': (id, s, [p]) => TomTransform(
    tomId: id,
    params: p,
    scope: s,
    transform: Matrix4.identity(),
  ),
  'TomTreeSliver': (id, s, [p]) => TomTreeSliver<int>(
    tomId: id,
    params: p,
    scope: s,
    tree: const <TreeSliverNode<int>>[],
  ),
  'TomTreeView': (id, s, [p]) =>
      TomTreeView(tomId: id, params: p, scope: s, nodes: const <TomTreeNode>[]),
  'TomTweenAnimationBuilder': (id, s, [p]) => TomTweenAnimationBuilder<int>(
    tomId: id,
    params: p,
    scope: s,
    tween: IntTween(begin: 0, end: 1),
    duration: Duration.zero,
    builder: (_, _, _) => const SizedBox(),
  ),
  'TomUnconstrainedBox': (id, s, [p]) =>
      TomUnconstrainedBox(tomId: id, params: p, scope: s),
  'TomUserAccountsDrawerHeader': (id, s, [p]) =>
      TomUserAccountsDrawerHeader(tomId: id, params: p, scope: s),
  'TomValueListenableBuilder': (id, s, [p]) => TomValueListenableBuilder<int>(
    tomId: id,
    params: p,
    scope: s,
    valueListenable: ValueNotifier<int>(0),
    builder: (_, _, _) => const SizedBox(),
  ),
  'TomVerticalDivider': (id, s, [p]) =>
      TomVerticalDivider(tomId: id, params: p, scope: s),
  'TomVisibility': (id, s, [p]) =>
      TomVisibility(tomId: id, params: p, scope: s, child: const SizedBox()),
  'TomWrap': (id, s, [p]) => TomWrap(tomId: id, params: p, scope: s),
  'TomYearPicker': (id, s, [p]) => TomYearPicker(
    tomId: id,
    params: p,
    scope: s,
    currentDate: DateTime(2026),
    firstDate: DateTime(2026),
    lastDate: DateTime(2026),
    selectedDate: DateTime(2026),
    onChanged: (_) {},
  ),
};

// ---------------------------------------------------------------------------
// Fixtures
//
// Arguments that do not fit on a registry line, and the few delegate types
// that have no zero-argument concrete. Each is the emptiest thing that
// satisfies its type — the suite reads no rendered output, so "empty" and
// "realistic" are indistinguishable to it, and empty is cheaper to keep true.
// ---------------------------------------------------------------------------

const _navItems = <BottomNavigationBarItem>[
  BottomNavigationBarItem(icon: SizedBox(), label: 'a'),
  BottomNavigationBarItem(icon: SizedBox(), label: 'b'),
];

const _railDestinations = <NavigationRailDestination>[
  NavigationRailDestination(icon: SizedBox(), label: SizedBox()),
  NavigationRailDestination(icon: SizedBox(), label: SizedBox()),
];

const _steps = <Step>[Step(title: SizedBox(), content: SizedBox())];

const _dataColumns = <DataColumn>[DataColumn(label: SizedBox())];

const _menuEntries = <DropdownMenuEntry<int>>[
  DropdownMenuEntry<int>(value: 0, label: 'a'),
];

const _segments = <ButtonSegment<int>>[
  ButtonSegment<int>(value: 0, label: SizedBox()),
];

const _colorFilter = ColorFilter.mode(Color(0xFF000000), BlendMode.srcOver);

const _gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
  crossAxisCount: 1,
);

Shader _shader(Rect bounds) => const LinearGradient(
  colors: [Color(0xFF000000), Color(0xFF000000)],
).createShader(bounds);

Iterable<int> _options(TextEditingValue value) => const <int>[];

CupertinoTabBar _tabBar() => CupertinoTabBar(items: _navItems);

class _EmptyDataSource extends DataTableSource {
  @override
  DataRow? getRow(int index) => null;
  @override
  bool get isRowCountApproximate => false;
  @override
  int get rowCount => 0;
  @override
  int get selectedRowCount => 0;
}

class _EmptyHeaderDelegate extends SliverPersistentHeaderDelegate {
  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) =>
      const SizedBox();
  @override
  double get maxExtent => 1;
  @override
  double get minExtent => 1;
  @override
  bool shouldRebuild(SliverPersistentHeaderDelegate oldDelegate) => false;
}

class _EmptyFlowDelegate extends FlowDelegate {
  @override
  void paintChildren(FlowPaintingContext context) {}
  @override
  bool shouldRepaint(FlowDelegate oldDelegate) => false;
}

class _EmptyMultiChildDelegate extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {}
  @override
  bool shouldRelayout(MultiChildLayoutDelegate oldDelegate) => false;
}

class _EmptySingleChildDelegate extends SingleChildLayoutDelegate {
  @override
  bool shouldRelayout(SingleChildLayoutDelegate oldDelegate) => false;
}

class _EmptyClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) => Path();
  @override
  bool shouldReclip(CustomClipper<Path> oldClipper) => false;
}
