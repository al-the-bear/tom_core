#!/usr/bin/env bash
#
# Builds a minimal web application that takes only tom_flutter_ui_forms, and
# reports the packages it resolves.
#
#   tom_flutter_ui_forms/tool/check_web_build.sh [--package <name>]
#
# The application (`tool/web_consumer_main.dart`) is generated into the
# package's `build/web_consumer/` (gitignored), removed afterwards. Its
# `flutter pub deps --no-dev` is what a forms-only consumer resolves: the
# script prints the count and fails when it lists `tom_crypto`,
# `pointycastle`, `asn1lib` or `dart_jsonwebtoken`, then runs
# `flutter build web`. `--package tom_flutter_ui` builds the same application
# on tom_flutter_ui instead, for comparison.
set -euo pipefail

cd "$(dirname "$0")/.."
package="tom_flutter_ui_forms"
if [ "${1:-}" = "--package" ]; then package="$2"; fi
out="build/web_consumer"
rm -rf "$out"
trap 'rm -rf "$out"' EXIT
flutter create --platforms=web --project-name web_consumer "$out" > /dev/null
cat > "$out/pubspec.yaml" <<YAML
name: web_consumer
publish_to: none
environment:
  sdk: ^3.11.0
dependencies:
  flutter:
    sdk: flutter
  $package:
    path: ../../../$package
YAML
sed "s#package:tom_flutter_ui_forms/tom_flutter_ui_forms.dart#package:$package/$package.dart#" \
  tool/web_consumer_main.dart > "$out/lib/main.dart"
rm -rf "$out/test"
(cd "$out" && flutter pub get > /dev/null)
deps=$(cd "$out" && flutter pub deps --no-dev --style=list)
count=$(echo "$deps" | grep -c '^- ' || true)
echo "web_consumer on $package: $count packages in its closure (no dev)"
forbidden=$(echo "$deps" | grep -E '^- (tom_crypto|pointycastle|asn1lib|dart_jsonwebtoken) ' || true)
status=0
if [ -n "$forbidden" ]; then
  echo "  crypto or JWT packages:"; echo "$forbidden" | sed 's/^/    /'
  [ "$package" = "tom_flutter_ui_forms" ] && status=1
else
  echo "  no crypto or JWT package"
fi
echo "flutter build web:"
if (cd "$out" && flutter build web > build.log 2>&1); then
  echo "  ok"
else
  echo "  FAILED"; tail -20 "$out/build.log"; status=1
fi
exit "$status"
