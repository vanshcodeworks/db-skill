# SQLite modeling rules

### Use STRICT tables for real typing. Impact: HIGH
```sql
CREATE TABLE users (
  id         INTEGER PRIMARY KEY,           -- alias for rowid: fastest lookups
  email      TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL,              -- unix epoch seconds (or TEXT ISO-8601, but pick one)
  settings   TEXT CHECK (json_valid(settings))
) STRICT;
```
- STRICT (3.37+) allows only `INTEGER`, `REAL`, `TEXT`, `BLOB` and `ANY`, and rejects mismatched values.
- Without STRICT, use `CHECK (typeof(col) = 'integer')` where it matters.

### Understand rowid and primary keys. Impact: MEDIUM
- `INTEGER PRIMARY KEY` (exactly that spelling) aliases the rowid, so it costs no extra index and lookups are the fastest possible.
- `AUTOINCREMENT` only prevents reuse of IDs from deleted rows, and it costs a lookup in a bookkeeping table. Don't add it by default.
- `WITHOUT ROWID` tables suit small rows with a non-integer or composite PK (e.g. link tables). They store rows clustered by PK.
- UUID keys: store them as `BLOB` (16 bytes) rather than `TEXT` (36 bytes), and prefer time-ordered UUIDv7.

### Turn foreign keys on, on every connection. Impact: CRITICAL
FK constraints are **parsed but not enforced** unless `PRAGMA foreign_keys = ON` is set on that connection. Also index the child column of every FK (SQLite doesn't do this automatically), or cascading deletes scan the child table.

### Pick one date format. Impact: MEDIUM
There's no date type. Use:
- ISO-8601 `TEXT` (`'2026-12-04T10:00:00Z'`), which sorts correctly as text, or
- `INTEGER` Unix time (seconds or milliseconds, documented).

Mixing the two breaks comparisons and sorting. Date functions (`datetime()`, `unixepoch()` in 3.38+) work with both.

### JSON. Impact: MEDIUM
- The JSON functions are built in (3.38+): `json_extract`, `->`/`->>`, `json_each`. `jsonb` binary storage is available in 3.45+.
- Index a queried JSON key with a generated column or an expression index:
```sql
ALTER TABLE events ADD COLUMN customer_id INTEGER
  GENERATED ALWAYS AS (json_extract(payload, '$.customer_id')) VIRTUAL;
CREATE INDEX events_customer ON events(customer_id);
```

### Use FTS5 for full-text search. Impact: MEDIUM
Use an FTS5 virtual table (external-content mode, with triggers to sync it from the base table) instead of `LIKE '%term%'`. Rank with `bm25()`.

### Database per tenant is a valid pattern. Impact: LOW
SQLite makes one file per tenant or user practical (libSQL/Turso, D1 and Durable Objects lean into this). Schema migrations then have to run across every database, so automate them and track a version in each one (`PRAGMA user_version`).
