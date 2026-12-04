# Cassandra / ScyllaDB schema evolution

## What can and can't change
| Change | Possible? | How |
|---|---|---|
| Add a regular column | yes, cheap | `ALTER TABLE t ADD col type` |
| Drop a regular column | yes (data stays until compaction) | stop reading it first; snapshot first |
| Change a table option (compaction, TTL, gc_grace) | yes | `ALTER TABLE ... WITH ...` (compaction changes trigger recompaction I/O) |
| Change the partition key or clustering columns | **no** | new table + dual write + backfill |
| Change a column type | almost never (only limited compatible changes) | new column or new table |
| Rename a column | only primary-key columns, and only in limited cases | treat it as new column + backfill |
| Add a new query | yes | a new table designed for that query |

## Change the primary key (or add a query table): dual write + backfill. Impact: CRITICAL
1. Create the new table, `t_v2`, with the new key design.
2. Deploy code that **writes to both** `t` and `t_v2` (logged batch, or idempotent dual writes).
3. **Backfill** existing data from `t` into `t_v2`:
   - Use Spark Cassandra Connector, DSBulk unload+load, or a token-range scan job (`WHERE token(pk) > ? AND token(pk) <= ?`) at a throttled rate.
   - Write with `USING TIMESTAMP` set to the original write time (`WRITETIME(col)`), so the backfill never overwrites newer dual-written data.
4. **Verify:** sample-compare rows, and compare counts per token range.
5. **Switch reads** to `t_v2`, then stop writing `t`. After a safety period, snapshot `t` and drop it.

## Schema change hygiene. Impact: HIGH
- Apply DDL **one statement at a time, from one client**, and wait for schema agreement (`nodetool describecluster` shows a single schema version) before the next statement. Concurrent DDL from several clients causes schema disagreement.
- ScyllaDB with Raft-based schema management handles concurrent changes more safely, and newer Cassandra versions are moving the same way (transactional cluster metadata). Still serialize migrations.
- Don't run DDL during node bootstrap, decommission or an upgrade.
- Use a migration tool or versioned CQL scripts (e.g. `cassandra-migration`), and record the applied versions in a table.

## Dropping tables and keyspaces. Impact: CRITICAL
- With `auto_snapshot: true` (the default), `DROP` and `TRUNCATE` snapshot the data. Confirm it's enabled, and clean up those snapshots afterwards (`nodetool clearsnapshot`) once you're sure.
- `TRUNCATE` needs every node up and fails otherwise.
- Destructive DDL needs explicit human sign-off naming the keyspace and table (see `database-safety`).

## Changing the replication factor. Impact: HIGH
- `ALTER KEYSPACE ... WITH replication = {...}`, then run a **full repair** (raising RF) or `nodetool cleanup` (lowering RF).
- Until the repair finishes, reads at `LOCAL_QUORUM` may miss data.
- On ScyllaDB with tablets, follow the tablets-specific procedure in the docs.

## Pre-flight checklist
- [ ] The new tables were designed from queries, with partition sizes estimated.
- [ ] Dual writes are deployed before the backfill starts, and the backfill preserves write timestamps.
- [ ] Backfill throughput is throttled, and latency and pending compactions are monitored.
- [ ] Schema agreement is checked between DDL statements.
- [ ] A snapshot was taken before any drop, and the rollback plan is to keep the old table until reads have switched and been verified.
