---
name: dynamodb
description: Amazon DynamoDB data modeling (access-pattern-first, single-table and multi-table design), partition and sort key design, GSIs and LSIs, queries, conditional writes, transactions, capacity and cost, streams, TTL, operations and safe schema evolution. Use this before answering any DynamoDB question, including ones that look like ordinary SDK usage (pagination, single-table design, ElectroDB entities) — DynamoDB's correct patterns differ sharply from SQL habits and are easy to get subtly wrong. Use when designing DynamoDB tables or keys, writing or reviewing code using the AWS SDK DynamoDB client/DocumentClient, boto3, ElectroDB, DynamoDB Toolbox, Dynamoose or PynamoDB, paginating with LastEvaluatedKey, diagnosing throttling, hot partitions or high costs, or planning migrations, backfills or GSI changes. Not for Cassandra/ScyllaDB including the Alternator API (use cassandra) or choosing a database (use choosing-a-database).
license: MIT
metadata:
  version: "0.1.0"
  targets: "Amazon DynamoDB (2026 service limits; verify current quotas in AWS docs)"
---

# DynamoDB

## Mental model
- **Key-value with item collections.** Every item has a partition key (PK) and an optional sort key (SK). Efficient operations are `GetItem` (exact key) and `Query` (one PK, with an SK condition and sort order). `Scan` reads the whole table, so it's a batch tool, never a request-path tool.
- **Hash partitioning.** Each physical partition serves limited throughput (on the order of 3000 RCU and 1000 WCU). Adaptive capacity helps, but **one hot key still throttles**.
- **GSIs are asynchronously maintained copies** with their own keys. They're eventually consistent, and they cost write capacity on every base-table write that affects them.
- **Hard limits:** items are at most 400 KB, a Query or Scan page is at most 1 MB, and transactions take at most 100 items. Filter expressions run *after* the read, so you pay for everything read.
- **No joins or ad-hoc queries.** Access patterns must be known up front and encoded into keys and indexes. Cost is directly proportional to item size × request count.

## Critical rules (ordered by impact)
1. **CRITICAL.** List every access pattern first, then design PK, SK and GSIs so each one is a `GetItem` or `Query`. No `Scan` in request paths. See [modeling](references/modeling.md).
2. **CRITICAL.** Use high-cardinality, evenly accessed partition keys. Write-shard hot keys (suffix `#0..N`). Never use a low-cardinality key like a status or a date as the PK. See [modeling](references/modeling.md).
3. **HIGH.** Use condition expressions for uniqueness and concurrency (`attribute_not_exists(PK)`, a version number for optimistic locking). Never read-check-write without a condition. See [queries](references/queries.md).
4. **HIGH.** Paginate with `LastEvaluatedKey`, and expect 1 MB pages. A `FilterExpression` doesn't reduce consumed capacity. See [queries](references/queries.md).
5. **HIGH.** Keep items small. Put large blobs in S3 with a pointer, and split rarely-read attributes into separate items. See [modeling](references/modeling.md).
6. **HIGH.** Use single-table design when entities are fetched together in one Query (item collections). Separate tables are fine, and simpler, when they're not. See [modeling](references/modeling.md).
7. **HIGH.** Turn on deletion protection and PITR for every table that matters. See [operations](references/operations.md).
8. **MEDIUM.** Use on-demand capacity for unknown or spiky traffic, and provisioned capacity with auto scaling for steady traffic. Watch throttling metrics, including on GSIs. See [operations](references/operations.md).
9. **MEDIUM.** Batch operations return `UnprocessedItems`/`UnprocessedKeys`. Retry them with exponential backoff. See [queries](references/queries.md).

## By task
- Access patterns, keys, single vs multi-table, GSI/LSI, item design: [references/modeling.md](references/modeling.md)
- Reads, writes, conditions, transactions, pagination, SDK code: [references/queries.md](references/queries.md)
- Capacity, throttling, cost, streams, TTL, backups, monitoring: [references/operations.md](references/operations.md)
- New access patterns, GSI changes, key changes, backfills, table moves: [references/migrations.md](references/migrations.md). Also follow `database-safety` if it is installed.

## Review checklist
- [ ] Every access pattern maps to a GetItem or Query on the table or a GSI. No Scans in request paths.
- [ ] PKs are high-cardinality, with hot keys sharded. GSI keys are also checked for hotness.
- [ ] Writes that must be unique or must not overwrite use `ConditionExpression`.
- [ ] Pagination loops on `LastEvaluatedKey`. Batch retries handle unprocessed items.
- [ ] Items are well under 400 KB, and large or rarely-read data is split off or stored in S3.
- [ ] GSI projections are minimal (KEYS_ONLY / INCLUDE) unless reads need ALL.
- [ ] Deletion protection and PITR are on. IAM is least-privilege per table and index ARN.
- [ ] TTL attributes are epoch **seconds**, and reads filter out expired-but-not-yet-deleted items.

## Go deeper (optional, vendor-specific)
- AWS publishes official MCP servers (including DynamoDB data-modeling guidance) and the "Amazon DynamoDB Developer Guide → Best practices".
- NoSQL Workbench helps visualize single-table designs.
