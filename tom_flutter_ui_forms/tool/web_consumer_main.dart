// The application the build profile `web-consumer` builds for the web
// (`buildkit :build --profile web-consumer`).
//
// It takes only `tom_flutter_ui_forms`, so its build compiles the whole barrel
// for the browser, and its `flutter pub deps --no-dev` is the closure a
// forms-only consumer resolves. It uses what a settings screen takes from the
// package: a field built through `TomFormFieldFamily`, its validation, and a
// caption from `TomFormLabels`.
import 'package:material_ui/material_ui.dart';
import 'package:tom_flutter_ui_forms/tom_flutter_ui_forms.dart';

void main() {
  final name = TomFormFieldFamily.material.stringInput(
    'name',
    'Ada',
    labelTextOverride: 'Name',
  );
  final rule = TomValidators.compose<String>([
    TomValidators.required(),
    TomValidators.minLength(2),
  ]);
  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FutureBuilder(
                future: Future.value(rule(name.get())),
                builder: (context, result) =>
                    Text('${name.labelText}: ${name.get()} (${result.data})'),
              ),
              TextButton(
                onPressed: () {},
                child: Text(TomFormLabels.save(null)),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
