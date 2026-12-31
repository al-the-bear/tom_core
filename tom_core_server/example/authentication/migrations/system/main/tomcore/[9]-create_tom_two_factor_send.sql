-- tom:expand
-- Reference migration for the shared second-factor send limiter.
--
-- Creates `tom_two_factor_send`: one row per run of codes sent to a
-- destination over a channel, keyed by a SHA-256 of channel and destination
-- (never the phone number or address), with the run's length, its last send,
-- when it lapses and a revision every write raises. A system table: the pace
-- of sends holds across a cluster.
--
-- The canonical DDL of `twoFactorSendTable`
-- (authentication/two_factor_send_limit_sql.dart);
-- `test/framework_schema_test.dart` fails if the two drift apart. A deployment
-- whose database user may not run DDL applies it and builds
-- `TomSqlTwoFactorSendLimiter` with `createSchema: false`.
CREATE TABLE IF NOT EXISTS tom_two_factor_send (
  run_key   VARCHAR(64) NOT NULL,
  sends     INT         NOT NULL,
  last_sent DATETIME(6) NOT NULL,
  not_after DATETIME(6) NOT NULL,
  revision  BIGINT      NOT NULL,
  PRIMARY KEY (run_key),
  KEY ix_tom_two_factor_send_not_after (not_after)
);
