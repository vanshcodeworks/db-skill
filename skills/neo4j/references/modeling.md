# Neo4j graph modeling rules

## Node, relationship or property?
| If the thing… | Model it as |
|---|---|
| is an entity you start from or traverse *through* (Person, Product, Account) | **node** with a label |
| connects entities and you traverse it | **relationship** with a specific type (`:PURCHASED`, `:FOLLOWS`) |
| describes a connection (amount, since, weight) | a **property on the relationship** |
| is an attribute you filter on after finding a node | a **property** |
| is an attribute you group, traverse by, or share across many nodes (category, city, tag) | consider a **node** (`(:Product)-[:IN_CATEGORY]->(:Category)`), unless its cardinality is huge and you only filter on it |
| is an event with several participants (a transaction with payer, payee, device, IP) | an **intermediate node** (`(:Transaction)`) rather than a relationship, because relationships connect only two nodes |

Model from the questions: write out the 5–10 key queries as Cypher patterns, then shape the graph so each one is a short, anchored traversal.

## Rules

### Constraints and indexes for every lookup key. Impact: CRITICAL
```cypher
CREATE CONSTRAINT person_id IF NOT EXISTS FOR (p:Person) REQUIRE p.id IS UNIQUE;
CREATE INDEX person_email IF NOT EXISTS FOR (p:Person) ON (p.email);
CREATE TEXT INDEX product_name IF NOT EXISTS FOR (p:Product) ON (p.name);       -- CONTAINS / ENDS WITH
CREATE FULLTEXT INDEX productSearch IF NOT EXISTS FOR (p:Product) ON EACH [p.name, p.description];
```
- A uniqueness constraint creates the backing index, and it's required for `MERGE` to be safe under concurrency.
- Node key constraints and property type constraints (Enterprise and Aura) enforce more of the schema.
- Relationship property indexes exist too. Use them when queries anchor on relationship properties.

### Use specific relationship types. Impact: HIGH
```cypher
// Bad: generic type, filtered by a property on every expansion
(u)-[:RELATED {kind: 'purchased'}]->(p)
// Good: type filtering is built into storage
(u)-[:PURCHASED]->(p)
```
Direction should follow the domain meaning. Queries can still traverse either way (`-[:FOLLOWS]-`).

### Plan for supernodes. Impact: HIGH
Nodes with very high degree (a `:Country` with 10M `:LIVES_IN` relationships, a popular celebrity) are expensive to expand through. Mitigations:
- Never traverse *through* them on hot paths. Store the value as a property instead, if it's only used as a filter.
- Split relationships by type or time (`:FOLLOWED_2026_12`), or add intermediate bucket nodes.
- Neo4j stores relationships grouped by type and direction for dense nodes, so expanding one specific type and direction stays cheaper. Always specify both.

### Model time and versions explicitly. Impact: MEDIUM
- Store timestamps as temporal types (`datetime()`, `date()`), not strings, and index them for range queries.
- For history, either keep relationship properties `from`/`to` with validity ranges, or keep immutable state nodes linked in a chain (`(:Account)-[:HAS_STATE]->(:AccountState {from, to})`).

### Don't store big blobs or long lists on nodes. Impact: MEDIUM
Properties load with the node or relationship. Store documents and files elsewhere and keep a reference. Lists of thousands of elements belong in relationships to other nodes.

### Labels: a few per node, meaningful, and used in queries. Impact: LOW
Multiple labels are fine (`:Person:Customer`), because labels act as cheap set membership. Don't create a label per value (`:User_123`).
