# Polyglot persistence patterns

## Ground rules
1. **One system of record per fact.** Every other store holds derived data and must be **rebuildable** from the source. Keep a documented, tested rebuild job (a full reindex or re-cache).
2. **No naive dual writes.** `db.save(x); search.index(x)` in application code eventually diverges: a crash between the two calls, retries, or out-of-order writes. Use an outbox or CDC.
3. **State the staleness budget** for each derived store (e.g. "search lags by up to 5 s"), and design the UX around it.

## Cache-aside (Redis in front of the primary)
```
read:  v = cache.get(k); if miss → v = db.read(); cache.set(k, v, ttl=jittered)
write: db.write(); cache.delete(k)        # delete, don't set: avoids racing stale values
```
- **Always set a TTL.** Add random jitter (±10–20%) so keys don't all expire together.
- **Stampede protection.** When a hot key expires, use a short lock (`SET k:lock 1 NX PX 5000`) so only one caller recomputes it. Alternatively, refresh early before expiry, or serve stale data while recomputing.
- **Cache negative results** (not-found) with a short TTL, so a missing key doesn't hammer the database.
- **Version keys on schema change** (`user:v2:{id}`) instead of flushing everything.
- **Don't cache what you can't invalidate correctly.** Personalized and permission-dependent data needs the user or tenant in the key.

## Transactional outbox (the default way to propagate changes)
```sql
BEGIN;
  UPDATE orders SET status = 'paid' WHERE id = $1;
  INSERT INTO outbox (aggregate_type, aggregate_id, event_type, payload)
  VALUES ('order', $1, 'order.paid', $2::jsonb);
COMMIT;
```
- A relay process reads the outbox (polling with `FOR UPDATE SKIP LOCKED`, or CDC on the outbox table) and publishes to a queue or Kafka, or applies changes directly to Redis, Elasticsearch or a vector store. It marks or deletes rows once delivered.
- Delivery is **at least once**, so consumers must be idempotent: upsert by ID, and ignore events older than the stored version.
- Order matters per aggregate. Partition by aggregate ID, and carry a version or `updated_at` to discard out-of-order updates.

## Change data capture (CDC)
- Read the database's change log: Postgres logical replication, MySQL binlog, MongoDB change streams, DynamoDB Streams, Cassandra CDC. Tools include Debezium, managed connectors and cloud DMS.
- Pros: no application changes, and it catches every write path (including manual fixes).
- Cons: schema changes ripple downstream; you need replication-slot hygiene (an abandoned Postgres slot fills the disk); payloads are row-level rather than business events.
- Common pattern: CDC on the **outbox table** gives business events with log-based delivery.

## Search sidecar (Elasticsearch/OpenSearch next to the primary)
- Build documents from the source of truth: denormalize joins at index time.
- Write through an **alias**. For mapping changes, create the new index, bulk load it, catch up from the outbox or CDC, then atomically swap the alias.
- Search returns IDs, so hydrate authoritative fields (price, stock, permissions) from the primary when correctness matters.

## Vector index sync
- Store the embedding model name and version with each vector.
- Re-embed on content change through the outbox. A model upgrade means building a new collection or column in parallel, then swapping.
- Keep source text and metadata in the primary, and filter by permissions or tenant **in the vector query**, not after it.

## CQRS / read models
- For expensive read shapes (dashboards, feeds), maintain projections from events (outbox) in whichever store fits: a Redis zset, a denormalized Postgres table, a Cassandra table per query.
- Projections are disposable. Rebuild them by replaying events or re-querying the source.

## Cross-store transactions: don't
There is no practical atomic commit across different databases. Use one of these instead:
- outbox + idempotent consumers
- a saga: a sequence of local transactions with compensating actions on failure
- redesign so the invariant lives inside one store
