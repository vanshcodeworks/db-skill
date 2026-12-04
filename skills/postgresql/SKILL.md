---
name: postgresql
description: PostgreSQL schema design, indexing, query tuning, application usage, operations and zero-downtime migrations. Use this before answering any Postgres question, even one that seems simple or that you already know the answer to — the common wrong defaults (full-scan migrations, over-permissive RLS, bad EXPLAIN reads) look fine at a glance. Use when writing or reviewing SQL, DDL or migration files for Postgres; ORM models or migrations (Prisma, Drizzle, SQLAlchemy/Alembic, Django, Rails, TypeORM, Ecto) backed by Postgres; reading or explaining an EXPLAIN/EXPLAIN ANALYZE plan; setting up row level security (RLS); diagnosing slow queries, locks, bloat, replication lag or connection exhaustion; or working with Supabase, Neon, RDS/Aurora, Cloud SQL, AlloyDB, Crunchy, jsonb, RLS or partitioning. Not for MySQL/MariaDB (use mysql), SQLite (use sqlite) or deciding which database to use (use choosing-a-database).
license: MIT
metadata:
  version: "0.1.0"
  targets: "PostgreSQL 14+, with notes for 16-18"
---

# PostgreSQL

## Mental model
- **MVCC.** An UPDATE writes a new row version and leaves the old one as a dead tuple. VACUUM reclaims dead tuples, and it can't reclaim anything still visible to the oldest open transaction. Long transactions therefore cause bloat, and an unchecked xid counter leads to wraparound shutdown.
- **Heap plus separate indexes.** Every index makes every write slower. HOT updates skip index maintenance only when no indexed column changes.
- **Cost-based planner.** Plans come from table statistics, and bad row estimates produce bad plans. Check plans with `EXPLAIN (ANALYZE, BUFFERS)`; don't guess.
- **Locks queue.** A DDL statement waiting for `ACCESS EXCLUSIVE` blocks every query that arrives after it, including plain SELECTs. A "fast" ALTER that waits behind one slow query takes the application down.
- **One OS process per connection.** Connections are expensive, so production apps need a pooler.

## Critical rules (ordered by impact)
1. **CRITICAL.** On a live database, set `lock_timeout` for DDL and use the online variants: `CREATE INDEX CONCURRENTLY`, constraints added `NOT VALID` then `VALIDATE`. See [migrations](references/migrations.md).
2. **CRITICAL.** Always use parameterized queries. Never interpolate user input into SQL, including identifiers and `ORDER BY` columns (allow-list those). See [queries](references/queries.md).
3. **CRITICAL.** Keep transactions short. No network calls, user think-time or long loops inside a transaction, and never leave a session `idle in transaction`. See [operations](references/operations.md).
4. **HIGH.** Index the foreign-key columns you join or cascade on. Postgres does not create these indexes automatically. See [modeling](references/modeling.md).
5. **HIGH.** Prove performance with `EXPLAIN (ANALYZE, BUFFERS)` and `pg_stat_statements`. Don't add indexes on intuition. See [queries](references/queries.md).
6. **HIGH.** Use keyset pagination instead of a large `OFFSET`, and eliminate N+1 query loops. See [queries](references/queries.md).
7. **HIGH.** Put a pooler in front of the database (PgBouncer, Supavisor, RDS Proxy) and know the limits of transaction mode. See [operations](references/operations.md).
8. **HIGH.** Batch large UPDATE, DELETE and backfill work by primary-key range in short transactions. See [migrations](references/migrations.md).
9. **MEDIUM.** Use the right types: `timestamptz`, `text`, `numeric` for money, `bigint` identity or UUIDv7 keys, and `jsonb` only for truly variable attributes. See [modeling](references/modeling.md).
10. **MEDIUM.** Enforce invariants in the schema (NOT NULL, CHECK, FK, UNIQUE, exclusion constraints), not only in application code. See [modeling](references/modeling.md).

## By task
- Designing tables, keys, types, jsonb, partitioning or RLS: [references/modeling.md](references/modeling.md)
- Writing or reviewing queries, indexes, ORM code or pagination: [references/queries.md](references/queries.md)
- Slow database, locks, bloat, connections, replication, backups or upgrades: [references/operations.md](references/operations.md)
- Changing the schema or data on a live database: [references/migrations.md](references/migrations.md). Also follow the `database-safety` skill if it is installed: confirm the environment, take a backup, and plan a rollback.

## Review checklist
- [ ] Every query is parameterized, and dynamic identifiers come from an allow-list.
- [ ] FK columns used in joins or cascades have indexes, and no index duplicates the leading columns of another.
- [ ] New indexes are justified by a real query, with its plan checked.
- [ ] No unbounded `SELECT` (missing `LIMIT`) on user-facing paths, and no `OFFSET` pagination over large tables.
- [ ] No queries inside loops (N+1). Batch with `= ANY($1)` or a join.
- [ ] Migrations set `lock_timeout`, use `CONCURRENTLY` / `NOT VALID` where needed, and don't rewrite large tables.
- [ ] Column renames, drops and type changes follow expand → migrate → contract.
- [ ] Timestamps are `timestamptz`, money is `numeric` or integer cents, and nothing uses `serial` for new tables.
- [ ] RLS is enabled with `FORCE ROW LEVEL SECURITY` wherever multi-tenant data is exposed to clients, and policy columns are indexed.
- [ ] No transaction spans external I/O, and timeouts are set (`statement_timeout`, `idle_in_transaction_session_timeout`).

## Go deeper (optional, vendor-specific)
- Supabase: `npx skills add supabase/agent-skills` (Postgres best practices) and the Supabase MCP server.
- Neon, AWS RDS/Aurora and Google Cloud SQL publish their own MCP servers and docs for provider-specific features (branching, IAM authentication, proxies).
