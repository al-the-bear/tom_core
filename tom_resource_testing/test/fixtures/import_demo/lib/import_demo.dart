// A fixture of the coverage check: texts that import other elements of the
// same file (`@{..x}`, `@{...x}`).
class Msg {
  const Msg(this.id, {this.params = const {}});

  final String id;
  final Map<String, Object?> params;
}

const filter = Msg(
  'results.filterMessage.text',
  params: {'count': 0, 'query': ''},
);
const whole = Msg('results.wholeMessage.text');
