# PostgreSQL modeling rules

Rules are ordered by impact. Each one says why it matters and how to verify it.

## Keys

### Use `bigint` identity or UUIDv7 for primary keys. Impact: HIGH
**Why:** `int`/`serial` overflows at about 2.1 billion rows, and converting the key later rewrites the table and every FK that points to it. Random UUIDv4 keys scatter inserts across the whole B-tree, which causes page splits, cache misses and WAL bloat. UUIDv7 is time-ordered, so it keeps the index locality that sequential keys have.
```sql
-- Bad
CREATE TABLE orders (id serial PRIMARY KEY, ...);
CREATE TABLE events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), ...);  -- v4, random
-- Good
CREATE TABLE orders (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, ...);
CREATE TABLE events (id uuid PRIMARY KEY DEFAULT uuidv7(), ...);  -- PG18+; on older versions, generate v7 in the app
```
Use UUIDs when IDs are generated client-side, merged across systems, or must not be guessable in URLs. Otherwise use bigint identity.

### Index every FK column you join on or delete through. Impact: HIGH
**Why:** Postgres indexes the referenced (parent) key but never the referencing (child) column. Without that index, `DELETE FROM parent` scans the child table once per deleted row, and joins fall back to sequential scans.
```sql
CREATE TABLE order_items (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  order_id bigint NOT NULL REFERENCES orders(id) ON DELETE CASCADE
);
CREATE INDEX ON order_items (order_id);  -- not automatic
```
**Verify:** find FKs that have no index whose first column is the FK column.
```sql
SELECT c.conrelid::regclass AS tbl, a.attname AS fk_col
FROM pg_constraint c
JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
WHERE c.contype = 'f'
  AND NOT EXISTS (SELECT 1 FROM pg_index i
                  WHERE i.indrelid = c.conrelid AND i.indkey[0] = c.conkey[1]);
```

## Types

### Use `timestamptz`, never `timestamp`, for points in time. Impact: HIGH
**Why:** `timestamp` (without time zone) drops the offset, so the same column silently mixes server-local and UTC values. `timestamptz` stores UTC and converts on output. Store `date` for calendar dates, and keep the user's IANA zone in a separate column when you need it.

### Store money as `numeric(p,s)` or integer minor units, never `float` or `money`. Impact: HIGH
**Why:** floats can't represent 0.1 exactly, so sums drift. The `money` type depends on `lc_monetary` and breaks across locales.

### Prefer `text` with a CHECK constraint over `varchar(n)`. Impact: LOW
**Why:** both perform the same. Changing a CHECK is metadata-only, while shrinking `varchar(n)` rewrites the table. Use `CHECK (char_length(x) <= n)` when a limit is a real business rule.

### For small, stable sets, use CHECK or enum; for sets that change, use a lookup table. Impact: MEDIUM
**Why:** an enum value can be added but not removed or renamed without a rewrite dance. A lookup table with an FK is the flexible option. A `CHECK (status IN (...))` constraint can be altered `NOT VALID` with no scan.

### Use `jsonb` only for truly variable or sparse attributes. Impact: MEDIUM
**Why:** jsonb fields have no per-key statistics, no FK, no NOT NULL and no type enforcement, and an update rewrites the whole document. Fields that you filter, join or sort on belong in columns.
- jsonb is fine for: third-party payloads, per-tenant custom fields, audit snapshots.
- When you query inside jsonb, add `GIN (col jsonb_path_ops)` for `@>` containment, or an expression index for a single hot key: `CREATE INDEX ON t ((payload->>'customer_id'))`.
- Always use `jsonb`, never `json`, unless you must preserve key order or duplicate keys.

## Constraints: the database is the last line of defense

### Encode invariants as constraints. Impact: HIGH
**Why:** application checks race. Two concurrent requests can both pass an "email not taken" check, and only a UNIQUE index stops the duplicate.
- Use `NOT NULL` by default. A nullable column needs a reason.
- Use `CHECK (quantity > 0)` and `CHECK (ends_at > starts_at)`.
- To prevent overlapping bookings, use an exclusion constraint: `EXCLUDE USING gist (room_id WITH =, during WITH &&)` (needs `btree_gist`).
- For soft deletes, a partial unique index keeps uniqueness among live rows only: `CREATE UNIQUE INDEX ON users (email) WHERE deleted_at IS NULL`.
- For case-insensitive uniqueness, use `UNIQUE (lower(email))` as an expression index, or the `citext` type.

### Normalize first; denormalize only for a measured read path. Impact: MEDIUM
**Why:** duplicated data drifts. When a read path needs denormalization, keep it in sync with a trigger, a generated column (`GENERATED ALWAYS AS (...) STORED`) or a materialized view refreshed with `REFRESH MATERIALIZED VIEW CONCURRENTLY` (needs a unique index). Document which column is the source of truth.

## Multi-tenancy and security

### Row-level security for client-exposed or multi-tenant data. Impact: CRITICAL
**Why:** one missing `WHERE tenant_id = ...` leaks every tenant's data. RLS puts that filter in the database itself.
```sql
ALTER TABLE documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE documents FORCE ROW LEVEL SECURITY;  -- also applies to the table owner
CREATE POLICY tenant_isolation ON documents
  USING (tenant_id = current_setting('app.tenant_id')::bigint);
CREATE INDEX ON documents (tenant_id);           -- policies run on every query
```
- Superusers and roles with `BYPASSRLS` skip policies, so the application must not connect as one.
- With a transaction-mode pooler, set the tenant with `SET LOCAL` (or `set_config(..., true)`) inside the transaction. A session-level setting leaks to the next client.
- On Supabase, wrap `auth.uid()` as `(select auth.uid())` in policies so it's evaluated once per query, not once per row.
- `SECURITY DEFINER` functions run as their owner and bypass RLS. Set `search_path` explicitly on them.

### Least-privilege roles. Impact: HIGH
The application role gets DML on its own schema only, with no DDL, no superuser and no `CREATEROLE`. Migrations run as a separate role. Read-only consumers, including AI agents, get a role with only `SELECT` privileges and `default_transaction_read_only = on`.

## Scale

### Partition only for retention or very large append-mostly tables. Impact: MEDIUM
**Why:** declarative partitioning (by `RANGE` on time is the usual choice) makes dropping old data instant (`DROP`/`DETACH PARTITION` instead of a huge DELETE) and helps pruning. The costs:
- Unique constraints must include the partition key.
- Queries that don't filter on the key touch every partition.
- Planning gets slower with thousands of partitions.

Don't partition just because a table is "big". A table with a few hundred million rows and good indexes is normal. Use `pg_partman` to automate creating and dropping partitions.

### Name things predictably. Impact: LOW
Use snake_case, plural or singular consistently, and FK columns named `<table>_id`. Name constraints and indexes explicitly (`orders_customer_id_idx`) so migrations can reference them.
