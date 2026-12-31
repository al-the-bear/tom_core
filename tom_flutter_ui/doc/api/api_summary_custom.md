# Tom Flutter UI API Reference: Custom Module

Ten composites that are not form fields — authorization guards, a principal
picker, list states, a server-paged table and loading affordances — and the
step-up hand-off.

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Exported Surface](#exported-surface)
- [Authorization composites](#authorization-composites)
  - [TomAuthGuard](#tomauthguard)
  - [TomAuthTreeView](#tomauthtreeview)
  - [TomAuthTreeNode](#tomauthtreenode)
  - [TomChoiceGroup\<T\>](#tomchoicegroupt)
  - [TomChoiceGroupItem\<T\>](#tomchoicegroupitemt)
  - [TomPrincipalPicker](#tomprincipalpicker)
  - [TomPrincipalCandidate](#tomprincipalcandidate)
  - [TomPrincipalKind](#tomprincipalkind)
  - [TomPrincipalSearch](#tomprincipalsearch)
- [List and surface states](#list-and-surface-states)
  - [TomInfiniteScroll\<T\>](#tominfinitescrollt)
  - [TomInfiniteScrollState\<T\>](#tominfinitescrollstatet)
  - [TomInfiniteScrollErrorPlacement](#tominfinitescrollerrorplacement)
  - [TomPageFetcher\<T\>](#tompagefetchert)
  - [TomInfiniteScrollItemBuilder\<T\>](#tominfinitescrollitembuildert)
  - [TomInfiniteScrollErrorBuilder](#tominfinitescrollerrorbuilder)
  - [TomEmptyState](#tomemptystate)
- [Server-paged table](#server-paged-table)
  - [TomServerPagedTable\<T\>](#tomserverpagedtablet)
  - [TomServerPagedTableState\<T\>](#tomserverpagedtablestatet)
  - [TomServerPageFetcher\<T\>](#tomserverpagefetchert)
  - [TomPageQuery](#tompagequery)
  - [TomPageResult\<T\>](#tompageresultt)
  - [TomTableSort](#tomtablesort)
  - [TomServerTableColumn\<T\>](#tomservertablecolumnt)
  - [TomServerPagedTableTexts](#tomserverpagedtabletexts)
- [Step-up hand-off](#step-up-hand-off)
  - [TomStepUp](#tomstepup)
  - [TomStepUpSignIn](#tomstepupsignin)
  - [TomStepUpScope](#tomstepupscope)
  - [TomStepUpCancelledException](#tomstepupcancelledexception)
- [Failure and progress](#failure-and-progress)
  - [TomErrorBoundary](#tomerrorboundary)
  - [TomErrorBoundaryFallbackBuilder](#tomerrorboundaryfallbackbuilder)
  - [TomLoadingOverlay](#tomloadingoverlay)
  - [TomSkeletonLoader](#tomskeletonloader)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Sources: `lib/src/custom/tom_auth_guard.dart`, `lib/src/custom/tom_auth_tree.dart`, `lib/src/custom/tom_choice_group.dart`, `lib/src/custom/tom_custom_widgets.dart`, `lib/src/custom/tom_empty_state.dart`, `lib/src/custom/tom_error_boundary.dart`, `lib/src/custom/tom_infinite_scroll.dart`, `lib/src/custom/tom_loading_overlay.dart`, `lib/src/custom/tom_principal_picker.dart`, `lib/src/custom/tom_server_paged_table.dart`, `lib/src/custom/tom_skeleton_loader.dart`, `lib/src/custom/tom_step_up.dart`.

The module `lib/src/custom/` is barrelled by `tom_custom_widgets.dart`.

These extend `StatelessWidget` / `StatefulWidget` directly rather than a
`TomFamilyBase`, and they reach for the package's systems only where each
genuinely needs one — `TomAuthGuard`, `TomAuthTreeView` and `TomChoiceGroup`
resolve authorization through the kernel, `TomEmptyState` resolves resources,
and the other four take their appearance from the ambient `ThemeData`. None of
them takes a Tom style object, which is why `TomChoiceGroup` is named apart
from the forms module's `TomRadioGroupStyle`.

Three of them gate content on a `TomAuthState` and share one contract:

| State | Treatment |
| --- | --- |
| `none` | removed from the tree |
| `disabled` | rendered, faded to `disabledOpacity`, pointer-blocked |
| `read` | rendered, pointer-blocked — visible, not interactive |
| `full` | rendered as-is |

"Pointer-blocked" is an `IgnorePointer` in all three, so arbitrary interactive
content inside is inert and not merely un-styled. What differs is the extent of
the block, which follows from how many keys each has: `TomAuthGuard` blocks its
whole `child`, `TomChoiceGroup` the whole group, and `TomAuthTreeView` each
node's own row.

## Class Hierarchy

```text
Widget
├── StatelessWidget
│   ├── TomAuthGuard
│   ├── TomAuthTreeView
│   ├── TomChoiceGroup<T>
│   ├── TomEmptyState
│   └── TomLoadingOverlay
└── StatefulWidget
    ├── TomErrorBoundary
    ├── TomInfiniteScroll<T>        (State: TomInfiniteScrollState<T>, public)
    ├── TomPrincipalPicker
    ├── TomServerPagedTable<T>      (State: TomServerPagedTableState<T>, public)
    └── TomSkeletonLoader

InheritedWidget
└── TomStepUpScope

TomException
└── TomStepUpCancelledException

(abstract final)
└── TomStepUp

(data models)
├── TomAuthTreeNode
├── TomChoiceGroupItem<T>
├── TomPrincipalCandidate
├── TomPageQuery
├── TomPageResult<T>
├── TomTableSort
├── TomServerTableColumn<T>
└── TomServerPagedTableTexts

(enums)
├── TomInfiniteScrollErrorPlacement
└── TomPrincipalKind

(typedefs)
├── TomPageFetcher<T>
├── TomInfiniteScrollItemBuilder<T>
├── TomInfiniteScrollErrorBuilder
├── TomErrorBoundaryFallbackBuilder
├── TomPrincipalSearch
├── TomServerPageFetcher<T>
└── TomStepUpSignIn
```

`TomAuthState`, `TomAuthorization` and `TomScope` are declared in
`tom_core_kernel` and reach this module through its barrel.

## Exported Surface

| File | Public declarations |
| --- | --- |
| `tom_auth_guard.dart` | `TomAuthGuard` |
| `tom_auth_tree.dart` | `TomAuthTreeView`, `TomAuthTreeNode` |
| `tom_choice_group.dart` | `TomChoiceGroup`, `TomChoiceGroupItem` |
| `tom_empty_state.dart` | `TomEmptyState` |
| `tom_error_boundary.dart` | `TomErrorBoundary`, `TomErrorBoundaryFallbackBuilder` |
| `tom_infinite_scroll.dart` | `TomInfiniteScroll`, `TomInfiniteScrollState`, `TomInfiniteScrollErrorPlacement`, `TomPageFetcher`, `TomInfiniteScrollItemBuilder`, `TomInfiniteScrollErrorBuilder` |
| `tom_loading_overlay.dart` | `TomLoadingOverlay` |
| `tom_principal_picker.dart` | `TomPrincipalPicker`, `TomPrincipalCandidate`, `TomPrincipalKind`, `TomPrincipalSearch` |
| `tom_server_paged_table.dart` | `TomServerPagedTable`, `TomServerPagedTableState`, `TomServerPageFetcher`, `TomPageQuery`, `TomPageResult`, `TomTableSort`, `TomServerTableColumn`, `TomServerPagedTableTexts` |
| `tom_skeleton_loader.dart` | `TomSkeletonLoader` |
| `tom_step_up.dart` | `TomStepUp`, `TomStepUpSignIn`, `TomStepUpScope`, `TomStepUpCancelledException` |

Thirty-one public declarations. Eleven public static members —
`TomErrorBoundary.debugReleaseGlobalHook`,
`TomErrorBoundary.debugDefaultFallback`, `TomPrincipalPicker`'s
`defaultMinimumQueryLength`, `defaultMaximumResults` and `defaultDebounce`,
`TomStepUp.run`, `TomStepUp.demandOf`, `TomStepUp.route`,
`TomStepUpScope.maybeOf` and `TomStepUpCancelledException.errorKey` —
and one `@visibleForTesting` instance method, `TomAuthGuard.resolveAuthState`.

## Authorization composites

### TomAuthGuard

Hides, locks or passes through a subtree by the authorization state of one
resource key.

**Kind:** `class extends StatelessWidget`

```dart
const TomAuthGuard({
  Key? key,
  required String tomId,
  required Widget child,
  TomScope? scope,
  WidgetBuilder? hiddenBuilder,
  double disabledOpacity = 0.4,
  bool blockPointerOnRead = true,
})
```

| Parameter | Type | Description |
| --- | --- | --- |
| `tomId` | `String` | Resource key, qualified by `scope` or the ambient `TomScope`. |
| `child` | `Widget` | The guarded subtree. One key governs all of it. |
| `scope` | `TomScope?` | Explicit scope; the ambient one when null. |
| `hiddenBuilder` | `WidgetBuilder?` | Rendered at `none` instead of `SizedBox.shrink()`. |
| `disabledOpacity` | `double` | Fade applied at `disabled`. |
| `blockPointerOnRead` | `bool` | Whether `read` also blocks pointers. The one documented way back into a withheld subtree. |

| Method | Description |
| --- | --- |
| `resolveAuthState()` | The decision without a widget tree. `@visibleForTesting`. |

#### Properties and Methods — further members

| Member | Declaration | Description |
| --- | --- | --- |
| `build` | `Widget build(BuildContext context)` | |

### TomAuthTreeView

A tree in which **every node resolves its own authorization**.

**Kind:** `class extends StatelessWidget`

```dart
const TomAuthTreeView({
  Key? key,
  required List<TomAuthTreeNode> nodes,
  String? parentPath,
  double indentation = 24,
  bool initiallyExpanded = true,
  EdgeInsetsGeometry? padding,
  bool shrinkWrap = false,
  ScrollPhysics? physics,
  double disabledOpacity = 0.4,
})
```

| Parameter | Type | Description |
| --- | --- | --- |
| `nodes` | `List<TomAuthTreeNode>` | Top-level nodes. |
| `parentPath` | `String?` | Prefix for the **top-level** nodes only; the ambient scope when null or empty. Deeper nodes are qualified by their own ancestors. |
| `indentation` | `double` | Pixels per nesting level. |
| `initiallyExpanded` | `bool` | Default for nodes that do not override it. |
| `padding` | `EdgeInsetsGeometry?` | Around the outer scroll view. |
| `shrinkWrap` | `bool` | Passed to the inner `ListView`. |
| `physics` | `ScrollPhysics?` | Passed to the inner `ListView`. |
| `disabledOpacity` | `double` | Fade applied to a `disabled` node's row. |

Only a `disabled` node caps its subtree; a `read` node leaves descendants to
their own keys. Expanding is independent of all four states — the chevron sits
outside the barrier and outside the fade.

#### Properties and Methods — further members

| Member | Declaration | Description |
| --- | --- | --- |
| `build` | `Widget build(BuildContext context)` | |

### TomAuthTreeNode

One node of a [TomAuthTreeView](#tomauthtreeview).

**Kind:** `class`

```dart
TomAuthTreeNode({
  required String tomId,
  required Widget title,
  Widget? leading,
  Widget? trailing,
  List<TomAuthTreeNode> children = const [],
  bool? initiallyExpanded,
  VoidCallback? onTap,
})
```

| Parameter | Type | Description |
| --- | --- | --- |
| `tomId` | `String` | Key segment, unique **among siblings**. Paths compose along the branch: `<parentPath>.<ancestor ids…>.<own id>`. |
| `title` | `Widget` | The row's content. |
| `leading` | `Widget?` | Icon, avatar, … Covered by the node's pointer block. |
| `trailing` | `Widget?` | Badge, action button, … Covered by the same block. |
| `children` | `List<TomAuthTreeNode>` | Child nodes; empty for a leaf. |
| `initiallyExpanded` | `bool?` | Overrides the tree's default. |
| `onTap` | `VoidCallback?` | Suppressed at `read` and `disabled`, as is everything else in the row. |

### TomChoiceGroup\<T\>

Single-select radio group whose authorization is **group-level**: one key
governs the whole selection.

**Kind:** `class extends StatelessWidget`

```dart
const TomChoiceGroup({
  Key? key,
  String? tomId,
  TomScope? scope,
  required List<TomChoiceGroupItem<T>> items,
  T? selected,
  void Function(T value)? onChanged,
  String? title,
  double disabledOpacity = 0.4,
})
```

| Parameter | Type | Description |
| --- | --- | --- |
| `tomId` | `String?` | Group key. `null` means no check — always `full`. |
| `scope` | `TomScope?` | Explicit scope; the ambient one when null. |
| `items` | `List<TomChoiceGroupItem<T>>` | The options. |
| `selected` | `T?` | Current value. |
| `onChanged` | `void Function(T)?` | Selection handler. Suppressed at `read` and `disabled`. |
| `title` | `String?` | Optional heading above the options. |
| `disabledOpacity` | `double` | Fade applied at `disabled`. |

The column sits under a Flutter `RadioGroup<T>`, which is where a radio's
selection comes from and which brings arrow-key navigation with it — so the
two withheld states pass `enabled: false` to every `Radio` as well as blocking
the pointer. `IgnorePointer` does not stop a keyboard.

### TomChoiceGroupItem\<T\>

One option of a [TomChoiceGroup](#tomchoicegroupt).

**Kind:** `class`

```dart
const TomChoiceGroupItem({
  required T value,
  required String label,
  String? description,
})
```

| Parameter | Type | Description |
| --- | --- | --- |
| `value` | `T` | The value this option selects. |
| `label` | `String` | Primary text. |
| `description` | `String?` | Optional supporting line beneath the label. |

### TomPrincipalPicker

A search field that finds users and groups through an injected search and
shows the picked ones as chips. It owns no directory: the search is whatever
the application asks — a server's subject search, a local list, a test fake.

**Kind:** `class extends StatefulWidget`

```dart
TomPrincipalPicker({
  Key? key,
  String? tomId,
  Map<String, Object?>? params,
  TomScope? scope,
  required TomPrincipalSearch search,
  List<TomPrincipalCandidate> selected = const [],
  ValueChanged<List<TomPrincipalCandidate>>? onChanged,
  bool multiple = true,
  int minimumQueryLength = defaultMinimumQueryLength,
  int maximumResults = defaultMaximumResults,
  Duration debounce = defaultDebounce,
  String? label,
  String? hint,
  String? semanticsLabel,
  double disabledOpacity = 0.4,
  double resultsMaxHeight = 280,
})
```

| Parameter | Type | Description |
| --- | --- | --- |
| `params` | `final Map<String, Object?>? params` | The parameters its texts from resources are rendered with (`${name}`); a value may be a function without arguments, called when a text reads it. |
| `tomId` | `String?` | Key of the texts and of the authorization. `null`: fully interactive. |
| `scope` | `TomScope?` | Explicit scope; the ambient one when null. |
| `search` | `TomPrincipalSearch` | Finds the candidates for a query. |
| `selected` | `List<TomPrincipalCandidate>` | The picked candidates, shown as chips; the caller owns the selection. |
| `onChanged` | `ValueChanged<List<TomPrincipalCandidate>>?` | Receives the new selection on a pick or a removal. `null` makes the picker read-only. |
| `multiple` | `bool` | When `false` a pick replaces the selection. |
| `minimumQueryLength` | `int` | The shortest query asked for. |
| `maximumResults` | `int` | The most results shown. |
| `debounce` | `Duration` | How long a query rests before it is asked. |
| `label` / `hint` / `semanticsLabel` | `String?` | The field's texts. |
| `disabledOpacity` | `double` | Fade applied at `disabled`. |
| `resultsMaxHeight` | `double` | The tallest the result list grows before it scrolls. |

| Static member | Type | Description |
| --- | --- | --- |
| `defaultMinimumQueryLength` | `int` | 3. |
| `defaultMaximumResults` | `int` | 20. |
| `defaultDebounce` | `Duration` | 300 ms. |

The picker asks once the query is long enough and has rested for `debounce`,
drops an answer a newer query has overtaken, never offers what is already
picked, and shows a failed search with a retry instead of throwing. Auth:
`none` hides it; `read` shows the chips without the field or their delete
buttons; `disabled` does the same dimmed. The line under the field — searching,
how many matched, nothing matched, the search failed — is a live region. Every
text resolves from resources under `tomId` first (`label`, `hint`,
`semanticsLabel`, `typeMore`, `searching`, `matches`, `noMatch`,
`searchFailed`, `retry`, `user`, `group`, `remove`), then from the argument,
then from an English default.

### TomPrincipalCandidate

One user or group a [TomPrincipalPicker](#tomprincipalpicker) offers: id,
display name and kind, nothing else. Equal by `id` and `kind`.

**Kind:** `class` (immutable)

```dart
const TomPrincipalCandidate({
  required String id,
  required String displayName,
  TomPrincipalKind kind = TomPrincipalKind.user,
})
```

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The user's or group's id, as the directory names it. |
| `displayName` | `String` | The name shown in the list and on the chip. |
| `kind` | `TomPrincipalKind` | Whether this is a user or a group. |
| `hashCode` | `int` | *(override)* Hash of `id` and `kind`. |

### TomPrincipalKind

**Kind:** `enum` — `user`, `group`.

### TomPrincipalSearch

**Kind:** `typedef` — `Future<List<TomPrincipalCandidate>> Function(String query)`.

Answers the candidates whose name, username or e-mail starts with `query`;
called only for queries of at least `minimumQueryLength` characters.

## List and surface states

### TomInfiniteScroll\<T\>

A paginated `ListView` driven by a page fetcher.

**Kind:** `class extends StatefulWidget`

```dart
const TomInfiniteScroll({
  Key? key,
  required TomPageFetcher<T> fetcher,
  required TomInfiniteScrollItemBuilder<T> itemBuilder,
  int pageSize = 20,
  double prefetchOffset = 200,
  WidgetBuilder? skeletonBuilder,
  WidgetBuilder? emptyBuilder,
  TomInfiniteScrollErrorBuilder? errorBuilder,
  EdgeInsetsGeometry? padding,
})
```

| Parameter | Type | Description |
| --- | --- | --- |
| `fetcher` | `TomPageFetcher<T>` | Fetches one page. **Must be idempotent and re-entrant** — see the typedef. |
| `itemBuilder` | `TomInfiniteScrollItemBuilder<T>` | Builds one row. |
| `pageSize` | `int` | Items per page. A page shorter than this exhausts the source. |
| `prefetchOffset` | `double` | Pixels from the end at which a scroll triggers the next page. |
| `skeletonBuilder` | `WidgetBuilder?` | Initial-load slot. Defaults to six `TomSkeletonLoader` tiles, which shimmer — see [TomSkeletonLoader](#tomskeletonloader) for what that means for `pumpAndSettle`. |
| `emptyBuilder` | `WidgetBuilder?` | Empty slot. Defaults to a `TomEmptyState`. |
| `errorBuilder` | `TomInfiniteScrollErrorBuilder?` | Failure slot, called in **both** placements. |
| `padding` | `EdgeInsetsGeometry?` | Around the inner `ListView`. |

Pages are asked for on two triggers: a scroll within `prefetchOffset` of the
end, and a page landing that leaves the list with no scrollable extent. The
second exists because the first cannot fire on a list that does not overflow,
and a *full* page that happens to fit leaves the source unexhausted.

### TomInfiniteScrollState\<T\>

The list's state, public so a `GlobalKey<TomInfiniteScrollState<T>>` can drive
and inspect it.

**Kind:** `class extends State<TomInfiniteScroll<T>>`

| Member | Type | Description |
| --- | --- | --- |
| `loadedCount` | `int` | Items currently loaded. |
| `isPending` | `bool` | Whether a page fetch is in flight. |
| `isExhausted` | `bool` | Whether the last page came back short. |
| `hasError` | `bool` | Whether the list is reporting a failure. |
| `error` | `Object?` | That failure, or null. The other three cannot tell an error panel from an empty state. |
| `refresh()` | `Future<void>` | Clears the loaded set and re-issues page 0. Safe to call while a fetch is in flight: the outstanding request is abandoned, not awaited. |

### TomInfiniteScrollErrorPlacement

Where a page failure is being reported.

**Kind:** `enum`

| Value | Meaning |
| --- | --- |
| `surface` | Nothing is loaded, so the report takes the whole surface. |
| `tile` | Items are on screen and stay there; the report is the list's last tile. |

### TomPageFetcher\<T\>

**Kind:** `typedef` — `Future<List<T>> Function(int page, int pageSize)`.

`page` is zero-based. Returning fewer items than `pageSize` signals
end-of-source. **Must be idempotent**: a failed fetch does not advance the
cursor, so a retry re-requests the page that failed, and `refresh()` restarts
from page 0. **And re-entrant**: a `refresh()` during an in-flight fetch leaves
two calls outstanding, and the older one's result is discarded rather than
cancelled — there is no cancellation channel — so anything the callback does
besides returning items must be safe to do twice and safe to do for nothing.

### TomInfiniteScrollItemBuilder\<T\>

**Kind:** `typedef` — `Widget Function(BuildContext context, T item, int index)`.

### TomInfiniteScrollErrorBuilder

**Kind:** `typedef` — `Widget Function(BuildContext context, Object error, VoidCallback retry, TomInfiniteScrollErrorPlacement placement)`.

Called in both placements, so a builder that assumes it owns the surface will
produce a full-height panel inside a list tile. `retry` re-issues the page that
failed.

### TomEmptyState

Placeholder for a view that loaded and has nothing to show — distinct from a
loading state, which has not finished, and an error state, which failed.

**Kind:** `class extends StatelessWidget`

```dart
TomEmptyState({
  Key? key,
  String? tomId,
  Map<String, Object?>? params,
  TomScope? scope,
  IconData icon = Icons.inbox_outlined,
  String? title,
  String? description,
  String? actionLabel,
  VoidCallback? onActionPressed,
  double iconSize = 48,
})
```

| Parameter | Type | Description |
| --- | --- | --- |
| `params` | `final Map<String, Object?>? params` | The parameters its texts from resources are rendered with (`${name}`); a value may be a function without arguments, called when a text reads it. |
| `tomId` | `String?` | Base path for `<basePath>.title` / `.description` / `.actionLabel`. |
| `scope` | `TomScope?` | Explicit scope; the ambient one when null. |
| `icon` | `IconData` | Glyph above the headline. |
| `title` | `String?` | Headline **fallback**. A resource wins when both are present. |
| `description` | `String?` | Supporting copy fallback. |
| `actionLabel` | `String?` | Action button label fallback. |
| `onActionPressed` | `VoidCallback?` | Handler. The button appears only when a label resolves *and* this is given. |
| `iconSize` | `double` | Icon diameter. |

Not `const`, deliberately: the strings are resolved in the constructor so a
missing headline throws on the caller's own line rather than inside `build`,
where an enclosing [TomErrorBoundary](#tomerrorboundary) would convert it into
an error card. Supplying neither a `title` nor a `tomId` is a `StateError`; a
`tomId` whose resource is missing renders the key.

## Server-paged table

### TomServerPagedTable\<T\>

A sortable, filterable table over a server-side, paged source.

**Kind:** `class extends StatefulWidget`

```dart
const TomServerPagedTable({
  Key? key,
  required TomServerPageFetcher<T> fetcher,
  required List<TomServerTableColumn<T>> columns,
  int pageSize = 10,
  List<int> availablePageSizes = const [10, 25, 50, 100],
  TomTableSort? initialSort,
  bool filterable = true,
  Duration filterDebounce = const Duration(milliseconds: 300),
  Widget? header,
  List<Widget>? actions,
  void Function(T row)? onRowTap,
  Widget Function(BuildContext, Object error, VoidCallback retry)? errorBuilder,
  TomServerPagedTableTexts texts = const TomServerPagedTableTexts(),
})
```

| Parameter | Type | Description |
| --- | --- | --- |
| `fetcher` | `TomServerPageFetcher<T>` | Fetches one page. **Must be idempotent.** |
| `columns` | `List<TomServerTableColumn<T>>` | The columns; a `sortable` one sorts on a tap of its heading. |
| `pageSize` | `int` | Rows per page at the start. |
| `availablePageSizes` | `List<int>` | The sizes the footer offers; empty hides the selector. |
| `initialSort` | `TomTableSort?` | The sort at the start; `null` for the server's order. |
| `filterable` | `bool` | Shows the filter field. |
| `filterDebounce` | `Duration` | The wait after the last keystroke before the filter asks the server. |
| `header` / `actions` | `Widget?` / `List<Widget>?` | Beside the filter field. |
| `onRowTap` | `void Function(T)?` | A tapped row. |
| `errorBuilder` | builder | The report of a failed fetch; the default shows the error and a retry button. |
| `texts` | `TomServerPagedTableTexts` | The texts. |

Only the page on screen is held. A change of page, page size, sort or filter
is one `TomPageQuery`; a sort or filter goes back to page 0. A fetch that is
overtaken is not cancelled, but its answer is dropped. The footer shows the
range and the total the server reported (`11–20 of 42`), the page-size
selector and the previous / next buttons. While a page is on its way the
table is dimmed (not animated) under a thin progress bar.

### TomServerPagedTableState\<T\>

The table's state, public for a `GlobalKey<TomServerPagedTableState<T>>`.

| Member | Declaration | Description |
| --- | --- | --- |
| `filterBy` | `Future<void> filterBy(String text)` | Filters at once (no debounce), from page 0. |
| `goToPage` | `Future<void> goToPage(int page)` | Shows a page, clamped to the pages there are. |
| `isLoading` | `bool get isLoading` | Whether a fetch runs. |
| `pageCount` | `int get pageCount` | The pages the total fills, at least 1. |
| `query` | `TomPageQuery get query` | The query of the page shown or being fetched. |
| `refresh` | `Future<void> refresh()` | Fetches the current page again. |
| `rows` | `List<T> get rows` | The rows on screen. |
| `setPageSize` | `Future<void> setPageSize(int pageSize)` | Rows per page, from page 0. |
| `sortBy` | `Future<void> sortBy(TomTableSort? sort)` | Sorts, from page 0. |
| `total` | `int? get total` | The total the server last reported. |

### TomServerPageFetcher\<T\>

**Kind:** `typedef` — `Future<TomPageResult<T>> Function(TomPageQuery query)`.

The server pages, sorts and filters; the table asks again for the same query
on a retry or a refresh, so it must be idempotent.

### TomPageQuery

**Kind:** `class` (immutable, equal by value)

| Member | Declaration | Description |
| --- | --- | --- |
| `filter` | `final String filter` | The trimmed filter text; empty for none. |
| `offset` | `int get offset` | `page * pageSize`. |
| `page` | `final int page` | Zero-based. |
| `pageSize` | `final int pageSize` | Rows per page. |
| `sort` | `final TomTableSort? sort` | The sort, or `null`. |

### TomPageResult\<T\>

**Kind:** `class` (immutable)

| Member | Declaration | Description |
| --- | --- | --- |
| `items` | `final List<T> items` | The page's rows. |
| `total` | `final int total` | The rows that match the filter, across all pages. |

### TomTableSort

**Kind:** `class` (immutable, equal by value)

| Member | Declaration | Description |
| --- | --- | --- |
| `ascending` | `final bool ascending` | The direction. |
| `column` | `final String column` | A `TomServerTableColumn.key`. |

### TomServerTableColumn\<T\>

**Kind:** `class`

| Member | Declaration | Description |
| --- | --- | --- |
| `cell` | `final Widget Function(BuildContext, T) cell` | The cell of a row. |
| `key` | `final String key` | What a sort names. |
| `label` | `final Widget label` | The heading. |
| `numeric` | `final bool numeric` | Right-aligned numbers. |
| `sortable` | `final bool sortable` | A heading tap sorts by it. |
| `tooltip` | `final String? tooltip` | The heading's tooltip. |

### TomServerPagedTableTexts

**Kind:** `class` (immutable) — the table's texts, English by default:
`filterHint`, `empty`, `retry`, `previousPage`, `nextPage`, `rowsPerPage`, and
`range(first, last, total)` for the footer.

## Step-up hand-off

### TomStepUp

**Kind:** `abstract final class`

| Member | Declaration | Description |
| --- | --- | --- |
| `demandOf` | `static TomStepUpDemand? demandOf(Object error)` | The step-up demand an error carries: a `TomStepUpRequiredError`'s, or a `TomException` keyed `authentication.step_up.required` read from the server's error body. |
| `route` | `static TomStepUpSignIn route(Widget Function(BuildContext, TomStepUpDemand) page, {bool fullscreenDialog = true})` | A sign-in that pushes `page` as a route; the page pops `true` after the sign-in. |
| `run` | `static Future<T> run<T>(BuildContext context, Future<T> Function() operation, {TomStepUpSignIn? signIn, int maxStepUps = 1})` | Runs the operation; on a step-up demand opens the sign-in and runs it again, completing with the resumed call's result. |

A demand with no sign-in to open, or after `maxStepUps` step-ups, is rethrown;
a cancelled sign-in throws `TomStepUpCancelledException`; other errors pass
through untouched.

### TomStepUpSignIn

**Kind:** `typedef` — `Future<bool> Function(BuildContext context, TomStepUpDemand demand)`:
opens the sign-in for the demand and answers whether the user signed in again.

### TomStepUpScope

**Kind:** `class extends InheritedWidget`

| Member | Declaration | Description |
| --- | --- | --- |
| `maybeOf` | `static TomStepUpSignIn? maybeOf(BuildContext context)` | The nearest scope's sign-in. |
| `signIn` | `final TomStepUpSignIn signIn` | The application's sign-in. |
| `updateShouldNotify` | `bool updateShouldNotify(TomStepUpScope oldWidget)` | Dependents rebuild when the sign-in changed. |

### TomStepUpCancelledException

**Kind:** `class extends TomException`

| Member | Declaration | Description |
| --- | --- | --- |
| `demand` | `final TomStepUpDemand demand` | What the server asked for. |
| `errorKey` | `static const String errorKey` | `authentication.step_up.cancelled`. |

## Failure and progress

### TomErrorBoundary

Catches errors raised while the guarded subtree **builds** and renders a
fallback instead.

**Kind:** `class extends StatefulWidget`

```dart
const TomErrorBoundary({
  Key? key,
  required Widget child,
  TomErrorBoundaryFallbackBuilder? fallbackBuilder,
  void Function(FlutterErrorDetails details)? onError,
})
```

| Parameter | Type | Description |
| --- | --- | --- |
| `child` | `Widget` | The guarded subtree. |
| `fallbackBuilder` | `TomErrorBoundaryFallbackBuilder?` | Replaces the default Material error card. If it throws, the boundary shows the default card with the original error; if that fails too, the error goes to the builder installed before any boundary. |
| `onError` | `void Function(FlutterErrorDetails)?` | Called once per caught error, for logging or routing elsewhere. |

| Static member | Description |
| --- | --- |
| `debugDefaultFallback` | Static `TomErrorBoundaryFallbackBuilder?` that replaces the default card, so a test can make it fail. `@visibleForTesting`; `null` in an application. |
| `debugReleaseGlobalHook()` | Hands `ErrorWidget.builder` back and forgets every mounted boundary. `@visibleForTesting`; the count is process-wide, so a boundary whose `dispose` never runs would otherwise hold the slot for the rest of the process. |

A boundary guards its own subtree and nothing else: while any is mounted its
hook also sees errors raised outside every boundary, and those are handed to
the builder that held the slot beforehand — Flutter's red box in debug, the
application's own widget in release. It keeps the hook for as long as it is in
the tree, whether or not it is currently showing a fallback.

### TomErrorBoundaryFallbackBuilder

**Kind:** `typedef` — `Widget Function(BuildContext context, FlutterErrorDetails details, VoidCallback retry)`.

`retry` resets the boundary and re-attempts the build.

### TomLoadingOverlay

A scrim and a progress indicator over a subtree.

**Kind:** `class extends StatelessWidget`

```dart
const TomLoadingOverlay({
  Key? key,
  required Widget child,
  required bool isLoading,
  String? message,
  Color scrimColor = const Color(0x66000000),
  double? progress,
  bool blocksPointerEvents = true,
})
```

| Parameter | Type | Description |
| --- | --- | --- |
| `child` | `Widget` | What the overlay covers. |
| `isLoading` | `bool` | Whether the overlay is shown at all. |
| `message` | `String?` | Optional caption beneath the indicator. |
| `scrimColor` | `Color` | The veil over the child. |
| `progress` | `double?` | Progress from 0 to 1 for the indicator; `null` keeps it indeterminate. |
| `blocksPointerEvents` | `bool` | Whether the covered child stops receiving pointers. |

#### Properties and Methods — further members

| Member | Declaration | Description |
| --- | --- | --- |
| `build` | `Widget build(BuildContext context)` | |

### TomSkeletonLoader

Shimmer placeholder for a surface that is still loading.

**Kind:** `class extends StatefulWidget`

```dart
const TomSkeletonLoader({
  Key? key,
  Widget? child,
  double width = 120,
  double height = 16,
  BorderRadius borderRadius = const BorderRadius.all(Radius.circular(4)),
  Color? baseColor,
  Color? highlightColor,
  Duration period = const Duration(milliseconds: 1200),
  bool enabled = true,
})
```

| Parameter | Type | Description |
| --- | --- | --- |
| `child` | `Widget?` | Silhouette the shimmer is masked to. Only the silhouette survives — the mask replaces the child's colours. Pass a placeholder shape, not real content. |
| `width` / `height` | `double` | The rectangle drawn when there is no `child`. |
| `borderRadius` | `BorderRadius` | Corners of that rectangle. |
| `baseColor` | `Color?` | Shimmer base. Defaults to `colorScheme.surfaceContainerHighest`. |
| `highlightColor` | `Color?` | Shimmer highlight. Defaults to `colorScheme.surface`. |
| `period` | `Duration` | One shimmer cycle. |
| `enabled` | `bool` | Whether the shimmer runs. `false` **drops the mask** rather than freezing it, so the childless form keeps its rectangle and the `child` form comes back in its own colours. |

The shimmer also stops when the environment says so: `MediaQuery`'s
disable-animations flag and an enclosing `TickerMode(enabled: false)` each
reach the same state without the flag. Either is what lets a test
`pumpAndSettle` with a skeleton on screen — a repeating animation schedules
frames forever, so the binding never reaches a quiescent one.

## Global Functions and Constants

None — this module exports types only.
