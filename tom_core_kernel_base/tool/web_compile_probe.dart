// The entry point the build profiles `web-js` and `web-wasm` compile for the
// web (`buildkit :build --profile web-js`, `--profile web-wasm`).
//
// It imports the whole base barrel and calls the parts that carry
// platform-specific data, so a compile of it fails when anything the
// barrel reaches cannot run in a browser: the text language's number and
// date functions (`package:intl`'s locale data) and the time-zone module
// (the web loader of the database).
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

Future<void> main() async {
  await tomSetupTimezones();
  final text = TomTextTemplate.renderText(
    r"${amount|currency:EUR} · ${at|zone:'Europe/Berlin'|dateTime:short} "
    r'· ${share|percent} · ${count|number}',
    params: {
      'amount': 1234.5,
      'at': DateTime.utc(2026, 3, 9, 14, 5),
      'share': 0.25,
      'count': 1200,
    },
    language: 'de',
  );
  print(text);
}
