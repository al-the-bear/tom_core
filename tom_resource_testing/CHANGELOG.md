# Changelog

## 0.8.2

### Changed

- **The literal check reads letters of any script:** a single capitalised word
  with accents or umlauts (`Français`, `Español`, `Größe`) is reported as a
  user-visible literal, as `Save` is, and so is a sentence of such words; the
  word pattern was ASCII only.

## 0.8.1

### Changed

- **A text's parameters are what the template reads:** the loop variables of
  `%{for item in ${items}}` (`item`, `itemIndex`, `itemFirst`, `itemLast`)
  are no longer reported as parameters a call does not pass
  (`TomTextTemplate.parameterNames`).
- **A wrapper that reads no text needs no entry:** a `tomId` on
  `TomSegmentedButton`, `TomCheckbox`, `TomSwitch`, `TomDialog` (a wrapper the
  catalogue lists without keys) is no `missingId`; the authorization check
  still asks for its declaration.

### Added

- `TextIdCarrier.call(..., implicitParams: {...})`: parameters a call passes
  beside its map (`TomTexts.count` passes `count`).

## 0.8.0

### Changed

- **Every text-reading wrapper of tom_flutter_ui is placed** (the i18n
  guideline's section 3): `Text` names `TomObsText` and `TomDataColumn`;
  `Button` `TomSnackBarAction`; `MenuItem` `TomMenuAcceleratorLabel`; `Field`
  `TomCupertinoTextFormFieldRow`; `Select` `TomDropdownMenuFormField`;
  `Checkbox` `TomCupertinoCheckbox` (complete with `semanticLabel`); `Dialog`
  `TomCupertinoActionSheet`; `Tile` `TomCupertinoExpansionTile`; `Chip`
  `TomRawChip`; `Bar` the three Cupertino navigation bars (complete with
  `previousPageTitle`, a back button's only text); `Progress`
  `TomRefreshProgressIndicator` (complete with `semanticsLabel`); `Message`
  `TomSnackBar` (complete with `content.label`). New kinds `Drawer`
  (`TomDrawer`) and `About` (`TomAboutDialog`, `TomAboutListTile`,
  `TomLicensePage`), both interactive.
- **An icon or image requires Flutter's name for its semantic label:**
  `semanticLabel` (a `TomFadeInImage`: `imageSemanticLabel`), no longer
  `alt`; the kind names every image and icon wrapper (tom_flutter_ui 1.18.0).

### Added

- `TextElementKinds.slotWrappers`: the wrappers that pass their `child` slot
  to a `TomText` and draw no element (`TomExpanded`, `TomFlexible`,
  `TomAnimatedPositioned`, `TomAnimatedPositionedDirectional`,
  `TomTableCell`).
- `TextElementKind.alsoReadWithoutComponent`: a kind whose elements are also
  read with `TomCtr` requires of every element only the table's alternatives.

### Fixed

- **Findings and allow-list entries name files with `/` on Windows too.** A
  listed file reads `<root>/lib\x.dart` there, so a finding named
  `lib\x.dart` and an `AllowedLiteral` for `lib/x.dart` never matched.

## 0.7.1

### Changed

- A `Field` names `TomInputDatePickerFormField` among its components (the
  i18n guideline's section 3), so a date input's entry may hold its two
  validation messages, `errorFormat` and `errorInvalid` (optional since
  tom_flutter_ui 1.16.0: Flutter words them when they are absent).

## 0.7.0

### Added

- **Fields built by `TomFormFieldFamily` are found.** A call of a family
  method the catalogue lists under `formFieldFamily`
  (`family.stringInput('email', '', form: this)`) that passes `form:` is a
  form field, placed under the class's `formId` literal like a constructed
  one, and its entry is checked against both classes the method can build.
- **`TomEmptyState` and `TomAction` are components of their kinds.** The
  catalogue lists them under `components` (tom_flutter_ui 1.15.0); the
  `EmptyState` and `Action` kinds take their keys from there and keep by hand
  only an action's `description`, which an application kit's action type
  reads. `TextKeyCatalogue` gains `componentKeys`, `keysOf` and
  `familyClasses`; a file without the two sections reads as one without
  them.

## 0.6.0

### Changed

- **The keys come from tom_flutter_ui's text-key catalogue.** A kind of
  `TextElementKinds.standard` now names the components that draw it (the
  guideline's Component column, `TextElementKind.components`) and lists by
  hand only the keys no component reads; `resolvedWith(TextKeyCatalogue)`
  adds every key the components read (settings included, `isSetting`) and
  requires the keys all of them require. The check resolves the kinds
  itself. A progress indicator's `label` is required now (all three
  indicators require it). Code that asked `TextElementKinds.standard`
  directly for keys resolves it first.
- **`TextKeyCatalogue`** reads `tom_flutter_ui_text_keys.json` from the
  tom_flutter_ui the checked package resolves, else from the copy this
  package ships (`TextKeyCatalogue.bundled`, held equal to the file by
  tom_flutter_ui's tests). `checkTextCoverage` and `expectTextCoverage` take
  `catalogue:`.

### Added

- **Form elements are checked by class.** A form field
  (`TomFormStringInput('name', ...)` and every other class the catalogue
  lists under `formFields`) is found by its constructor and placed under the
  `formId` literal of the class that constructs it; a list form or list
  toolbar named by `tomId` is found by that call. Its entry needs no type
  suffix and may hold the keys its class reads, the shared captions
  (`form.*`, `file.*`) and validation messages (`error.*`); anything else is
  a `disallowedKey`. A field whose form writes no literal `formId` is a
  `nonLiteralId`.
- **Settings are not translated.** A key the catalogue marks `setting` (a
  field's `validators`, a date input's `dateFormat`, a text field's
  `obscuringCharacter`) is not required in another language's file, and one
  that carries it is a `language` finding.

## 0.5.2

### Changed

- **The element kinds follow the revised suffix table** (workspace guideline
  `i18n.md` § 3, which follows `tom_flutter_ui`'s text-key catalogue):
  - `Field` allows `prefix`, `suffix` and `initialValue`, and is complete with
    `hint` alone (a `TomCupertinoTextField` reads no label): required
    `label | hint`.
  - `Select` allows `error` (the one fixed error text of a `TomDropdownMenu`)
    beside `error.*`, and is complete with `hint` alone (a
    `TomDropdownButton`): required `label | tooltip | hint`.
  - `Progress` allows `label`, the fallback of the semantics label.
  - `Icon` and `Image` require `alt`: an entry without it is a
    `missingRequiredKey`.
  - `PickerDialog` no longer allows `title`: no picker reads one.
  - `Button` keeps `tooltip`, now listed by the guideline too.

## 0.5.1

### Fixed

- **Raw texts hold no markers** (`@raw:…`, `tom_core_kernel` 1.11.0): the
  coverage check reads no `${name}` in them, so a call is never compared with
  a raw text's parameters and a raw text has no placeholders when another
  language is compared, and their `@{…}` marks no element used, so an element only a raw
  text names is an `unusedEntry`. A text starting `@@raw:` stays a normal
  text.

## 0.5.0

### Changed

- The text and authorization coverage checks leave key directives
  (`<name>@<path>@<stem>`, `tom_core_kernel` 1.13.0) out of a package's file,
  as the built tree does: no shape, element or unused-entry finding for them.
  Requires `tom_core_kernel` ^1.13.0.

## 0.4.1

- **Imported elements are used.** The coverage check counts an element as
  used when a used element's text imports it (`@{..resultsMessage.${count|plural}}`),
  and what that element imports in turn, so a count's forms that a sentence
  imports are no unused entry. Imports are read relative, as a package's
  file writes them; an element only an unused text imports stays unused.

## 0.4.0

- **Parameters in Tom Core's text language.** The coverage check reads a
  text's parameters as `${name}` (also `${order.total}` and
  `${count|plural}`, by the name before the path or function); braces
  without a prefix are plain text. A count's keys are the CLDR plural forms:
  the reference has `one` and `other`, another language may add `zero`,
  `two`, `few` and `many`.

## 0.3.0

### Added

- `checkAuthCoverage` / `expectAuthCoverage` take `usedIds`: element ids the
  code names through data (a view's, an editor type's or a setting's id turned
  into its element id), which no carrier can read. A package's test lists them
  from its real registrations; each counts as a use, reported in `(data)`.

## 0.2.0

### Changed

- **Renamed from `tom_text_testing` to `tom_resource_testing`**: the package
  now checks every resource file of a package, the texts and the
  authorization file. Import `package:tom_resource_testing/tom_resource_testing.dart`.
- The text check no longer reads `<package>_auth.json` as another language's
  file.
- `TextElementKind.interactive` marks the kinds an authorization file must
  declare; the kinds table has the `Editor` kind (`title`, `description`).

### Added

- **The authorization coverage check** of the workspace guideline
  `ui_authorization.md`: `checkAuthCoverage` / `expectAuthCoverage`, its
  findings (`AuthCoverageKind`, `AuthCoverageReport`, `AuthCoverageFailure`)
  and `authResourcePath`.
- **`withAuthGrades`** with `GradesAuthorizationAdapter`: fixed grades (exact
  paths, `prefix.*`, `*`) installed for a test body, the previous adapter put
  back afterwards.
- **`PackageAuth`**: a package's authorization file read as Tom Core's
  `TomCatalogueAuthorization` under the package name, with `withPolicy` and
  `adapterFor(roles, policy:)`.

## 0.1.0

### Added

- **`PackageTexts`**: a package's `lib/resources/<package-name>_<language>.json`
  loaded, mounted under the package scope or any scope path (`mountedAt`,
  `install`, `installAt`), and a body run in that scope (`run`);
  `withPackageTexts`, `mountTexts`, `mergeTexts`, `installTexts`,
  `clearTexts`, `runInScopePath`.
- **The coverage check** of the workspace's internationalisation guideline:
  `checkTextCoverage` / `expectTextCoverage` with `TextIdCarrier`,
  `AllowedLiteral`, the findings (`TextCoverageKind`) and the element kinds of
  the guideline's suffix table (`TextElementKinds.standard`).
- `DartSource`: the lexical reading of a Dart file the check rests on.

<!-- Every version has its own Added / Changed / Fixed: headings repeat
across versions, never within one. -->
<!-- markdownlint-configure-file {"MD024": {"siblings_only": true}} -->
