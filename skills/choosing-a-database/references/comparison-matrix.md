# Comparison matrix

The figures are rules of thumb for typical, well-designed deployments. They aren't limits. Re-check them against current vendor documentation for decisions near a threshold.

| Engine | Model | Transactions / consistency | Query flexibility | Scaling model | Sweet spot | Avoid when |
|---|---|---|---|---|---|---|
| **PostgreSQL** | relational + jsonb, full-text, PostGIS, pgvector | full ACID, serializable available | very high (SQL, joins, window functions, CTEs) | vertical + read replicas; partitioning; sharding via Citus or app-level | default system of record; mixed OLTP; geospatial; moderate vector search | multi-region active-active writes; extreme write fan-in on one node |
| **MySQL / MariaDB** | relational (InnoDB clustered by PK) | ACID; REPEATABLE READ by default | high (SQL) | vertical + replicas; Vitess / PlanetScale for sharding | read-heavy web apps; orgs already standardized on it | heavy analytical SQL; workloads needing rich types or extensions |
| **SQLite** | relational, embedded in the process | ACID; single writer at a time | high (SQL) | one file; replication via Litestream / libSQL / D1 | embedded apps, edge, tests, read-mostly sites, per-tenant databases | many concurrent writers across processes or hosts |
| **Redis / Valkey** | in-memory key → structures (string, hash, list, set, zset, stream, JSON) | single-threaded atomic commands; MULTI/Lua for multi-key work in one slot; async replication | low (by key; search module adds more) | cluster with 16384 hash slots | cache, sessions, rate limits, counters, leaderboards, queues, pub/sub | primary store for data you can't lose; datasets far beyond affordable RAM |
| **MongoDB** | documents (BSON) | single-document atomic; multi-document ACID with overhead; tunable read/write concern | high within a collection; `$lookup` for joins | replica sets + range/hashed sharding | aggregate-shaped entities, variable schemas, content catalogs | highly relational data; heavy cross-entity transactions |
| **Cassandra / ScyllaDB** | wide-column (partition key → sorted rows) | per-partition atomicity; tunable consistency; LWT (Paxos/Raft) is expensive | low (only query by primary key prefix; SAI adds some) | masterless, linear horizontal scaling, multi-DC built in | huge write volume, time-series, event logs, multi-region active-active | ad-hoc queries, joins, aggregations, strong cross-row transactions |
| **DynamoDB** | key-value / wide-item (PK + optional SK) | single-item atomic; transactions up to 100 items; strongly consistent reads optional (not on GSIs) | low (key-based; GSIs for alternate keys) | fully managed, automatic partitioning | serverless AWS apps with known access patterns at any scale | evolving or ad-hoc queries; analytics; large items (400 KB max) |
| **Neo4j** | property graph (nodes, relationships, properties) | full ACID | high for traversals (Cypher), weak for bulk aggregations | vertical; clustering for reads; sharding (Fabric/composite databases) is complex | multi-hop traversals, paths, recommendations, fraud, knowledge graphs | simple CRUD; heavy tabular analytics; very high write throughput |
| **Elasticsearch / OpenSearch** | inverted index over JSON documents | near-real-time (refresh about 1 s); no multi-document transactions | very high for search, filters and aggregations | shards + replicas, horizontal | relevance search, facets, autocomplete, logs and observability | system of record; frequent updates of the same documents; strict consistency |
| **pgvector** | vectors in Postgres columns (HNSW / IVFFlat) | full ACID together with the row data | SQL filters + similarity in one query | same as Postgres | RAG and semantic search up to tens of millions of vectors alongside relational data | billions of vectors; very heavy QPS of filtered ANN on one node |
| **Dedicated vector DB** (Qdrant, Milvus, Weaviate, Pinecone) | vectors + payload / metadata | eventual / near-real-time; no relational transactions | similarity + metadata filters, hybrid sparse/dense | horizontal (sharding, replicas), managed options | very large vector sets, heavy filtered ANN, multi-tenant RAG | small corpora already on Postgres; workloads needing joins |

## Operational burden, from lowest to highest (self-hosted)
SQLite < managed Postgres/MySQL/DynamoDB/Atlas < self-hosted Postgres/MySQL < Redis (with persistence and HA) < Elasticsearch < MongoDB sharded < Neo4j cluster < Cassandra cluster.

A managed service moves much of the burden to the vendor, but you still own data modeling, query and index design, cost, and backup or restore testing.

## Typical combinations
- **Postgres alone.** Most products up to significant scale.
- **Postgres + Redis.** Caching, sessions, rate limiting, job queues.
- **Postgres + Elasticsearch/OpenSearch.** When product search quality matters, synced via outbox or CDC.
- **Postgres + pgvector.** RAG without new infrastructure.
- **Cassandra/ScyllaDB or DynamoDB for event or IoT ingest + Postgres for business entities + a columnar store for analytics.**
- **Postgres + Neo4j.** When one bounded context (fraud, recommendations) is graph-shaped. The graph is often derived from Postgres.
