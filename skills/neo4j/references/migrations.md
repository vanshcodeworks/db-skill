# Neo4j imports and graph refactoring

## Bulk loading: choose by size and situation. Impact: HIGH
| Situation | Tool |
|---|---|
| Initial load of a new database, millions to billions of entities | `neo4j-admin database import full` (offline, **creates a new database**, fastest) |
| Incremental loads into a live database | `LOAD CSV` + `CALL { ... } IN TRANSACTIONS OF n ROWS`, or driver `UNWIND $batch` |
| From other systems continuously | the Kafka connector, CDC (Enterprise/Aura), or an ETL tool |

For online loads:
1. **Create constraints and indexes first**, so `MERGE` lookups are index seeks.
2. Load nodes in one pass, then relationships in a second pass, matching endpoints by their constrained keys.
3. Batch 1k–10k rows per transaction. Avoid `Eager` plans; check with `EXPLAIN`.
```cypher
LOAD CSV WITH HEADERS FROM 'file:///purchases.csv' AS row
CALL (row) {
  MATCH (u:User {id: row.user_id})
  MATCH (p:Product {id: row.product_id})
  MERGE (u)-[r:PURCHASED {orderId: row.order_id}]->(p)
  SET r.at = datetime(row.ts)
} IN TRANSACTIONS OF 5000 ROWS
```

## Adding constraints or indexes to live data. Impact: HIGH
- Index creation is online. It populates in the background, and the state is `POPULATING`, then `ONLINE`. Wait for it with `CALL db.awaitIndexes()` before you depend on it.
- A uniqueness constraint **fails if duplicates exist**. Find them first:
```cypher
MATCH (p:Person) WITH p.id AS id, collect(p) AS nodes WHERE size(nodes) > 1 RETURN id, size(nodes)
```
- Merge duplicates (e.g. `apoc.refactor.mergeNodes`), then create the constraint.

## Refactoring the model. Impact: HIGH
Common refactors, all batched with `CALL { ... } IN TRANSACTIONS`:
- **Rename a label:** `SET n:NewLabel REMOVE n:OldLabel`.
- **Rename a property:** `SET n.newProp = n.oldProp REMOVE n.oldProp`.
- **Change a relationship type:** create the new relationship, copy its properties, then delete the old one. `apoc.refactor.setType` does this.
- **Property to node** (e.g. `p.category` → `(:Category)`): `MERGE` the category node, `MERGE` the relationship, then remove the property.
- **Relationship to intermediate node:** create the event node, connect both ends, copy the properties, delete the old relationship.

Follow expand → migrate → contract across deploys:
1. Code reads both the old and new shapes.
2. Run the migration in batches.
3. Verify that counts match.
4. Remove the old-shape reads.
5. Drop the old indexes.

Track applied migrations with a migration tool (e.g. `neo4j-migrations`, Liquibase Neo4j plugin). Don't use ad-hoc scripts.

## Deleting at scale. Impact: CRITICAL
- `MATCH (n) DETACH DELETE n` in one transaction on a large graph runs out of memory, and it's irreversible.
- Count first with the same `MATCH`, back up or snapshot, then batch: `CALL (n) { DETACH DELETE n } IN TRANSACTIONS OF 10000 ROWS`.
- To wipe a whole database, `DROP DATABASE` / `CREATE DATABASE` (Enterprise) or re-creating the Aura instance is far faster. Get explicit sign-off naming the database.

## Pre-flight checklist
- [ ] Constraints and indexes exist and are `ONLINE` before loads or merges.
- [ ] Duplicates are resolved before adding uniqueness constraints.
- [ ] Every write is batched, and `EXPLAIN` shows no `Eager` on large writes.
- [ ] A backup or snapshot was taken. Destructive steps have explicit human sign-off.
- [ ] Application code handles both the old and new model during the transition.
