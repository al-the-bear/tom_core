// The application `tool/check_web_build.sh` builds for the web.
//
// It takes only `tom_flutter_ui_forms`, so its build compiles the whole barrel
// for the browser, and its `flutter pub deps --no-dev` is the closure a
// forms-only consumer resolves.
import 'package:flutter/material.dart';
import 'package:tom_flutter_ui_forms/tom_flutter_ui_forms.dart';

void main() {
  final name = TomFormStringInput('name', 'Ada', labelTextOverride: 'Name');
  final rule = TomValidators.compose<String>([
    TomValidators.required(),
    TomValidators.minLength(2),
  ]);
  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: FutureBuilder(
            future: Future.value(rule(name.get())),
            builder: (context, result) =>
                Text('${name.labelText}: ${name.get()} (${result.data})'),
          ),
        ),
      ),
    ),
  );
}
