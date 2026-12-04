# SQLite queries, transactions and concurrency

### Batch writes in transactions. Impact: HIGH
```python
# Bad: one fsync per row, about 100x slower
for r in rows: con.execute("INSERT INTO t VALUES (?, ?)", r)
# Good
with con:                                   # one transaction
    con.executemany("INSERT INTO t VALUES (?, ?)", rows)
```
Reuse prepared statements (most drivers cache them). For very large loads, batch roughly 10k–100k rows per transaction.

### Use `BEGIN IMMEDIATE` for transactions that will write. Impact: HIGH
**Why:** a plain `BEGIN` is deferred. It starts as a reader and tries to upgrade to a writer at the first write. If another connection wrote in between, the upgrade fails with `SQLITE_BUSY` immediately, and `busy_timeout` can't help because waiting wouldn't resolve it. `BEGIN IMMEDIATE` takes the write lock up front, so it waits politely under `busy_timeout`.
- ORMs and drivers often default to deferred transactions. Configure immediate mode, e.g. Django's `"OPTIONS": {"transaction_mode": "IMMEDIATE"}` (5.1+), or by issuing `BEGIN IMMEDIATE` yourself.
- In-process: route all writes through **one writer connection** (or a queue), and use a pool of read connections.

### Keep transactions short, and don't hold read transactions open. Impact: HIGH
- A long write transaction blocks every other writer.
- A long read transaction (or an unclosed cursor or statement) prevents the WAL checkpoint from completing, so the `-wal` file grows without bound and reads get slower.
- Finalize or reset statements, and close cursors.

### Indexes and plans. Impact: HIGH
- `EXPLAIN QUERY PLAN SELECT ...`: `SCAN t` means a full table scan. `SEARCH t USING INDEX ...` is good. `USE TEMP B-TREE FOR ORDER BY` means the sort isn't covered by an index.
- Composite indexes follow the leftmost-prefix rule: equality columns first, then range or ORDER BY columns.
- Partial indexes (`WHERE deleted_at IS NULL`) and expression indexes (`lower(email)`) are supported.
- Run `PRAGMA optimize` periodically or before closing long-lived connections, so the planner has current statistics. Run `ANALYZE` after bulk loads.

### Upsert and RETURNING. Impact: MEDIUM
- `INSERT ... ON CONFLICT(col) DO UPDATE SET ...` (3.24+) is atomic.
- `RETURNING` (3.35+) avoids a second query.
- Never do select-then-insert in application code.

### Many small queries are fine, unless the database is remote. Impact: LOW
In-process SQLite makes N+1 cheap, so readability can win. **But** with remote or edge SQLite (Turso over the network, D1 from a Worker), every query is a network round trip. Batch there, using `batch()` APIs or joins.

### Parameterize. Impact: CRITICAL
Always use `?` or `:name` placeholders. Never format user input into SQL.
