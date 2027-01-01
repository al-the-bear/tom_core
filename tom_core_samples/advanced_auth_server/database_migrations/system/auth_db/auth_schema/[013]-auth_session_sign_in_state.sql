-- tom:expand
-- The columns the framework's session table gained after `[011]`.
--
-- Untagged: schema, not demo content. `address` is the client address the
-- sign-in policies last decided for, `callout_claims` the claims of the last
-- sign-in callout's answer, which a refreshed token carries.
--
-- `TomSessionRow.addSignInStateSql` with `IF NOT EXISTS`, because this folder
-- is also the database container's first-boot initdb hook, so the script runs
-- there and again under the migration chain — test/entity_table_ddl_test.dart
-- fails if the two part otherwise.

ALTER TABLE tom_session ADD COLUMN IF NOT EXISTS address VARCHAR(64) NULL;
ALTER TABLE tom_session ADD COLUMN IF NOT EXISTS callout_claims TEXT NULL;
