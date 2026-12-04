---
name: redis
description: Redis and Valkey key design, data-structure choice, caching, rate limiting, locks, queues and streams, application client usage, memory, eviction, persistence, replication, cluster operations and safe key-schema changes. Use when writing or reviewing code that uses Redis/Valkey (ioredis, node-redis, redis-py, Jedis/Lettuce, go-redis, StackExchange.Redis), designing cache layers or keys, diagnosing latency spikes, memory or eviction problems, big or hot keys, or configuring ElastiCache, MemoryDB, Upstash, Redis Cloud or self-hosted Redis. Not for picking a database (use choosing-a-database) or deep vector search design (use vector-databases).
license: MIT
metadata:
  version: "0.1.0"
  targets: "Redis 7.x-8.x and Valkey 7.2+"
---

# Redis / Valkey

## Mental model
- **In memory.** The whole dataset lives in RAM, bounded by `maxmemory`. Persistence (RDB snapshots, AOF log) is optional and has a loss window.
- **One thread executes commands.** Every command is atomic, and **one slow command blocks every client**: `KEYS`, `DEL` of a huge key, `SMEMBERS` or `HGETALL` on huge collections, or a long Lua script.
- **No rollback.** `MULTI/EXEC` queues commands but doesn't undo them on error. Lua scripts and Functions run atomically.
- **Asynchronous replication.** A write acknowledged by the primary can be lost on failover. `WAIT` reduces that risk but doesn't make Redis strongly consistent.
- **Cluster has 16384 hash slots.** Multi-key commands, transactions and scripts need all their keys in the same slot, which you control with `{hash tags}`.
- **Valkey** is the BSD-licensed fork and is command-compatible for everything in this skill. Managed services differ in which commands they allow (`CONFIG`, `KEYS`, modules).

## Critical rules (ordered by impact)
1. **CRITICAL.** Never run `KEYS` (or `FLUSHALL`/`FLUSHDB`) in production code or against production. Iterate with `SCAN` + `MATCH` + `COUNT`. See [queries](references/queries.md).
2. **CRITICAL.** Every cache key gets a TTL. Set `maxmemory` and an eviction policy that fits the role: `allkeys-lru`/`allkeys-lfu` for a pure cache, `noeviction` when Redis holds data or queues. See [operations](references/operations.md).
3. **CRITICAL.** Don't use Redis as the only copy of important data unless you've deliberately chosen persistence (AOF `everysec`), replication and failover, and the user accepts the loss window. See [operations](references/operations.md).
4. **HIGH.** Read-modify-write must be atomic: `INCR`/`HINCRBY`, `SET ... NX/XX/GET`, Lua or Functions, or `WATCH`/`MULTI`. Never GET, compute, then SET. See [queries](references/queries.md).
5. **HIGH.** Avoid big keys (strings over ~1 MB, collections over ~10k elements) and hot keys. Split or shard them, and delete big keys with `UNLINK`. See [modeling](references/modeling.md).
6. **HIGH.** Batch round trips with pipelining, `MGET`/`MSET` or multi-field `HSET`. No per-item commands inside loops. See [queries](references/queries.md).
7. **HIGH.** Use namespaced keys (`app:entity:id`), the right data structure, and hash tags only where multi-key atomicity is needed. See [modeling](references/modeling.md).
8. **HIGH.** Reuse connections (a pool or multiplexed client), set timeouts, retry with backoff, and never open a connection per request. See [queries](references/queries.md).
9. **MEDIUM.** Locks: `SET lock token NX PX ttl`, release with a compare-and-delete script, and add fencing tokens when correctness matters. See [queries](references/queries.md).
10. **MEDIUM.** Use Streams with consumer groups for queues that need durability and acknowledgment. Pub/Sub is fire-and-forget and loses messages while a subscriber is offline. See [modeling](references/modeling.md).

## By task
- Key naming, choosing structures, sizing, cluster slots: [references/modeling.md](references/modeling.md)
- Caching, rate limits, locks, queues, pipelining, Lua, client code: [references/queries.md](references/queries.md)
- Memory, eviction, persistence, replication, cluster, latency triage, security: [references/operations.md](references/operations.md)
- Changing key formats, moving data, upgrading, moving to cluster: [references/migrations.md](references/migrations.md). Also follow `database-safety` if it is installed.

## Review checklist
- [ ] No `KEYS`, and no unbounded `SMEMBERS`/`HGETALL`/`LRANGE 0 -1`/`ZRANGE 0 -1` on collections that can grow.
- [ ] Every cache or ephemeral key has a TTL (with jitter for bulk-populated keys).
- [ ] Atomic operations are used for counters, claims and check-then-set logic.
- [ ] Commands in loops are pipelined or batched.
- [ ] Keys are namespaced. Multi-key operations in cluster mode use hash tags without creating a hot slot.
- [ ] Clients are created once, with connect, command and retry timeouts set.
- [ ] Cache invalidation deletes the key on write rather than setting it, and cache-miss stampedes are handled.
- [ ] Locks have a TTL, are released only by their owner, and critical sections tolerate the lock expiring.
- [ ] Data that matters isn't stored only in Redis, unless persistence and replication are configured deliberately.
- [ ] Redis isn't reachable from the internet, and it uses ACL users and TLS.

## Go deeper (optional, vendor-specific)
- Official Redis skills (including search, semantic cache and the docs MCP): `npx skills add redis/agent-skills`.
