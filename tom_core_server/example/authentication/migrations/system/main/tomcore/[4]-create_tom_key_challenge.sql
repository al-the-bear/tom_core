-- tom:expand
-- Reference migration for the shared device-key challenge store.
--
-- Creates `tom_key_challenge`: one row per challenge issued for a device key
-- (`kind` challenge) and per nonce a key-signed request used (`kind` nonce),
-- each until it lapses. A system table: a device key is the deployment's, and
-- every node spends the challenges and sees the nonces.
--
-- The canonical DDL of `keyChallengeTable`
-- (authentication/key_challenge_sql.dart); `test/framework_schema_test.dart`
-- fails if the two drift apart. A deployment whose database user may not run
-- DDL applies it and builds `TomSqlKeyChallengeStore` with
-- `createSchema: false`.
CREATE TABLE IF NOT EXISTS tom_key_challenge (
  kind      VARCHAR(16)  NOT NULL,
  key_id    VARCHAR(191) NOT NULL,
  token     VARCHAR(191) NOT NULL,
  not_after DATETIME(6)  NOT NULL,
  PRIMARY KEY (kind, key_id, token),
  KEY ix_tom_key_challenge_not_after (not_after)
);
