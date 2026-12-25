/// Observing widgets group — labels that follow a model of observables.
///
/// A Tom widget reads its texts when it is constructed, so a changed
/// observable shows only once the widget is constructed again. `TomObsText`
/// and `TomObserving` do that themselves: they follow the observables in the
/// `params` of the Tom widgets they build, and the resource context, so none of
/// the demos below calls `setState` to show a new value.
///
/// Unlike the other groups, these cells show resource texts (`tomId:`): the
/// texts are rendered with the observables, which is what is followed. They
/// are in `common/observing_texts.dart`.
library;

import 'package:material_ui/material_ui.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../common/showcase_cell.dart';
import '../common/showcase_section.dart';

/// The Observing widgets group.
final ShowcaseGroup observingGroup = ShowcaseGroup(
  id: 'observing',
  title: 'Observing widgets',
  summary:
      'TomObsText and TomObserving — texts that follow the observables in '
      'their params and the time zone of the reader, without a rebuild '
      'from above.',
  icon: Icons.visibility_outlined,
  cells: (context) => [
    ShowcaseCell(
      title: 'TomObsText — a counter',
      note:
          'The text is observing.counterText, one entry per plural form. The '
          'button only sets the TomInt; the text follows it.',
      code:
          "TomObsText(\n"
          "  tomId: 'observing.counterText',\n"
          "  params: {'count': counter},\n"
          ")\n"
          "TomFilledButton(\n"
          "  label: 'Add one',\n"
          "  onPressed: () => counter.set(counter.get() + 1),\n"
          ")",
      child: _CounterDemo(),
    ),
    ShowcaseCell(
      title: 'TomObsText — a list',
      note:
          'A TomList is followed as a whole: adding an item notifies it, and '
          'the repetition in observing.basketText walks the new list.',
      code:
          "TomObsText(\n"
          "  tomId: 'observing.basketText',\n"
          "  params: {'items': basket},\n"
          ")\n"
          "TomFilledButton(\n"
          "  label: 'Add tea',\n"
          "  onPressed: () => basket.add(TomString('Tea')),\n"
          ")",
      child: _BasketDemo(),
    ),
    ShowcaseCell(
      title: 'TomObserving — one model, several widgets',
      note:
          'TomObserving follows the observables in the params of every Tom '
          'widget its builder constructs. customer is a TomMap, followed as a '
          'whole, so changing one entry re-renders both texts.',
      code:
          "TomObserving(\n"
          "  builder: (context) => TomColumn(\n"
          "    mainAxisSize: MainAxisSize.min,\n"
          "    crossAxisAlignment: CrossAxisAlignment.start,\n"
          "    children: [\n"
          "      TomText(tomId: 'observing.nameText', params: {'customer': customer}),\n"
          "      TomText(tomId: 'observing.cityText', params: {'customer': customer}),\n"
          "    ],\n"
          "  ),\n"
          ")\n"
          "TomFilledButton(\n"
          "  label: 'Move to Paris',\n"
          "  onPressed: () => customer['city']!.set('Paris'),\n"
          ")",
      child: _CustomerDemo(),
    ),
    ShowcaseCell(
      title: 'TomObsText — the time zone of the reader',
      note:
          'setTimeZone changes the time zone of the whole application '
          'and bumps the resource revision, which every observing widget '
          'follows: the time is shown again in the new zone at once. Leaving '
          'the screen sets the zone back to UTC.',
      code:
          "TomObsText(\n"
          "  tomId: 'observing.meetingText',\n"
          "  params: {'meeting': meeting},\n"
          ")\n"
          "TomSwitch(\n"
          "  value: _tokyo,\n"
          "  onChanged: (v) {\n"
          "    setState(() => _tokyo = v);\n"
          "    TomResourceContext.setTimeZone(v ? 'Asia/Tokyo' : null);\n"
          "  },\n"
          ")",
      child: _TimeZoneDemo(),
    ),
  ],
);

// Why: every demo below extends [TomStatefulWidget]/[TomState] (not raw) so
// the demo payload conforms to G-UI-2. The State only owns the observables:
// it builds once, and the observing widgets re-render what changes.

class _CounterDemo extends TomStatefulWidget {
  _CounterDemo();

  @override
  TomState<_CounterDemo> createState() => _CounterDemoState();
}

class _CounterDemoState extends TomState<_CounterDemo> {
  final counter = TomInt(0);

  @override
  Widget buildContent(BuildContext context) {
    return TomWrap(
      spacing: 16,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TomObsText(tomId: 'observing.counterText', params: {'count': counter}),
        TomFilledButton(
          label: 'Add one',
          onPressed: () => counter.set(counter.get() + 1),
        ),
      ],
    );
  }
}

class _BasketDemo extends TomStatefulWidget {
  _BasketDemo();

  @override
  TomState<_BasketDemo> createState() => _BasketDemoState();
}

class _BasketDemoState extends TomState<_BasketDemo> {
  final basket = TomList<TomString>()..add(TomString('Bread'));

  @override
  Widget buildContent(BuildContext context) {
    return TomWrap(
      spacing: 16,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TomObsText(tomId: 'observing.basketText', params: {'items': basket}),
        TomFilledButton(
          label: 'Add tea',
          onPressed: () => basket.add(TomString('Tea')),
        ),
      ],
    );
  }
}

class _CustomerDemo extends TomStatefulWidget {
  _CustomerDemo();

  @override
  TomState<_CustomerDemo> createState() => _CustomerDemoState();
}

class _CustomerDemoState extends TomState<_CustomerDemo> {
  // Why: a TomMap, not a TomClass — a TomClass needs generated reflection,
  // and this sample has no generation step. A text reads a TomMap's entries
  // by path (`${customer.city}`) all the same.
  final customer = TomMap<String, TomString>.ofMap({
    'name': TomString('Ada Lovelace'),
    'city': TomString('London'),
  });

  @override
  Widget buildContent(BuildContext context) {
    return TomWrap(
      spacing: 16,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TomObserving(
          builder: (context) => TomColumn(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TomText(
                tomId: 'observing.nameText',
                params: {'customer': customer},
              ),
              TomText(
                tomId: 'observing.cityText',
                params: {'customer': customer},
              ),
            ],
          ),
        ),
        TomFilledButton(
          label: 'Move to Paris',
          onPressed: () => customer['city']!.set('Paris'),
        ),
      ],
    );
  }
}

class _TimeZoneDemo extends TomStatefulWidget {
  _TimeZoneDemo();

  @override
  TomState<_TimeZoneDemo> createState() => _TimeZoneDemoState();
}

class _TimeZoneDemoState extends TomState<_TimeZoneDemo> {
  final meeting = DateTime.utc(2026, 7, 1, 9, 30);

  // Why: the switch owns its own state in [_ZoneSwitch], so its setState
  // rebuilds the switch alone; the text beside it is not built again, and
  // shows the new zone only because TomObsText follows the resource revision.
  @override
  Widget buildContent(BuildContext context) {
    return TomWrap(
      spacing: 16,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TomObsText(
          tomId: 'observing.meetingText',
          params: {'meeting': meeting},
        ),
        _ZoneSwitch(),
      ],
    );
  }
}

class _ZoneSwitch extends TomStatefulWidget {
  _ZoneSwitch();

  @override
  TomState<_ZoneSwitch> createState() => _ZoneSwitchState();
}

class _ZoneSwitchState extends TomState<_ZoneSwitch> {
  bool _tokyo = false;

  @override
  void dispose() {
    // The zone is the application's: leaving the screen undoes the demo's.
    if (_tokyo) TomResourceContext.setTimeZone(null);
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    return TomSwitch(
      value: _tokyo,
      onChanged: (v) {
        setState(() => _tokyo = v);
        TomResourceContext.setTimeZone(v ? 'Asia/Tokyo' : null);
      },
    );
  }
}
