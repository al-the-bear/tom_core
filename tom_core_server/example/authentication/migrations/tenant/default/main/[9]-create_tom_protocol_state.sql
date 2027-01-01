-- tom:expand
-- Reference migration for the one-time protocol state (`TomSqlProtocolStateStore`).
--
-- Creates `tom_protocol_state`: one row per one-time entry of the authorization
-- server and the identity protocols — authorization codes, pushed-request URIs,
-- device and user codes, domain hand-over codes, and the ids a protocol accepts
-- once. This file is the canonical DDL and is kept in sync with
-- `protocolStateTable()` in `lib/src/tomserver/authentication/protocol_state.dart`;
-- `test/framework_schema_test.dart` replays this chain and compares the schema it
-- builds against the descriptor, so the two cannot drift apart.
--
-- A tenant table: apply it in each tenant's tree. It is left out of tenant
-- backups and restores (`TomTenancy.leftOutOfBackups`), so a restore never brings
-- back a used code.
--
-- Notes on the shape:
--
--  * the primary key `(tenant, kind, state_key)` keeps each kind's keys apart;
--    `tenant` is '' outside tenancy; `state_key` is the base64url SHA-256 of the
--    key, so a code never stands in the database in clear.
--  * `payload` is the entry's JSON; `not_after` is its lifetime plus the clock
--    skew, indexed for the sweep.
CREATE TABLE IF NOT EXISTS tom_protocol_state (
  tenant    VARCHAR(32) NOT NULL,
  kind      VARCHAR(32) NOT NULL,
  state_key VARCHAR(64) NOT NULL,
  payload   TEXT        NOT NULL,
  not_after DATETIME(6) NOT NULL,
  PRIMARY KEY (tenant, kind, state_key),
  KEY ix_tom_protocol_state_not_after (not_after)
);
