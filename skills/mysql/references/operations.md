# MySQL operations and performance

## Triage a slow or stuck server
1. **What's running and what's waiting?**
   - `SHOW FULL PROCESSLIST`, or `SELECT * FROM sys.processlist WHERE command <> 'Sleep'`.
   - Look for `Waiting for table metadata lock`. It means an ALTER or DDL is queued behind a long transaction, and everything else is queued behind the DDL.
   - Find the blocker with `sys.schema_table_lock_waits` and `sys.innodb_lock_waits`. Killing it (`KILL <id>`) is a production action, so confirm with the user first.
2. **Top queries:** use `sys.statement_analysis` or `performance_schema.events_statements_summary_by_digest` ordered by `SUM_TIMER_WAIT`, plus the slow query log (`long_query_time = 0.5`).
3. **InnoDB health:** in `SHOW ENGINE INNODB STATUS`, check the latest deadlock, `History list length` (high means a long transaction is blocking purge) and buffer pool hit rates.
4. **Long transactions:** `SELECT * FROM information_schema.innodb_trx ORDER BY trx_started`.

## Configuration essentials (starting points)
- `innodb_buffer_pool_size`: about 60–75% of RAM on a dedicated server.
- `innodb_redo_log_capacity` (8.0.30+) sized so checkpoints aren't constant. Larger means smoother writes.
- `max_connections` sized for the total across app pools. Use a proxy (ProxySQL, RDS Proxy) for many short-lived clients.
- `innodb_flush_log_at_trx_commit = 1` and `sync_binlog = 1` for durability. Relaxing them trades crash safety for speed; only do it knowingly.
- `max_execution_time` (milliseconds, applies to SELECT) per session or user for web traffic, plus a low `lock_wait_timeout` for DDL sessions.
- Set the time zone explicitly (`default_time_zone = '+00:00'`).

## Replication
- Use row-based binlog (the default) and GTID mode for easy failover and re-pointing.
- **Lag:** check `SHOW REPLICA STATUS` (`Seconds_Behind_Source`, which is only approximate) or heartbeat tables (pt-heartbeat).
  - Large single transactions (a huge DELETE or ALTER) replicate as one blocking event, so batch them.
  - Enable multi-threaded replication (`replica_parallel_workers`, with `replica_preserve_commit_order = ON`).
- **Read-your-writes:** route to the primary after a write, or wait for GTID (`WAIT_FOR_EXECUTED_GTID_SET`).
- Keep replicas `super_read_only = ON` so a stray write can't diverge them.

## Backups and recovery
- Logical (`mysqldump --single-transaction`, `mysqlpump`, `mydumper`): fine for small databases, slow to restore large ones.
- Physical (Percona XtraBackup, MySQL Enterprise Backup, provider snapshots): plus binlogs gives **point-in-time recovery**.
- Keep binlogs for at least the PITR window, and **test restores**, measuring the time against your RTO.

## Upgrades
- MySQL 8.0 reached end of life in April 2026. Move to 8.4 LTS.
- Run `mysqlsh util.checkForServerUpgrade()` before upgrading.
- Watch for changed defaults (authentication plugins, removed variables, reserved words) and optimizer changes. Compare query plans on a staging copy.
- Upgrade replicas first, then fail over.

## Security baseline
- Give the application user only DML on its own schema, and the migration user DDL.
- Agents get `SELECT` only (see `database-safety`).
- `require_secure_transport = ON`, no wildcard-host root, and modern auth (`caching_sha2_password`).
