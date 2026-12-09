#!/usr/bin/env bash
# Regenerate this project's reflection metadata — without it,
# ClassMirror/InstanceMirror construction throws "Reflection has not been
# initialized". Two roots, both configured in build.yaml:
#
#   test/fixtures/reflection_fixture.dart
#     → test/fixtures/reflection_fixture.reflection.dart, for the test suite.
#   example/example_reflection.dart
#     → example/example_reflection.reflection.dart, for every example that
#       needs a reflector — the two-node cluster demonstration and the endpoints
#       example's file slot. One root for all of them: an example cannot borrow
#       the test fixture's, and a second root would generate a further seed
#       (about 0.4 MB) holding again the classes no segment holds.
#   lib/src/tom_core_server.reflection_segment.dart (+ .manifest.yaml)
#     → the package's reflection segment (reflection_segment: true), the
#       reflection data of its own classes. Both seeds above, and every seed of
#       a package that reaches tom_core_server, link against it and hold only
#       the classes no segment holds.
#
# Runs flag-free: the generator scans the current project only (framework
# default scan '.', non-recursive), so no --nested and no workspace registry
# are needed.
#
# Run from the project root:
#   ./reflection_generation.sh
#
# Verify instead of regenerate — fails, naming the file, if the committed
# output no longer matches its source (drift that a clean analyze and a
# green suite do not reveal):
#   ./reflection_generation.sh --check
set -e
cd "$(dirname "$0")"
# With TOM_REFLECTION_GENERATOR set to an executable, run that instead of
# `dart run`: the same generator compiled ahead of time, which the seed sweep
# (tool/sweep_reflection_seeds.py) builds and sets. Unset, the generator runs
# through `dart run`.
if [ -n "${TOM_REFLECTION_GENERATOR:-}" ]; then
  exec "$TOM_REFLECTION_GENERATOR" "$@"
fi
# Resolve the Dart SDK: an explicit $DART wins, otherwise `dart` from PATH.
# Why no baked-in SDK path: the fleet's hosts install Dart in different places,
# so any absolute default is wrong on most of them and fails with a bare "no
# such file or directory" quoting a path the reader has never seen. Failing
# loudly, with the remedy in the message, is cheaper than guessing.
DART="${DART:-$(command -v dart || true)}"
if [ -z "$DART" ]; then
  echo "reflection_generation.sh: no 'dart' found on PATH." >&2
  echo "  Install the Dart or Flutter SDK and put its bin/ on PATH, or rerun as:" >&2
  echo "    DART=/path/to/dart $0" >&2
  exit 1
fi
"$DART" run tom_reflection_generator "$@"
