# Destructive commands, safer alternatives and read-only access, per engine

Commands in the **Destructive** column need explicit user confirmation (see SKILL.md §3).

## PostgreSQL
- **Destructive:**
  - `DROP DATABASE/SCHEMA/TABLE/COLUMN`, `DROP ... CASCADE` (silently drops dependent objects)
  - `TRUNCATE`
  - `DELETE`/`UPDATE` without a WHERE clause
  - data-losing `ALTER COLUMN TYPE`
  - `pg_terminate_backend`
  - `pg_drop_replication_slot`
  - `VACUUM FULL` (full lock and rewrite)
  - `ALTER SYSTEM`
  - `pg_resetwal`
- **Dry run:** `BEGIN; ...; ROLLBACK;` works for DML and most DDL. It doesn't work for `CREATE INDEX CONCURRENTLY`, `CREATE/DROP DATABASE`, or `VACUUM`.
- **Safer options:**
  - Batched deletes by primary key.
  - `DROP PARTITION` for time-based retention.
  - Rename to `_deprecated_<date>` and drop in a later release.
  - `CREATE TABLE backup_x AS TABLE x` before small risky fixes.
- **Read-only access:**
```sql
CREATE ROLE agent_ro LOGIN PASSWORD '...';  -- or IAM/cert auth
GRANT CONNECT ON DATABASE app TO agent_ro;
GRANT USAGE ON SCHEMA public TO agent_ro;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO agent_ro;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT ON TABLES TO agent_ro;
ALTER ROLE agent_ro SET default_transaction_read_only = on;
ALTER ROLE agent_ro SET statement_timeout = '30s';
```

## MySQL / MariaDB
- **Destructive:**
  - `DROP DATABASE/TABLE`
  - `TRUNCATE`
  - `DELETE`/`UPDATE` without a WHERE clause
  - `ALTER TABLE ... DROP COLUMN`
  - `RESET MASTER` / `RESET BINARY LOGS AND GTIDS`
  - `PURGE BINARY LOGS`
  - `KILL`
  - `SET GLOBAL ...`
- **Dry run:** DDL commits implicitly and can't be rolled back. DML can be dry-run inside `START TRANSACTION; ...; ROLLBACK;` on InnoDB tables.
- **Safer options:**
  - `mysql --safe-updates`, or `SET SQL_SAFE_UPDATES = 1`, which rejects UPDATE/DELETE without a key-based WHERE or LIMIT.
  - Batched `DELETE ... LIMIT n` loops.
  - gh-ost or pt-online-schema-change for large ALTERs.
- **Read-only access:** `CREATE USER 'agent_ro'@'%' IDENTIFIED BY '...'; GRANT SELECT, SHOW VIEW ON app.* TO 'agent_ro'@'%';` Optionally use `SET SESSION TRANSACTION READ ONLY`, or connect to a replica that has `super_read_only = ON`.

## SQLite
- **Destructive:**
  - `DROP TABLE`
  - `DELETE` without a WHERE clause
  - deleting or moving the `.db` file **or its `-wal`/`-shm` siblings while the database is in use** (corruption or lost commits)
  - `PRAGMA writable_schema = ON`
  - `PRAGMA journal_mode = OFF`
  - `PRAGMA synchronous = OFF` on data you care about
- **Dry run:** fully transactional. `BEGIN; ...; ROLLBACK;` covers DDL too.
- **Safer option:** back up first with `sqlite3 app.db ".backup backup.db"` or `VACUUM INTO 'backup.db'`. Never copy the file with `cp` while it's being written to.
- **Read-only access:** open with the URI `file:app.db?mode=ro`, or `sqlite3 -readonly app.db`.

## Redis / Valkey
- **Destructive:**
  - `FLUSHALL`, `FLUSHDB`
  - `KEYS pattern | xargs DEL` (KEYS blocks the server)
  - `CONFIG SET` (e.g. `maxmemory-policy`)
  - `SHUTDOWN`
  - `REPLICAOF host port` (wipes the replica's dataset)
  - `CLUSTER RESET`
  - `SCRIPT FLUSH` / `FUNCTION FLUSH`
  - `DEBUG`
  - `MIGRATE`
- **Dry run:** none. Count matching keys with `SCAN 0 MATCH prefix:* COUNT 1000` iterations first.
- **Safer options:**
  - Delete by pattern with `SCAN` + `UNLINK` (non-blocking free) in batches.
  - Set TTLs instead of mass deletes.
  - `BGSAVE` or a snapshot first.
- **Read-only access:** `ACL SETUSER agent on >secret ~* &* +@read -@dangerous -@write` (`-@dangerous` also excludes `KEYS`). Connect to a replica (replicas reject writes by default).

## MongoDB
- **Destructive:**
  - `db.dropDatabase()`
  - `coll.drop()`
  - `deleteMany({})`, or `deleteMany` with a too-broad filter
  - `updateMany({}, ...)`
  - `$out` / `$merge` into an existing collection (replaces or overwrites)
  - `dropIndexes()`
  - `renameCollection(..., dropTarget=true)`
  - `replSetReconfig`
  - `shutdown`
- **Dry run:**
  - Run `countDocuments(filter)` and `find(filter).limit(5)` with the identical filter first.
  - Multi-document transactions (replica set or sharded cluster) can be aborted.
- **Safer options:**
  - Batch deletes by `_id` range.
  - TTL indexes for expiry.
  - Back up the affected docs first with `mongodump --query`.
- **Read-only access:** a user with the built-in `read` role on the target database only. Most MongoDB MCP servers offer a read-only flag; enable it.

## Cassandra / ScyllaDB
- **Destructive:**
  - `DROP KEYSPACE/TABLE`
  - `TRUNCATE` (needs every node up)
  - `ALTER TABLE ... DROP column`
  - wide `DELETE`s (each one creates a tombstone that hurts reads until compaction)
  - `nodetool decommission/removenode/assassinate`
  - `nodetool clearsnapshot`
  - lowering the replication factor
  - raising the replication factor without running a repair afterwards
- **Dry run:** none. `SELECT count(*)` over a large table is itself dangerous (full scan with timeouts), so count per known partition instead.
- **Safer options:**
  - `auto_snapshot` (on by default) snapshots data on DROP or TRUNCATE. Verify it's enabled.
  - Run `nodetool snapshot` before schema work.
  - Expire data with TTLs instead of deleting it.
- **Read-only access:** `CREATE ROLE agent_ro WITH LOGIN = true AND PASSWORD = '...'; GRANT SELECT ON KEYSPACE app TO agent_ro;`

## Neo4j
- **Destructive:**
  - `MATCH (n) DETACH DELETE n`
  - broad `DETACH DELETE`
  - mass `REMOVE`/`SET`
  - `DROP DATABASE`
  - `DROP CONSTRAINT/INDEX`
  - `neo4j-admin database load/import` with overwrite
- **Dry run:**
  - Replace the write clause with `RETURN count(*)` using the identical `MATCH`.
  - Use an explicit transaction and roll it back.
- **Safer options:**
  - Batch large deletes: `MATCH (n:Temp) CALL (n) { DETACH DELETE n } IN TRANSACTIONS OF 10000 ROWS`.
  - On Enterprise or Aura, take a backup or snapshot first.
- **Read-only access:** a user with the built-in `reader` role. The driver's `READ` access mode is a routing hint, not enforcement, so use the role.

## DynamoDB
- **Destructive:**
  - `DeleteTable`
  - `UpdateTable` removing a GSI
  - scan-and-delete scripts
  - `BatchWriteItem` deletes
  - enabling TTL on the wrong attribute (items whose value is in the past get deleted)
  - disabling PITR
  - deleting backups
- **Dry run:** none. Run the same `Query`/`Scan` with `Select=COUNT` first. Use `ConditionExpression` on writes to guard against unexpected state.
- **Safer options:**
  - `DeletionProtectionEnabled=true` on every table that matters.
  - PITR enabled.
  - An on-demand backup (`CreateBackup`) before bulk changes.
- **Read-only access:** an IAM policy allowing only `dynamodb:GetItem`, `BatchGetItem`, `Query`, `Scan`, `Describe*`, `List*` on specific table ARNs. Use the AWS managed `AmazonDynamoDBReadOnlyAccess` policy only if the scope is acceptable.

## Elasticsearch / OpenSearch
- **Destructive:**
  - `DELETE /<index>`, especially with wildcards or `_all`
  - `_delete_by_query`
  - `_update_by_query`
  - `POST /<index>/_close`
  - cluster settings changes
  - deleting snapshots or repositories
  - reindexing into an existing index (overwrites documents with the same IDs)
  - ILM/ISM policies with a delete phase
- **Dry run:** run `_count` with the same query first. Run by-query operations with `wait_for_completion=false`, throttle with `requests_per_second`, and monitor or cancel through the `_tasks` API.
- **Safer options:**
  - Keep `action.destructive_requires_name: true` (the default in 8.x), which blocks wildcard deletes.
  - Read and write through aliases so an index can be swapped instead of mutated.
  - Snapshot before risky operations.
- **Read-only access:** a role with only the `read` and `view_index_metadata` privileges on specific index patterns, plus `monitor` at cluster level if needed.

## Vector databases
- **Destructive:**
  - deleting a collection or index (Qdrant `DELETE /collections/{name}`, Pinecone index delete or `delete_all` in a namespace, Milvus `drop_collection`, Weaviate class delete)
  - recreating a collection with a different dimension or metric (all vectors lost)
  - bulk delete by filter
  - with pgvector: everything listed under PostgreSQL
- **Dry run:** count with the same filter first (Qdrant `count`, Pinecone `describe_index_stats` per namespace).
- **Safer options:** build the new collection next to the old one and switch an alias (Qdrant collection aliases, Weaviate aliases) or a config pointer. Keep the old one until the new one is verified. Snapshot first (Qdrant snapshots, Pinecone collections or backups).
- **Read-only access:** use read-only API keys where the provider offers them (for example Qdrant JWT/RBAC read-only keys, Pinecone key roles). Otherwise use a separate project or index for agents.
