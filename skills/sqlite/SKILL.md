---
name: sqlite
description: SQLite schema design, pragmas, concurrency, indexing, query tuning, backups, replication and schema changes for embedded and production use. Use when an app uses SQLite (sqlite3, better-sqlite3, rusqlite, GRDB, Room, Core Data stores, Drizzle/Prisma/SQLAlchemy/Django with SQLite), when you see "database is locked" or SQLITE_BUSY errors, when tuning WAL or pragmas, when using libSQL/Turso, Cloudflare D1, Litestream or LiteFS, or when deciding whether SQLite is fine in production. Not for PostgreSQL (use postgresql), MySQL (use mysql) or choosing among several databases (use choosing-a-database).
license: MIT
metadata:
  version: "0.1.0"
  targets: "SQLite 3.37+ (STRICT tables), with notes for newer versions"
---

# SQLite

## Mental model
- **A library, not a server.** The database is one file, plus `-wal` and `-shm` files in WAL mode, accessed in-process. There's no network round trip, so many small queries are cheap. N+1 matters far less than with a client/server database.
- **One writer at a time** for the whole database. In WAL mode, readers don't block the writer and the writer doesn't block readers, but writers still queue. `SQLITE_BUSY` means a connection waited for the write lock and gave up.
- **Every autocommit write is its own transaction**, with an fsync. Wrapping many writes in one transaction makes them orders of magnitude faster.
- **Flexible typing (type affinity)** unless a table is declared `STRICT`. A column declared `INTEGER` will happily store `'abc'`.
- **Per-connection settings.** `foreign_keys`, `busy_timeout` and `synchronous` must be set on **every connection**. `journal_mode=WAL` persists in the file.

## Critical rules (ordered by impact)
1. **CRITICAL.** Configure every connection: `PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000; PRAGMA foreign_keys=ON; PRAGMA synchronous=NORMAL;`. See [operations](references/operations.md).
2. **CRITICAL.** Never put a live SQLite database on a network filesystem (NFS, SMB, most cloud-mounted volumes). Its locking is unreliable there and the file gets corrupted. See [operations](references/operations.md).
3. **CRITICAL.** Never back up with `cp` while the database is in use, and never delete the `-wal`/`-shm` files. Use `.backup`, `VACUUM INTO` or Litestream. See [operations](references/operations.md).
4. **HIGH.** Start write transactions with `BEGIN IMMEDIATE`. This avoids the deadlock-style SQLITE_BUSY that happens when a read transaction tries to upgrade to a write. Keep write transactions short, and route writes through one connection or queue in the app. See [queries](references/queries.md).
5. **HIGH.** Batch bulk inserts and updates inside one transaction, and reuse prepared statements. See [queries](references/queries.md).
6. **HIGH.** Use `STRICT` tables, or `CHECK(typeof(x) = ...)`, to get real type enforcement. See [modeling](references/modeling.md).
7. **HIGH.** Index for your queries and check plans with `EXPLAIN QUERY PLAN`. Run `PRAGMA optimize` periodically or on close. See [queries](references/queries.md).
8. **MEDIUM.** Changes beyond what `ALTER TABLE` supports (add, rename or drop a column) need the 12-step table rebuild inside a transaction. See [migrations](references/migrations.md).
9. **MEDIUM.** Store dates consistently, either as ISO-8601 `TEXT` or as Unix-epoch `INTEGER`, never a mix. See [modeling](references/modeling.md).

## By task
- Tables, types, keys, JSON, full-text search: [references/modeling.md](references/modeling.md)
- Queries, indexes, transactions, write concurrency, app code: [references/queries.md](references/queries.md)
- Pragmas, locking errors, backups, replication, production use, edge platforms: [references/operations.md](references/operations.md)
- Schema changes and the table-rebuild procedure: [references/migrations.md](references/migrations.md). Also follow `database-safety` if it is installed.

## Review checklist
- [ ] Every connection sets `foreign_keys=ON` and `busy_timeout`, and the database is in WAL mode.
- [ ] Bulk writes are wrapped in a transaction, and write transactions use `BEGIN IMMEDIATE`.
- [ ] No long-lived read transactions. They stop WAL checkpoints, so the WAL file grows without limit.
- [ ] Tables are `STRICT`, or types are otherwise enforced. Dates are stored in one consistent format.
- [ ] Queries are parameterized (`?` / `:name`).
- [ ] The database file isn't on a network share. Backups use the online backup API or Litestream.
- [ ] Multi-process writers are acknowledged and measured. If writes contend heavily, reconsider the architecture.

## Go deeper (optional, vendor-specific)
- Turso/libSQL (embedded replicas, multi-tenant databases), Cloudflare D1 and Litestream each have their own docs, and some provide MCP servers.
