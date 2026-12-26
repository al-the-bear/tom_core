/// Tom Core Server — the server half of the Tom stack.
///
/// Twenty-four modules over `tom_core_kernel`: the `TomServer` that composes a
/// shelf pipeline in front of a reflected endpoint router, the object
/// persistence, datasource and migration layers beneath it, and the services a
/// deployment builds on those — authentication and authorization, tenancy,
/// rate limiting, audit, messaging, export, file storage, scheduling, caching,
/// preferences, localized resources, and the metrics a scrape or an OTLP
/// collector reads.
///
/// Everything is exported from this one library, so `TomServer`,
/// `TomSqlDatasourceRepository` and `TomAuditTrail` are all reachable from a
/// single import:
///
/// ```dart
/// import 'package:tom_core_server/tom_core_server.dart';
/// ```
///
/// Each module has a guide under `doc/` and a runnable sample under
/// `example/`; `example/tom_core_server_example.dart` is the index of the
/// samples and runs them all.
library;

export 'src/tomserver/audit/audit_anchor.dart';
export 'src/tomserver/audit/audit_anchor_monitor.dart';
export 'src/tomserver/audit/audit_anchor_store.dart';
export 'src/tomserver/audit/audit_query.dart';
export 'src/tomserver/audit/audit_record.dart';
export 'src/tomserver/audit/audit_sink.dart';
export 'src/tomserver/audit/audit_trail.dart';
export 'src/tomserver/audit/merkle_audit_endpoints.dart';
export 'src/tomserver/audit/merkle_audit_sink.dart';
export 'src/tomserver/audit/merkle_log.dart';
export 'src/tomserver/audit/merkle_log_sql.dart';
export 'src/tomserver/audit/sql_audit_sink.dart';
export 'src/tomserver/audit/sql_audit_sql.dart';
export 'src/tomserver/audit_reports/audit_question.dart';
export 'src/tomserver/audit_reports/audit_question_sql.dart';
export 'src/tomserver/audit_reports/audit_question_store.dart';
export 'src/tomserver/audit_reports/audit_reports_endpoint.dart';
export 'src/tomserver/audit_reports/audit_reports_service.dart';
export 'src/tomserver/audit_reports/audit_view.dart';
export 'src/tomserver/authentication/api_keys.dart';
export 'src/tomserver/authentication/authentication_server.dart';
export 'src/tomserver/authentication/client_credentials.dart';
export 'src/tomserver/authentication/compromised_keys.dart';
export 'src/tomserver/authentication/external_provider.dart';
export 'src/tomserver/authentication/jwks_endpoint.dart';
export 'src/tomserver/authentication/jwt_keys.dart';
export 'src/tomserver/authentication/jwt_signing.dart';
export 'src/tomserver/authentication/key_challenge_sign_in.dart';
export 'src/tomserver/authentication/key_challenge_sql.dart';
export 'src/tomserver/authentication/key_signed_requests.dart';
export 'src/tomserver/authentication/request_authenticators.dart';
export 'src/tomserver/authentication/server_identity.dart';
export 'src/tomserver/authentication/server_identity_endpoints.dart';
export 'src/tomserver/authentication/oauth_authentication_service.dart';
export 'src/tomserver/authentication/oauth_endpoints.dart';
export 'src/tomserver/authentication/oauth_flow.dart';
export 'src/tomserver/authentication/oauth_identity.dart';
export 'src/tomserver/authentication/oauth_provider.dart';
export 'src/tomserver/authentication/oauth_state_sql.dart';
export 'src/tomserver/authentication/oauth_tokens.dart';
export 'src/tomserver/authentication/passkey_sign_in.dart';
export 'src/tomserver/authentication/password_peppers.dart';
export 'src/tomserver/authentication/saml_endpoints.dart';
export 'src/tomserver/authentication/saml_flow.dart';
export 'src/tomserver/authentication/saml_provider.dart';
export 'src/tomserver/authentication/saml_xml_signature.dart';
export 'src/tomserver/authentication/scim_directory.dart';
export 'src/tomserver/authentication/scim_endpoints.dart';
export 'src/tomserver/authentication/scim_filter.dart';
export 'src/tomserver/authentication/scim_resource.dart';
export 'src/tomserver/authentication/scim_service.dart';
export 'src/tomserver/authentication/scim_sql.dart';
export 'src/tomserver/authentication/server_self_login.dart';
export 'src/tomserver/authentication/session_cookie.dart';
export 'src/tomserver/authentication/sign_in_organization.dart';
export 'src/tomserver/authentication/sql_api_key_store.dart';
export 'src/tomserver/authentication/sql_authentication_stores.dart';
export 'src/tomserver/authentication/sql_oauth_state_store.dart';
export 'src/tomserver/authentication/sql_scim_store.dart';
export 'src/tomserver/authentication/tenant_provider_sets.dart';
export 'src/tomserver/authentication/two_factor.dart';
export 'src/tomserver/authentication/two_factor_attempts.dart';
export 'src/tomserver/authentication/two_factor_attempts_sql.dart';
export 'src/tomserver/authentication/two_factor_send_limit.dart';
export 'src/tomserver/authentication/two_factor_send_limit_sql.dart';
export 'src/tomserver/authentication/two_factor_delivered_code.dart';
export 'src/tomserver/authentication/tenant_keys.dart';
export 'src/tomserver/authentication/tenant_issuers.dart';
export 'src/tomserver/authentication/tenant_key_encryption.dart';
export 'src/tomserver/authentication/tenant_kek_material.dart';
export 'src/tomserver/authentication/application_encryption_keys.dart';
export 'src/tomserver/authentication/jwe.dart';
export 'src/tomserver/authentication/saml_tenant_keys.dart';
export 'src/tomserver/authentication/self_signed_certificate.dart';
export 'src/tomserver/authentication/sessions.dart';
export 'src/tomserver/authentication/session_sql.dart';
export 'src/tomserver/authentication/key_recovery_session.dart';
export 'src/tomserver/authentication/xml_encryption.dart';
export 'src/tomserver/authentication/two_factor_enrolment.dart';
export 'src/tomserver/authentication/two_factor_policy.dart';
export 'src/tomserver/authentication/two_factor_recovery_codes.dart';
export 'src/tomserver/authentication/two_factor_totp_steps.dart';
export 'src/tomserver/authentication/two_factor_totp_steps_sql.dart';
export 'src/tomserver/authentication/two_factor_webauthn.dart';
export 'src/tomserver/authentication/webauthn_software_authenticator.dart';
export 'src/tomserver/authentication/workload_identity_sign_in.dart';
export 'src/tomserver/authentication/workload_replay_guard_sql.dart';
export 'src/tomserver/authorization/authorization_cache.dart';
export 'src/tomserver/authorization/graded_authorization.dart';
export 'src/tomserver/authorization/principal_delegation.dart';
export 'src/tomserver/authorization/principal_resource_grant.dart';
export 'src/tomserver/authorization/quorum.dart';
export 'src/tomserver/authorization/quorum_policy.dart';
export 'src/tomserver/authorization/quorum_proposal.dart';
export 'src/tomserver/authorization/quorum_configuration.dart';
export 'src/tomserver/authorization/quorum_endpoints.dart';
export 'src/tomserver/authorization/quorum_sql.dart';
export 'src/tomserver/authorization/resource_data_scope.dart';
export 'src/tomserver/cmdline/args.dart';
export 'src/tomserver/cmdline/env_file.dart';
export 'src/tomserver/configuration/base_server_configuration.dart';
export 'src/tomserver/configuration/feature_flags_server.dart';
export 'src/tomserver/configuration/runtime_environment.dart';
export 'src/tomserver/configuration/tom_config.dart';
export 'src/tomserver/configuration/yaml_resources.dart';
export 'src/tomserver/cache/bus_invalidation_channel.dart';
export 'src/tomserver/cache/cache_epoch_sql.dart';
export 'src/tomserver/cache/cache_epochs.dart';
export 'src/tomserver/cache/cache_invalidation.dart';
export 'src/tomserver/cache/invalidation_sql.dart';
export 'src/tomserver/cache/item_authorization_cache.dart';
export 'src/tomserver/cache/item_authorization_changes.dart';
export 'src/tomserver/cache/server_cache.dart';
export 'src/tomserver/cache/sql_cache_epochs.dart';
export 'src/tomserver/cache/sql_invalidation_channel.dart';
export 'src/tomserver/datasources/canonical_ddl.dart';
export 'src/tomserver/datasources/connection_pool.dart';
export 'src/tomserver/datasources/datasource_initialization.dart';
export 'src/tomserver/datasources/framework_table.dart';
export 'src/tomserver/datasources/mariadb_datasource.dart';
export 'src/tomserver/datasources/mariadb_sql_dialect.dart';
export 'src/tomserver/datasources/postgres_datasource.dart';
export 'src/tomserver/datasources/postgres_sql_dialect.dart';
export 'src/tomserver/datasources/queries.dart';
export 'src/tomserver/datasources/read_replicas.dart';
export 'src/tomserver/datasources/sql_dialects.dart';
export 'src/tomserver/datasources/sql_failure_mode.dart';
export 'src/tomserver/datasources/sql_instant.dart';
export 'src/tomserver/datasources/sql_lexer.dart';
export 'src/tomserver/datasources/sql_datasource.dart';
export 'src/tomserver/datasources/table_qualification.dart';
export 'src/tomserver/datasources/sql_placeholder_scan.dart';
export 'src/tomserver/datasources/sqlite_sql_dialect.dart';
export 'src/tomserver/datasources/types_operator.dart';
export 'src/tomserver/db_migration/db_migration.dart';
export 'src/tomserver/db_migration/framework_convergence.dart';
export 'src/tomserver/db_migration/mariadb_migration_adapter.dart';
export 'src/tomserver/db_migration/memory_migrator.dart';
export 'src/tomserver/db_migration/migration_run.dart';
export 'src/tomserver/db_migration/postgres_migration_adapter.dart';
export 'src/tomserver/db_migration/sql_migration_adaptor.dart';
export 'src/tomserver/db_migration/sqlite_migration_adapter.dart';
export 'src/tomserver/db_migration/schema_convergence.dart';
export 'src/tomserver/db_migration/schema_ddl_reader.dart';
export 'src/tomserver/db_migration/schema_model.dart';
export 'src/tomserver/db_migration/schema_versions.dart';
export 'src/tomserver/endpoints/cors.dart';
export 'src/tomserver/endpoints/endpoint_annotation.dart';
export 'src/tomserver/endpoints/endpoint_pipeline.dart';
export 'src/tomserver/endpoints/idempotency.dart';
export 'src/tomserver/endpoints/idempotency_sql.dart';
export 'src/tomserver/endpoints/endpoint_results.dart';
export 'src/tomserver/endpoints/file_endpoint.dart';
export 'src/tomserver/endpoints/form_binding.dart';
export 'src/tomserver/endpoints/openapi_document_endpoint.dart';
export 'src/tomserver/endpoints/protocol_binding.dart';
export 'src/tomserver/endpoints/protocol_feature.dart';
export 'src/tomserver/endpoints/web_socket_endpoint.dart';
export 'src/tomserver/export/blob_export_store.dart';
export 'src/tomserver/export/csv_renderer.dart';
export 'src/tomserver/export/export_email.dart';
export 'src/tomserver/export/export_register.dart';
export 'src/tomserver/export/export_register_sql.dart';
export 'src/tomserver/export/export_service.dart';
export 'src/tomserver/export/export_store.dart';
export 'src/tomserver/export/pdf_renderer.dart';
export 'src/tomserver/export/tabular_renderer.dart';
export 'src/tomserver/export/tabular_result.dart';
export 'src/tomserver/export/xlsx_renderer.dart';
export 'src/tomserver/file_storage/blob_ledger.dart';
export 'src/tomserver/file_storage/blob_ledger_sql.dart';
export 'src/tomserver/file_storage/blob_store.dart';
export 'src/tomserver/file_storage/blob_store_backends.dart';
export 'src/tomserver/file_storage/blob_store_registry.dart';
export 'src/tomserver/file_storage/bucket_blob_store.dart';
export 'src/tomserver/file_storage/database_blob_sql.dart';
export 'src/tomserver/file_storage/database_blob_store.dart';
export 'src/tomserver/file_storage/deduplicating_blob_store.dart';
export 'src/tomserver/file_storage/directory_blob_store.dart';
export 'src/tomserver/file_storage/gcs_blob_store.dart';
export 'src/tomserver/file_storage/s3_blob_store.dart';
export 'src/tomserver/healthcheck/framework_readiness.dart';
export 'src/tomserver/healthcheck/health_check.dart';
export 'src/tomserver/item_authorization/http_item_authority.dart';
export 'src/tomserver/item_authorization/item_authority.dart';
export 'src/tomserver/item_authorization/item_authority_scope_source.dart';
export 'src/tomserver/item_authorization/item_authorization_client.dart';
export 'src/tomserver/little_things/error_response.dart';
export 'src/tomserver/little_things/request_cache.dart';
export 'src/tomserver/little_things/server_exception.dart';
export 'src/tomserver/messaging/bus_relay.dart';
export 'src/tomserver/messaging/delivery_report.dart';
export 'src/tomserver/messaging/delivery_callback_verifier.dart';
export 'src/tomserver/messaging/delivery_report_endpoint.dart';
export 'src/tomserver/messaging/delivery_report_sql.dart';
export 'src/tomserver/messaging/email_service.dart';
export 'src/tomserver/messaging/inbox.dart';
export 'src/tomserver/messaging/inbox_sql.dart';
export 'src/tomserver/messaging/message.dart';
export 'src/tomserver/messaging/message_transport.dart';
export 'src/tomserver/messaging/mime_encoder.dart';
export 'src/tomserver/messaging/outbox.dart';
export 'src/tomserver/messaging/push_service.dart';
export 'src/tomserver/messaging/push_transport.dart';
export 'src/tomserver/messaging/sms_service.dart';
export 'src/tomserver/messaging/sms_transport.dart';
export 'src/tomserver/messaging/smtp_transport.dart';
export 'src/tomserver/messaging/sql_delivery_report_store.dart';
export 'src/tomserver/messaging/sql_suppression_list.dart';
export 'src/tomserver/messaging/suppression_list.dart';
export 'src/tomserver/messaging/suppression_sql.dart';
export 'src/tomserver/messaging/templated_message_service.dart';
export 'src/tomserver/messaging/vendor_mapping.dart';
export 'src/tomserver/messaging/webhook_transport.dart';
export 'src/tomserver/metrics/metrics_middleware.dart';
export 'src/tomserver/metrics/otlp_exporter.dart';
export 'src/tomserver/notifications/notification.dart';
export 'src/tomserver/notifications/notification_catalog.dart';
export 'src/tomserver/notifications/notification_digests.dart';
export 'src/tomserver/notifications/notification_dispatcher.dart';
export 'src/tomserver/notifications/notification_preferences.dart';
export 'src/tomserver/notifications/notification_preferences_endpoint.dart';
export 'src/tomserver/notifications/notification_renderer.dart';
export 'src/tomserver/object_persistence/annotation_analyzer.dart';
export 'src/tomserver/object_persistence/blob_migration.dart';
export 'src/tomserver/object_persistence/blob_orphan_sweep.dart';
export 'src/tomserver/object_persistence/column_authorization.dart';
export 'src/tomserver/object_persistence/composite_key.dart';
export 'src/tomserver/object_persistence/crud_repository.dart';
export 'src/tomserver/object_persistence/data_scope.dart';
export 'src/tomserver/object_persistence/entity_lifecycle.dart';
export 'src/tomserver/object_persistence/field_encryption.dart';
export 'src/tomserver/object_persistence/field_encryption_sql.dart';
export 'src/tomserver/object_persistence/file_reference.dart';
export 'src/tomserver/object_persistence/grouped_query.dart';
export 'src/tomserver/object_persistence/mariadb_repository.dart';
export 'src/tomserver/object_persistence/operators_expressions.dart';
export 'src/tomserver/object_persistence/paging.dart';
export 'src/tomserver/object_persistence/persistence_annotations.dart';
export 'src/tomserver/object_persistence/query_builder.dart';
export 'src/tomserver/object_persistence/query_sentence_compiler.dart';
export 'src/tomserver/object_persistence/subquery.dart';
export 'src/tomserver/preferences/preference_default.dart';
export 'src/tomserver/preferences/preference_defaults.dart';
export 'src/tomserver/preferences/user_preference.dart';
export 'src/tomserver/preferences/user_preferences_endpoints.dart';
export 'src/tomserver/preferences/user_preferences_service.dart';
export 'src/tomserver/privacy/personal_data.dart';
export 'src/tomserver/privacy/privacy.dart';
export 'src/tomserver/privacy/subject_keys.dart';
export 'src/tomserver/privacy/subject_keys_sql.dart';
export 'src/tomserver/ratelimit/address_blocks.dart';
export 'src/tomserver/ratelimit/address_guard.dart';
export 'src/tomserver/ratelimit/address_ranges.dart';
export 'src/tomserver/ratelimit/rate_limit.dart';
export 'src/tomserver/ratelimit/sql_address_block_store.dart';
export 'src/tomserver/ratelimit/sql_rate_limiter.dart';
export 'src/tomserver/resources/localized_text_resources.dart';
export 'src/tomserver/scheduling/sql_job_store.dart';
export 'src/tomserver/scheduling/sql_lease_lock.dart';
export 'src/tomserver/scheduling/sql_scheduler_nodes.dart';
export 'src/tomserver/scheduling/sql_scheduling_sql.dart';
export 'src/tomserver/server/development_tls.dart';
export 'src/tomserver/server/graceful_shutdown.dart';
export 'src/tomserver/server/mutual_tls.dart';
export 'src/tomserver/server/request_ids.dart';
export 'src/tomserver/server/security_headers.dart';
export 'src/tomserver/server/server.dart';
export 'src/tomserver/server/object_clock_setting_store.dart';
export 'src/tomserver/server/server_clock.dart';
export 'src/tomserver/sync/sync.dart';
export 'src/tomserver/sync/sync_endpoint.dart';
export 'src/tomserver/sync/sync_sql.dart';
export 'src/tomserver/tenancy/tenancy.dart';
export 'src/tomserver/tenancy/tenant_data.dart';
export 'src/tomserver/tenancy/tenancy_startup.dart';
export 'src/tomserver/tenancy/tenant_tables.dart';
export 'src/tomserver/tenancy/tenant_registry.dart';
export 'src/tomserver/tenancy/tenant_registry_sql.dart';
export 'src/tomserver/tenancy/tenant_type.dart';
export 'src/tomserver/tenancy/tenant_resolution.dart';
export 'src/tomserver/tracing/otel_tracer.dart';
export 'src/tomserver/transactions/saga.dart';
export 'src/tomserver/transactions/saga_sql.dart';
export 'src/tomserver/transactions/transaction_manager.dart';
export 'src/tomserver/transactions/transaction_recovery.dart';
export 'package:mysql_client/mysql_client.dart';
// The driver's own barrel omits its exception taxonomy, but
// [classifySqlFailure] states its contract in terms of `MySQLServerException`
// ("the server answered, so the failure is definite"). A caller that has to
// reason about that answer must be able to name the type.
export 'package:mysql_client/exception.dart';
export 'package:tom_core_kernel/tom_core_kernel.dart';
// A server runs natively, so it takes the kernel's dart:io part too: the
// file-backed job store, lease lock and log replay store, the signal-driven
// shutdown coordinator, the file guard and the file resource source.
export 'package:tom_core_kernel/tom_core_kernel_io.dart';
// AWS Signature Version 4 and the Google service-account credential, which
// the S3 store and the push transport build on.
export 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
// The secrets port: secret references in configuration, the provider
// interface the stores implement, and the key-encryption key of field
// encryption.
export 'package:tom_core_secrets/tom_core_secrets.dart';
export 'package:tom_basics_console/tom_basics_console.dart';
