/// Every text bundle the showcase installs: the interactive chrome
/// ([chromeTexts]) and the observing group's texts ([observingTexts]).
///
/// `main` installs it before the first frame, and the widget tests in their
/// `setUp`.
library;

import 'chrome_texts.dart';
import 'observing_texts.dart';

/// The chrome bundle and the observing group's texts, as one bundle.
const Map<String, dynamic> showcaseTexts = <String, dynamic>{
  ...chromeTexts,
  ...observingTexts,
};
