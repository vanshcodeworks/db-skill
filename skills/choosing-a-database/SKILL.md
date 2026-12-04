---
name: choosing-a-database
description: Vendor-neutral guide to picking a database, or a combination of databases, for a workload. Covers requirement questions, a decision tree, trade-offs between relational, key-value, document, wide-column, graph, search and vector stores, polyglot persistence patterns (cache, search sidecar, outbox/CDC) and common wrong-tool mistakes. Use when someone asks which database to use, whether to switch or add a database (e.g. "should we move to MongoDB", "do we need Redis or a vector DB"), when designing a new system's storage layer, or when reviewing an architecture for storage fit. Not for tuning or modeling within a database already chosen; use that engine's skill (postgresql, mysql, sqlite, redis, mongodb, cassandra, neo4j, dynamodb, elasticsearch, vector-databases).
license: MIT
metadata:
  version: "0.1.0"
---

# Choosing a database

## Principles
1. **Start from access patterns, not data shape or hype.** Which queries run, how often, at what latency, over how much data.
2. **Default to one general-purpose relational database** (PostgreSQL, or MySQL if the team or platform already uses it). With JSON columns, full-text search, pgvector, PostGIS and partitioning, it covers most workloads up to large scale.
3. **Add a second store only for a concrete, measured need**, and keep exactly one system of record per piece of data. Every extra database costs backups, monitoring, upgrades, security review, consistency work and on-call knowledge.
4. **"Scale" alone is not a reason.** A single Postgres or MySQL node on modern hardware handles terabytes and thousands of transactions per second. Read replicas, partitioning, caching and better indexes come before a new engine.

## Ask these first (state assumptions when the user can't answer)
1. **Access patterns.** Point lookups by key? Ad-hoc filters and joins? Aggregations? Traversals? Text relevance? Similarity?
2. **Volume and growth.** Data size now and in 2 years; reads and writes per second at peak; read/write ratio.
3. **Consistency.** Do multiple records need to change atomically? Can readers tolerate stale data, and for how long?
4. **Latency.** p99 targets. Sub-millisecond, or tens of milliseconds?
5. **Availability and geography.** Single region or multi-region? Active-active writes? RPO/RTO?
6. **Query flexibility.** Are queries known up front, or will product and analysts invent new ones?
7. **Team and ops.** What does the team already run well? Managed or self-hosted? Cloud lock-in tolerance? Budget?

## Decision tree
```
Embedded / single-process / mobile / desktop / CLI / tests / edge read-mostly?
  └─ yes → SQLite (libSQL/Turso or Cloudflare D1 for replicated or edge)
System of record for business data?
  └─ default → PostgreSQL (or MySQL if already standard in the org)
     Move off the default only when one of these is concretely true:
     ├─ Ephemeral, sub-ms key access: cache, sessions, rate limits, leaderboards, locks
     │     → Redis/Valkey, NEXT TO the primary, not instead of it
     ├─ Aggregate-shaped documents read/written whole, schema varies a lot,
     │  sharding built in, team prefers documents      → MongoDB
     │     (check first: would Postgres jsonb do?)
     ├─ Very high write throughput, known queries, multi-region active-active,
     │  time-series/events/IoT, eventual consistency OK → Cassandra / ScyllaDB
     ├─ AWS-native, serverless, key-based access patterns known up front,
     │  minimal ops at any scale                        → DynamoDB
     ├─ Deep or variable-depth traversals: paths, networks, fraud rings,
     │  recommendations, knowledge graphs               → Neo4j
     │     (shallow or occasional hierarchy → recursive CTE in Postgres)
     ├─ Relevance-ranked full-text, facets, fuzzy search, log analytics at scale
     │     → Elasticsearch / OpenSearch as a SECONDARY index
     │     (simple in-app search → Postgres full-text first)
     ├─ Semantic similarity / RAG
     │     → pgvector if already on Postgres and up to tens of millions of vectors;
     │       dedicated vector DB (Qdrant, Milvus, Weaviate, Pinecone) beyond that,
     │       or for heavy filtered search or many tenants
     └─ Analytics over billions of rows (OLAP) → a columnar engine (ClickHouse, DuckDB,
           BigQuery, Snowflake, Redshift); outside this pack, but don't force OLTP stores to do it
```
Per-engine trade-offs are in [references/comparison-matrix.md](references/comparison-matrix.md). For keeping multiple stores in sync, see [references/polyglot-patterns.md](references/polyglot-patterns.md).

## Wrong-tool smells
- Picking NoSQL "for scale" with under about 1 TB of data and no measured bottleneck.
- MongoDB for heavily relational data: many-to-many relationships everywhere, constant `$lookup`, multi-document transactions on every write.
- Redis as the only copy of data you can't lose, without deliberately chosen persistence and replication settings.
- Cassandra or DynamoDB when queries are ad hoc, need joins, or will change often. Every new query needs a new table or index.
- Elasticsearch as the source of truth. It's a derived index; keep the canonical data elsewhere.
- A graph database for simple key or foreign-key lookups (no multi-hop traversals).
- A separate vector database for 100k embeddings when Postgres is already there.
- Dual writes from application code into two stores with no outbox or CDC. They will drift.

## Output format for a recommendation
1. **Recommendation:** the primary store, plus any secondary stores and what each one is for.
2. **Why:** each requirement above mapped to the property of the choice that satisfies it.
3. **Trade-offs accepted:** what gets harder (e.g. ad-hoc queries, transactions, ops).
4. **Revisit when:** concrete thresholds, e.g. "writes above 50k/s sustained", "vectors above 50M", "p99 above 50 ms despite indexing".
5. **Next steps:** the first schema or access-pattern design, using the engine's skill.
