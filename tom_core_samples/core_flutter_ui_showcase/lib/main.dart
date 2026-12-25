/// Entry point for the Tom Flutter UI component showcase.
///
/// The showcase deliberately uses the *direct-parameter* form of every Tom
/// widget (`label:`, `text:`, `value:` …) so no [TomTextResourceProvider]
/// lookup is required for the **teaching snippets** — each snippet is
/// copy-paste-ready on its own. The showcase's own **interactive chrome** is
/// different: it is real application text, so G-RES-1 applies and it is resolved
/// from the [chromeTexts] bundle installed here (see `common/chrome_texts.dart`
/// for the exemption boundary and for what the bundle carries). The observing
/// group is the one teaching exception: its widgets show resource texts
/// rendered with observables, so its texts are a bundle too
/// (`common/observing_texts.dart`), installed with the chrome as
/// [showcaseTexts].
library;

import 'package:material_ui/material_ui.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'common/chrome_texts.dart';
import 'common/showcase_texts.dart';
import 'showcase_app.dart';

void main() {
  TomTextResourceProvider.setAppResourceProvider(
    TomTextResourceProvider.from(showcaseTexts),
  );
  runApp(ShowcaseApp());
}
