# PostgreSQL operations and performance rules

## Triage a slow or stuck database, in this order
1. **What's running and what's blocked?**
```sql
SELECT pid, state, wait_event_type, wait_event, now() - xact_start AS xact_age,
       pg_blocking_pids(pid) AS blocked_by, left(query, 120) AS query
FROM pg_stat_activity
WHERE datname = current_database() AND pid <> pg_backend_pid()
ORDER BY xact_start NULLS LAST;
```
   - Look for `idle in transaction` sessions with an old `xact_age`, and for chains in `blocked_by`.
   - Terminating a blocker (`pg_terminate_backend(pid)`) is a production action, so confirm with the user first.
2. **Which queries cost the most overall?** Check `pg_stat_statements` ordered by `total_exec_time`, then by `mean_exec_time` and `calls`.
3. **Is it the hardware?** Check CPU, IOPS and storage throughput, the cache hit ratio (`blks_hit / (blks_hit + blks_read)` in `pg_stat_database`; below about 0.99 for OLTP means the working set doesn't fit in memory), and connection count against `max_connections`.
4. **Bloat or vacuum falling behind?** Check `pg_stat_user_tables` (`n_dead_tup`, `last_autovacuum`).

## Connections

### Use a pooler; don't raise `max_connections` to thousands. Impact: HIGH
**Why:** each backend is a separate process using several MB of memory, and performance degrades well before the configured limit.
- Use PgBouncer, Supavisor, RDS Proxy or pgcat in **transaction mode** for web apps.
- Serverless and edge runtimes need a pooler or an HTTP driver (Neon serverless driver, Supabase pooler URL).
- Size app-side pools so that `instances × pool_size` stays under the server limit.

### Know what transaction-mode pooling breaks. Impact: HIGH
Session state doesn't survive between transactions. That affects:
- session-level `SET` (use `SET LOCAL`)
- session advisory locks (use `pg_advisory_xact_lock`)
- `LISTEN/NOTIFY`
- temporary tables
- named prepared statements: supported only by PgBouncer 1.21+ with `max_prepared_statements`; otherwise disable them in the driver, e.g. `prepare: false` or `prepareThreshold=0`.

Run migrations and `LISTEN` consumers over a direct (session) connection.

### Set timeouts so one bad client can't hold the database hostage. Impact: HIGH
```sql
ALTER ROLE app SET statement_timeout = '30s';
ALTER ROLE app SET idle_in_transaction_session_timeout = '60s';
ALTER ROLE app SET lock_timeout = '5s';
```
Long-running reporting or ETL work gets its own role with larger limits.

## Vacuum, bloat and wraparound

### Keep autovacuum on, and tune it per hot table. Impact: HIGH
**Why:** the defaults (vacuum once 20% of rows are dead) are too lazy for large, frequently updated tables.
```sql
ALTER TABLE events SET (autovacuum_vacuum_scale_factor = 0.01, autovacuum_analyze_scale_factor = 0.005);
```
Never disable autovacuum. If it can't keep up, look for long-running transactions, abandoned replication slots and stale prepared transactions, because any of these pins `xmin` and blocks cleanup.

### Monitor transaction-ID age. Impact: CRITICAL
```sql
SELECT datname, age(datfrozenxid) FROM pg_database ORDER BY 2 DESC;
```
Alert at around 500M and act well before 2^31 (about 2.1B). At that point Postgres stops accepting writes to prevent data loss. Common causes: blocked autovacuum (see above), or one huge table whose anti-wraparound vacuum keeps getting cancelled.

### Reclaim bloat online. Impact: MEDIUM
- `VACUUM FULL` takes `ACCESS EXCLUSIVE` and rewrites the table, so don't run it on hot tables. Use `pg_repack` instead.
- For indexes, use `REINDEX INDEX CONCURRENTLY` (PG12+).

## Memory and configuration (starting points; measure after changing)
- `shared_buffers`: about 25% of RAM.
- `effective_cache_size`: about 50–75% of RAM. It's a planner hint only.
- `work_mem`: applies per sort or hash node, per backend. A complex query can use many multiples of it across many connections, so keep the global value modest (4–64MB) and raise it per session for reports.
- `maintenance_work_mem`: raise it to speed up index builds and vacuum.
- `random_page_cost`: about 1.1 on SSD/NVMe. The default of 4 assumes spinning disks.
- After bulk loads or major upgrades, run `ANALYZE`, because statistics don't carry over through `pg_upgrade`.

## Replication and read scaling
- Replicas are asynchronous by default, so reading right after a write can return stale data. Route read-your-own-writes paths to the primary.
- Watch replica lag (`pg_stat_replication.replay_lag`).
- **Abandoned logical replication slots retain WAL indefinitely and will fill the disk.** Monitor `pg_replication_slots`: `active = false`, or a large `pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)`.
- Long queries on a hot standby either get cancelled or, with `hot_standby_feedback = on`, cause bloat on the primary.

## Backups and upgrades

### `pg_dump` is not a backup strategy for production. Impact: CRITICAL
A logical dump can't do point-in-time recovery and is slow to restore at size. For production:
- Use continuous WAL archiving plus base backups (pgBackRest, WAL-G, or your provider's PITR).
- Define RPO and RTO.
- **Test restores regularly.** A backup that has never been restored is a hypothesis, not a backup.

### Upgrading major versions. Impact: MEDIUM
- `pg_upgrade --link` is fast but needs downtime.
- Logical replication to a new-version cluster gives near-zero downtime. Sequences and DDL aren't replicated, so sync sequences before cutover.
- Read the release notes for removed features and planner changes, and run `ANALYZE` afterwards.

## Observability minimum
- `pg_stat_statements` enabled.
- `log_min_duration_statement` (e.g. 500ms).
- `log_lock_waits = on`.
- `auto_explain` for slow queries, if available.
- Alerts on: connections, replication lag, xid age, disk free, inactive replication slots, and long-running transactions.
