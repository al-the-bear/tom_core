// `tomComponentTextKeys` against the components themselves: the elements
// that read texts under a resource path of their own but are no widget
// wrapper (`TomEmptyState`, `TomAction`).
//
// Each is built with a resource provider that records every key asked for,
// and read the way an application reads it (`TomEmptyState` at construction,
// an action's label, tooltip and icon through its getters). A key asked with
// `exists` or `getText` shows the dotted key when its resource is missing, so
// it is required; one asked only with `getTextOrNull` is optional.
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../support/recording_text_resource_provider.dart';

/// The text keys [read] asks for under the path [path], with their presence.
Map<String, TomTextKeyPresence> _recorded(
  String Function() path,
  void Function() read,
) {
  final provider = RecordingTextResourceProvider();
  TomTextResourceProvider.setAppResourceProvider(provider);
  addTearDown(TomTextResourceProvider.clearAppResourceProvider);
  read();
  return {
    for (final entry in provider.textKeysUnder(path()).entries)
      entry.key: entry.value
          ? TomTextKeyPresence.required
          : TomTextKeyPresence.optional,
  };
}

Map<String, TomTextKeyPresence> _listed(String component) => {
  for (final key in tomComponentTextKeys[component]!) key.suffix: key.presence,
};

void main() {
  test('ctk-01: the catalogue lists the components that read keys of their '
      'own', () {
    expect(tomComponentTextKeys.keys.toSet(), {'TomEmptyState', 'TomAction'});
  });

  test('ctk-02: TomEmptyState reads at construction exactly the keys the '
      'catalogue gives it', () {
    final recorded = _recorded(
      () => 'emptyEmptyState',
      () => TomEmptyState(tomId: 'emptyEmptyState'),
    );
    expect(recorded, _listed('TomEmptyState'));
  });

  test('ctk-03: TomAction reads through its label, tooltip and icon exactly '
      'the keys the catalogue gives it', () {
    late TomCompositeAction action;
    final recorded = _recorded(() => action.canonicalPath, () {
      action = TomCompositeAction(
        actionId: 'saveAction',
        controller: TomActionController(controllerId: 'editor'),
        steps: const [],
      );
      action
        ..label
        ..tooltip
        ..iconName;
    });
    expect(recorded, _listed('TomAction'));
    final icon = tomComponentTextKeys['TomAction']!.singleWhere(
      (k) => k.suffix == 'icon',
    );
    expect(
      icon.kind,
      TomTextKeyKind.setting,
      reason: 'an icon name is read through the resources and never shown',
    );
  });
}
