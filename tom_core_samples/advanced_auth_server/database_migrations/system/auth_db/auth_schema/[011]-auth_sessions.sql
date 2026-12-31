-- tom:expand
-- The framework's server-side session table.
--
-- Untagged: schema, not demo content, so it must reach every environment. It
-- backs `TomSqlSessionStore`, which `installSessions` installs at start: one
-- row per sign-in, its cookie secret and refresh token kept as SHA-256 hashes
-- only, `version` making two rotations of one refresh token conflict.
--
-- Reproduced **verbatim** from `TomSessionRow.createTableSql`, like the other
-- framework tables here — test/entity_table_ddl_test.dart fails if they part.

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
