-- tom:expand
-- Reference migration for the shared workload identity replay guard.
--
-- Creates `tom_workload_proof`: one row per accepted single-use workload
-- identity proof (an AWS signed `sts:GetCallerIdentity` request, under
-- `aws:<signature>`), until it can no longer verify. A system table: a proof
-- accepted on one node is refused on every other within its window.
--
-- The canonical DDL of `workloadProofTable`
-- (authentication/workload_replay_guard_sql.dart);
-- `test/framework_schema_test.dart` fails if the two drift apart. A deployment
-- whose database user may not run DDL applies it and builds
-- `TomSqlWorkloadReplayGuard` with `createSchema: false`.
CREATE TABLE IF NOT EXISTS tom_workload_proof (
  proof_id  VARCHAR(191) NOT NULL,
  not_after DATETIME(6) NOT NULL,
  PRIMARY KEY (proof_id),
  KEY ix_tom_workload_proof_not_after (not_after)
);
