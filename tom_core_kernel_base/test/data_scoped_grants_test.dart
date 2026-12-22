/// Data-scoped grants: the binding language — one value, `*`, a set, one
/// comparison or a closed range per parameter — parsed against the
/// parameter's declared type, evaluated in the principal's access check, and
/// the conformance table every evaluator answers alike.
library;

import 'package:test/test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

final _orders = TomParameterizedResourceKey('orders', [
  TomResourceParameter.enumeration('region', ['north', 'east', 'south']),
  TomResourceParameter.decimal('amount'),
]);

Matcher _refusedWith(String key) => throwsA(
  isA<TomDataScopedGrantException>().having((e) => e.key, 'key', key),
);

void main() {
  setUp(TomDataScopedKeys.reset);
  tearDown(TomDataScopedKeys.reset);

  group('the conformance table', () {
    setUp(() {
      for (final declaration in TomDataScopedGrantConformance.declarations) {
        TomDataScopedKeys.declare(declaration);
      }
    });

    for (final (index, conformance)
        in TomDataScopedGrantConformance.cases.indexed) {
      test('DS-C${index + 1}: $conformance', () {
        if (conformance.refusedWith != null) {
          expect(
            () => TomDataScopedGrant.parse(conformance.grant),
            _refusedWith(conformance.refusedWith!),
          );
          return;
        }
        final grant = TomDataScopedGrant.parse(conformance.grant);
        expect(grant.covers(conformance.values), conformance.permitted);
        final aci = TomAccessControlInformation(
          dataScopedGrants: [conformance.grant],
        );
        expect(
          aci.holdsDataScopedKey(grant.key, conformance.values),
          conformance.permitted,
        );
      });
    }
  });

  group('the access check', () {
    setUp(() => TomDataScopedKeys.declare(_orders));

    test('DS-1: amount=8000 is permitted under amount:<=10000, amount=12000 '
        'is refused', () {
      final aci = TomAccessControlInformation(
        dataScopedGrants: ['orders.region:*.amount:<=10000'],
      );
      expect(
        aci.holdsDataScopedKey('orders', {'region': 'north', 'amount': 8000}),
        isTrue,
      );
      expect(
        aci.holdsDataScopedKey('orders', {'region': 'north', 'amount': 12000}),
        isFalse,
      );
    });

    test('DS-2: region=east is permitted under {north,east,south}', () {
      final aci = TomAccessControlInformation(
        dataScopedGrants: ['orders.region:{north,east,south}.amount:*'],
      );
      expect(
        aci.holdsDataScopedKey('orders', {'region': 'east', 'amount': 1}),
        isTrue,
      );
    });

    test('DS-3: any of the principal\'s grants for the key may cover the '
        'values; a grant of another key or one that does not parse covers '
        'nothing', () {
      final aci = TomAccessControlInformation(
        dataScopedGrants: [
          'orders.region:north.amount:<=100',
          'orders.region:south.amount:*',
          'orders.region:west.amount:*',
          'invoices.customer:acme',
        ],
      );
      bool holds(String region, int amount) => aci.holdsDataScopedKey(
        'orders',
        {'region': region, 'amount': amount},
      );
      expect(holds('north', 50), isTrue);
      expect(holds('north', 500), isFalse);
      expect(holds('south', 500), isTrue);
      expect(holds('east', 1), isFalse);
    });

    test('DS-4: a resource-key grant of the key itself binds no parameter', () {
      for (final keys in [
        ['orders'],
        ['*'],
      ]) {
        final aci = TomAccessControlInformation(resourceKeys: keys);
        expect(
          aci.holdsDataScopedKey('orders', {'region': 'east', 'amount': 9e9}),
          isTrue,
          reason: '$keys',
        );
      }
      final none = TomAccessControlInformation(resourceKeys: ['orders.x']);
      expect(
        none.holdsDataScopedKey('orders', {'region': 'east', 'amount': 1}),
        isFalse,
      );
    });

    test('DS-5: a check of an undeclared key, without a value or with a value '
        'outside its type is refused whatever is granted', () {
      final aci = TomAccessControlInformation(resourceKeys: ['*']);
      expect(
        () => aci.holdsDataScopedKey('customers', {}),
        _refusedWith('security.data_scoped_grant.undeclared_key'),
      );
      expect(
        () => aci.holdsDataScopedKey('orders', {'region': 'east'}),
        _refusedWith('security.data_scoped_grant.invalid_value'),
      );
      expect(
        () => aci.holdsDataScopedKey('orders', {'region': 'west', 'amount': 1}),
        _refusedWith('security.data_scoped_grant.invalid_value'),
      );
      expect(
        () =>
            aci.holdsDataScopedKey('orders', {'region': 'east', 'amount': 'x'}),
        _refusedWith('security.data_scoped_grant.invalid_value'),
      );
    });

    test(
      'DS-6: the completed ACI keeps the principal\'s data-scoped grants',
      () {
        final completed = TomAccessControlDefinition().completeFromDefinition(
          TomAccessControlInformation(
            dataScopedGrants: ['orders.region:north.amount:*'],
          ),
        );
        expect(completed.dataScopedGrants, ['orders.region:north.amount:*']);
      },
    );
  });

  group('parsing', () {
    test('DS-7: an invalid binding is refused at parse time', () {
      for (final grant in [
        'orders.region:<=north.amount:*',
        'orders.region:west.amount:*',
        'orders.region:*.amount:5000..1000',
      ]) {
        expect(
          () => TomDataScopedGrant.parse(grant, _orders),
          _refusedWith('security.data_scoped_grant.invalid_binding'),
          reason: grant,
        );
      }
    });

    test('DS-7b: a grant that leaves a parameter unbound, binds one twice or '
        'binds an undeclared one is refused at parse time', () {
      for (final grant in [
        'orders.region:north',
        'orders.region:north.amount:*.amount:1',
        'orders.region:north.amount:*.colour:red',
      ]) {
        expect(
          () => TomDataScopedGrant.parse(grant, _orders),
          _refusedWith('security.data_scoped_grant.invalid_grant'),
          reason: grant,
        );
      }
    });

    test('DS-8: a grant reads back as its text, parameters in declaration '
        'order', () {
      final grant = TomDataScopedGrant.parse(
        'orders.amount:1000.50..5000.region:{north,east}',
        _orders,
      );
      expect(grant.text, 'orders.region:{north,east}.amount:1000.50..5000');
      expect(grant.bindings['amount'], isA<TomRangeBinding>());
      expect(grant.bindings['region'], isA<TomSetBinding>());
      expect(TomDataScopedGrant.parse(grant.text, _orders).text, grant.text);
    });

    test('DS-9: the declaration reads as the manifest writes it, and refuses '
        'what it cannot declare', () {
      expect(_orders.declaration, 'orders.{region}.{amount}');
      expect(
        () => TomResourceParameter(
          'region',
          TomResourceParameterType.enumeration,
        ),
        _refusedWith('security.data_scoped_grant.invalid_declaration'),
      );
      expect(
        () => TomParameterizedResourceKey('orders', [
          TomResourceParameter.integer('n'),
          TomResourceParameter.integer('n'),
        ]),
        _refusedWith('security.data_scoped_grant.invalid_declaration'),
      );
      expect(
        () => TomParameterizedResourceKey('orders.*', [
          TomResourceParameter.integer('n'),
        ]),
        _refusedWith('security.data_scoped_grant.invalid_declaration'),
      );
    });

    test('DS-10: a date check value may be a DateTime, its calendar date', () {
      final key = TomParameterizedResourceKey('invoices', [
        TomResourceParameter.date('created'),
      ]);
      final grant = TomDataScopedGrant.parse(
        'invoices.created:<2026-01-01',
        key,
      );
      expect(grant.covers({'created': DateTime(2025, 12, 31, 23, 59)}), isTrue);
      expect(grant.covers({'created': DateTime(2026)}), isFalse);
    });
  });
}
