@TestOn('browser')
library;

import 'package:test/test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

/// The browser arm of the timezoned module's conditional import, run where it
/// is selected: compiled to JavaScript (`dart test -p chrome`) and to
/// WebAssembly (`dart test -p chrome -c dart2wasm`). Both builds take the
/// `dart.library.js_interop` arm and fetch the database over the network; the
/// VM suite cannot see that arm at all, so this is the test that would notice
/// a WebAssembly build falling back to the embedded copy or failing to load.
void main() {
  test('the browser loads the time-zone database over the network', () async {
    final count = await tomSetupTimezones();
    expect(count, greaterThan(300));
  });

  test('the synchronous entry point refuses in the browser', () {
    expect(tomSetupTimezonesSync, throwsStateError);
  });
}
