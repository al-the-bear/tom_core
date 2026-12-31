-- tom:expand
-- Reference migration for the shared TOTP step store.
--
-- Creates `tom_totp_step`: one row per account (its tenant-qualified principal
-- id) holding the highest TOTP time step it signed in with, until that step
-- leaves the verifier's window. A system table: every node refuses a code
-- another node accepted.
--
-- The canonical DDL of `totpStepTable`
-- (authentication/two_factor_totp_steps_sql.dart);
-- `test/framework_schema_test.dart` fails if the two drift apart. A deployment
-- whose database user may not run DDL applies it and builds
-- `TomSqlTotpStepStore` with `createSchema: false`.
CREATE TABLE IF NOT EXISTS tom_totp_step (
  account   VARCHAR(191) NOT NULL,
  step      BIGINT       NOT NULL,
  not_after DATETIME(6)  NOT NULL,
  PRIMARY KEY (account),
  KEY ix_tom_totp_step_not_after (not_after)
);
