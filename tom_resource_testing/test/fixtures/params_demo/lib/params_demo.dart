// A fixture of the coverage check: the parameters a text reads (its loop
// variables are none), a parameter a call passes beside its map (`count`),
// and a wrapper that reads no text (its element needs no entry).
class Msg {
  const Msg(this.id, {this.params = const {}});

  final String id;
  final Map<String, Object?> params;
}

class Count {
  const Count(this.id, this.count, {this.params = const {}});

  final String id;
  final int count;
  final Map<String, Object?> params;
}

class TomSegmentedButton {
  const TomSegmentedButton({required this.tomId});

  final String tomId;
}

// `%{for name in ${names}}` reads `names`; `name` and `nameLast` are its own.
const list = Msg('people.namesMessage.text', params: {'names': <String>[]});

// The count call passes `count` itself.
const counted = Count('people.countMessage', 3, params: {'group': 'a'});

// A segmented button reads no text: no entry for its element.
const select = TomSegmentedButton(tomId: 'people.kindSelect');
