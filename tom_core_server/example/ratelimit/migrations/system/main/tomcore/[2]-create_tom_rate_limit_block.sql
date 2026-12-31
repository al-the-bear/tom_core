-- tom:expand
-- Reference migration for the shared address block store.
--
-- Creates `tom_rate_limit_block`: one row per blocked address, its canonical
-- text the key, with the block's number in its escalation, when it ends, when
-- it began and the rule that was exceeded. A system table: a blocked address is
-- blocked for every tenant, on every node, and across a restart.
--
-- The canonical DDL of `addressBlockTable`
-- (ratelimit/sql_address_block_store.dart); `test/framework_schema_test.dart`
-- fails if the two drift apart. A deployment whose database user may not run
-- DDL applies it and builds `TomSqlAddressBlockStore` with
-- `createSchema: false`.
CREATE TABLE IF NOT EXISTS tom_rate_limit_block (
  address       VARCHAR(64) NOT NULL,
  block_count   INT         NOT NULL,
  blocked_until DATETIME(6) NOT NULL,
  blocked_at    DATETIME(6) NOT NULL,
  rule          VARCHAR(64) NULL,
  PRIMARY KEY (address),
  KEY ix_tom_rate_limit_block_blocked_at (blocked_at)
);
