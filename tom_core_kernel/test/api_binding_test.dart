/// A protocol binding's declaration ([TomApiBinding]): what it is bound to,
/// its derived names, and the declarations a server could not serve, each
/// refused under its key.
///
/// What a server makes of a binding — the second route, the statuses, the
/// `If-Match` — is tom_core_server's (`protocol_binding_test.dart`).
library;

import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomException>().having((e) => e.key, 'key', key));

TomApiBinding _put({
  int status = 204,
  bool Function(Object?)? created,
  String? location = '/v1/things/{id}',
}) => TomApiBinding(
  method: TomHttpMethod.put,
  uri: '/v1/things/{id}',
  status: status,
  created: created,
  location: location,
);

void main() {
  group('TomApiBinding', () {
    test('AB-1: a binding given to an endpoint belongs to it, and its '
        'operation id is the endpoint id followed by the method', () {
      final binding = _put(created: (_) => true);
      final endpoint = TomApiEndpoint<Object, Object>(
        id: 'saveThing',
        uri: '/saveThing',
        method: TomHttpMethod.post,
        bindings: [binding],
      );
      expect(endpoint.bindings, [binding]);
      expect(identical(binding.endpoint, endpoint), isTrue);
      expect(binding.operationId, 'saveThingPut');
      expect(binding.answersWithBody, isTrue);
      expect(binding.problemJson, isTrue);
      expect(binding.produces, TomMimeType.json);
    });

    test('AB-2: an explicit id names the operation; a 204 binding without '
        'created answers no body', () {
      final binding = TomApiBinding(
        method: TomHttpMethod.delete,
        uri: '/v1/things/{id}',
        id: 'deleteThingResource',
        status: 204,
      );
      TomApiEndpoint<Object, Object>(
        id: 'deleteThing',
        method: TomHttpMethod.post,
        bindings: [binding],
      );
      expect(binding.operationId, 'deleteThingResource');
      expect(binding.answersWithBody, isFalse);
    });

    test('AB-3: a binding of no endpoint is refused under '
        'apis.binding.endpoint_not_set', () {
      expect(
        () => _put().endpoint,
        _throwsKey('apis.binding.endpoint_not_set'),
      );
    });

    test('AB-4: one binding given to two endpoints is refused under '
        'apis.binding.already_bound', () {
      final binding = _put();
      TomApiEndpoint<Object, Object>(
        id: 'first',
        method: TomHttpMethod.post,
        bindings: [binding],
      );
      expect(
        () => TomApiEndpoint<Object, Object>(
          id: 'second',
          method: TomHttpMethod.post,
          bindings: [binding],
        ),
        _throwsKey('apis.binding.already_bound'),
      );
    });

    test('AB-5: declarations a server could not serve are refused under '
        'apis.binding.invalid', () {
      final refusals = <String, TomApiBinding Function()>{
        'relative uri': () =>
            TomApiBinding(method: TomHttpMethod.get, uri: 'things'),
        'OPTIONS': () =>
            TomApiBinding(method: TomHttpMethod.options, uri: '/things'),
        'ALL': () => TomApiBinding(method: TomHttpMethod.all, uri: '/things'),
        'status 302': () => TomApiBinding(
          method: TomHttpMethod.get,
          uri: '/things',
          status: 302,
        ),
        '201 without location': () => _put(status: 201, location: null),
        'created without location': () =>
            _put(created: (_) => true, location: null),
      };
      refusals.forEach((name, declare) {
        expect(declare, _throwsKey('apis.binding.invalid'), reason: name);
      });
    });
  });
}
