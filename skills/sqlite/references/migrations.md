# SQLite schema changes

## What ALTER TABLE can do directly
- `ADD COLUMN`. Restrictions: no PRIMARY KEY or UNIQUE; a NOT NULL column needs a non-NULL default; the default can't be `CURRENT_TIMESTAMP`/`CURRENT_DATE`/`CURRENT_TIME` or a parenthesized expression.
- `RENAME TO` (the table) and `RENAME COLUMN` (3.25+).
- `DROP COLUMN` (3.35+). It fails if the column is in a PK, a UNIQUE constraint, an index, a FK, or used in a view, trigger or CHECK.

Anything else needs the 12-step rebuild: changing a type, adding or dropping a constraint, changing a PK, or adding a FK.

## The table rebuild procedure. Impact: HIGH
From the SQLite docs, condensed. Run it in **one transaction**:
```sql
PRAGMA foreign_keys = OFF;           -- must run OUTSIDE the transaction
BEGIN IMMEDIATE;
CREATE TABLE users_new ( ...new definition... ) STRICT;
INSERT INTO users_new (id, email, created_at) SELECT id, email, created_at FROM users;
DROP TABLE users;
ALTER TABLE users_new RENAME TO users;
-- recreate indexes, triggers and views that referenced users
PRAGMA foreign_key_check;            -- must return no rows
COMMIT;
PRAGMA foreign_keys = ON;
```
- The rebuild locks the database for writers while it runs, so large tables need a maintenance window, or run it off-peak.
- ORMs (Django, Alembic batch mode `op.batch_alter_table`, Drizzle, Prisma) generate this procedure automatically. Review the generated SQL, especially the recreated indexes and triggers.

## Version tracking
- Use `PRAGMA user_version` (an integer stored in the file header) as a lightweight migration version: read it on startup, apply pending migrations in order, then set it.
- With one database per tenant or device (mobile apps, Turso multi-DB), migrations must be idempotent and run on open. Plan for databases that are several versions behind.

## Data fixes and deletes
- SQLite DDL and DML are fully transactional. Dry-run with `BEGIN; ...; SELECT changes(); ROLLBACK;`.
- Back up first: `VACUUM INTO 'pre-migration.db'`.
- Large deletes leave free pages in the file. Run `VACUUM` afterwards if disk space matters.

## Pre-flight checklist
- [ ] Backup taken (`.backup` / `VACUUM INTO` / Litestream snapshot).
- [ ] `PRAGMA foreign_key_check` is clean after the rebuild, and indexes and triggers are recreated.
- [ ] The migration is idempotent and recorded in `user_version` or a migrations table.
- [ ] Tested against a copy of a real database file, including old versions in the field (mobile/desktop).
