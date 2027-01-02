-- tom:expand
-- Reference migration for the shared pending sign-ins.
--
-- Creates `tom_pending_sign_in`: one row per local sign-in between its
-- accepted password and its opened session — the open second-factor challenge
-- with its wrong-code count, the hash of a code sent for it, a step-up's
-- challenge, a factor being enrolled, and what the sign-in policies and
-- callouts decided. A system table recording the tenant on its rows, beside
-- `tom_oauth_state`: a challenge begun on one node is answered on any other.
--
-- The canonical DDL of `pendingSignInTable`
-- (authentication/pending_sign_in_sql.dart);
-- `test/framework_schema_test.dart` fails if the two drift apart. A deployment
-- whose database user may not run DDL applies it and builds
-- `TomSqlPendingSignInStore` with `createSchema: false`.
CREATE TABLE IF NOT EXISTS tom_pending_sign_in (
  id         VARCHAR(64)  NOT NULL,
  tenant     VARCHAR(32)  NOT NULL,
  username   VARCHAR(255) NOT NULL,
  step       VARCHAR(16)  NOT NULL,
  attempts   INT          NOT NULL,
  version    BIGINT       NOT NULL,
  data       TEXT         NOT NULL,
  created_at DATETIME(6)  NOT NULL,
  expires_at DATETIME(6)  NOT NULL,
  PRIMARY KEY (id),
  KEY ix_tom_pending_sign_in_expiry (expires_at)
);
