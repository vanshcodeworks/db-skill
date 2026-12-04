# Cassandra / ScyllaDB data modeling

## The process (query-first)
1. **List the application's queries.** For each one: filter attributes, sort order, result size, frequency and latency target.
2. **Design one table per query.** The partition key is the equality filters that group rows. The clustering columns are the sort order or range filter.
3. **Estimate partition size** for the largest realistic case: rows × average row size. Bucket the partition if it's unbounded.
4. **Map writes.** Each logical write updates every table that holds a copy of that data (denormalization). Decide how they stay consistent: logged batch, idempotent retries, or reconciliation.

## Example
Query: "latest 50 readings for a sensor on a given day", plus a range within the day.
```sql
CREATE TABLE readings_by_sensor_day (
  sensor_id  uuid,
  day        date,              -- time bucket bounds the partition
  ts         timestamp,
  value      double,
  PRIMARY KEY ((sensor_id, day), ts)
) WITH CLUSTERING ORDER BY (ts DESC)
  AND default_time_to_live = 7776000          -- 90 days
  AND compaction = {'class': 'TimeWindowCompactionStrategy',
                    'compaction_window_unit': 'DAYS', 'compaction_window_size': 1};

SELECT ts, value FROM readings_by_sensor_day
WHERE sensor_id = ? AND day = ? LIMIT 50;
```

## Rules

### Bound every partition. Impact: CRITICAL
- Rules of thumb: under about 100 MB and under about 100k rows per partition. Both engines log large-partition warnings during compaction (ScyllaDB also records them in `system.large_partitions`).
- Choose bucket granularity (hour, day or month) from the write rate, so a bucket stays within those bounds.
- A query spanning buckets issues one query per bucket, run asynchronously in parallel.
- **Hot partitions:** one very active key (a celebrity user, a global counter) overloads its replicas. Spread it with a synthetic suffix `(user_id, shard)` where `shard = hash(x) % N`, and read all N shards.

### Primary key = uniqueness + access. Impact: CRITICAL
Rows with the same full primary key **overwrite** each other (an upsert). Include a unique clustering column (a `timeuuid`, an event ID) when several events can share a timestamp.

### Avoid tombstone-heavy designs. Impact: HIGH
Tombstones are created by:
- `DELETE`
- writing `null` explicitly: use unset values or omit the column (drivers support "unset" for prepared statements)
- overwriting a whole collection (`SET tags = {...}` writes a range tombstone first; use `tags = tags + {...}`)
- TTL expiry

**Queue pattern = anti-pattern.** Inserting work and then deleting it after processing produces partitions full of tombstones, and reads slow down or fail (`tombstone_failure_threshold`, default 100k). Use a real queue (Kafka, SQS, Redis Streams).

### Prefer simple types; use collections only when small. Impact: MEDIUM
- Collections (`set`, `list`, `map`) are for small groups (tens of items). They're read whole.
- `list` operations that set or remove by index need read-before-write. Prefer `set` or `map`.
- Frozen UDTs or collections are stored as a single blob and must be rewritten whole.
- Counters live in counter-only tables and aren't idempotent: a retried increment can double-count.

### Denormalize deliberately. Impact: HIGH
- Duplicating data across query tables is normal.
- Write all copies of the same entity in a **logged batch** (atomic, eventually) or with idempotent retries.
- Avoid materialized views. They're experimental and disabled by default in Cassandra 4.0+, and ScyllaDB's implementation has its own caveats. Maintain the tables in application code.

### Choose time-ordered IDs. Impact: MEDIUM
Use `timeuuid` (`now()`) or app-generated time-sortable IDs as clustering columns for event streams. `uuid` (v4) as a partition key distributes well.
