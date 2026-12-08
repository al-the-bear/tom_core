// A fixture of the coverage check: form fields are found by their
// constructor (first argument, under the form's `formId`) and their entries
// are checked against tom_flutter_ui's form-field catalogue by class.
import 'package:flutter/widgets.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

class CustomerForm extends TomForm<Customer> {
  CustomerForm() : super(formId: 'customer');

  late final name = TomFormStringInput(
    'name',
    '',
    form: this,
    params: {'kind': 'customer'},
  );

  late final birthday = TomFormDateTextInput('birthday', null, form: this);

  // Built by the family: the entry is checked against the keys of both
  // classes the method builds.
  late final email = TomFormFieldFamily.cupertino.stringInput(
    'email',
    '',
    form: this,
  );

  late final kind = TomFormEnumDropdown<CustomerKind>(
    'kind',
    CustomerKind.person,
    form: this,
  );
}

// A call named like a family method that builds no field (no form, no
// formId): not a field, and not reported.
String cityOf(Map<String, String> cities) => Lookup(cities).lookup('city');

class AddressList {
  Widget toolbar(TomListForm list) =>
      TomListFormToolbar(tomId: 'addressesList', listForm: list);
}

// No literal formId in the class: the check cannot place its fields.
class LooseForm extends TomForm<Customer> {
  LooseForm(String id) : super(formId: id);

  late final note = TomFormStringInput('note', '', form: this);
}
