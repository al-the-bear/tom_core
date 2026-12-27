/// A section number (`§12`) names the document it belongs to: a bare one
/// points into whichever document the writer had open, and a reader of the
/// package cannot tell which.
///
/// The rule and its exemptions are stated once, in
/// `tom_ai/core/tool/check_section_refs.py`, which `check_gates.py` runs over
/// the whole repository. This suite runs that checker over this package, so a
/// regression fails here, in the ordinary test run of the package that
/// introduced it. That shipped artefacts read as-is (no work-item pointers, no
/// history narration) is the rule `docs.as-is` of `buildkit :check`.
library;

import 'package:flutter_test/flutter_test.dart';

import '../../tool/package_gate.dart';

void main() {
  test('every section reference names its document', () {
    final result = runPackageGate('check_section_refs');
    expect(
      result.faults,
      0,
      reason:
          'Name the document a section number belongs to, in the same '
          'comment:\n${result.output}',
    );
  });
}
