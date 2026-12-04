# Cassandra / ScyllaDB queries and driver usage

### Only query along the primary key. Impact: CRITICAL
Valid efficient queries:
- `WHERE pk = ?` (every partition-key column given)
- plus clustering filters **in declared order**: `AND c1 = ? AND c2 > ?`
- `IN` on the partition key: keep it to a handful of values, or better, issue parallel async queries

Never use these in application paths:
- `ALLOW FILTERING` (scans and filters on coordinators)
- a `SELECT` without the partition key
- `SELECT count(*) FROM table`
- secondary-index queries without a partition key on large tables

### Secondary indexes: use them carefully. Impact: HIGH
- Legacy 2i is local per node, so a query without the partition key hits every node. It's acceptable only *together with* a partition-key restriction, or for tiny tables.
- **SAI** (Storage-Attached Indexes, Cassandra 5.0+, also on Astra) is far better, supporting multiple predicates and numeric ranges. Global queries still fan out, so treat SAI as a flexibility tool, not a reason to skip query-first modeling.
- **ScyllaDB global secondary indexes** are backed by a hidden table. They work for selective lookups, but each indexed write costs an extra write.

### Consistency levels. Impact: HIGH
| Use | Write CL | Read CL |
|---|---|---|
| Default, multi-DC | `LOCAL_QUORUM` | `LOCAL_QUORUM` |
| Read-your-writes in one DC (RF = 3) | `LOCAL_QUORUM` | `LOCAL_QUORUM` (2 + 2 > 3) |
| Telemetry where loss or staleness is fine | `ONE` / `LOCAL_ONE` | `LOCAL_ONE` |
| Avoid | `ALL` (one node down = failure), `ANY` | `ALL` |

The `QUORUM` level (as opposed to `LOCAL_QUORUM`) spans datacenters and adds WAN latency.

### Lightweight transactions (LWT). Impact: HIGH
```sql
INSERT INTO users_by_email (email, user_id) VALUES (?, ?) IF NOT EXISTS;
UPDATE accounts SET balance = ? WHERE id = ? IF balance = ?;
```
- Paxos takes about 4 round trips plus a read, so it's much slower than a plain write and contends under concurrency. Use it for uniqueness claims and compare-and-set, not routine writes.
- Use `SERIAL`/`LOCAL_SERIAL` for the Paxos phase, and read LWT-written data with `SERIAL` when you need linearizability.
- Don't mix LWT and non-LWT writes on the same data. Non-Paxos writes can break the guarantees.

### Batches. Impact: HIGH
- **Logged batch:** all-or-eventually-all across tables or partitions. Use it to keep denormalized copies of one entity in sync. It's not faster.
- **Unlogged batch:** only for rows in the **same partition**. Across partitions it overloads the coordinator.
- Bulk loading: use many concurrent async single-partition writes, or a tool (DSBulk, Spark Cassandra Connector, `sstableloader`, `nodetool refresh` for Scylla). Don't send large batches.
- Respect `batch_size_warn_threshold` warnings.

### Driver usage. Impact: HIGH
- Create **one session per application** and reuse it (it's heavy). Use **prepared statements** for everything, which enables token-aware routing and prevents CQL injection.
- Load balancing: DC-aware plus token-aware, or **shard-aware** with ScyllaDB drivers. Set the local DC explicitly.
- Paging: set a fetch size (e.g. 500–5000). For user-facing pagination, use the driver's paging state, or keyset by clustering column (`WHERE pk = ? AND ts < ?`).
- Mark statements idempotent where they are, so retries and speculative execution are safe. Counter updates and list appends aren't idempotent.
- Set timeouts with the server-side timeouts in mind. Avoid retry storms.

### Writes. Impact: MEDIUM
- `INSERT` and `UPDATE` are both upserts.
- Use `USING TTL` for per-row expiry, or table `default_time_to_live`.
- Use `USING TIMESTAMP` only if you understand last-write-wins conflict resolution. Clock skew between clients decides the winner, so keep NTP healthy.
