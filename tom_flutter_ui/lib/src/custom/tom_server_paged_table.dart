/// A table over a server-side source: the server pages, sorts and filters,
/// the table asks for one page at a time and shows the total the server
/// reports.
///
/// `TomPaginatedDataTable` wraps Flutter's `PaginatedDataTable`, whose
/// `DataTableSource` must answer every row synchronously — fine for rows in
/// memory, wrong for an administration screen over thousands of users. This
/// table holds only the page on screen. Every change of page, page size,
/// sort or filter becomes one [TomPageQuery] to the [TomServerPageFetcher],
/// which answers a [TomPageResult]: the page's rows and the total of rows that
/// match the filter.
///
/// A fetch that is overtaken (the user pages on or types while it runs) is
/// not cancelled — the fetcher has no channel for that — but its answer is
/// dropped, so the table always shows the answer to the last query.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// The sort a [TomServerPagedTable] asks for: one column, either direction.
@immutable
class TomTableSort {
  /// [column] (a [TomServerTableColumn.key]) in [ascending] order.
  const TomTableSort(this.column, {this.ascending = true});

  /// The column's key.
  final String column;

  /// Whether the rows ascend.
  final bool ascending;

  @override
  bool operator ==(Object other) =>
      other is TomTableSort &&
      other.column == column &&
      other.ascending == ascending;

  @override
  int get hashCode => Object.hash(column, ascending);

  @override
  String toString() => '$column ${ascending ? 'asc' : 'desc'}';
}

/// One page request of a [TomServerPagedTable].
@immutable
class TomPageQuery {
  /// Page [page] (zero-based) of [pageSize] rows, sorted by [sort] and
  /// narrowed by [filter].
  const TomPageQuery({
    required this.page,
    required this.pageSize,
    this.sort,
    this.filter = '',
  });

  /// The page, zero-based.
  final int page;

  /// Rows per page.
  final int pageSize;

  /// The sort, or `null` for the server's own order.
  final TomTableSort? sort;

  /// The filter text the user typed, trimmed; empty for none. What it
  /// matches is the server's decision.
  final String filter;

  /// The index of the first row of the page.
  int get offset => page * pageSize;

  @override
  bool operator ==(Object other) =>
      other is TomPageQuery &&
      other.page == page &&
      other.pageSize == pageSize &&
      other.sort == sort &&
      other.filter == filter;

  @override
  int get hashCode => Object.hash(page, pageSize, sort, filter);

  @override
  String toString() =>
      'TomPageQuery(page: $page, pageSize: $pageSize, sort: $sort, '
      'filter: "$filter")';
}

/// The server's answer to a [TomPageQuery].
@immutable
class TomPageResult<T> {
  /// [items] of the page and the [total] of rows that match the filter.
  const TomPageResult(this.items, {required this.total});

  /// The rows of the page, at most the query's page size.
  final List<T> items;

  /// How many rows match the filter across all pages.
  final int total;
}

/// Fetches one page for a [TomServerPagedTable]. Must be idempotent: a retry
/// or a refresh asks for the same page again.
typedef TomServerPageFetcher<T> = Future<TomPageResult<T>> Function(
  TomPageQuery query,
);

/// One column of a [TomServerPagedTable].
class TomServerTableColumn<T> {
  /// The column [key] (what a [TomTableSort] names), its [label] and the
  /// [cell] it draws per row.
  const TomServerTableColumn({
    required this.key,
    required this.label,
    required this.cell,
    this.sortable = false,
    this.numeric = false,
    this.tooltip,
  });

  /// The column's key, sent in [TomTableSort.column].
  final String key;

  /// The heading.
  final Widget label;

  /// The cell of one row.
  final Widget Function(BuildContext context, T row) cell;

  /// Whether a tap on the heading sorts by this column.
  final bool sortable;

  /// Whether the column holds numbers (right-aligned).
  final bool numeric;

  /// The heading's tooltip.
  final String? tooltip;
}

/// The texts of a [TomServerPagedTable]. The defaults are English; an
/// application passes its own, read from its text resources.
@immutable
class TomServerPagedTableTexts {
  /// The texts; every one has an English default.
  const TomServerPagedTableTexts({
    this.filterHint = 'Filter',
    this.empty = 'No rows',
    this.retry = 'Retry',
    this.previousPage = 'Previous page',
    this.nextPage = 'Next page',
    this.rowsPerPage = 'Rows per page',
    this.range = _defaultRange,
  });

  /// The filter field's hint.
  final String filterHint;

  /// Shown when no row matches.
  final String empty;

  /// The retry button after a failed fetch.
  final String retry;

  /// The previous-page button's tooltip.
  final String previousPage;

  /// The next-page button's tooltip.
  final String nextPage;

  /// The page-size selector's label.
  final String rowsPerPage;

  /// The range shown in the footer: first and last row (one-based) and the
  /// total, e.g. `11–20 of 42`.
  final String Function(int first, int last, int total) range;

  static String _defaultRange(int first, int last, int total) =>
      total == 0 ? '0 of 0' : '$first–$last of $total';
}

/// A sortable, filterable table over a server-side, paged source — see the
/// library documentation.
class TomServerPagedTable<T> extends StatefulWidget {
  /// A table of [columns] over [fetcher].
  const TomServerPagedTable({
    super.key,
    required this.fetcher,
    required this.columns,
    this.pageSize = 10,
    this.availablePageSizes = const [10, 25, 50, 100],
    this.initialSort,
    this.filterable = true,
    this.filterDebounce = const Duration(milliseconds: 300),
    this.header,
    this.actions,
    this.onRowTap,
    this.errorBuilder,
    this.texts = const TomServerPagedTableTexts(),
  });

  /// Fetches a page.
  final TomServerPageFetcher<T> fetcher;

  /// The columns, in order.
  final List<TomServerTableColumn<T>> columns;

  /// Rows per page at the start.
  final int pageSize;

  /// The page sizes the footer offers; empty hides the selector.
  final List<int> availablePageSizes;

  /// The sort at the start, or `null` for the server's order.
  final TomTableSort? initialSort;

  /// Whether a filter field is shown above the table.
  final bool filterable;

  /// How long the filter waits after the last keystroke before it asks the
  /// server.
  final Duration filterDebounce;

  /// A heading above the table.
  final Widget? header;

  /// Widgets beside the filter field (e.g. a *New* button).
  final List<Widget>? actions;

  /// Called with a row when it is tapped.
  final void Function(T row)? onRowTap;

  /// Builds the report of a failed fetch; the default shows the error and a
  /// retry button.
  final Widget Function(BuildContext context, Object error, VoidCallback retry)?
  errorBuilder;

  /// The table's texts.
  final TomServerPagedTableTexts texts;

  @override
  State<TomServerPagedTable<T>> createState() => TomServerPagedTableState<T>();
}

/// The state of a [TomServerPagedTable]: the current query and page, and
/// [refresh] for a screen that changed the data.
class TomServerPagedTableState<T> extends State<TomServerPagedTable<T>> {
  late TomPageQuery _query;
  TomPageResult<T>? _result;
  Object? _error;
  bool _loading = false;
  Timer? _debounce;
  final TextEditingController _filter = TextEditingController();

  /// Bumped for every fetch, so the answer to an overtaken query is dropped.
  int _generation = 0;

  /// The query of the page shown (or being fetched).
  TomPageQuery get query => _query;

  /// The rows on screen.
  List<T> get rows => _result?.items ?? const [];

  /// The total the server last reported, or `null` before the first answer.
  int? get total => _result?.total;

  /// Whether a fetch is running.
  bool get isLoading => _loading;

  /// The number of pages the total fills (at least 1).
  int get pageCount {
    final t = total ?? 0;
    return t == 0 ? 1 : (t + _query.pageSize - 1) ~/ _query.pageSize;
  }

  @override
  void initState() {
    super.initState();
    _query = TomPageQuery(
      page: 0,
      pageSize: widget.pageSize,
      sort: widget.initialSort,
    );
    _fetch();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _filter.dispose();
    super.dispose();
  }

  /// Fetches the current page again (after the screen changed the data).
  Future<void> refresh() => _fetch();

  /// Shows page [page] (zero-based), clamped to the pages there are.
  Future<void> goToPage(int page) {
    final last = pageCount - 1;
    return _requery(page: page.clamp(0, last < 0 ? 0 : last));
  }

  /// Sorts by [sort]; the table goes back to the first page.
  Future<void> sortBy(TomTableSort? sort) => _requery(page: 0, sort: sort);

  /// Filters by [text] at once (no debounce); back to the first page.
  Future<void> filterBy(String text) {
    _debounce?.cancel();
    if (_filter.text != text) _filter.text = text;
    return _requery(page: 0, filter: text.trim());
  }

  /// Shows [pageSize] rows per page, from the first page.
  Future<void> setPageSize(int pageSize) =>
      _requery(page: 0, pageSize: pageSize);

  Future<void> _requery({
    required int page,
    int? pageSize,
    Object? sort = _keep,
    String? filter,
  }) {
    _query = TomPageQuery(
      page: page,
      pageSize: pageSize ?? _query.pageSize,
      sort: identical(sort, _keep) ? _query.sort : sort as TomTableSort?,
      filter: filter ?? _query.filter,
    );
    return _fetch();
  }

  static const Object _keep = Object();

  Future<void> _fetch() async {
    final generation = ++_generation;
    final query = _query;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.fetcher(query);
      if (!mounted || generation != _generation) return;
      setState(() {
        _result = result;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  void _onFilterChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(widget.filterDebounce, () => filterBy(text));
  }

  void _onSort(TomServerTableColumn<T> column, bool ascending) {
    sortBy(TomTableSort(column.key, ascending: ascending));
  }

  @override
  Widget build(BuildContext context) {
    final texts = widget.texts;
    final sort = _query.sort;
    final sortIndex = sort == null
        ? null
        : widget.columns.indexWhere((c) => c.key == sort.column);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.header != null ||
            widget.filterable ||
            widget.actions != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                if (widget.header != null) widget.header!,
                if (widget.header != null) const SizedBox(width: 16),
                if (widget.filterable)
                  Expanded(
                    child: TextField(
                      controller: _filter,
                      decoration: InputDecoration(
                        hintText: texts.filterHint,
                        prefixIcon: const Icon(Icons.search),
                        isDense: true,
                      ),
                      onChanged: _onFilterChanged,
                      onSubmitted: filterBy,
                    ),
                  )
                else
                  const Spacer(),
                ...?widget.actions,
              ],
            ),
          ),
        // Dimmed, not animated, while a page is on its way.
        Opacity(
          opacity: _loading ? 0.5 : 1,
          child: _body(context, sortIndex, sort),
        ),
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        _footer(context),
      ],
    );
  }

  Widget _body(BuildContext context, int? sortIndex, TomTableSort? sort) {
    final error = _error;
    if (error != null) {
      return widget.errorBuilder?.call(context, error, refresh) ??
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Text('$error', textAlign: TextAlign.center),
                const SizedBox(height: 8),
                TextButton(onPressed: refresh, child: Text(widget.texts.retry)),
              ],
            ),
          );
    }
    if (_result != null && rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(widget.texts.empty, textAlign: TextAlign.center),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        sortColumnIndex: sortIndex != null && sortIndex >= 0 ? sortIndex : null,
        sortAscending: sort?.ascending ?? true,
        showCheckboxColumn: false,
        columns: [
          for (final column in widget.columns)
            DataColumn(
              label: column.label,
              numeric: column.numeric,
              tooltip: column.tooltip,
              onSort: column.sortable
                  ? (_, ascending) => _onSort(column, ascending)
                  : null,
            ),
        ],
        rows: [
          for (final row in rows)
            DataRow(
              onSelectChanged: widget.onRowTap == null
                  ? null
                  : (_) => widget.onRowTap!(row),
              cells: [
                for (final column in widget.columns)
                  DataCell(column.cell(context, row)),
              ],
            ),
        ],
      ),
    );
  }

  Widget _footer(BuildContext context) {
    final texts = widget.texts;
    final t = total ?? 0;
    final first = t == 0 ? 0 : _query.offset + 1;
    final last = t == 0 ? 0 : (_query.offset + rows.length).clamp(first, t);
    final sizes = widget.availablePageSizes;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (sizes.isNotEmpty) ...[
            Text(texts.rowsPerPage),
            const SizedBox(width: 8),
            DropdownButton<int>(
              value: sizes.contains(_query.pageSize)
                  ? _query.pageSize
                  : sizes.first,
              items: [
                for (final size in sizes)
                  DropdownMenuItem(value: size, child: Text('$size')),
              ],
              onChanged: (size) {
                if (size != null) setPageSize(size);
              },
            ),
            const SizedBox(width: 24),
          ],
          Text(texts.range(first, last, t)),
          IconButton(
            tooltip: texts.previousPage,
            icon: const Icon(Icons.chevron_left),
            onPressed: _query.page > 0 ? () => goToPage(_query.page - 1) : null,
          ),
          IconButton(
            tooltip: texts.nextPage,
            icon: const Icon(Icons.chevron_right),
            onPressed: _query.page < pageCount - 1
                ? () => goToPage(_query.page + 1)
                : null,
          ),
        ],
      ),
    );
  }
}
