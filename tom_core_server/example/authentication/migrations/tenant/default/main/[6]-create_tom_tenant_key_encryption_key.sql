-- tom:expand
-- Reference migration for the tenants' own key-encryption keys
-- (`TomSqlTenantKekStore`, "bring your own key").
--
-- Creates `tom_tenant_key_encryption_key`, a tenant table: per tenant the
-- reference of the key-encryption key it holds in its own key service (no
-- credential) and its data key, wrapped by that key, and — while the emergency
-- temporary key stands in — the own key's reference and when it was last tried
-- and has answered since. The tenant's keys in `tom_tenant_signing_key` are
-- sealed under the data key. Reproduces
-- `TomTenantKekRow.createTableSql`; `test/reference_migrations_test.dart`
-- compares the two.

CREATE TABLE IF NOT EXISTS tom_tenant_key_encryption_key (
  id BIGINT NOT NULL AUTO_INCREMENT,
  tenant_id VARCHAR(32) NOT NULL DEFAULT 'default',
  reference TEXT NOT NULL,
  data_key_id VARCHAR(64) NOT NULL,
  wrapped_data_key TEXT NOT NULL,
  created_at DATETIME(6) NULL,
  rewrapped_at DATETIME(6) NULL,
  stands_in_for TEXT NULL,
  temporary_since DATETIME(6) NULL,
  own_key_tried_at DATETIME(6) NULL,
  own_key_answering_since DATETIME(6) NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_tom_tenant_key_encryption_key (tenant_id)
);
