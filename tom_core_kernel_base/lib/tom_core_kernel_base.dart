/// Tom Core Kernel Base — the part of the Tom Core kernel a user interface
/// takes: observables, text resources and their text language, scopes, the
/// authorization model, the file-transfer contract, the exception base, the
/// reflector and the JSON converter the observables use, and the
/// timezone-aware instants.
///
/// It depends on no token handling, no HTTP client of its own and no
/// `dart:io`, so a package that needs only these types (a forms package, a
/// settings screen) resolves none of the kernel's crypto and JWT stack.
/// `tom_core_kernel` depends on this package and re-exports all of it, so a
/// package that imports the kernel's barrel sees the same types:
///
/// ```dart
/// import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';
/// ```
///
/// Like the kernel's barrel, it re-exports `tom_basics` and `tom_reflection`.
library;

export 'package:tom_basics/tom_basics.dart';
export 'package:tom_reflection/tom_reflection.dart';
export 'package:tom_reflection/generated.dart';
export 'src/tombase/context/tenant_context.dart';
export 'src/tombase/http_connection/file_transfer.dart';
export 'src/tombase/http_connection/mimetypes.dart';
export 'src/tombase/http_connection/server_call_error.dart';
export 'src/tombase/json/json_serializable.dart';
export 'src/tombase/json/map_merge_and_process.dart';
export 'src/tombase/little_things/exception_base.dart';
export 'src/tombase/little_things/formatting.dart';
export 'src/tombase/little_things/little_things.dart';
export 'src/tombase/observable/tom_observable.dart';
export 'src/tombase/observable/tom_observable_enum.dart';
export 'src/tombase/observable/tom_observable_objects.dart';
export 'src/tombase/reflection/reflection.dart';
export 'src/tombase/reflection/reflection_info.dart';
export 'src/tombase/resources/device_time_zone.dart';
export 'src/tombase/resources/tom_resource_context.dart';
export 'src/tombase/resources/tom_resource_hierarchy.dart';
export 'src/tombase/resources/tom_resource_provider.dart';
export 'src/tombase/resources/tom_resource_source.dart';
export 'src/tombase/resources/tom_text_functions.dart';
export 'src/tombase/resources/tom_text_template.dart';
export 'src/tombase/resources/tom_texts.dart';
export 'src/tombase/scope_ids/scope_ids.dart';
export 'src/tombase/security/access_controls.dart';
export 'src/tombase/security/catalogue_authorization.dart';
export 'src/tombase/security/data_scoped_grants.dart';
export 'src/tombase/security/item_permissions.dart';
export 'src/tombase/security/resource_role_authorization.dart';
export 'src/tombase/security/server_principal.dart';
export 'src/tombase/security/step_up_demand.dart';
export 'src/tombase/security/tom_authorization.dart';
export 'src/tombase/security/user_principal_aci.dart';
export 'src/tombase/timezoned/date_timestamp.dart';
export 'src/tombase/timezoned/timezones.dart';
