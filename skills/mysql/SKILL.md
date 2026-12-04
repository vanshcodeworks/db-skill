---
name: mysql
description: MySQL and MariaDB (InnoDB) schema design, indexing, query tuning, application usage, replication operations and online schema changes. Use when writing or reviewing SQL, DDL or migrations for MySQL/MariaDB; ORM models or migrations (Laravel/Eloquent, Rails, Django, Prisma, TypeORM, Hibernate, GORM) backed by MySQL; diagnosing slow queries, deadlocks, metadata locks or replica lag; running large ALTER TABLEs (gh-ost, pt-online-schema-change); or working with RDS/Aurora MySQL, Cloud SQL, Azure, PlanetScale/Vitess or TiDB (MySQL-compatible). Not for PostgreSQL (use postgresql), SQLite (use sqlite) or choosing a database (use choosing-a-database).
license: MIT
metadata:
  version: "0.1.0"
  targets: "MySQL 8.0/8.4 LTS, with notes for MariaDB 10.6+"
---

# MySQL / MariaDB (InnoDB)

## Mental model
- **The table is the primary-key B-tree (clustered index).** Rows are physically ordered by PK, and every secondary index stores the PK value. A wide PK bloats every index; a random PK (UUIDv4) causes page splits and random I/O.
- **MVCC with undo logs.** Long transactions stop purge, so the history list grows and everything slows down.
- **REPEATABLE READ is the default and uses gap/next-key locks.** Locking reads and range UPDATE/DELETE lock index *ranges*. Without a good index, a statement locks every row it scans, which is the main source of deadlocks.
- **DDL isn't transactional.** It commits implicitly. Every DDL needs a **metadata lock (MDL)**: an ALTER waiting behind one long transaction blocks every new query on that table.
- **Replication is asynchronous through the binlog** (row-based). Replicas lag, and large transactions replicate as one large event.

## Critical rules (ordered by impact)
1. **CRITICAL.** Use parameterized queries only. Allow-list dynamic identifiers and `ORDER BY` columns. See [queries](references/queries.md).
2. **CRITICAL.** Make online schema changes explicit: state `ALGORITHM=INSTANT|INPLACE` and `LOCK=NONE` so the statement fails instead of silently copying the table. Use gh-ost or pt-osc for large tables. Set a low `lock_wait_timeout`. See [migrations](references/migrations.md).
3. **HIGH.** Use compact, ordered PKs: `BIGINT UNSIGNED AUTO_INCREMENT`, or UUIDv7 as `BINARY(16)`. Never a UUIDv4 `CHAR(36)`. See [modeling](references/modeling.md).
4. **HIGH.** Index the columns in UPDATE/DELETE `WHERE` clauses. InnoDB locks every index record it scans. See [queries](references/queries.md).
5. **HIGH.** Composite indexes follow the leftmost prefix rule: equality columns, then the range or sort column. Verify with `EXPLAIN` / `EXPLAIN ANALYZE`. See [queries](references/queries.md).
6. **HIGH.** Use `utf8mb4` (collation `utf8mb4_0900_ai_ci` on MySQL 8). Never `utf8`/`utf8mb3`, which can't store emoji or some CJK characters. See [modeling](references/modeling.md).
7. **HIGH.** Keep transactions short and use keyset pagination. No N+1 query loops. See [queries](references/queries.md).
8. **HIGH.** Keep strict `sql_mode` (`STRICT_TRANS_TABLES`, the default). Never disable it to "fix" errors, because it hides silent truncation. See [modeling](references/modeling.md).
9. **MEDIUM.** Replicas lag, so send read-your-own-writes traffic to the primary. Batch large writes to limit lag. See [operations](references/operations.md).
10. **MEDIUM.** Use `DATETIME` (stored as UTC) or `TIMESTAMP` deliberately. `TIMESTAMP` ends in 2038 and converts with the session time zone. See [modeling](references/modeling.md).

## By task
- Tables, keys, types, charsets, partitioning: [references/modeling.md](references/modeling.md)
- Queries, indexes, locking, ORM code, pagination: [references/queries.md](references/queries.md)
- Slow server, deadlocks, MDL waits, replication, backups, upgrades: [references/operations.md](references/operations.md)
- ALTER TABLE on live data, backfills, online DDL tools: [references/migrations.md](references/migrations.md). Also follow `database-safety` if it is installed.

## Review checklist
- [ ] Queries are parameterized, with no string-built SQL from input.
- [ ] Every table has an explicit, compact, ordered primary key.
- [ ] Indexes match the real query `WHERE`/`ORDER BY` shapes, and no duplicate left-prefix indexes exist.
- [ ] UPDATE/DELETE statements filter on indexed columns and run in batches when large.
- [ ] Charset is utf8mb4 everywhere (tables, columns, connection).
- [ ] Money is `DECIMAL`, never `FLOAT`/`DOUBLE`.
- [ ] Migrations declare ALGORITHM/LOCK, or use gh-ost/pt-osc for large tables. Renames and drops follow expand/contract.
- [ ] No `SELECT ... FOR UPDATE` across user think-time or external calls.
- [ ] `ON DUPLICATE KEY UPDATE` / `INSERT IGNORE` usage is intentional (IGNORE also hides other errors).

## Go deeper (optional, vendor-specific)
- PlanetScale/Vitess: non-blocking schema changes are built in, and there are sharding constraints. See the provider docs and MCP servers.
- AWS RDS/Aurora: Performance Insights, Aurora-specific replication and fast DDL. See provider docs.
