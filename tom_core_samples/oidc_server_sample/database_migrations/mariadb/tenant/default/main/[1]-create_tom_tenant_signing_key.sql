-- tom:expand
-- Copied from tom_core_server's example/authentication/migrations/tenant/default/main/[5]-create_tom_tenant_signing_key.sql.
-- Reference migration for a tenant's own keys (`TomTenantKeys`).
--
-- Creates `tom_tenant_signing_key`, a tenant table: it lives in the tenant's
-- schema or database, or in the shared schema under the tenant's id, so a
-- tenant's keys go with its deletion and travel with its move and export.
-- `test/framework_schema_test.dart` converges this chain against the
-- `TomTenantSigningKey` entity, so the two cannot drift apart.
--
-- Notes on the shape:
--
--  * `key_id` is the RFC 7638 JWK thumbprint of the public half, unique per
--    tenant.
--  * `purpose` is token signing, SAML signing, the SAML service-provider key
--    or encryption; `state` is next, active or retired.
--  * `private_key` holds ciphertext, never a readable key: it is a
--    `@TomEncrypted` column, written as AES-256-GCM under the field keyring's
--    data key, which the installation's key-encryption key wraps.
--  * instants are DATETIME(6) and always written in UTC.

CREATE TABLE IF NOT EXISTS tom_tenant_signing_key (
  id BIGINT NOT NULL AUTO_INCREMENT,
  tenant_id VARCHAR(32) NOT NULL DEFAULT 'default',
  key_id VARCHAR(64) NOT NULL,
  purpose VARCHAR(32) NOT NULL,
  algorithm VARCHAR(16) NOT NULL,
  state VARCHAR(16) NOT NULL,
  not_before DATETIME(6) NULL,
  not_after DATETIME(6) NULL,
  created_at DATETIME(6) NULL,
  public_jwk TEXT NOT NULL,
  private_key TEXT NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_tom_tenant_signing_key (tenant_id, key_id),
  KEY idx_tom_tenant_signing_key_purpose (tenant_id, purpose, state)
);
