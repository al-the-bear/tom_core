-- tom:expand
-- Reference migration for the shared Merkle log store.
--
-- Creates `tom_merkle_leaf`: one row per leaf of each Merkle log — its index,
-- its hash (hex), its lookup key (an audit record's id) and its data (base64;
-- for the audit trail's log, the entry's JSON). The primary key
-- `(log_id, leaf_index)` lets two nodes race for one position and exactly one
-- win. A system table: a log is the deployment's.
--
-- The canonical DDL of `merkleLeafTable` (audit/merkle_log_sql.dart);
-- `test/framework_schema_test.dart` fails if the two drift apart. A
-- deployment whose database user may not run DDL applies it and builds
-- `TomSqlMerkleLogStore` with `createSchema: false`.
CREATE TABLE IF NOT EXISTS tom_merkle_leaf (
  log_id     VARCHAR(64)  NOT NULL,
  leaf_index BIGINT       NOT NULL,
  leaf_hash  VARCHAR(64)  NOT NULL,
  leaf_key   VARCHAR(191) NULL,
  leaf_data  LONGTEXT     NOT NULL,
  created_at DATETIME(6)  NOT NULL,
  PRIMARY KEY (log_id, leaf_index),
  KEY ix_tom_merkle_leaf_key (log_id, leaf_key)
);
