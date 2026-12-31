-- tom:expand
-- Reference migration for the shared second-factor attempt store.
--
-- Creates `tom_two_factor_attempt`: one row per answered interim two-factor
-- token, keyed by its SHA-256 fingerprint (never the token), until its
-- challenge lapses. A system table: a token answered on one node is refused on
-- every other, so a chain admits its attempts once across a cluster.
--
-- The canonical DDL of `twoFactorAttemptTable`
-- (authentication/two_factor_attempts_sql.dart);
-- `test/framework_schema_test.dart` fails if the two drift apart. A deployment
-- whose database user may not run DDL applies it and builds
-- `TomSqlTwoFactorAttemptStore` with `createSchema: false`.
CREATE TABLE IF NOT EXISTS tom_two_factor_attempt (
  fingerprint VARCHAR(64) NOT NULL,
  not_after   DATETIME(6) NOT NULL,
  PRIMARY KEY (fingerprint),
  KEY ix_tom_two_factor_attempt_not_after (not_after)
);
