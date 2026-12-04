# PostgreSQL zero-downtime migration rules

## Before anything: lock_timeout plus retry
Any DDL that waits for a lock blocks every query that queues behind it. Cap the wait and retry, instead of letting the app stall.
```sql
SET lock_timeout = '3s';
SET statement_timeout = '15min';  -- generous for the work itself; the lock wait is what's capped
ALTER TABLE ...;                  -- on lock timeout: back off, retry, alert after N attempts
```

## Lock levels of common DDL
| Operation | Lock | Blocks reads? | Safe on a hot table? |
|---|---|---|---|
| `CREATE INDEX` | SHARE | no (blocks writes) | **No.** Use `CONCURRENTLY` |
| `CREATE INDEX CONCURRENTLY` | SHARE UPDATE EXCLUSIVE | no | yes |
| `ADD COLUMN` (nullable, or with a non-volatile default, PG11+) | ACCESS EXCLUSIVE (brief) | briefly | yes, with lock_timeout |
| `ADD COLUMN ... DEFAULT now()/random()` (volatile) | ACCESS EXCLUSIVE + table rewrite | yes | **No** |
| `ALTER COLUMN TYPE` (most changes, e.g. int→bigint) | ACCESS EXCLUSIVE + rewrite | yes | **No.** Use expand/contract |
| `ALTER COLUMN TYPE` varchar(n)→text, or a larger n | ACCESS EXCLUSIVE (no rewrite) | briefly | yes |
| `SET NOT NULL` | ACCESS EXCLUSIVE + full scan | yes | Only via the CHECK trick below |
| `ADD FOREIGN KEY` | SHARE ROW EXCLUSIVE on both tables + scan | no (blocks writes) | Use `NOT VALID`, then `VALIDATE` |
| `ADD CHECK` | ACCESS EXCLUSIVE + scan | yes | Use `NOT VALID`, then `VALIDATE` |
| `VALIDATE CONSTRAINT` | SHARE UPDATE EXCLUSIVE | no | yes |
| `DROP COLUMN` | ACCESS EXCLUSIVE (brief, no rewrite) | briefly | yes, after the app stops using it |
| `RENAME COLUMN/TABLE` | ACCESS EXCLUSIVE (brief) | briefly | Breaks running code. Use expand/contract |
| `VACUUM FULL`, `CLUSTER` | ACCESS EXCLUSIVE + rewrite | yes | **No.** Use `pg_repack` |

## Recipes

### Add an index. Impact: CRITICAL
```sql
CREATE INDEX CONCURRENTLY IF NOT EXISTS orders_customer_id_idx ON orders (customer_id);
```
- `CONCURRENTLY` can't run inside a transaction block. Migration tools usually wrap each migration in one, so turn that off for this migration:
  - Rails: `disable_ddl_transaction!`
  - Django: `atomic = False`
  - Alembic: `with op.get_context().autocommit_block():`
  - Other tools (Knex, Flyway, Prisma, and so on): check the docs for how to run a migration outside a transaction.
- If it fails, it leaves an `INVALID` index. Find these with `SELECT indexrelid::regclass FROM pg_index WHERE NOT indisvalid`, then `DROP INDEX CONCURRENTLY` and retry.
- For a unique constraint: `CREATE UNIQUE INDEX CONCURRENTLY ...`, then `ALTER TABLE t ADD CONSTRAINT c UNIQUE USING INDEX idx`.

### Add a NOT NULL column with a default. Impact: HIGH
On PG11+, a constant default is metadata-only:
```sql
ALTER TABLE users ADD COLUMN plan text NOT NULL DEFAULT 'free';  -- instant
```
A volatile default (`now()`, `gen_random_uuid()`) rewrites the table. Add the column as nullable, backfill it in batches, then apply the NOT NULL recipe below.

### Make an existing column NOT NULL. Impact: HIGH
```sql
ALTER TABLE users ADD CONSTRAINT users_email_nn CHECK (email IS NOT NULL) NOT VALID;  -- instant
ALTER TABLE users VALIDATE CONSTRAINT users_email_nn;      -- scans, but doesn't block reads/writes
ALTER TABLE users ALTER COLUMN email SET NOT NULL;         -- PG12+: uses the valid check, no scan
ALTER TABLE users DROP CONSTRAINT users_email_nn;
```

### Add a foreign key. Impact: HIGH
```sql
ALTER TABLE orders ADD CONSTRAINT orders_customer_fk
  FOREIGN KEY (customer_id) REFERENCES customers(id) NOT VALID;  -- applies to new rows only
ALTER TABLE orders VALIDATE CONSTRAINT orders_customer_fk;     -- checks existing rows without blocking writes
```
Create the index on `orders(customer_id)` concurrently first.

### Rename a column, change its type, or split a table: expand → migrate → contract. Impact: CRITICAL
**Why:** during a rolling deploy, old and new application versions run at the same time, so every step has to work with both.
1. **Expand.** Add the new column or table. Deploy code that writes to both old and new (or add a trigger that syncs them).
2. **Backfill** existing rows in batches (see below).
3. **Switch reads** to the new column. Verify parity, for example with a count where old ≠ new, which should be 0.
4. **Stop writing** the old column. Deploy.
5. **Contract.** Drop the old column in a later release, after confirming nothing reads it.

Every step must be independently deployable and reversible. Never rename and deploy in a single step.

### Backfill or bulk-update in batches. Impact: HIGH
**Why:** one giant UPDATE holds locks for its whole duration, generates a burst of WAL (causing replica lag), and creates millions of dead tuples at once.
```sql
-- repeat until 0 rows are updated; commit after each batch; pause briefly between batches
UPDATE users SET plan = 'free'
WHERE id IN (SELECT id FROM users WHERE plan IS NULL ORDER BY id LIMIT 5000);
```
- For very large tables, walk the primary key by range (`WHERE id > $last AND id <= $last + 10000`) instead of a repeated `IS NULL` search.
- Throttle on replica lag.
- Run the backfill as a job or script, not inside the schema migration transaction.

### Bulk deletes. Impact: HIGH
- Delete in PK-ordered batches, the same way as backfills.
- If you routinely delete old data by time, partition by time and `DROP` / `DETACH PARTITION ... CONCURRENTLY` (PG14+) instead.
- After a large delete, let autovacuum catch up, or run `VACUUM (ANALYZE) t`.

### Enum changes. Impact: MEDIUM
- `ALTER TYPE ... ADD VALUE` is cheap. In PG12+ it can run inside a transaction, but the new value can't be used until the transaction commits.
- Removing or renaming a value needs a new type plus a column migration. This is one reason to prefer lookup tables or CHECK constraints for evolving sets.

## Pre-flight checklist for any production migration
- [ ] Tested on a production-sized copy or branch (Neon and Supabase branches, or a restored snapshot), with timing measured.
- [ ] `lock_timeout` is set, and the migration is retry-safe (`IF NOT EXISTS` / `IF EXISTS`).
- [ ] No table rewrites, and no `ACCESS EXCLUSIVE` held for longer than milliseconds.
- [ ] The application code deployed before and after this step works with both schemas.
- [ ] A written rollback plan exists, and a backup or PITR point is confirmed.
- [ ] Destructive steps (DROP, TRUNCATE, data-losing type changes) have explicit human sign-off.
