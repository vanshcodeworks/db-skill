---
name: mongodb
description: MongoDB document modeling, indexing, query and aggregation tuning, application code, operations and safe schema evolution. Use when designing collections or embedding vs referencing, writing or reviewing MongoDB queries, aggregation pipelines or indexes, using drivers or ODMs (Mongoose, Motor/PyMongo, Spring Data MongoDB, Prisma on MongoDB), diagnosing slow queries, COLLSCANs, memory or replication lag, choosing shard keys, or migrating document shapes on MongoDB or Atlas (including DocumentDB/Cosmos DB Mongo API with caveats). Not for picking a database (use choosing-a-database) or Atlas Vector Search design in depth (see vector-databases).
license: MIT
metadata:
  version: "0.1.0"
  targets: "MongoDB 6.0+, with notes for 7.x-8.x"
---

# MongoDB

## Mental model
- **The document is the unit of atomicity.** A write to a single document is atomic. Multi-document transactions exist but cost latency and resources, so model data so that most invariants live inside one document.
- **Design for how the data is read.** Data that's read together should be stored together, as long as it's bounded. Max document size is 16 MB, and large documents are slow long before that limit.
- **The working set must fit in RAM.** That means the WiredTiger cache must hold the hot indexes and documents. Once it doesn't, latency jumps to disk speed.
- **Indexes are designed per query shape.** A query plan typically uses one index, so compound indexes must match equality, sort and range (ESR).
- **Replica sets replicate asynchronously.** Durability and freshness are chosen per operation through write concern, read concern and read preference.
- **Sharding is driven by the shard key.** Queries without the shard key fan out to every shard (scatter-gather).

## Critical rules (ordered by impact)
1. **CRITICAL.** Never pass raw request objects into filters. Operator injection (`{"$ne": null}`, `$where`, `$expr`) bypasses auth checks. Cast and validate types. See [queries](references/queries.md).
2. **CRITICAL.** Never let arrays grow without bound (comments, events, followers). Move them to their own collection or bucket them. See [modeling](references/modeling.md).
3. **HIGH.** Order compound index fields as Equality → Sort → Range (ESR), and check plans with `explain("executionStats")`. See [queries](references/queries.md).
4. **HIGH.** Embed one-to-few data that's read together; reference one-to-many-unbounded or many-to-many data, and data updated independently. See [modeling](references/modeling.md).
5. **HIGH.** Use atomic update operators (`$inc`, `$set`, `$push` with `$slice`, `findOneAndUpdate`, upsert with a unique index) instead of read-modify-write in the app. See [queries](references/queries.md).
6. **HIGH.** Use range-based pagination on an indexed sort key (`_id` or `(createdAt, _id)`), not a large `skip()`. See [queries](references/queries.md).
7. **HIGH.** Choose the shard key carefully: high cardinality, even write distribution, present in common queries, not monotonic unless hashed. See [operations](references/operations.md).
8. **HIGH.** Use `w: "majority"` (the default since 5.0) for data you can't lose. Reads from secondaries may be stale. See [operations](references/operations.md).
9. **MEDIUM.** Evolve schemas with a `schemaVersion` field plus batched or lazy migration, and add `$jsonSchema` validation in `warn` mode before `error`. See [migrations](references/migrations.md).
10. **MEDIUM.** Use one `MongoClient` per process, reused everywhere. Never connect per request. See [operations](references/operations.md).

## By task
- Collections, embedding vs referencing, patterns, time series: [references/modeling.md](references/modeling.md)
- Queries, indexes, aggregation, ODM code, pagination: [references/queries.md](references/queries.md)
- Slow cluster, memory, replication, sharding, backups, connections: [references/operations.md](references/operations.md)
- Changing document shape, indexes, validation or shard key on live data: [references/migrations.md](references/migrations.md). Also follow `database-safety` if it is installed.

## Review checklist
- [ ] Filters built from user input are type-checked. No `$where` and no server-side JS built from user input.
- [ ] No arrays that can grow without bound, and no document that can approach MB sizes.
- [ ] Every frequent query has an ESR-ordered index. No `COLLSCAN` and no in-memory `SORT` on large collections.
- [ ] No N+1 queries (`populate` in loops, per-item `findOne`). Use `$in`, `$lookup` or a denormalized field.
- [ ] Updates use operators, not whole-document replacement. Upserts are backed by a unique index.
- [ ] Pagination is range-based. User-facing queries have a `limit`.
- [ ] Transactions are used only where needed, are short, and retry on `TransientTransactionError`.
- [ ] Mongoose: `.lean()` for read-only queries, `autoIndex` off in production, indexes created by migrations.
- [ ] Write concern is correct for critical data, and readPreference secondary is used only where staleness is fine.

## Go deeper (optional, vendor-specific)
- Official MongoDB skills and MCP server: `npx skills add mongodb/agent-skills`. Plugin install commands for Claude Code, Cursor and Codex are in that repo's README.
- Atlas Performance Advisor and Query Insights for index suggestions on Atlas.
