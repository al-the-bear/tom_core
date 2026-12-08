#!/usr/bin/env bash
#
# Compiles the kernel's slim base for the web, with dart2js and with dart2wasm.
#
#   tom_core_kernel_base/tool/check_web_compile.sh
#
# The base is what a browser application takes when it needs only the client
# surface: it must build for the web with no help.
# Nothing in the test suite runs on the web, so a library that reaches
# `dart:io`, or a dependency without a web implementation, passes every suite
# and breaks only the first web build that imports it. This script compiles
# `tool/web_compile_probe.dart`, which imports the whole barrel, both ways,
# and exits non-zero when either compile fails. The output goes to the
# package's `build/web_compile/` (gitignored) and is removed afterwards.
set -euo pipefail

cd "$(dirname "$0")/.."
out="build/web_compile"
mkdir -p "$out"
trap 'rm -rf "$out"' EXIT

status=0
echo "dart2js:"
if dart compile js -O2 -o "$out/probe.js" tool/web_compile_probe.dart; then
  echo "  ok"
else
  echo "  FAILED"
  status=1
fi
echo "dart2wasm:"
if dart compile wasm -o "$out/probe.wasm" tool/web_compile_probe.dart; then
  echo "  ok"
else
  echo "  FAILED"
  status=1
fi
exit "$status"
