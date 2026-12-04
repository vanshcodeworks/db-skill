---
name: cassandra
description: Apache Cassandra and ScyllaDB (CQL) data modeling, query design, consistency, tombstones, compaction, repairs, cluster operations and schema evolution. Use when designing CQL tables, partition and clustering keys, writing or reviewing CQL or driver code (DataStax/Apache drivers, gocql, scylla drivers), diagnosing slow reads, timeouts, tombstone warnings, hot or large partitions, choosing consistency levels or compaction strategies, or running Cassandra, ScyllaDB, DataStax Astra, Amazon Keyspaces or Azure Managed Cassandra. Not for DynamoDB (use dynamodb) or choosing a database (use choosing-a-database).
license: MIT
metadata:
  version: "0.1.0"
  targets: "Apache Cassandra 4.1-5.0 and ScyllaDB 5.x-2025.x"
---

# Cassandra / ScyllaDB

## Mental model
- **The partition key decides placement.** It's hashed to a token, which determines the replica nodes. **Every efficient query names the full partition key**; anything else scans the cluster.
- **Clustering columns sort rows inside a partition.** Range queries and ordering work only within one partition, and only along the clustering order.
- **Writes are cheap appends** (commit log plus memtable, flushed to immutable SSTables). Reads merge SSTables. Updates and deletes are just writes, and **a delete writes a tombstone** that reads must skip until compaction purges it, after `gc_grace_seconds`.
- **Consistency is tunable per query.** With replication factor RF, a read is guaranteed to see the latest acknowledged write when R + W > RF (e.g. `LOCAL_QUORUM` for both, with RF = 3).
- **No joins and no cross-partition transactions.** Denormalize: **one table per query**, and write to all of them.
- **ScyllaDB** is CQL-compatible and runs one shard per core in C++. Use **shard-aware drivers**. Newer versions use tablets for elastic data distribution. Most modeling rules here apply unchanged.

## Critical rules (ordered by impact)
1. **CRITICAL.** Design query-first. List every query, then design one table per query, with `PRIMARY KEY ((partition key), clustering columns)` matching its filter and sort. See [modeling](references/modeling.md).
2. **CRITICAL.** Bound partition size. Rule of thumb: under ~100 MB and ~100k rows. Use time buckets (`(sensor_id, day)`) for growing data. See [modeling](references/modeling.md).
3. **CRITICAL.** Never use `ALLOW FILTERING`, full-table `SELECT`, or `count(*)` over a table in application paths. See [queries](references/queries.md).
4. **CRITICAL.** Run repairs on every node more often than `gc_grace_seconds` (default 10 days), or deleted data can come back. See [operations](references/operations.md).
5. **HIGH.** Avoid tombstone storms. Don't use Cassandra as a queue, don't write explicit nulls (each one is a tombstone), and don't overwrite whole collections. Use TTL with TWCS for expiring time series. See [modeling](references/modeling.md).
6. **HIGH.** Use `LOCAL_QUORUM` reads and writes in multi-datacenter clusters. Avoid `ALL`. Use `ONE` only for data that tolerates staleness. See [queries](references/queries.md).
7. **HIGH.** Use lightweight transactions (`IF NOT EXISTS`, `IF col = ?`) only when needed, because they cost about 4 round trips. Don't mix LWT and non-LWT writes on the same cells. See [queries](references/queries.md).
8. **HIGH.** Batches are for atomicity across denormalized tables of the same entity (logged), or for a single partition (unlogged). They aren't a bulk-loading tool. See [queries](references/queries.md).
9. **MEDIUM.** Use prepared statements, token-aware or shard-aware load balancing, and paging. See [queries](references/queries.md).
10. **MEDIUM.** Pick compaction per table: STCS for write-heavy, LCS for read-heavy or update-heavy, TWCS for TTL'd time series, UCS on Cassandra 5.0+. See [operations](references/operations.md).

## By task
- Tables, keys, bucketing, denormalization, types: [references/modeling.md](references/modeling.md)
- CQL queries, consistency, LWT, batches, driver usage, indexes: [references/queries.md](references/queries.md)
- Repairs, compaction, tombstones, latency triage, capacity, backups: [references/operations.md](references/operations.md)
- Changing primary keys, adding tables, backfills, schema changes: [references/migrations.md](references/migrations.md). Also follow `database-safety` if it is installed.

## Review checklist
- [ ] Every query restricts the full partition key (and clustering prefixes in order). No `ALLOW FILTERING`.
- [ ] Partition growth is bounded (buckets or TTL), and the worst-case size has been estimated.
- [ ] No queue or "delete after processing" pattern, no explicit null inserts, and no full-collection overwrites in hot paths.
- [ ] Consistency levels are set deliberately (`LOCAL_QUORUM` by default), and the driver uses DC-aware, token- or shard-aware routing.
- [ ] Statements are prepared, with no string-concatenated CQL.
- [ ] LWT is used only where uniqueness or compare-and-set is truly required.
- [ ] Batches contain only the same entity's rows (logged) or one partition (unlogged).
- [ ] Repairs are scheduled (Reaper, or nodetool/Scylla Manager) within `gc_grace_seconds`.

## Go deeper (optional, vendor-specific)
- ScyllaDB official skills (data modeling, cloud setup, vector search): `npx skills add scylladb/agent-skills`.
- DataStax Astra and Amazon Keyspaces have service-specific limits (e.g. Keyspaces doesn't support all CQL features), so check their docs.
