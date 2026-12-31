-- tom:expand
-- Reference migration for the platform's compromised-key list
-- (`TomSqlCompromisedKeys`).
--
-- Creates `tom_compromised_key`, a system table: the ids of keys refused for
-- signing and verifying whatever a tenant's own data holds — a restore, an
-- import or a move cannot bring a listed key back. This file is the canonical
-- DDL and is kept in sync with `compromisedKeyTable()` in
-- `lib/src/tomserver/authentication/compromised_keys.dart`;
-- `test/framework_schema_test.dart` converges this chain against the
-- descriptor.
--
-- Apply this file when the application's database user is not permitted to run
-- DDL, and construct the store with `createSchema: false`.

CREATE TABLE IF NOT EXISTS tom_compromised_key (
  key_id         VARCHAR(64)  NOT NULL,
  reason         VARCHAR(255) NOT NULL,
  compromised_at DATETIME(6)  NOT NULL,
  PRIMARY KEY (key_id)
);
