/// The showcase's resource bundles (G-RES-1) and the boundary between them.
///
/// A showcase splits its user-facing text into three categories, and only the
/// first is exempt from the resource rule:
///
/// - **Teaching text is intentionally hardcoded** — group titles/summaries and
///   the code-snippet bodies ([ShowcaseCell.code]) plus the
///   direct-parameter demo widgets they render (`label:`/`text:`/`tooltip:`
///   inside a snippet). These are a documented copy-paste exemption: a reader
///   must be able to lift a snippet into their own project with nothing to wire
///   up first, so they carry their literals inline (see `main.dart`).
/// - **Interactive chrome is a resource** — text the showcase puts on screen in
///   its own right, rather than inside a snippet, is real application copy, so
///   G-RES-1 applies and it resolves through the installed
///   [TomTextResourceProvider]. What decides the category is *where a string
///   renders*, not how it reads: the app-bar title goes through the bundle,
///   while the identical sentence in `MaterialApp.title` stays hardcoded beside
///   it, because that one names the app to the OS rather than to the reader.
///   [chromeTexts] below is the authoritative list, and each entry names the
///   call site that reads it.
/// - **Validation messages are resources** — and are the category with teeth,
///   because an undeclared one does not fail: it renders as its own key. See
///   [showcaseValidationTexts].
///
/// [showcaseTexts] is the union, and is what `main` installs before the first
/// frame and what every test installs in its `setUp`, so `TomCtr.text('…')`
/// resolves to a value below rather than echoing the key back as a development
/// indicator.
///
/// Shared in shape with `core_flutter_ui_showcase` / `core_flutter_acl_sample`
/// / `core_flutter_acl_responsive`.
library;

/// Strings on the showcase's own interactive affordances. Flat dotted keys →
/// display values.
const Map<String, dynamic> chromeTexts = <String, dynamic>{
  // Home screen: the app-bar title (showcase_app.dart). `MaterialApp.title` stays
  // hardcoded — that is OS-level app identity, not on-screen copy.
  'showcase.app.title': 'Tom Flutter UI — Forms Showcase',

  // Code panel: the copy-to-clipboard affordance tooltip (common/code_block.dart).
  'showcase.codeBlock.copyTooltip': 'Copy snippet',
};

/// Validator messages for `CompanyForm` and `OrderItemForm` (G-UI-7 / G-RES-1).
///
/// **A validator carries a key, never a sentence.** `TomValidators.required()`
/// emits `error.required`, `TomValidators.minLength(2)` emits `error.minLength`
/// with `params: {'min': 2}`, and a `TomValidators.pattern(...)` emits whatever
/// `errorKey` it was given. The field resolves that key against
/// `<basePath>.<key>` first (so one field can override a shared message), then
/// the bare `<key>` — which is the level these entries sit at, since the wording
/// is the same wherever the rule is used.
///
/// **Why this map is load-bearing rather than decorative.** Resolution's last
/// step is to return *the key itself* as a development indicator. So a key no
/// bundle defines does not throw, log, or render blank — it renders as
/// `error.invalidUrl`, which reads enough like a message to survive review and
/// any test that merely asserts an error appeared. `validation_message_test.dart`
/// therefore asserts the human sentences by name and sweeps the tree for
/// anything still starting with `error.`. Adding a validator whose `errorKey` is
/// not defined here is a failing build.
///
/// `${min}` / `${max}` are interpolated from the validator's `params` at
/// resolution time, so each bound is stated once — in the form that declares it
/// — and never duplicated as prose here.
const Map<String, dynamic> showcaseValidationTexts = <String, dynamic>{
  // Built-ins. Their key names come from `TomValidators`, not from this sample.
  'error.required': 'This field is required.',
  'error.minLength': r'Use at least ${min} characters.',
  'error.maxLength': r'Use at most ${max} characters.',

  // Custom rules named by `errorKey:` / `TomValidationError(...)` in
  // forms/company_form.dart. They keep the framework's `error.` prefix so they
  // sit in the same namespace as the built-ins and resolve through the
  // identical chain.
  'error.taxIdFormat':
      'Use capital letters, digits and hyphens only — for example DE-1234.',
  'error.taxIdTaken': 'That tax ID is already registered.',
  'error.invalidUrl': 'Enter a full web address, starting with https://.',

  // Custom rules raised by the hand-written validators in
  // forms/order_item_form.dart.
  'error.invalidInteger': 'Enter a whole number.',
  'error.mustBePositive': 'Enter a quantity greater than zero.',
  'error.invalidDecimal': 'Enter an amount, for example 12.50.',
  'error.mustBeNonNegative': 'Enter zero or more.',
};

/// The installed bundle: every resource-resolved string in the showcase.
const Map<String, dynamic> showcaseTexts = <String, dynamic>{
  ...chromeTexts,
  ...showcaseValidationTexts,
};
