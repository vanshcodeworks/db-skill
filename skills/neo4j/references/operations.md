# Neo4j operations

## Memory configuration. Impact: HIGH
- **Page cache** (`server.memory.pagecache.size`): ideally holds the whole store (node, relationship and property store files plus indexes). Size it from the store size plus growth.
- **Heap** (`server.memory.heap.initial_size` = `server.memory.heap.max_size`): holds query execution and transaction state. Typically 8–31 GB. Set initial = max to avoid resize pauses.
- Leave room for the OS and any GDS projections. `neo4j-admin server memory-recommendation` gives a starting point.
- Cap transaction memory with `db.memory.transaction.total.max` and `db.memory.transaction.max`, so one runaway query can't take the server down.

## Triage slow or stuck queries
1. `SHOW TRANSACTIONS YIELD transactionId, currentQuery, elapsedTime, status, allocatedBytes` shows what's running now. `TERMINATE TRANSACTION 'id'` is a production action, so confirm with the user first.
2. The query log (`db.logs.query.enabled`, with a threshold) identifies slow query strings. Then `PROFILE` them with representative parameters.
3. `SHOW INDEXES` / `SHOW CONSTRAINTS`: are the expected indexes `ONLINE`? A `POPULATING` index isn't used yet.
4. Metrics: page cache hit ratio (aim for above 98%), heap and GC pauses, bolt connection counts, transaction rollbacks.

## Clustering and consistency (Enterprise / Aura)
- Primaries handle writes through a Raft-based consensus. Secondaries scale reads asynchronously.
- Use **bookmarks** for causal consistency (read-your-writes across sessions).
- Route reads with `execute_read` (or the READ access mode). Access mode is routing, not permission: enforce read-only access with roles.

## Backups
- **Enterprise:** `neo4j-admin database backup` (online, full or differential) to a separate location. Test with `neo4j-admin database restore`.
- **Community:** `neo4j-admin database dump`, which requires stopping the database. Plan for that downtime, or use filesystem snapshots of a stopped instance.
- **Aura:** automatic snapshots, plus on-demand snapshots before risky changes.
- Test restores, and check counts and constraints after restoring.

## Graph Data Science (GDS) projections
- Projections live in heap memory. Estimate first: `CALL gds.graph.project.estimate(...)` or `gds.<algo>.<mode>.estimate`.
- Drop projections when done (`gds.graph.drop`).
- Run heavy algorithms on a secondary or a dedicated analytics instance, not on the transactional primary at peak.

## Security baseline
- Never run the application as the `neo4j` admin user. Create roles: the built-in `reader`, `editor` and `publisher`, or custom fine-grained privileges in Enterprise.
- Disable or restrict APOC procedures that touch the filesystem or network (`apoc.import.file.enabled`, `dbms.security.procedures.allowlist`) unless needed.
- Use TLS for bolt across untrusted networks. Expose the HTTP/Browser ports only internally.

## Upgrades
- Neo4j uses calendar versioning since 2025.x (monthly releases). Read the upgrade path in the docs, because some upgrades need specific intermediate versions or migration commands (`neo4j-admin database migrate`).
- Check Cypher deprecations: the `CALL { WITH ... }` scoping style, `id()` (use `elementId()`), and older procedure names.
