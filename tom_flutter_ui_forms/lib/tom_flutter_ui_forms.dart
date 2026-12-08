/// Tom Flutter UI Forms — the declarative form system and the widget base it
/// stands on.
///
/// The part of `tom_flutter_ui` an application takes when it needs forms but
/// not the rest of the widget kit, as a package of its own: it stands on
/// `tom_core_kernel_base` and resolves none of `tom_core_kernel`'s token
/// handling (`tom_crypto`, `pointycastle`, `asn1lib`, `dart_jsonwebtoken`).
/// `tom_flutter_ui` depends on this package and re-exports all of it.
///
/// ```dart
/// import 'package:tom_flutter_ui_forms/tom_flutter_ui_forms.dart';
/// ```
///
/// > **Work in progress — unstable API.** This package is under active
/// > development and not yet stable; the version number is a publishing counter
/// > and carries no promise about API maturity.
///
/// ## The units
///
/// | Unit | What it is | Start at |
/// | ---- | ---------- | -------- |
/// | `widget_base` | The base chain and the identity / resource / authorization plumbing every Tom widget inherits. | [TomNodeBase], [TomFamilyBase] |
/// | `forms` | The form and field runtime: typed observable fields, validation, layout separation. | [TomForm] |
/// | `actions` | The action runtime — business logic with typed context, authorization and undo. | [TomAction], [TomActionController] |
/// | `groups` | `tomGroup` collective visibility control over whole UI regions. | [TomWidgetMixin], [TomAuthorizationGroup] |
/// | `resource_auth` | Colour, icon and config resolution. | [TomUIColors], [TomUIIcons], [TomConfigProvider] |
/// | `theme` | Theming and style variants. | [TomTheme] |
/// | `kernel_types` | The one bridge to the kernel: every kernel type named in a public signature here. | [TomScope], [TomAuthState] |
///
/// ## Documentation
///
/// The units are documented with `tom_flutter_ui`: its `doc/README.md`
/// indexes the module references (`doc/forms.md`, `doc/widget_base.md`, ...)
/// and the API summaries under `doc/api/`.
library;

export 'src/actions/actions.dart';
export 'src/forms/tom_forms.dart';
export 'src/groups/groups.dart';
export 'src/kernel_types.dart';
export 'src/resource_auth/resource_auth.dart';
export 'src/theme/theme.dart';
export 'src/widget_base/widget_base.dart';
