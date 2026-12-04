# SQLite operations: pragmas, locking, backups, production

## Connection setup (every connection)
```sql
PRAGMA journal_mode = WAL;        -- persistent; concurrent readers + one writer
PRAGMA busy_timeout = 5000;       -- wait up to 5 s for locks instead of failing immediately
PRAGMA foreign_keys = ON;         -- off by default!
PRAGMA synchronous = NORMAL;      -- safe with WAL (durable except for the last transactions on power loss); FULL for maximum durability
PRAGMA cache_size = -64000;       -- about 64 MB page cache (negative = KiB)
PRAGMA temp_store = MEMORY;
```
Optionally set `PRAGMA mmap_size` for read-heavy workloads, after measuring.

## "database is locked" / SQLITE_BUSY: diagnosis
1. Is `busy_timeout` set on *this* connection? It's per-connection.
2. Is the database in WAL mode? In the old rollback-journal mode, readers block the writer.
3. Is a deferred transaction trying to upgrade to a write? Use `BEGIN IMMEDIATE`.
4. Is a connection holding a long write transaction, or an unfinalized statement or cursor?
5. Are several processes writing heavily? SQLite serializes them all. Funnel writes through one process, or reconsider whether SQLite fits.
6. Is the file on a network filesystem or a Docker bind mount from a VM? Locking may be broken there. Move it to local disk.

## WAL checkpoints
- WAL grows until a checkpoint copies its pages back into the main file. Auto-checkpoint runs at 1000 pages by default.
- A checkpoint can't get past pages that open readers still need, so long readers make the WAL grow.
- To force one manually: `PRAGMA wal_checkpoint(TRUNCATE);`.

## Backups
- **Online:** `sqlite3 app.db ".backup 'backup.db'"`, or the backup API in your language (`con.backup()` in Python).
- **Compact copy:** `VACUUM INTO 'backup.db'` (3.27+).
- **Continuous:** Litestream streams WAL changes to S3 or other object storage, giving point-in-time restore.
- **Never** `cp` a live database file (you get a torn copy), and never delete `-wal`/`-shm` while connections are open (you lose committed transactions).
- Test restores, and run `PRAGMA integrity_check` on the restored copy.

## Is SQLite OK in production?
**Yes, when:**
- Running on a single host, or with a primary/replica setup through LiteFS, libSQL/Turso or D1.
- Read-heavy, with writes that fit through one writer. Thousands of small writes per second are achievable with batching and WAL.
- The dataset fits comfortably on local disk.
- The team values zero-ops and low latency.

**Reconsider (Postgres or MySQL) when:**
- Many app servers must write to the same database.
- You need fine-grained access control, row-level security or database users.
- Write contention is visible (frequent SQLITE_BUSY even with tuning).
- Ops require online schema changes on very large tables.

## Edge and managed variants: things to check
- **libSQL/Turso:** embedded replicas sync from a remote primary. Writes go to the primary, so expect network latency on writes and read-your-writes semantics to configure.
- **Cloudflare D1:** per-database size limits, queries issued from Workers as network calls (batch them), and its own migration tooling (`wrangler d1 migrations`). Check current limits in the docs.
- **Litestream/LiteFS:** one writer node. Make sure only one process writes.

## Maintenance
- `VACUUM` rewrites the whole file to reclaim space. It locks the database and temporarily needs about 2× the space. `PRAGMA auto_vacuum = INCREMENTAL` (set before tables are created, or followed by a VACUUM) allows `PRAGMA incremental_vacuum`.
- `PRAGMA integrity_check` (thorough) or `quick_check` (faster) in health checks after crashes or restores.
