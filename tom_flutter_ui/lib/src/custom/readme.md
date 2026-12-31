# custom

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

The non-form composites: ten ready-made widgets that solve recurring
*screen-level* needs — guarding a subtree behind a permission, a tree whose
nodes are guarded one by one, empty / loading / error placeholders, an
infinite-scroll list, a server-paged table, a skeleton placeholder, a radio
group, and a picker that finds users and groups — and the step-up hand-off,
which resumes an operation the server held back for a fresh sign-in.

Unlike the [`widgets`](../widgets/readme.md) kit, whose wrappers extend a
`TomFamilyBase`, these extend `StatelessWidget` / `StatefulWidget` directly and
assemble several Flutter widgets into one idiom. None of them is a field, none
edits a value, and none resolves colours or icons through
[`resource_auth`](../resource_auth/readme.md) — they take their appearance from
the ambient `ThemeData` like ordinary Flutter widgets.

What they do share with the rest of the package is the authorization and
resource systems, but only where each one genuinely needs them:

| Consumes | Widgets |
| --- | --- |
| the kernel's `TomAuthorization` / `TomAuthState` | `TomAuthGuard`, `TomAuthTreeView`, `TomChoiceGroup`, `TomPrincipalPicker` |
| resources, via `TomCtr` from [`widget_base`](../widget_base/readme.md) — and only when given a `tomId` | `TomEmptyState`, `TomPrincipalPicker` |
| neither — pure presentation | `TomErrorBoundary`, `TomLoadingOverlay`, `TomSkeletonLoader`, `TomInfiniteScroll`, `TomServerPagedTable` |
| the kernel's step-up demand (`TomStepUpDemand`, `TomStepUpRequiredError`) | `TomStepUp` |

What this module takes from `widget_base` is resource and scope-path resolution
only (`TomCtr`, `TomScopePath`), so `custom` does not rest on the widget
families.

## Key types

Every type `tom_custom_widgets.dart` exports, the widgets first and then
the models and signatures they take:

| Type | Responsibility |
| --- | --- |
| `TomAuthGuard` | Renders / elides / locks a `child` by the `tomId`'s authorization state |
| `TomAuthTreeView` | Tree view whose nodes honour authorization |
| `TomEmptyState` | Title / description / optional action for empty collections |
| `TomErrorBoundary` | Catches and renders a child subtree's errors |
| `TomInfiniteScroll` | Lazy-loading scrollable list |
| `TomLoadingOverlay` | A scrim + message over a `child` while `isLoading` |
| `TomChoiceGroup` | A single-select radio group. Named apart from the forms module's `TomRadioGroupStyle`, which themes the radio-group *field* and does nothing here |
| `TomSkeletonLoader` | Shimmer placeholder while content loads |
| `TomPrincipalPicker` | Finds users and groups through an injected search, at least three characters and a pause in, and shows the picked ones as chips; a live-region status line, auth-gated like `TomChoiceGroup` |
| `TomAuthTreeNode` | One node of a `TomAuthTreeView` — its own `tomId`, title, children |
| `TomChoiceGroupItem` | One option of a `TomChoiceGroup` — value and label |
| `TomInfiniteScrollState` | `TomInfiniteScroll`'s state, public so a `GlobalKey` can read `loadedCount` / `isPending` / `isExhausted` / `hasError` / `error` and call `refresh()` |
| `TomPageFetcher` | Signature of `TomInfiniteScroll.fetcher`; **must be idempotent** |
| `TomInfiniteScrollItemBuilder` | Signature building one row of a `TomInfiniteScroll` |
| `TomInfiniteScrollErrorBuilder` | Signature of `TomInfiniteScroll.errorBuilder` — the error, a `retry`, and where it is being rendered |
| `TomInfiniteScrollErrorPlacement` | Whether a page failure takes the surface or is the list's last tile |
| `TomErrorBoundaryFallbackBuilder` | Signature of `TomErrorBoundary.fallbackBuilder` — the error details plus a `retry` closure |
| `TomPrincipalCandidate` | One user or group a `TomPrincipalPicker` offers — id, display name, kind; equal by id and kind |
| `TomPrincipalKind` | `user` or `group` |
| `TomPrincipalSearch` | Signature of `TomPrincipalPicker.search` — the candidates for a query |
| `TomServerPagedTable` | A sortable, filterable table the server pages: every change of page, page size, sort or filter is one query to an async fetcher, which answers the page and the total; an overtaken answer is dropped |
| `TomServerPagedTableState` | Its state, public so a `GlobalKey` can read `query` / `rows` / `total` / `pageCount` / `isLoading` and call `refresh()`, `goToPage`, `sortBy`, `filterBy`, `setPageSize` |
| `TomServerPageFetcher` | Signature of `TomServerPagedTable.fetcher` — a `TomPageQuery` in, a `TomPageResult` out; **must be idempotent** |
| `TomPageQuery` | One page request: zero-based `page`, `pageSize`, `sort`, `filter` (and `offset`); equal by value |
| `TomPageResult` | The server's answer: the page's `items` and the `total` that match the filter |
| `TomTableSort` | The sort asked for: a column key and `ascending` |
| `TomServerTableColumn` | One column: its `key` (what a sort names), label, cell builder, `sortable`, `numeric` |
| `TomServerPagedTableTexts` | The table's texts (filter hint, empty, retry, paging tooltips, rows-per-page, the footer range), English by default |
| `TomStepUp` | The step-up hand-off: `TomStepUp.run(context, operation)` runs the operation and, on the server's step-up demand, opens the sign-in and runs it again — the caller's future completes with the resumed call's result |
| `TomStepUpSignIn` | Signature of the sign-in a step-up opens: the demand in, whether the user signed in again out |
| `TomStepUpScope` | Provides the application's `TomStepUpSignIn` to `TomStepUp.run` below it |
| `TomStepUpCancelledException` | Thrown by `TomStepUp.run` when the user cancelled the sign-in (`authentication.step_up.cancelled`); the operation did not run again |

## Static entry points

| Member | Purpose |
| --- | --- |
| `TomAuthGuard.resolveAuthState` | The guard's decision without a widget tree — `@visibleForTesting` |
| `TomErrorBoundary.debugReleaseGlobalHook` | Hands `ErrorWidget.builder` back and forgets every mounted boundary. The count that owns that slot is process-wide, so a boundary whose `dispose` never runs would otherwise hold it for the rest of the process. `@visibleForTesting`; an application never needs it |
| `TomPrincipalPicker.defaultMinimumQueryLength` / `defaultMaximumResults` / `defaultDebounce` | The picker's defaults: three characters, twenty results, 300 ms |
| `TomStepUp.run` / `TomStepUp.demandOf` / `TomStepUp.route` | Run an operation with the step-up hand-off; read the demand an error carries (a `TomStepUpRequiredError`, or a `TomException` keyed `authentication.step_up.required` with the server's error body); a `TomStepUpSignIn` that pushes a sign-in page as a route, which pops `true` after the sign-in |
| `TomStepUpScope.maybeOf` | The nearest scope's sign-in, or `null` |
| `TomStepUpCancelledException.errorKey` | `authentication.step_up.cancelled` |
| `TomErrorBoundary.debugDefaultFallback` | Replaces the boundary's default error card, so a test can make it fail and reach the last fallback stage — the builder installed before any boundary. `@visibleForTesting`; `null` in an application |

## Quick start

Nothing has to be installed for the widgets below. No colours adapter, because
none of the eight resolves a colour through `TomUIColors`; and no resource
provider, because the only widget that reads resources — `TomEmptyState` — does
so only when given a `tomId`, and this one is passed literals. Add a `tomId` and
a `TomTextResourceProvider` becomes mandatory: an uninstalled lookup throws
rather than bootstrapping itself.

```dart
import 'package:material_ui/material_ui.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

void buildComposites() {
  const guard = TomAuthGuard(tomId: 'reports.export', child: SizedBox());
  const overlay = TomLoadingOverlay(
    isLoading: true,
    message: 'Saving…',
    child: SizedBox(),
  );
  // The one that is not const: TomEmptyState resolves its headline in the
  // constructor, so a missing title fails at the call site rather than
  // becoming an error card inside some enclosing TomErrorBoundary.
  final empty = TomEmptyState(title: 'No items', description: 'Nothing yet.');
  const currency = TomChoiceGroup<String>(
    tomId: 'currency',
    items: [TomChoiceGroupItem(value: 'eur', label: 'Euro')],
    selected: 'eur',
  );
  print([guard, overlay, empty, currency].length); // 4
}
```

---

## Where the rest is written down

| Document | Answers |
| --- | --- |
| [`doc/custom.md`](../../../doc/custom.md) | What each composite is for, the shared authorization contract, and how the eight differ. |
| [`doc/api/api_summary_custom.md`](../../../doc/api/api_summary_custom.md) | The symbol-level mirror: every exported type with a section, every public constructor parameter, and every public static. |

Two runnable examples sit under
[`example/custom/`](../../../example/custom).
`custom_rendered_example.dart` assembles all eight widgets into one app and
checks each once it is on screen; `custom_example.dart` covers the parts that
need no widget tree — the `TomAuthState` lattice, the resource-path lookup, and
the data models. Each names the suite that runs it.

---

Part of [`tom_flutter_ui`](../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
