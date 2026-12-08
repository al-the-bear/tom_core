/// The texts of the **Observing widgets** group (`groups/observing_group.dart`).
///
/// Every other group passes its texts directly (`text:`, `label:`), so a
/// snippet copies with nothing to wire up. The observing widgets cannot: what
/// they show is a resource text rendered with the observables in their
/// `params`, and following those observables is the whole point. So this group
/// brings its texts as a resource bundle of its own, beside the chrome bundle
/// ([chromeTexts]); `main` and the widget tests install both
/// (`showcase_texts.dart`).
///
/// They are teaching text, not chrome: a reader who copies a cell copies the
/// entry it names from here as well.
library;

/// The observing group's texts, by widget id. Each widget reads its `label`.
const Map<String, dynamic> observingTexts = <String, dynamic>{
  'observing': {
    // A count picks one entry per plural form; `plural:zero` also gives the
    // count 0 a wording of its own.
    'counterText': {
      'label': r'@{.clicks.${count|plural:zero}, .clicks.${count|plural}}',
      'clicks': {
        'zero': 'Not clicked yet',
        'one': 'Clicked once',
        'other': r'Clicked ${count} times',
      },
    },
    // `%{for}` walks a TomList and reads each item as its value.
    'basketText': {'label': r'Basket:%{for item in ${items}} ${item}%{endfor}'},
    // A path reads an entry of a TomMap.
    'nameText': {'label': r'Name: ${customer.name}'},
    'cityText': {'label': r'City: ${customer.city}'},
    // Shown in the reader's zone (`TomResourceContext.setTimeZone`).
    'meetingText': {
      'label': r"Stand-up at ${meeting|time:'HH:mm'} ${meeting|zoneName}",
    },
  },
};
