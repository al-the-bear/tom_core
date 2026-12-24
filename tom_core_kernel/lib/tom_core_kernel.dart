/// Tom Core Kernel — the platform-neutral foundation of the Tom stack.
///
/// Modules that assume no server, no Flutter and no database:
/// dependency lookup, the execution context and its zone values, observables,
/// the security model — principals, grants and the access-control meet —
/// resources, settings and preferences, scheduling and the clock a test
/// installation controls, metrics, reflection,
/// logging, JSON, timezone-aware instants and shutdown coordination. `tom_core_server` and
/// `tom_flutter_ui` are built on it and neither is needed to use it.
///
/// Everything platform-neutral is exported from this one library — including
/// the `tom_basics` and `tom_crypto` surfaces it re-exports — so a single
/// import reaches all of it:
///
/// ```dart
/// import 'package:tom_core_kernel/tom_core_kernel.dart';
/// ```
///
/// The library compiles for the web: nothing it reaches imports `dart:io`
/// (`test/web_barrel_test.dart` holds it to that). What needs a filesystem or
/// operating-system signals — the file-backed job store, lease lock and log
/// replay store, the signal-driven shutdown coordinator, the file guard and
/// the file resource source — is in `tom_core_kernel_io.dart`, which native
/// code imports beside this one.
///
/// On a platform with `dart:io` this library also exports
/// `tom_core_kernel_io.dart`, through a conditional export whose web branch is
/// empty: released `tom_core_server` versions name `tomShutdownCleanup`
/// through this library alone, and pub combines them with every 1.x kernel.
/// On the web those names are therefore undefined — a compile error rather
/// than an `UnsupportedError` in the browser. The conditional export goes at
/// the kernel's next major; native code imports `tom_core_kernel_io.dart`
/// explicitly so that removing it changes nothing.
///
/// Each module has a guide under `doc/` and runnable samples under
/// `example/samples/`; `example/run_all_samples.dart` runs them all.
library;

export 'package:tom_basics/tom_basics.dart';
export 'package:tom_crypto/tom_crypto.dart';
export 'src/tombase/beanlocator/bean_locator.dart';
export 'src/tombase/clock/controllable_clock.dart';
export 'src/tombase/context/execution_context.dart';
export 'src/tombase/context/request_id.dart';
export 'src/tombase/context/tenant_context.dart';
export 'src/tombase/context/trace_context.dart';
export 'src/tombase/context/tracing.dart';
export 'src/tombase/http_connection/server_connection.dart';
export 'src/tombase/http_connection/auth_retry.dart';
export 'src/tombase/http_connection/endpoints_apis.dart';
export 'src/tombase/http_connection/file_transfer.dart';
export 'src/tombase/http_connection/http_file_transfer.dart';
export 'src/tombase/http_connection/remote_context.dart';
export 'src/tombase/http_connection/resilience.dart';
export 'src/tombase/http_connection/httpmethods.dart';
export 'src/tombase/http_connection/mimetypes.dart';
export 'src/tombase/http_connection/headers.dart';
export 'src/tombase/isolate_pooling/tenant_scoped_command.dart';
export 'src/tombase/isolate_pooling/tom_worker.dart';
export 'src/tombase/json/json_serializable.dart';
export 'src/tombase/json/map_merge_and_process.dart';
export 'src/tombase/json/pretty_json.dart';
export 'src/tombase/little_things/little_things.dart';
export 'src/tombase/little_things/exception_base.dart';
export 'src/tombase/little_things/formatting.dart';
export 'src/tombase/logging/json_logoutput.dart';
export 'src/tombase/logging/logging_isolate.dart';
export 'src/tombase/logging/remote_logoutput.dart';
export 'src/tombase/logging/remote_logserver.dart';
export 'src/tombase/metrics/metrics.dart';
export 'src/tombase/metrics/prometheus_text.dart';
export 'src/tombase/offline/http_sync_transport.dart';
export 'src/tombase/offline/local_repository.dart';
export 'src/tombase/offline/local_store.dart';
export 'src/tombase/offline/memory_sync_server.dart';
export 'src/tombase/offline/sync_contract.dart';
export 'src/tombase/offline/sync_engine.dart';
export 'src/tombase/offline/sync_protocol.dart';
export 'src/tombase/preferences/notification_preferences_contract.dart';
export 'src/tombase/preferences/user_preference_codec.dart';
export 'src/tombase/preferences/user_preference_keys.dart';
export 'src/tombase/preferences/user_preferences_contract.dart';
export 'src/tombase/resources/device_time_zone.dart';
export 'src/tombase/resources/tom_resource_context.dart';
export 'src/tombase/resources/tom_resource_hierarchy.dart';
export 'src/tombase/resources/tom_resource_provider.dart';
export 'src/tombase/resources/tom_resource_source.dart';
export 'src/tombase/resources/tom_text_functions.dart';
export 'src/tombase/resources/tom_text_template.dart';
export 'src/tombase/resources/tom_texts.dart';
export 'src/tombase/scheduling/job_definition.dart';
export 'src/tombase/scheduling/job_run_context.dart';
export 'src/tombase/scheduling/job_store.dart';
export 'src/tombase/scheduling/lease_lock.dart';
export 'src/tombase/scheduling/schedule.dart';
export 'src/tombase/scheduling/scheduled_job.dart';
export 'src/tombase/scheduling/scheduler.dart';
export 'src/tombase/scope_ids/scope_ids.dart';
export 'src/tombase/security/access_controls.dart';
export 'src/tombase/security/audit_reports_contract.dart';
export 'src/tombase/security/authentication_authorization.dart';
export 'src/tombase/security/bearer_authentication.dart';
export 'src/tombase/security/session_client.dart';
export 'src/tombase/security/catalogue_authorization.dart';
export 'src/tombase/security/data_scoped_grants.dart';
export 'src/tombase/security/oauth_contract.dart';
export 'src/tombase/security/item_authority_api.dart';
export 'src/tombase/security/item_permissions.dart';
export 'src/tombase/security/resource_role_authorization.dart';
export 'src/tombase/security/server_identity.dart';
export 'src/tombase/security/server_principal.dart';
export 'src/tombase/security/tom_authorization.dart';
export 'src/tombase/security/two_factor.dart';
export 'src/tombase/security/webauthn.dart';
export 'src/tombase/security/user_principal_aci.dart';
export 'src/tombase/settings/feature_flags.dart';
export 'src/tombase/settings/feature_flags_contract.dart';
export 'src/tombase/settings/settings_client_authorization.dart';
export 'src/tombase/shutdown_cleanup/tom_shutdown_cleanup.dart';
export 'src/tombase/observable/tom_observable_objects.dart';
export 'src/tombase/observable/tom_observable.dart';
// Native only: the web branch is the empty stub (see the library comment).
export 'src/tombase/native_only_stub.dart'
    if (dart.library.io) 'tom_core_kernel_io.dart';
export 'src/tombase/observable/tom_observable_enum.dart';
export 'src/tombase/reflection/reflection.dart';
export 'src/tombase/reflection/reflection_info.dart';
export 'src/tombase/timezoned/date_timestamp.dart';
export 'src/tombase/timezoned/timezones.dart';
export 'package:tom_reflection/tom_reflection.dart';
export 'package:tom_reflection/generated.dart';
