-- tom:expand
-- Reference migration for the applications' encryption keys
-- (`TomSqlApplicationEncryptionKeys`).
--
-- Creates `tom_application_encryption_key`, a system table: per application
-- the RSA public key (a JWK) its authorization token is encrypted to (JWE).
-- This file is the canonical DDL and is kept in sync with
-- `applicationEncryptionKeyTable()` in
-- `lib/src/tomserver/authentication/application_encryption_keys.dart`;
-- `test/framework_schema_test.dart` converges this chain against the
-- descriptor.
--
-- Apply this file when the application's database user is not permitted to run
-- DDL, and construct the store with `createSchema: false`.

CREATE TABLE IF NOT EXISTS tom_application_encryption_key (
  application   VARCHAR(255) NOT NULL,
  key_id        VARCHAR(64)  NOT NULL,
  public_jwk    TEXT         NOT NULL,
  registered_at DATETIME(6)  NOT NULL,
  PRIMARY KEY (application)
);
