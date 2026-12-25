/// The user editor — a `TomForm` bound to a [UserDraft], rendering the right
/// field set for create vs. edit.
///
/// On **create** the admin enters username + password + profile (the fields
/// `CreateUserRequest` carries). On **edit** the username is a stable key
/// (rendered read-only) and there is no password (the seam exposes no
/// password-change), so the form shows username (read-only) + profile + status
/// + the stored language and country.
/// [UserForm.editableFields] returns the ordered subset the screen lays out, so
/// a single
/// bound form drives both flows.
library;

import 'package:material_ui/material_ui.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../domain/admin_drafts.dart';

/// A bound editor for a [UserDraft], in create or edit mode.
@tomReflector
class UserForm extends TomForm<UserDraft> {
  /// Creates the form. When [isCreate] is false the username is read-only and
  /// the password field is dropped from [editableFields].
  UserForm({this.isCreate = true}) : super(formId: 'user');

  /// Whether the form is creating a new account (vs. editing an existing one).
  final bool isCreate;

  /// Login name — editable on create, read-only (stable key) on edit. Label
  /// resolves from `user.username.label` in the installed console bundle.
  late final TomFormStringInput username;

  /// Initial password — shown on create only. The form reflects over *all*
  /// declared fields when it validates, so the required rule is applied only in
  /// create mode; on edit the field is unrendered and must not block the save.
  late final TomFormStringInput password;

  /// Human-facing name.
  late final TomFormStringInput displayName;

  /// Contact email.
  late final TomFormStringInput email;

  /// Account status — a dropdown over the wire tokens; edit only.
  late final TomFormStringDropdown status;

  /// The account's stored language — a code such as `de`, empty for none.
  /// Edit only, like [status]: `CreateUserRequest` carries no language, so an
  /// account starts with no preference.
  ///
  /// A text field rather than a dropdown of the languages some server ships:
  /// which bundles exist is each server's business (the ops digest has two),
  /// and the reader degrades a language it has no text for to its default, so
  /// the console checks only that the value has the shape of a code.
  late final TomFormStringInput language;

  /// The country narrowing [language] — a code such as `AT`, empty for none.
  late final TomFormStringInput country;

  /// The fields the screen renders, in order, for the current mode.
  List<TomField<dynamic>> get editableFields => [
    username,
    if (isCreate) password,
    displayName,
    email,
    if (!isCreate) status,
    if (!isCreate) language,
    if (!isCreate) country,
  ];

  /// Creates the fields (implementation half of the three-part split, G-UI-5).
  /// The status source is built here — after login installs the console bundle
  /// — so its option labels render the server-delivered `user.status.<token>`
  /// text (G-RES-5) rather than any hardcoded string.
  @override
  void createFormElements() {
    username = TomFormStringInput(
      'username',
      '',
      form: this,
      authorizer: TomAuthorizer.fixed(
        isCreate ? TomAuthState.full : TomAuthState.read,
      ),
      validators: [TomValidators.required()],
    );
    password = TomFormStringInput(
      'password',
      '',
      form: this,
      obscureText: true,
      validators: isCreate ? [TomValidators.required()] : const [],
    );
    displayName = TomFormStringInput(
      'displayName',
      '',
      form: this,
      validators: [TomValidators.required()],
    );
    email = TomFormStringInput(
      'email',
      '',
      form: this,
      keyboardType: TextInputType.emailAddress,
    );
    status = TomFormStringDropdown(
      'status',
      'active',
      form: this,
      source: _statusSource(),
    );
    // Both optional: empty is "no preference" and must pass. Either case is
    // accepted because the server normalises it (`normaliseStoredLocale`).
    language = TomFormStringInput(
      'language',
      '',
      form: this,
      validators: [
        TomValidators.pattern(
          RegExp(r'^\s*([A-Za-z]{2,3})?\s*$'),
          errorKey: 'error.language',
        ),
      ],
    );
    country = TomFormStringInput(
      'country',
      '',
      form: this,
      validators: [
        TomValidators.pattern(
          RegExp(r'^\s*([A-Za-z]{2})?\s*$'),
          errorKey: 'error.country',
        ),
      ],
    );
  }
}

/// The two account-status options, valued by the wire token the DTO stores and
/// labelled from the installed console bundle (`user.status.active` /
/// `user.status.suspended`, G-RES-5). Built when the form's field is created —
/// i.e. after the session installs the server-sent bundle — so the options
/// render server-delivered text rather than any hardcoded string.
TomSelectableSource<String> _statusSource() => TomStaticSelectableSource([
  TomSelectableItem<String>(
    value: 'active',
    label: TomCtr.text('user.status.active'),
  ),
  TomSelectableItem<String>(
    value: 'suspended',
    label: TomCtr.text('user.status.suspended'),
  ),
]);
