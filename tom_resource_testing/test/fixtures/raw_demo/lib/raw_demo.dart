// A fixture of the coverage check: raw texts (`@raw:`) are shown as written,
// so their `${name}` and `@{..x}` are no markers.
class Msg {
  const Msg(this.id, {this.params = const {}});

  final String id;
  final Map<String, Object?> params;
}

// A raw text is not compared with the parameters a call passes.
const help = Msg('help.formatText.label', params: {'count': 0});
const helpPlain = Msg('help.formatText.label', params: {});

// `@@raw:` is a normal text: its `${count}` is a placeholder the call lacks.
const escaped = Msg('help.escapedText.label', params: {});
