---
name: elasticsearch
description: Elasticsearch and OpenSearch index and mapping design, analyzers, search and aggregation queries, relevance, indexing pipelines, shard sizing, cluster operations and zero-downtime reindexing. Use when designing mappings or analyzers, writing or reviewing Query DSL, aggregations or client code (elasticsearch-py/js/java, opensearch-py/js, NEST/Elastic.Clients), syncing a primary database into a search index, diagnosing slow searches, red or yellow clusters, heap pressure, disk watermarks or mapping explosions, or running Elastic Cloud, Amazon OpenSearch Service or self-managed clusters. Not for log-shipping agent config, Kibana dashboards, vector-only design (use vector-databases) or choosing a database (use choosing-a-database).
license: MIT
metadata:
  version: "0.1.0"
  targets: "Elasticsearch 8.x-9.x and OpenSearch 2.x-3.x"
---

# Elasticsearch / OpenSearch

## Mental model
- **An index is a set of shards, and each shard is a Lucene index.** Searches fan out to one copy of every shard and merge the results, so per-shard overhead adds up.
- **Documents are immutable.** An update is a delete plus a re-add, and segments merge in the background. Frequent updates to the same documents are expensive.
- **Near real time.** New documents become searchable after a refresh (default 1 s). It's not a transactional store.
- **The mapping is the schema.** A field's type can't be changed in place; changing it means **reindexing**. `text` is analyzed for full-text search; `keyword` is exact, for filters, aggregations and sorting.
- **It's a derived store.** Treat the index as rebuildable from a system of record.
- **OpenSearch** forked from Elasticsearch 7.10. The Query DSL is mostly compatible, but clients, security, ILM (vs ISM) and newer features differ. Check which one you're on.

## Critical rules (ordered by impact)
1. **CRITICAL.** Don't make it the source of truth. Feed it from the primary database (outbox/CDC), and keep a tested full-rebuild path. See [modeling](references/modeling.md).
2. **CRITICAL.** Use explicit mappings, with `dynamic: strict` (or `false`) for objects containing user-controlled keys, to prevent mapping explosion. See [modeling](references/modeling.md).
3. **HIGH.** Read and write through **aliases**, so you can reindex and swap with zero downtime. See [migrations](references/migrations.md).
4. **HIGH.** Use `text` vs `keyword` correctly, with multi-fields (`title` + `title.keyword`). IDs, enums and tags are `keyword`. See [modeling](references/modeling.md).
5. **HIGH.** Put non-scoring conditions in `bool.filter` (cached, no scoring), and only relevance clauses in `must`/`should`. See [queries](references/queries.md).
6. **HIGH.** Don't page deeply with `from`/`size` (capped by `max_result_window`, default 10k). Use `search_after` with a point in time (PIT). See [queries](references/queries.md).
7. **HIGH.** Size shards at about 10–50 GB each. Avoid thousands of tiny shards. Use data streams with rollover for time-based data. See [operations](references/operations.md).
8. **HIGH.** Bulk index with `_bulk` (about 5–15 MB per request). For big initial loads, use `refresh_interval: -1` and `number_of_replicas: 0`, then restore both. See [queries](references/queries.md).
9. **MEDIUM.** Avoid leading wildcards and regex on large text fields. Use n-gram, `search_as_you_type`, or the `wildcard` field type. See [queries](references/queries.md).

## By task
- Mappings, analyzers, document design, syncing from the primary database: [references/modeling.md](references/modeling.md)
- Query DSL, relevance, aggregations, pagination, bulk indexing, client code: [references/queries.md](references/queries.md)
- Cluster health, shard sizing, heap, disk, snapshots, ILM/ISM, upgrades: [references/operations.md](references/operations.md)
- Mapping changes, reindexing behind aliases, version upgrades: [references/migrations.md](references/migrations.md). Also follow `database-safety` if it is installed.

## Review checklist
- [ ] The index is rebuildable from the source of truth, and the sync path is idempotent (index by source ID with versioning).
- [ ] Explicit mappings are used. Unbounded user-supplied keys go under a `flattened` field or `dynamic: false`.
- [ ] Clients use aliases, never concrete index names.
- [ ] Filters are in `bool.filter`. No leading-wildcard or regex queries on hot paths.
- [ ] No deep `from`/`size` pagination. Exports use PIT + `search_after`.
- [ ] Bulk indexing is batched and checks per-item errors in the `_bulk` response, not just the HTTP status.
- [ ] The shard count matches the data size. Time-based data uses data streams with lifecycle policies.
- [ ] Security is enabled (TLS + auth), the cluster isn't publicly exposed, and roles are least-privilege.

## Go deeper (optional, vendor-specific)
- Elastic and AWS publish MCP servers and agent docs for Elasticsearch, Elastic Cloud and Amazon OpenSearch Service, covering product-specific features (ES|QL, semantic_text, inference endpoints, OpenSearch neural plugins).
