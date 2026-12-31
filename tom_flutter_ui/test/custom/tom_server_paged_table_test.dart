import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

// TomServerPagedTable against a fake server: 42 users, paged, sorted and
// filtered on the "server" side, every query recorded.

class _User {
  const _User(this.id, this.name);
  final int id;
  final String name;
}

class _FakeServer {
  _FakeServer() : users = [for (var i = 1; i <= 42; i++) _User(i, 'user$i')];

  final List<_User> users;
  final List<TomPageQuery> queries = [];
  Completer<void>? gate;
  Object? failNext;

  Future<TomPageResult<_User>> fetch(TomPageQuery query) async {
    queries.add(query);
    if (gate != null) await gate!.future;
    if (failNext != null) {
      final error = failNext!;
      failNext = null;
      throw error;
    }
    var rows = [
      for (final u in users)
        if (query.filter.isEmpty || u.name.contains(query.filter)) u,
    ];
    final sort = query.sort;
    if (sort != null) {
      rows.sort((a, b) {
        final c = sort.column == 'id'
            ? a.id.compareTo(b.id)
            : a.name.compareTo(b.name);
        return sort.ascending ? c : -c;
      });
    }
    final page = rows.skip(query.offset).take(query.pageSize).toList();
    return TomPageResult(page, total: rows.length);
  }
}

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

final _columns = [
  TomServerTableColumn<_User>(
    key: 'id',
    label: const Text('Id'),
    numeric: true,
    sortable: true,
    cell: (_, u) => Text('#${u.id}'),
  ),
  TomServerTableColumn<_User>(
    key: 'name',
    label: const Text('Name'),
    sortable: true,
    cell: (_, u) => Text(u.name),
  ),
];

void main() {
  late _FakeServer server;
  final key = GlobalKey<TomServerPagedTableState<_User>>();

  setUp(() => server = _FakeServer());

  Future<void> pump(WidgetTester tester, {int pageSize = 10}) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _host(
        TomServerPagedTable<_User>(
          key: key,
          fetcher: server.fetch,
          columns: _columns,
          pageSize: pageSize,
          filterDebounce: const Duration(milliseconds: 200),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('SPT-01: the first page and the total come from the server', (
    tester,
  ) async {
    await pump(tester);
    expect(server.queries.single, const TomPageQuery(page: 0, pageSize: 10));
    expect(find.text('#1'), findsOneWidget);
    expect(find.text('#10'), findsOneWidget);
    expect(find.text('#11'), findsNothing);
    expect(find.text('1–10 of 42'), findsOneWidget);
    expect(key.currentState!.pageCount, 5);
  });

  testWidgets('SPT-02: paging asks for the next and the previous page', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(server.queries.last.page, 1);
    expect(find.text('#11'), findsOneWidget);
    expect(find.text('11–20 of 42'), findsOneWidget);

    key.currentState!.goToPage(4);
    await tester.pumpAndSettle();
    expect(find.text('41–42 of 42'), findsOneWidget);
    final next = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.chevron_right),
    );
    expect(next.onPressed, isNull, reason: 'the last page has no next');

    await tester.tap(find.byTooltip('Previous page'));
    await tester.pumpAndSettle();
    expect(server.queries.last.page, 3);
  });

  testWidgets('SPT-03: a tap on a heading sorts on the server, from page 0', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Id'));
    await tester.pumpAndSettle();
    expect(server.queries.last.sort, const TomTableSort('id'));
    expect(server.queries.last.page, 0);

    await tester.tap(find.text('Id'));
    await tester.pumpAndSettle();
    expect(
      server.queries.last.sort,
      const TomTableSort('id', ascending: false),
    );
    expect(find.text('#42'), findsOneWidget);
    expect(find.text('#1'), findsNothing);
    final table = tester.widget<DataTable>(find.byType(DataTable));
    expect(table.sortColumnIndex, 0);
    expect(table.sortAscending, isFalse);
  });

  testWidgets('SPT-04: typing filters on the server after the debounce, and '
      'the total follows', (tester) async {
    await pump(tester);
    final before = server.queries.length;
    await tester.enterText(find.byType(TextField), 'user4');
    await tester.pump(const Duration(milliseconds: 100));
    expect(server.queries.length, before, reason: 'still debouncing');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(server.queries.last.filter, 'user4');
    expect(server.queries.last.page, 0);
    // user4, user40, user41, user42
    expect(find.text('1–4 of 4'), findsOneWidget);
    expect(find.text('user40'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nobody');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('No rows'), findsOneWidget);
    expect(find.text('0 of 0'), findsOneWidget);
  });

  testWidgets('SPT-05: sort and filter combine, and the page size is sent', (
    tester,
  ) async {
    await pump(tester);
    key.currentState!.filterBy('user1');
    await tester.pumpAndSettle();
    key.currentState!.sortBy(const TomTableSort('name', ascending: false));
    await tester.pumpAndSettle();
    key.currentState!.setPageSize(25);
    await tester.pumpAndSettle();
    expect(
      server.queries.last,
      const TomPageQuery(
        page: 0,
        pageSize: 25,
        sort: TomTableSort('name', ascending: false),
        filter: 'user1',
      ),
    );
    // user1, user10..user19: 11 rows.
    expect(find.text('1–11 of 11'), findsOneWidget);
  });

  testWidgets('SPT-06: the answer to an overtaken query is dropped', (
    tester,
  ) async {
    await pump(tester);
    server.gate = Completer<void>();
    key.currentState!.goToPage(1);
    await tester.pump();
    key.currentState!.goToPage(2);
    await tester.pump();
    server.gate!.complete();
    server.gate = null;
    await tester.pumpAndSettle();
    expect(key.currentState!.query.page, 2);
    expect(find.text('21–30 of 42'), findsOneWidget);
    expect(find.text('#21'), findsOneWidget);
  });

  testWidgets('SPT-07: a failed fetch shows the error and retries', (
    tester,
  ) async {
    server.failNext = StateError('server down');
    await pump(tester);
    expect(find.textContaining('server down'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('1–10 of 42'), findsOneWidget);
  });
}
