# MySQL query, index and locking rules

### Parameterize everything. Impact: CRITICAL
Use prepared statements or the driver's placeholders (`?`). Never build SQL by string concatenation. Identifiers (table names, `ORDER BY` columns) can't be bound as parameters, so check them against an allow-list. Be aware of `multipleStatements=true` (Node mysql2) and similar flags: they turn an injection into an arbitrary-statement injection.

### Read `EXPLAIN` before and after. Impact: HIGH
`EXPLAIN FORMAT=TREE` and `EXPLAIN ANALYZE` (8.0.18+, executes the query) show the plan. Red flags in classic `EXPLAIN`:

| Signal | Meaning |
|---|---|
| `type: ALL` | full table scan |
| `type: index` | full index scan, often an unnecessary one |
| `key: NULL` | no index used |
| large `rows` with low `filtered` | the index isn't selective |
| `Using filesort` | the sort isn't served by an index (fine for small result sets) |
| `Using temporary` | an internal temp table, typical with GROUP BY or DISTINCT on non-indexed columns |
| `Using index` | covering index, which is good |

Use `ANALYZE TABLE` to refresh statistics, and histograms (`ANALYZE TABLE t UPDATE HISTOGRAM ON col`) for skewed non-indexed columns.

### Composite indexes follow the leftmost prefix. Impact: HIGH
```sql
-- WHERE tenant_id = ? AND status = ? ORDER BY created_at DESC LIMIT 20
CREATE INDEX idx_t_s_c ON tickets (tenant_id, status, created_at);
```
- An index on `(a, b, c)` serves `a`, `a, b`, and `a, b, c`. After a range condition on `b`, `c` can't be used for further filtering.
- Secondary indexes implicitly end with the PK, so `(status)` acts like `(status, id)`.
- Drop duplicate-prefix indexes. Use `sys.schema_redundant_indexes` and `sys.schema_unused_indexes`.
- Before dropping an index, make it invisible (`ALTER TABLE t ALTER INDEX i INVISIBLE`) to test the effect.

### Keep predicates sargable. Impact: HIGH
These kill index use:
- functions on the column (`WHERE DATE(created_at) = ...`); use a range instead
- implicit conversions, e.g. comparing a `VARCHAR` column to a number, or a charset or collation mismatch between joined columns
- a leading `%` in `LIKE`

Since 8.0.13 you can use functional indexes: `INDEX ((LOWER(email)))`.

### Locking: index the WHERE of every write. Impact: HIGH
**Why:** under REPEATABLE READ, `UPDATE`/`DELETE`/`SELECT ... FOR UPDATE` lock every index record they *scan*, plus the gaps between them. An unindexed `UPDATE ... WHERE status = 'x'` locks the whole table's rows and causes deadlocks.
- Keep locking transactions short, and lock rows in a consistent order (e.g. by PK).
- Use `SELECT ... FOR UPDATE SKIP LOCKED` (8.0+) for job queues.
- Deadlocks (error 1213) and lock wait timeouts (1205) are expected under concurrency, so retry the whole transaction.
- Consider `READ COMMITTED` for high-concurrency OLTP. It takes fewer gap locks, and it needs row-based binlogging, which is the default.

### No N+1 queries. Paginate with keysets. Impact: HIGH
- Batch per-row queries into one `WHERE id IN (...)` (chunk very long lists), or use a join, or ORM eager loading (`with()` in Laravel, `includes` in Rails, `select_related`/`prefetch_related` in Django).
- `LIMIT 20 OFFSET 100000` reads and discards 100k rows. Use a keyset instead: `WHERE (created_at, id) < (?, ?) ORDER BY created_at DESC, id DESC LIMIT 20`.

### Upserts and counts. Impact: MEDIUM
- `INSERT ... ON DUPLICATE KEY UPDATE` is atomic, but it fires on *any* unique key, so be sure which key conflicts. In 8.0.19+ use the row alias (`AS new`) instead of the deprecated `VALUES()`.
- `INSERT IGNORE` also suppresses other errors, such as truncation and FK failures. Avoid it unless that's intended.
- `COUNT(*)` on InnoDB scans an index. Use estimates (`information_schema.TABLES.TABLE_ROWS`) or counters for big tables.

### Know the ORM pitfalls. Impact: MEDIUM
- Lazy-loading loops (N+1).
- `SELECT *` pulling `TEXT`/`JSON` columns that aren't needed.
- Transactions held open across HTTP calls.
- Huge `IN` lists built from unbounded inputs.
- Migrations generated without ALGORITHM/LOCK hints; review the generated SQL.
