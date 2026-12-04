# MySQL online schema changes

## Metadata locks first. Impact: CRITICAL
Every DDL needs an exclusive metadata lock, at least briefly. If any transaction has touched the table and is still open, the ALTER waits, **and every new query on the table queues behind the ALTER**.
```sql
SET SESSION lock_wait_timeout = 5;   -- fail fast instead of stalling the app; retry with backoff
```
Check for long transactions (`information_schema.innodb_trx`) before running DDL.

## Choose the algorithm explicitly. Impact: CRITICAL
Name the algorithm and lock level so MySQL **errors** rather than silently falling back to a full table copy:
```sql
ALTER TABLE orders ADD COLUMN note VARCHAR(255) NULL, ALGORITHM=INSTANT;
ALTER TABLE orders ADD INDEX idx_customer (customer_id), ALGORITHM=INPLACE, LOCK=NONE;
```
| Operation (MySQL 8.0/8.4) | Best algorithm | Notes |
|---|---|---|
| Add column (any position, 8.0.29+; last position, 8.0.12+) | INSTANT | each table allows 64 instant row versions before a rebuild is needed |
| Drop column | INSTANT (8.0.29+) | still follow expand/contract in the app |
| Rename column | INSTANT / INPLACE | breaks running code, so use expand/contract |
| Set or drop a column default, change ENUM by appending values | INSTANT | |
| Add secondary index | INPLACE, LOCK=NONE | online, but I/O-heavy and makes replicas lag by the build duration |
| Extend VARCHAR while the max byte length stays on the same side of 255 (utf8mb4: 4 bytes/char, so 63 chars is the boundary) | INPLACE, no rebuild | crossing 255 bytes needs a COPY |
| Change column type, change charset, change PK | **COPY** (blocks writes) | use gh-ost or pt-osc |
| Add FK | INPLACE only with `foreign_key_checks=0`; otherwise COPY | prefer adding FKs at table creation, or use an online tool |

MariaDB supports `ALGORITHM=INSTANT/NOCOPY/INPLACE` with different coverage, so check its docs for the exact version.

## Large tables: use gh-ost or pt-online-schema-change. Impact: HIGH
- **gh-ost** is triggerless and binlog-based. You can throttle it on replica lag, pause it, and control the cut-over, and it can be tested on a replica (`--test-on-replica`). It needs row-based binlogs and a PK or unique key.
- **pt-online-schema-change** is trigger-based. It works almost everywhere, but triggers add write overhead and it has FK caveats.
- Both build a shadow table, copy rows in chunks, then swap atomically. Plan disk space for about 2× the table size, and run during low traffic.
- Managed alternatives: PlanetScale/Vitess deploy requests, Aurora fast DDL for some operations.

## Expand → migrate → contract for renames and type changes. Impact: CRITICAL
1. Add the new column (instant). Deploy code that writes both columns.
2. Backfill in batches (below).
3. Switch reads to the new column, and verify (`SELECT COUNT(*) WHERE old <> new` = 0).
4. Stop writing the old column. In a later release, drop it.

## Batched backfills, updates and deletes. Impact: HIGH
```sql
-- walk the PK in chunks; commit each chunk; sleep between; stop if replica lag > threshold
UPDATE users SET plan = 'free' WHERE id > ? AND id <= ? AND plan IS NULL;
```
- `DELETE ... LIMIT 5000` in a loop works, but walking PK ranges avoids rescanning rows already processed.
- Large single statements create one huge binlog event, which stalls replicas and inflates undo logs.
- For retention, use range partitioning and `DROP PARTITION` instead of DELETE.

## Pre-flight checklist
- [ ] Tested on a production-sized copy, with time and disk measured. `ALGORITHM`/`LOCK` are declared, or an online tool is used.
- [ ] `lock_wait_timeout` is low, and no long transactions are open on the table.
- [ ] Replica lag is monitored, with throttling configured.
- [ ] Code works with both the old and new schema during the rollout.
- [ ] Backup or PITR confirmed. DDL can't be rolled back, so the rollback plan is a reverse migration or a restore.
- [ ] Destructive steps (DROP, data-losing type changes) have explicit human sign-off.
