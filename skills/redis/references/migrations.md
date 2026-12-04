# Redis migrations: key formats, data moves and upgrades

## Change a key format or value encoding. Impact: HIGH
Redis has no schema, so the "migration" is about rolling code across the change:
1. **Version the key** (`app:user:v2:{id}`), or version the payload (a `"v": 2` field).
2. **Cache data:** deploy code that reads and writes v2 only. v1 keys expire through their TTL, and you accept a temporary rise in cache misses. Warm the hottest keys first if a miss storm would hurt the database.
3. **Persistent data** (no TTL):
   - Deploy code that reads v2 and falls back to v1, converting on read (lazy migration).
   - Then run a background job: `SCAN MATCH app:user:v1:*` in batches → write v2 → `UNLINK` v1. The job must be idempotent and resumable.
4. After the job completes and `SCAN` finds no v1 keys, remove the fallback code.

## Bulk deletes by pattern. Impact: CRITICAL
- Never use `KEYS pattern | xargs DEL`. Use `SCAN` + `UNLINK` in batches, and pause between batches on busy instances.
- Count before deleting (one full SCAN pass, counting only), and confirm the number with the user.
- Consider letting keys expire instead: set or shorten TTLs (`EXPIRE`) in a SCAN pass.

## Moving data between instances. Impact: HIGH
Options, from simplest to most involved:
1. **Cache only:** point the app at the new instance and let it warm up, or dual-read (new first, then old) during the transition.
2. **RDB snapshot:** `BGSAVE` on the source, copy `dump.rdb`, then start the target from it. This gives a point-in-time copy, and writes after the snapshot are lost unless writes are paused.
3. **Replication:** run `REPLICAOF source-host port` on the target, wait until it's in sync (`INFO replication`: `master_link_status:up`, offsets match), pause writes, then promote with `REPLICAOF NO ONE` and switch clients. ⚠️ `REPLICAOF` **wipes the target's existing data**, so confirm the target first.
4. **Managed services:** use the provider's migration or online data-sync tooling (e.g. ElastiCache online migration), or `RIOT` / `redis-shake` for cross-provider moves including into a cluster.

## Moving from standalone to cluster. Impact: HIGH
- Audit the code for:
  - multi-key commands (`MGET`, `SUNION`, `RENAME`, `RPOPLPUSH`/`LMOVE` across keys, `MULTI` over several keys, Lua scripts touching several keys)
  - `SELECT` / multiple databases
  - `KEYS`/`SCAN` (must run per node)
- Add hash tags where keys must stay together, and confirm that doesn't create one hot slot.
- Switch clients to cluster mode and test failover (`MOVED`/`ASK` handling) in staging.

## Version upgrades. Impact: MEDIUM
- Do rolling upgrades: replicas first, then fail over and upgrade the old primary. Managed services handle this; schedule it in a maintenance window anyway.
- Read the release notes for:
  - changed defaults
  - command or behavior changes
  - RDB format changes: a newer RDB format can't be loaded by an older server, so **downgrade by snapshot isn't possible**
  - licensing (Redis vs Valkey) if that affects you
- Module or JSON/search availability can differ between Redis, Valkey and providers. Verify before upgrading or switching.

## Pre-flight checklist
- [ ] Target instance and environment confirmed. `FLUSH*`, `REPLICAOF` and pattern deletes have explicit human sign-off.
- [ ] Code handles both key versions during the transition.
- [ ] RDB snapshot or provider backup taken before any persistent-data change.
- [ ] Batch jobs use SCAN + UNLINK with throttling, and are idempotent and resumable.
- [ ] Rollback plan: the previous code still reads the old keys, so old keys aren't deleted until the new path is verified.
