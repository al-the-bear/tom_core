-- tom:expand
-- Reference migration for the shared quorum store.
--
-- Creates `tom_quorum_proposal`: one row per request held for its M-of-N
-- quorum — its status, requester and expiry as columns, the whole proposal
-- (the request, its digest, the signatures collected, the outcome of its run)
-- as JSON in `document` — and one row of kind `approver_set` holding the
-- approver set a quorum recorded. A system table: the quorum is the
-- deployment's, and every node signs and runs its proposals.
--
-- The canonical DDL of `quorumProposalTable`
-- (authorization/quorum_sql.dart); `test/framework_schema_test.dart` fails if
-- the two drift apart. A deployment whose database user may not run DDL
-- applies it and builds `TomSqlQuorumStore` with `createSchema: false`.
CREATE TABLE IF NOT EXISTS tom_quorum_proposal (
  id         VARCHAR(64)  NOT NULL,
  kind       VARCHAR(16)  NOT NULL,
  status     VARCHAR(16)  NOT NULL,
  requester  VARCHAR(191) NULL,
  created_at DATETIME(6)  NOT NULL,
  expires_at DATETIME(6)  NULL,
  version    INT          NOT NULL,
  document   LONGTEXT     NOT NULL,
  PRIMARY KEY (id),
  KEY ix_tom_quorum_proposal_status (status, expires_at)
);
