-- Copied from tom_core_server's example/authentication/migrations_postgresql/tenant/default/main/[10]-add_tom_session_sign_in_state.sql.

-- tom:expand
-- Reference migration for the server-side sessions (`TomSqlSessionStore`).
--
-- Adds two columns to `tom_session`: `address`, the client address the
-- sign-in policies last decided for (`TomSessionRecord.address`), and
-- `callout_claims`, the claims of the last sign-in callout's answer as a JSON
-- object (`TomSessionRecord.calloutClaims`), which a refreshed token carries
-- without a new callout. Reproduces `TomSessionRow.addSignInStateSql`;
-- `test/reference_migrations_test.dart` compares the two.
ALTER TABLE tom_session ADD COLUMN address VARCHAR(64) NULL;

ALTER TABLE tom_session ADD COLUMN callout_claims TEXT NULL;
