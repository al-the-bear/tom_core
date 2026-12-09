/// The kinds of screen element of the internationalisation guideline (section 3
/// of the workspace guideline `_agent_guidelines/i18n.md`): a name's type
/// suffix says which keys its entry in a resource file may have and which it
/// must have.
///
/// A kind names the components that draw such an element (the table's
/// Component column). Which keys those read is not written here: it is
/// tom_flutter_ui's text-key catalogue ([TextKeyCatalogue]), and
/// [TextElementKinds.resolvedWith] takes the keys from there. A kind lists by
/// hand only what no component reads (a field's `error.<name>`, a captioned
/// button's `tooltip`) and, for a kind no component draws (a view, a
/// message), all of its keys.
library;

import 'text_key_catalogue.dart';

/// One kind of screen element: the suffixes that name it, the keys its
/// entry may have and the keys it must have.
class TextElementKind {
  const TextElementKind({
    required this.suffixes,
    this.components = const [],
    this.allowed = const [],
    this.required = const [],
    this.settings = const [],
    this.description = '',
    this.interactive = false,
    this.alsoReadWithoutComponent = false,
  });

  /// The type suffixes of an element of this kind (`Button`), each written
  /// after a lowerCamelCase word: `saveButton`.
  final List<String> suffixes;

  /// The tom_flutter_ui classes that draw an element of this kind, as the
  /// catalogue names them (`TomTextField`); empty for a kind no component
  /// draws (read with `TomCtr`).
  final List<String> components;

  /// The keys the entry may have. `error.*` allows every key under `error`.
  ///
  /// In [TextElementKinds.standard], only the keys no [components] read;
  /// [resolvedWith] adds every key they read.
  final List<String> allowed;

  /// The keys it must have, as alternatives: the entry is complete when it
  /// holds every key of one of the lists (`[['text'], ['one', 'other']]`).
  /// Empty: nothing is required.
  ///
  /// In [TextElementKinds.standard], the guideline's own; [resolvedWith] adds
  /// to each alternative the keys every one of the [components] requires.
  final List<List<String>> required;

  /// The allowed keys that are settings: read through the text resources,
  /// never shown, so not translated (filled in by [resolvedWith]).
  final List<String> settings;

  /// What the kind is, for messages.
  final String description;

  /// Whether an element of this kind can be protected: a user acts on it,
  /// or it is an area holding such elements (workspace guideline
  /// `ui_authorization.md` section 2). Such an element must be declared in
  /// the package's authorization file; the others (texts, tooltips,
  /// badges, messages) follow the element they belong to.
  final bool interactive;

  /// Whether an element of this kind is also read with `TomCtr` (or outside
  /// widgets) rather than drawn by one of the [components]: a message is
  /// mostly a sentence a component passes on, sometimes a snack bar. Then a
  /// key every component requires is not required of every element, and the
  /// table's own alternatives say what is.
  final bool alsoReadWithoutComponent;

  /// This kind with the keys its [components] read in [catalogue]: allowed
  /// are its own [allowed] and every key a component reads (for each of its
  /// [suffixes], so a `SearchField` reads a text field's search variant);
  /// required, the guideline's alternatives each with the keys every
  /// component requires. A component the catalogue does not know adds
  /// nothing.
  TextElementKind resolvedWith(TextKeyCatalogue catalogue) {
    final read = <String, CatalogueKey>{};
    Set<String>? requiredByAll;
    for (final component in components) {
      for (final suffix in suffixes) {
        final keys = catalogue.keysOf(component, elementName: 'x$suffix');
        if (keys == null) continue;
        for (final key in keys) {
          read.putIfAbsent(key.suffix, () => key);
        }
        final mandatory = {
          for (final key in keys)
            if (key.isRequired) key.suffix,
        };
        requiredByAll = requiredByAll == null
            ? mandatory
            : requiredByAll.intersection(mandatory);
      }
    }
    final always = alsoReadWithoutComponent
        ? <String>[]
        : ((requiredByAll ?? const <String>{}).toList()..sort());
    return TextElementKind(
      suffixes: suffixes,
      components: components,
      allowed: [
        ...allowed,
        for (final key in (read.keys.toList()..sort()))
          if (!allowed.contains(key)) key,
      ],
      required: required.isEmpty
          ? [if (always.isNotEmpty) always]
          : [
              for (final alternative in required)
                [
                  ...alternative,
                  for (final key in always)
                    if (!alternative.contains(key)) key,
                ],
            ],
      settings: [
        for (final key in read.values)
          if (key.isSetting) key.suffix,
      ],
      description: description,
      interactive: interactive,
      alsoReadWithoutComponent: alsoReadWithoutComponent,
    );
  }

  /// Whether [key] is one of the [settings].
  bool isSetting(String key) => settings.contains(key);

  /// Whether [key] (dotted for a key in a group: `error.empty`) is allowed.
  bool allows(String key) {
    for (final pattern in allowed) {
      if (pattern == key) return true;
      if (pattern.endsWith('.*') &&
          key.startsWith(pattern.substring(0, pattern.length - 1))) {
        return true;
      }
    }
    return false;
  }

  /// The required keys [keys] lacks, for the alternative closest to complete
  /// (fewest missing, then most present); empty when one is complete.
  List<String> missingRequired(Set<String> keys) {
    if (required.isEmpty) return const [];
    List<String>? best;
    var bestPresent = -1;
    for (final alternative in required) {
      final missing = [
        for (final key in alternative)
          if (!keys.contains(key)) key,
      ];
      if (missing.isEmpty) return const [];
      final present = alternative.length - missing.length;
      // The alternative closest to complete: fewest keys missing, then the
      // one the entry has begun (most keys present).
      if (best == null ||
          missing.length < best.length ||
          (missing.length == best.length && present > bestPresent)) {
        best = missing;
        bestPresent = present;
      }
    }
    return best!;
  }

  /// The required keys as text: `label`, or `text | one + other`.
  String get requiredText => required.isEmpty
      ? 'none'
      : required.map((keys) => keys.join(' + ')).join(' | ');
}

/// The kinds of screen element a coverage check knows, found by suffix.
class TextElementKinds {
  const TextElementKinds(this.kinds);

  /// The kinds.
  final List<TextElementKind> kinds;

  /// These kinds with the keys their components read in [catalogue]
  /// ([TextElementKind.resolvedWith]): the kinds a check uses.
  TextElementKinds resolvedWith(TextKeyCatalogue catalogue) => TextElementKinds(
    [for (final kind in kinds) kind.resolvedWith(catalogue)],
  );

  /// The table of the guideline's section 3: per suffix the components
  /// that draw the element, the keys no component reads and the guideline's
  /// required keys. Resolve it against the catalogue ([resolvedWith]) for
  /// the keys the components read.
  static const standard = TextElementKinds([
    TextElementKind(
      suffixes: ['Text'],
      // A TomDataColumn reads a column heading's tooltip; its caption is a
      // TomText child named by the element's id (`nameColumnText`).
      components: [
        'TomText',
        'TomSelectableText',
        'TomObsText',
        'TomDataColumn',
      ],
      required: [
        ['label'],
      ],
      description: 'a text on its own',
    ),
    TextElementKind(
      suffixes: ['IconButton'],
      components: ['TomIconButton'],
      // The wrapper shows no tooltip when it is missing; the guideline
      // requires it, the only text of the element.
      required: [
        ['tooltip'],
      ],
      description: 'a button showing only an icon',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Button'],
      components: [
        'TomElevatedButton',
        'TomFilledButton',
        'TomOutlinedButton',
        'TomTextButton',
        'TomCupertinoButton',
        'TomSnackBarAction',
      ],
      // `tooltip`: no button wrapper reads it; code that shows one reads it
      // and passes it to a TomTooltip.
      allowed: ['tooltip'],
      required: [
        ['label'],
      ],
      description: 'a button with a caption',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Fab'],
      components: ['TomFloatingActionButton'],
      required: [
        ['tooltip'],
      ],
      description: 'a floating action button',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['MenuItem'],
      components: [
        'TomMenuItemButton',
        'TomSubmenuButton',
        'TomCheckboxMenuButton',
        'TomRadioMenuButton',
        'TomPopupMenuItem',
        'TomMenuAcceleratorLabel',
      ],
      required: [
        ['label'],
      ],
      description: 'an entry of a menu',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['SearchField'],
      components: [
        'TomSearchBar',
        'TomSearchAnchor',
        'TomCupertinoSearchTextField',
        'TomTextField',
        'TomTextFormField',
      ],
      required: [
        ['hint'],
      ],
      description: 'a search box',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Field'],
      components: [
        'TomTextField',
        'TomTextFormField',
        'TomCupertinoTextField',
        'TomCupertinoTextFormFieldRow',
        'TomInputDatePickerFormField',
      ],
      // `error.<name>`: the wrappers read no validation message; the
      // component passes it.
      allowed: ['error.*'],
      // `hint` alone: a TomCupertinoTextField and a
      // TomCupertinoTextFormFieldRow read no label.
      required: [
        ['label'],
        ['hint'],
      ],
      description: 'a text input',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Select'],
      components: [
        'TomDropdownMenu',
        'TomDropdownButtonFormField',
        'TomDropdownButton',
        'TomPopupMenuButton',
        'TomDropdownMenuFormField',
      ],
      allowed: ['error.*'],
      // `tooltip` alone: a TomPopupMenuButton; `hint` alone: a
      // TomDropdownButton, which reads no label.
      required: [
        ['label'],
        ['tooltip'],
        ['hint'],
      ],
      description: 'a choice from a list',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Option'],
      // A TomDropdownMenuItem or a segment takes its caption as a TomText
      // child named by the element's id: the entry's `label`, which a
      // TomDropdownMenuEntry reads itself.
      components: ['TomDropdownMenuEntry', 'TomDropdownMenuItem'],
      required: [
        ['label'],
      ],
      description: 'one fixed choice',
    ),
    TextElementKind(
      suffixes: ['Switch', 'Checkbox', 'Radio'],
      components: [
        'TomSwitchListTile',
        'TomCheckboxListTile',
        'TomRadioListTile',
        'TomCupertinoCheckbox',
      ],
      // `semanticLabel` alone: a TomCupertinoCheckbox has no caption, only
      // the label assistive technology reads.
      required: [
        ['label'],
        ['semanticLabel'],
      ],
      description: 'a toggle with its caption',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Slider'],
      components: ['TomSlider'],
      description: 'a slider',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['PickerDialog'],
      components: [
        'TomDatePickerDialog',
        'TomTimePickerDialog',
        'TomDateRangePickerDialog',
      ],
      description:
          'a date or time picker (Flutter words every key that is absent)',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Dialog'],
      components: [
        'TomAlertDialog',
        'TomSimpleDialog',
        'TomCupertinoAlertDialog',
        'TomCupertinoActionSheet',
      ],
      required: [
        ['title'],
      ],
      description: 'a dialog',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Tooltip'],
      components: ['TomTooltip'],
      required: [
        ['tooltip'],
      ],
      description: 'a tooltip around something that is not a button',
    ),
    TextElementKind(
      suffixes: ['Tile'],
      components: [
        'TomListTile',
        'TomExpansionTile',
        'TomCupertinoListTile',
        'TomCupertinoExpansionTile',
      ],
      required: [
        ['label'],
      ],
      description: 'a row with a title',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Chip'],
      components: [
        'TomChip',
        'TomFilterChip',
        'TomChoiceChip',
        'TomActionChip',
        'TomInputChip',
        'TomRawChip',
      ],
      required: [
        ['label'],
      ],
      description: 'a chip',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Tab'],
      components: ['TomTab'],
      required: [
        ['text'],
      ],
      description: 'a fixed tab',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Bar'],
      // A Cupertino navigation bar takes its title as a TomText child named
      // by the bar's id; it and its back button read `previousPageTitle`,
      // the back button's only text.
      components: [
        'TomAppBar',
        'TomSliverAppBar',
        'TomCupertinoNavigationBar',
        'TomCupertinoSliverNavigationBar',
        'TomCupertinoNavigationBarBackButton',
      ],
      required: [
        ['label'],
        ['previousPageTitle'],
      ],
      description: 'an app bar or tool bar with a title',
    ),
    TextElementKind(
      suffixes: ['Badge'],
      components: ['TomBadge'],
      required: [
        ['label'],
      ],
      description: 'a badge',
    ),
    TextElementKind(
      suffixes: ['Banner'],
      components: ['TomBanner'],
      required: [
        ['message'],
      ],
      description: 'a banner',
    ),
    TextElementKind(
      suffixes: ['Progress'],
      components: [
        'TomLinearProgressIndicator',
        'TomCircularProgressIndicator',
        'TomRefreshIndicator',
        'TomRefreshProgressIndicator',
      ],
      // `semanticsLabel` alone: a TomRefreshProgressIndicator reads no
      // `label`; the other three fall back from it to `label`.
      required: [
        ['label'],
        ['semanticsLabel'],
      ],
      description: 'a progress indicator',
    ),
    TextElementKind(
      suffixes: ['Icon', 'Image'],
      // Each reads Flutter's own name for the label assistive technology
      // reads: `semanticLabel`, a TomFadeInImage `imageSemanticLabel`.
      components: [
        'TomIcon',
        'TomImage',
        'TomAssetImage',
        'TomFileImage',
        'TomNetworkImage',
        'TomImageIcon',
        'TomAnimatedIcon',
        'TomFadeInImage',
      ],
      required: [
        ['semanticLabel'],
        ['imageSemanticLabel'],
      ],
      description: 'an icon or image that means something',
    ),
    TextElementKind(
      suffixes: ['Drawer'],
      components: ['TomDrawer'],
      required: [
        ['label'],
      ],
      description: 'a drawer (its entries are elements of their own)',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['About'],
      components: ['TomAboutDialog', 'TomAboutListTile', 'TomLicensePage'],
      required: [
        ['applicationName'],
      ],
      description: "an application's about dialog, tile or licence page",
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['EmptyState'],
      components: ['TomEmptyState'],
      required: [
        ['title'],
      ],
      description: 'what a view shows when it has nothing',
    ),
    TextElementKind(
      suffixes: ['Action'],
      components: ['TomAction'],
      // `description`: no TomAction reads it; an application kit's action
      // type does (a command palette's line under the label).
      allowed: ['description'],
      required: [
        ['label'],
      ],
      description: 'an action or command',
      interactive: true,
    ),
    // The kinds below are read with TomCtr: their keys are the guideline's
    // (a message drawn by a TomSnackBar adds its `content.*`).
    TextElementKind(
      suffixes: ['View', 'Panel', 'Section', 'Page'],
      allowed: ['title', 'description', 'empty'],
      required: [
        ['title'],
      ],
      description: 'a titled area',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Editor'],
      allowed: ['title', 'description'],
      required: [
        ['title'],
      ],
      description: 'an editor the application kit offers',
      interactive: true,
    ),
    TextElementKind(
      suffixes: ['Message'],
      components: ['TomSnackBar'],
      // `two` and `few`: plural forms a language other than English adds
      // (section 6).
      allowed: ['text', 'title', 'zero', 'one', 'two', 'few', 'many', 'other'],
      required: [
        ['text'],
        ['one', 'other'],
        ['content.label'],
      ],
      description: 'a sentence shown to the user',
      alsoReadWithoutComponent: true,
    ),
  ]);

  /// The catalogue's wrappers that read a text but draw no element of their
  /// own: a slot wrapper passes its `child` slot to a `TomText`, so its keys
  /// (`child.label`, `child.semanticsLabel`) are that text's, under the id of
  /// whatever element the slot shows. No kind names them.
  static const List<String> slotWrappers = [
    'TomAnimatedPositioned',
    'TomAnimatedPositionedDirectional',
    'TomExpanded',
    'TomFlexible',
    'TomTableCell',
  ];

  /// The kind [name] names by its suffix (the longest suffix that matches
  /// after at least one lowercase-led word), or null.
  TextElementKind? kindOf(String name) {
    TextElementKind? best;
    var bestLength = 0;
    for (final kind in kinds) {
      for (final suffix in kind.suffixes) {
        if (suffix.length <= bestLength) continue;
        if (name.length <= suffix.length || !name.endsWith(suffix)) continue;
        final word = name.substring(0, name.length - suffix.length);
        if (!_word.hasMatch(word)) continue;
        best = kind;
        bestLength = suffix.length;
      }
    }
    return best;
  }

  /// The suffix [name] ends in ([kindOf]'s), or null.
  String? suffixOf(String name) {
    final kind = kindOf(name);
    if (kind == null) return null;
    String? best;
    for (final suffix in kind.suffixes) {
      if (name.endsWith(suffix) &&
          (best == null || suffix.length > best.length)) {
        best = suffix;
      }
    }
    return best;
  }

  static final RegExp _word = RegExp(r'^[a-z][a-zA-Z0-9]*$');
}
