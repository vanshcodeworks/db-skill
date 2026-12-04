# Cypher query and driver rules

### Parameterize everything. Impact: CRITICAL
```python
# Bad: injection, and a new plan compiled for every value
session.run(f"MATCH (u:User {{email: '{email}'}}) RETURN u")
# Good
session.run("MATCH (u:User {email: $email}) RETURN u.id AS id, u.name AS name", email=email)
```
Labels, relationship types and property keys can't be parameters in older Cypher versions. Allow-list them. Newer Cypher supports dynamic labels and types (`$($label)`), and those still need validation.

### Anchor, then traverse. Impact: CRITICAL
```cypher
// Good: index seek on :User(id), then expand
MATCH (u:User {id: $userId})-[:PURCHASED]->(p:Product)<-[:PURCHASED]-(other:User)
RETURN other.id, count(*) AS overlap ORDER BY overlap DESC LIMIT 10
```
Without a label and an indexed property on the starting node, the planner scans every node with that label, or every node in the graph.

### MERGE correctly. Impact: HIGH
`MERGE` matches or creates the **entire** pattern. If any part of it is missing, it creates the whole pattern, including duplicate nodes.
```cypher
// Bad: creates duplicate Person/Company nodes when the relationship doesn't exist yet
MERGE (p:Person {id: $pid})-[:WORKS_AT]->(c:Company {id: $cid})
// Good
MERGE (p:Person {id: $pid})
MERGE (c:Company {id: $cid})
MERGE (p)-[:WORKS_AT]->(c)
  ON CREATE SET p.createdAt = datetime()
```
Only MERGE on properties backed by a uniqueness or key constraint. Without one, concurrent MERGEs can still create duplicates.

### Batch writes. Impact: HIGH
```cypher
// From the driver: send a list of maps, about 1k–10k per transaction
UNWIND $rows AS row
MERGE (p:Product {id: row.id})
SET p.name = row.name, p.price = row.price
```
```cypher
// Inside the database: large updates or deletes (must run in an auto-commit/implicit transaction)
MATCH (s:Session) WHERE s.expiresAt < datetime()
CALL (s) { DETACH DELETE s } IN TRANSACTIONS OF 10000 ROWS
```
`CALL (s) { ... }` scoping requires 5.23+. On older versions, write `CALL { WITH s ... }`.

### Bound and target path queries. Impact: HIGH
- `[:KNOWS*1..4]`, never `[:KNOWS*]` on a large graph, because enumerating all paths explodes combinatorially.
- For "how are A and B connected", use `shortestPath()` / `allShortestPaths()`, or the GQL-style `SHORTEST k` (5.21+). Use quantified path patterns `((a)-[:R]->(b)){1,4}` (5.9+) when you need to filter inside the path.
- Return only what's needed (`length(path)`, node IDs), not entire paths with all their properties.

### Read PROFILE output. Impact: HIGH
Run `PROFILE <query>` (it executes the query) or `EXPLAIN` (plan only).

| Operator or signal | Problem | Fix |
|---|---|---|
| `AllNodesScan` | no label or anchor | add a label + indexed property to the start node |
| `NodeByLabelScan` + `Filter` on a property | missing index | create the index or constraint |
| `CartesianProduct` | disconnected patterns in one `MATCH` | connect the patterns, or `MATCH` + `WITH` separately on purpose |
| `Eager` | the query reads and writes the same data, so all rows are buffered in memory | split it into separate statements or batches |
| db hits exploding at one `Expand` | a supernode, or an unfiltered expansion | specify type and direction; filter earlier |
| large `Rows` early in the plan | filtering happens late | move `WHERE` closer to the `MATCH`; reduce with `WITH ... LIMIT` |

### Aggregation and pagination. Impact: MEDIUM
- Aggregate early with `WITH` to reduce the row count before further expansions.
- `SKIP`/`LIMIT` on large results still computes the skipped rows. For deep pagination, use a keyset on an indexed property (`WHERE n.createdAt < $cursor ORDER BY n.createdAt DESC LIMIT 20`).
- `count{ (n)-[:R]->() }` / `size(...)` uses degree counts cheaply when only types and directions are involved.

### Driver usage. Impact: HIGH
- Create **one driver per application** (it holds the connection pool), and close it on shutdown. Sessions are cheap and short-lived; open one per unit of work.
- Use **managed transactions** (`session.execute_read(fn)` / `execute_write(fn)`), which retry automatically on transient errors and leader changes. The work function must be idempotent.
- Always pass the `database` name, which avoids an extra round trip and the wrong-database mistake.
- In clusters, reads route to secondaries. Use **bookmarks** (automatic within a session, or passed between sessions) for read-your-own-writes.
- Consume results inside the transaction function. Results aren't available after it closes.
- OGM (Spring Data Neo4j, neomodel): watch for automatic loading of deep relationship graphs. Use custom queries or projections.
