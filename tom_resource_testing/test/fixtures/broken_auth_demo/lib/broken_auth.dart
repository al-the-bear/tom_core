// A fixture: read as text by the authorization coverage check, never compiled.
import 'package:flutter/widgets.dart';

Widget build(String kind) => Column(
  children: [
    // Declared and clean.
    TomTextButton(tomId: 'panel.okButton'),
    // Not declared: undeclared.
    TomTextButton(tomId: 'panel.saveButton'),
    // A text needs no declaration.
    TomText(tomId: 'panel.titleText'),
    // Declared with an unknown grade, an unknown tag, tags that are no list.
    TomTextButton(tomId: 'panel.openButton'),
    TomTextButton(tomId: 'panel.deleteButton'),
    TomTextButton(tomId: 'panel.copyButton'),
    // An interpolated id, and an id naming the package.
    TomTextButton(tomId: 'panel.${kind}Button'),
    TomTextButton(tomId: 'broken_auth_demo.panel.okButton'),
  ],
);

void actions() {
  // Declared: the element is the id without its key.
  final a = Msg('actions.runAction.label');
  // Not declared.
  final b = Msg('actions.stopAction.label');
  // A comment holding tomId: 'panel.commentedButton' is not a use.
}
