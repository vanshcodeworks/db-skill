# MongoDB operations and performance rules

## Triage a slow cluster, in this order
1. **What's running now?** `db.currentOp({ active: true, secs_running: { $gt: 5 } })`, or the `$currentOp` aggregation. Killing an operation (`db.killOp(opid)`) is a production action, so confirm with the user first.
2. **Which query shapes are slow?** Use the profiler (`db.setProfilingLevel(1, { slowms: 100 })`, then `db.system.profile`), slow-query lines in the logs, or Atlas Query Insights. Group by query shape, not by individual query.
3. **Is the working set out of memory?** In `db.serverStatus().wiredTiger.cache`, compare bytes in cache with the maximum configured (by default 50% of (RAM − 1 GB)). Check "pages read into cache" per second, and total index size (`db.coll.stats().totalIndexSize`).
4. **Replication health:** `rs.status()` and `rs.printSecondaryReplicationInfo()` for lag, and the oplog window (`rs.printReplicationInfo()`).

## Durability and consistency

### Pick write and read concern deliberately. Impact: HIGH
- `w: "majority"` (the default since 5.0) survives a primary failover. `w: 1` can lose acknowledged writes during an election rollback. Use it only for data you can afford to lose.
- `readConcern: "majority"` returns only data that can't be rolled back. Use `"linearizable"` sparingly; it's slow.
- `readPreference: secondary` returns stale data, and is not a capacity strategy for read-your-own-writes paths. Use **causally consistent sessions** when a client must see its own writes on secondaries.

### Transactions: short, retried, and only when needed. Impact: MEDIUM
- The default limit is 60 s (`transactionLifetimeLimitSeconds`), and a transaction should be far shorter.
- Retry on the `TransientTransactionError` label, and retry the commit on `UnknownTransactionCommitResult`. The driver's `withTransaction()` callback API does both.
- Each transaction pins cache and oplog resources. A large transaction (many thousands of documents) hurts the whole cluster, so batch the work instead.

## Connections
- Create one `MongoClient` per process at startup and share it. It manages a pool (`maxPoolSize` defaults to 100 in most drivers).
- In serverless functions, create the client outside the handler so warm invocations reuse it.
- Total connections are roughly instances × `maxPoolSize`. Watch `serverStatus().connections`.
- Set `maxIdleTimeMS`, `serverSelectionTimeoutMS` and a socket or operation timeout (`timeoutMS` in newer drivers) so failures surface quickly.

## Sharding

### Shard key rules. Impact: CRITICAL
A good shard key has:
- **High cardinality**, so data can split into many chunks.
- **Even write frequency**, with no hot value (one giant tenant on a `tenantId` key is a hot shard).
- **Non-monotonic writes.** A monotonic key like an ObjectId or timestamp sends every insert to the last chunk on one shard. Use a hashed key, or a compound key such as `{ tenantId: 1, _id: 1 }`.
- **Presence in common queries.** Otherwise reads scatter-gather across every shard.

Refining a shard key (`refineCollectionShardKey`, 4.4+) or resharding (`reshardCollection`, 5.0+) is possible but heavy. Get the key right first. Shard only when a single replica set can't handle the load; vertical scaling and indexes come first.

### Watch the balancer and jumbo chunks. Impact: MEDIUM
Jumbo chunks come from a low-cardinality key. Schedule a balancing window if migrations hurt latency.

## Replication and the oplog
- Size the oplog to cover at least 24–72 h of writes, so a secondary that falls behind (or comes back from maintenance) can catch up without a full resync.
- Bulk jobs generate oplog bursts. Throttle them and watch secondary lag.
- An odd number of voting members, spread across failure domains, avoids split votes. An arbiter weakens majority write availability.

## Backups
- `mongodump` is fine for small databases, but it's not a consistent point-in-time backup of a busy sharded cluster.
- For production, use filesystem or cloud snapshots with oplog for point-in-time recovery, Atlas backups, or Ops Manager / Cloud Manager.
- **Test restores regularly**, and measure restore time against your RTO.

## Upgrades
- Upgrade one major version at a time.
- Upgrade the binaries, then set `featureCompatibilityVersion`. Wait before raising FCV so a downgrade stays possible.
- Read the compatibility notes; removed operators and changed defaults bite.
- Upgrade drivers to versions that support the new server.

## Security baseline
- Enable authentication with least-privilege roles (the application gets `readWrite` on its own database; agents get `read`).
- Use TLS, and don't bind to a public IP without IP allow-lists.
- Disable server-side JavaScript if it isn't used.
