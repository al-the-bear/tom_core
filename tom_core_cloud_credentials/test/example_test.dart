import 'package:test/test.dart';

import '../example/cloud_credentials_example.dart' as example;

void main() {
  test('the example runs with all its checks holding', () async {
    await expectLater(example.main(), completes);
  });
}
