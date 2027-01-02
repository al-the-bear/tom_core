-- tom:expand
-- Copied from tom_core_server's example/authentication/migrations/tenant/default/main/[8]-create_tom_session.sql.
-- Reference migration for the server-side sessions (`TomSqlSessionStore`).
--
-- Creates `tom_session`, a tenant table: one row per sign-in and per
-- application session under it — how and when the user authenticated, the
-- client and device, the session it runs under, its idle and absolute
-- limits, its end and the end's cause. The cookie secret and the refresh
-- token are stored only as SHA-256 hashes; `version` makes two rotations of
-- one refresh token conflict. Reproduces `TomSessionRow.createTableSql`;
-- `test/reference_migrations_test.dart` compares the two.

CREATE TABLE IF NOT EXISTS tom_session (
  id BIGINT NOT NULL AUTO_INCREMENT,
  tenant_id VARCHAR(32) NOT NULL DEFAULT 'default',
  version BIGINT NOT NULL DEFAULT 0,
  sid VARCHAR(64) NOT NULL,
  username VARCHAR(255) NOT NULL,
  kind VARCHAR(32) NOT NULL,
  administrator TINYINT(1) NOT NULL DEFAULT 0,
  stay_signed_in TINYINT(1) NOT NULL DEFAULT 0,
  methods VARCHAR(255) NOT NULL,
  acr VARCHAR(128) NOT NULL,
  auth_time DATETIME(6) NULL,
  second_factor_at DATETIME(6) NULL,
  step_up_method VARCHAR(64) NULL,
  client VARCHAR(255) NULL,
  device VARCHAR(255) NULL,
  acting_for VARCHAR(255) NULL,
  parent_sid VARCHAR(64) NULL,
  application VARCHAR(255) NULL,
  saml_session_index VARCHAR(255) NULL,
  secret_hash VARCHAR(64) NULL,
  refresh_family VARCHAR(64) NULL,
  refresh_generation BIGINT NOT NULL DEFAULT 0,
  refresh_hash VARCHAR(64) NULL,
  refresh_jkt VARCHAR(128) NULL,
  idle_seconds BIGINT NOT NULL,
  absolute_seconds BIGINT NOT NULL,
  created_at DATETIME(6) NULL,
  last_seen_at DATETIME(6) NULL,
  ended_at DATETIME(6) NULL,
  end_cause VARCHAR(32) NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_tom_session_sid (tenant_id, sid),
  KEY ix_tom_session_secret (tenant_id, secret_hash),
  KEY ix_tom_session_refresh (tenant_id, refresh_family),
  KEY ix_tom_session_user (tenant_id, username)
);
