# PostgreSQL query, index and app-code rules

## Safety

### Parameterize every value, and allow-list every identifier. Impact: CRITICAL
```python
# Bad: injection, plus no plan reuse
cur.execute(f"SELECT * FROM users WHERE email = '{email}' ORDER BY {sort}")
# Good
assert sort in {"created_at", "name"}  # identifiers can't be bound parameters
cur.execute(f"SELECT id, email FROM users WHERE email = %s ORDER BY {sort}", (email,))
```
For dynamic identifiers inside SQL functions, use `format('%I', ident)`. ORM raw-query escape hatches (`raw()`, `$queryRawUnsafe`, `text()` with f-strings) are where injection usually gets in.

## Reading plans: verify, don't guess

### Use `EXPLAIN (ANALYZE, BUFFERS)` on realistic data. Impact: HIGH
`ANALYZE` actually executes the statement. For writes, wrap it in `BEGIN; EXPLAIN ANALYZE ...; ROLLBACK;`. What to look for:

| Plan signal | Meaning | Usual fix |
|---|---|---|
| `Seq Scan` on a large table with a selective filter | no usable index, or a non-sargable predicate | add or fix the index, or rewrite the predicate |
| `Rows Removed by Filter` much larger than rows returned | the index isn't selective, or the filter runs after the scan | a composite or partial index |
| estimated `rows` far from actual (10x or more) | stale or insufficient statistics | `ANALYZE t`; raise the statistics target; `CREATE STATISTICS` for correlated columns |
| `Sort Method: external merge  Disk` | the sort spills to disk | an index that matches `ORDER BY`, or more `work_mem` for that session |
| `Nested Loop` with a huge `loops=` count | a bad join order from misestimates | fix the estimates first; then indexes on the join keys |
| large `shared read` | the data isn't in cache, so I/O-bound | covering index, less data per row, more memory |

Use `pg_stat_statements` to find the queries that are worth fixing (ordered by `total_exec_time`), not the one you happened to notice.

## Index design

### For composite indexes, put equality columns first, then range or sort columns. Impact: HIGH
```sql
-- Query: WHERE tenant_id = $1 AND status = 'open' ORDER BY created_at DESC LIMIT 20
CREATE INDEX ON tickets (tenant_id, status, created_at DESC);  -- serves both filter and sort
```
An index on `(a, b)` serves `WHERE a = ?` and `WHERE a = ? AND b = ?`, but not `WHERE b = ?` alone.

### Choose the index type by operator. Impact: HIGH
| Need | Index |
|---|---|
| `=`, `<`, `>`, `BETWEEN`, `ORDER BY`, prefix `LIKE 'abc%'` | B-tree (default; for `LIKE` prefix under a non-C collation, use `text_pattern_ops`) |
| jsonb `@>`, arrays `@>` / `&&`, full-text `@@` | GIN |
| `ILIKE '%term%'`, fuzzy matching | GIN with `gin_trgm_ops` (`pg_trgm`) |
| huge append-only table filtered by time | BRIN on the timestamp (tiny, and works well with correlated physical order) |
| ranges, geometry, exclusion constraints | GiST |
| a hot subset (`WHERE status = 'pending'`) | partial index `... WHERE status = 'pending'` |
| index-only scans | covering index: `CREATE INDEX ON t (k) INCLUDE (col1, col2)` |
| `WHERE lower(email) = ...` | expression index `ON t (lower(email))` |

### Every index has a write cost, so remove dead ones. Impact: MEDIUM
Unused indexes slow writes and block HOT updates. Find them with `pg_stat_user_indexes` where `idx_scan = 0`. Check replicas too, and look at stats since the last reset, before dropping. Drop with `DROP INDEX CONCURRENTLY`.

### Keep predicates sargable. Impact: HIGH
These defeat an index:
- a function on the column: `WHERE date(created_at) = '2026-01-01'`. Use a range: `created_at >= '2026-01-01' AND created_at < '2026-01-02'`.
- an implicit cast: comparing an `int` column to a text parameter.
- a leading wildcard `LIKE '%x'` (use trigram instead).
- `OR` across different columns (rewrite as `UNION ALL`, or rely on bitmap OR with separate indexes).

## App-code patterns

### No N+1 query loops. Impact: HIGH
```python
# Bad: one query per order
for o in orders: items = db.query("SELECT ... WHERE order_id = %s", (o.id,))
# Good: one round trip
db.query("SELECT ... FROM order_items WHERE order_id = ANY(%s)", (order_ids,))
```
In ORMs, use eager loading (`select_related`/`prefetch_related`, `joinedload`/`selectinload`, Prisma `include`, `.includes()`). Turn on query logging in dev to spot loops. Pass lists as one array parameter (`= ANY($1)`) instead of building a giant `IN (...)` string.

### Use keyset pagination, not `OFFSET`, past the first few pages. Impact: HIGH
**Why:** `OFFSET 100000` reads and throws away 100k rows, and rows shift between pages as data changes.
```sql
SELECT id, created_at, title FROM posts
WHERE (created_at, id) < ($last_created_at, $last_id)
ORDER BY created_at DESC, id DESC
LIMIT 20;   -- index on (created_at DESC, id DESC)
```

### Don't `SELECT *` on hot paths, and always `LIMIT` user-facing lists. Impact: MEDIUM
Selecting only the columns you need enables index-only scans and avoids fetching large TOASTed columns.

### Exact `COUNT(*)` on big tables is a full scan. Impact: MEDIUM
For UI counts, use an estimate (`SELECT reltuples FROM pg_class WHERE oid = 't'::regclass`), a capped count (`SELECT count(*) FROM (SELECT 1 FROM t WHERE ... LIMIT 1001) s`), or a maintained counter.

### Use `INSERT ... ON CONFLICT`, not select-then-insert. Impact: HIGH
Select-then-insert races. `ON CONFLICT (key) DO UPDATE SET ...` is atomic, and it needs a unique index or constraint on the conflict target. Use `RETURNING` to avoid a second round trip.

### Build queues with `FOR UPDATE SKIP LOCKED`. Impact: MEDIUM
```sql
WITH job AS (
  SELECT id FROM jobs WHERE status = 'ready' ORDER BY id
  FOR UPDATE SKIP LOCKED LIMIT 10)
UPDATE jobs SET status = 'running' FROM job WHERE jobs.id = job.id RETURNING jobs.*;
```

### Retry serialization failures and deadlocks. Impact: MEDIUM
Under `REPEATABLE READ` or `SERIALIZABLE`, SQLSTATE `40001` (serialization failure) and `40P01` (deadlock) are expected outcomes, not bugs. Retry the whole transaction with backoff. Prevent deadlocks by locking rows in a consistent order.

### Use full-text search before reaching for a search engine. Impact: LOW
A `tsvector` generated column with a GIN index and `websearch_to_tsquery` covers most in-app search. Move to Elasticsearch or OpenSearch only for relevance tuning, facets at scale or cross-entity search.
