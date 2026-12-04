---
name: neo4j
description: Neo4j graph data modeling, Cypher query writing and tuning, indexes and constraints, driver usage, bulk import, operations and graph refactoring. Use when designing nodes, relationships and properties, writing or reviewing Cypher (MATCH, MERGE, variable-length paths, subqueries), using Neo4j drivers (Python, JavaScript, Java, Go, .NET) or OGMs (Spring Data Neo4j, neomodel), diagnosing slow queries with PROFILE, loading data (LOAD CSV, neo4j-admin import), or running Neo4j or AuraDB. Also covers openCypher/GQL patterns that apply to Memgraph and similar graph stores. Not for choosing a database (use choosing-a-database) or general graph algorithms theory.
license: MIT
metadata:
  version: "0.1.0"
  targets: "Neo4j 5.x and 2025.x (Cypher 5 / Cypher 25)"
---

# Neo4j

## Mental model
- **Index-free adjacency.** Relationships are stored as direct pointers, so a traversal costs in proportion to the part of the graph it *touches*, not the total graph size. But **finding starting nodes needs indexes**. Every query should anchor on an indexed lookup, then traverse.
- **Labels group nodes; relationship types are named and directed.** Filtering by relationship type during expansion is cheap. Filtering by a property on every relationship is not.
- **Transactions are ACID, and all of a transaction's state is held in memory.** Huge single-transaction writes run out of memory, so batch them.
- **The planner is cost-based and caches plans per query string.** Literal values in query strings defeat the plan cache and invite injection, so use parameters.
- **Supernodes** (nodes with millions of relationships) make every traversal through them expensive.

## Critical rules (ordered by impact)
1. **CRITICAL.** Use parameters (`$email`) for every value. Never build Cypher by string concatenation. Allow-list any dynamic labels or types. See [queries](references/queries.md).
2. **CRITICAL.** Anchor every query on an indexed property lookup (constraint or index on label + property). An `AllNodesScan` or a full `NodeByLabelScan` on a large label is a bug. See [queries](references/queries.md).
3. **HIGH.** Create uniqueness or key constraints for identifying properties, and `MERGE` only on those constrained keys. See [modeling](references/modeling.md).
4. **HIGH.** `MERGE` works on the whole pattern. MERGE the nodes first, then MERGE the relationship between bound variables. See [queries](references/queries.md).
5. **HIGH.** Batch large writes: `UNWIND $rows` from the driver, 1k–10k rows per transaction, or `CALL { ... } IN TRANSACTIONS`. See [queries](references/queries.md).
6. **HIGH.** Bound variable-length paths (`[:KNOWS*1..4]`), and use shortest-path constructs instead of enumerating every path. See [queries](references/queries.md).
7. **HIGH.** Read `PROFILE` output. Watch for `AllNodesScan`, `CartesianProduct`, `Eager`, and db hits exploding on one operator. See [queries](references/queries.md).
8. **MEDIUM.** Use specific relationship types (`:PURCHASED`) instead of generic types with a `type` property, and plan around supernodes. See [modeling](references/modeling.md).
9. **MEDIUM.** Create one driver per application. Use managed transactions (`execute_read` / `execute_write`) with automatic retry, always pass the database name, and keep sessions short. See [queries](references/queries.md).

## By task
- Nodes vs properties vs relationships, constraints, supernodes, time and versioning: [references/modeling.md](references/modeling.md)
- Cypher patterns, MERGE, paths, PROFILE, batching, driver code: [references/queries.md](references/queries.md)
- Memory, query monitoring, clustering, backups, GDS memory: [references/operations.md](references/operations.md)
- Bulk import, refactoring the graph model, adding constraints to live data: [references/migrations.md](references/migrations.md). Also follow `database-safety` if it is installed.

## Review checklist
- [ ] Every query is parameterized, and every `MATCH` starts from an indexed or constrained lookup.
- [ ] Constraints exist for every `MERGE` key. No `MERGE` on a full path with unbound nodes.
- [ ] No unbounded `*` variable-length patterns, and no accidental Cartesian products (disconnected patterns).
- [ ] Large writes are batched, with no single transaction touching millions of entities.
- [ ] Relationship types are specific. High-degree nodes are identified, and queries avoid expanding through them.
- [ ] Drivers use managed transactions with retries, and sessions are closed.
- [ ] `RETURN` returns only the properties needed, not whole nodes or paths, and results are limited.

## Go deeper (optional, vendor-specific)
- Neo4j community skills (Cypher, GDS, GraphRAG, drivers, Aura, MCP): `npx skills add neo4j-contrib/neo4j-skills`. Review the security notes of the Aura provisioning skills before installing them.
- Neo4j MCP servers for schema introspection and running Cypher.
