-- tom:expand
-- Reference migration for the cache epochs (`TomSqlCacheEpochs`).
--
-- Creates `tom_cache_epoch`: one row per epoch a node raised — a counter per
-- namespace and key, added to in the transaction of the change it stands for
-- and read by every node with one query per interval. This file is the
-- canonical DDL and is kept in sync with `cacheEpochTable()` in
-- `lib/src/tomserver/cache/cache_epoch_sql.dart`;
-- `test/framework_schema_test.dart` replays this chain and compares the schema
-- it builds against the descriptor, so the two cannot drift apart.
--
-- Apply this file when the application's database user is not permitted to run
-- DDL, and construct the store with `createSchema: false`. A store over a
-- renamed table ships no migration of its own: call `cacheEpochTableDdl(name)`
-- with the name you passed the constructor and apply what it returns.
--
-- Notes on the shape:
--
--  * a row exists once its epoch was first raised; an epoch never raised is 0.
--  * the primary key starts with `namespace`, which is what every node's read
--    filters by, so no further index is needed.

CREATE TABLE IF NOT EXISTS tom_cache_epoch (
  namespace VARCHAR(64)  NOT NULL,
  epoch_key VARCHAR(191) NOT NULL,
  epoch     BIGINT       NOT NULL,
  PRIMARY KEY (namespace, epoch_key)
);
