-- tom:expand
-- Reference migration for a tenant's key material
-- (`TomSqlTenantKekMaterialStore`).
--
-- Creates `tom_tenant_key_material`, a tenant table: the secret material of
-- the tenant's own key arrangement the installation must hold itself — the
-- emergency temporary key while it stands in, and the credential of an HSM
-- that cannot trust the installation's workload identity —, at most one of
-- each kind per tenant. `material` is an encrypted column: only ciphertext
-- under the installation's field keyring is stored. Reproduces
-- `TomTenantKekMaterialRow.createTableSql`;
-- `test/reference_migrations_test.dart` compares the two.

CREATE TABLE IF NOT EXISTS tom_tenant_key_material (
  id BIGINT NOT NULL AUTO_INCREMENT,
  tenant_id VARCHAR(32) NOT NULL DEFAULT 'default',
  kind VARCHAR(32) NOT NULL,
  material TEXT NOT NULL,
  fingerprint VARCHAR(128) NOT NULL,
  set_by VARCHAR(128) NULL,
  set_at DATETIME(6) NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_tom_tenant_key_material (tenant_id, kind)
);
