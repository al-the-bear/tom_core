-- tom:expand
-- The framework blob-store columns added after [006]-auth_blob_tables.sql copied the tables, in
-- auth_db: the same two columns tom_core_server's reference migrations add
-- (example/file_storage/migrations/system/main/tomcore/[6] and [7]), kept in
-- sync with the blobChunkTable() / blobManifestTable() descriptors in
-- lib/src/tomserver/file_storage/database_blob_sql.dart. The convergence test
-- in test/auth_blob_schema_test.dart fails if the chain and those descriptors drift apart.
--
-- tom_blob_chunk.written_at: when a chunk was staged, so the orphan-chunk
-- sweep spares an upload still being written.
-- tom_blob.version: the version a conditional write compares, fresh on every
-- write of the key, a copy and a move included.
--
-- Both nullable: a row written before them reads as old (chunk) or by its
-- upload_id (manifest). Untagged: schema, so it reaches every environment.
-- `ADD COLUMN IF NOT EXISTS` because this folder is also the database
-- container's first-boot initdb hook, so the script runs there and again
-- under the migration chain.
ALTER TABLE tom_blob_chunk ADD COLUMN IF NOT EXISTS written_at DATETIME(6) NULL;
ALTER TABLE tom_blob ADD COLUMN IF NOT EXISTS version VARCHAR(64) NULL;
