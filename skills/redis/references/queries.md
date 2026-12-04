# Redis command and app-code patterns

## Iterating keys. Impact: CRITICAL
```python
# Bad: KEYS is O(N) over the whole keyspace and blocks the server
for k in r.keys("session:*"): r.delete(k)
# Good: incremental, non-blocking, batched
for batch in batched(r.scan_iter(match="session:*", count=1000), 500):
    r.unlink(*batch)        # in cluster mode, group by slot or delete one key at a time
```
`SCAN` may return a key more than once and never guarantees a stable order, so make the processing idempotent. For large collections, use `HSCAN`, `SSCAN` and `ZSCAN` instead of `HGETALL`, `SMEMBERS` or a full `ZRANGE`.

## Round trips. Impact: HIGH
```python
# Bad: N network round trips
for id in ids: out.append(r.get(f"product:{id}"))
# Good: one round trip
out = r.mget([f"product:{id}" for id in ids])
# or a pipeline for mixed commands
with r.pipeline(transaction=False) as p:
    for id in ids: p.hgetall(f"product:{id}")
    out = p.execute()
```
Keep each pipeline to a few thousand commands per batch. In cluster mode the client splits pipelines by slot.

## Atomicity. Impact: HIGH
- Prefer single atomic commands: `INCR`, `HINCRBY`, `SET k v NX EX 30`, `GETDEL`, `SET k v GET`, `LMOVE`, `ZADD ... GT`.
- For multi-step logic, use a Lua script or Function (atomic, runs on the server). Keep scripts short, because they block everything while running.
- `WATCH` + `MULTI` gives optimistic locking. Retry when `EXEC` returns null.
- `MULTI/EXEC` is **not** rollback: a failed command inside it doesn't undo the others.

## Cache-aside done right. Impact: HIGH
```python
def get_user(uid):
    key = f"app:user:v1:{uid}"
    if (v := r.get(key)) is not None:
        return None if v == b"__none__" else json.loads(v)
    user = db.fetch_user(uid)
    r.set(key, json.dumps(user) if user else "__none__",
          ex=300 + random.randint(0, 60) if user else 30)   # jittered TTL; short TTL for negative results
    return user
# on write: update the DB first, then r.delete(key). Don't r.set(): a concurrent stale read may overwrite it
```
**Stampede protection** for expensive keys, so only one caller recomputes:
- `SET key:lock 1 NX PX 5000`, and have other callers briefly serve stale data or retry.
- Or refresh early (probabilistic early expiration).

## Rate limiting. Impact: MEDIUM
- **Fixed window:** `INCR rl:{id}:{minute}`, then `EXPIRE` on the first increment, inside one Lua script or `MULTI`, so a crash can't leave a key without a TTL.
- **Sliding window log:** a sorted set per client. `ZREMRANGEBYSCORE` drops old entries, `ZADD` the current timestamp, `ZCARD` to count. Run it in Lua for atomicity.
- **Token bucket:** a Lua script storing `tokens` and `last_refill` in a hash. Smooth, and allows bursts.
- Return the remaining quota and reset time to callers. Decide whether to fail open or fail closed when Redis is down.

## Distributed locks. Impact: HIGH
```
acquire: SET lock:job:42 <random-token> NX PX 30000
release: EVAL "if redis.call('get',KEYS[1])==ARGV[1] then return redis.call('del',KEYS[1]) else return 0 end" 1 lock:job:42 <token>
```
- Always use a unique token and a TTL. Never `DEL` without checking ownership, or you can release someone else's lock.
- The TTL can expire mid-work (GC pause, slow I/O). For correctness-critical locks, pass a **fencing token** (an incrementing number) to the protected resource and have it reject stale tokens. Otherwise use the database's own locking (e.g. Postgres row locks).
- Redlock across several independent nodes is debated. Use it only for efficiency-level locks (avoiding duplicate work), not for safety.

## Queues. Impact: MEDIUM
- **Streams** (recommended):
  - Produce with `XADD q MAXLEN ~ 1000000 * field value`.
  - Consume with `XREADGROUP GROUP g c COUNT 10 BLOCK 5000 STREAMS q >`.
  - Acknowledge after processing with `XACK`.
  - Recover stuck messages with `XAUTOCLAIM`, and dead-letter after N deliveries.
- **Lists:** `BLMOVE src processing RIGHT LEFT 5` (reliable-queue pattern), plus a reaper for the processing list.
- Delayed jobs: a sorted set with score = run-at timestamp. Poll with `ZRANGE ... BYSCORE` and claim atomically through Lua.
- Before building your own queue, consider a library (BullMQ, Sidekiq, RQ, Celery).

## Client usage. Impact: HIGH
- Create one client or pool per process at startup and reuse it. Serverless: create it outside the handler, or use an HTTP-based Redis (e.g. Upstash).
- Set a connect timeout, a command timeout, and retries with backoff and jitter. Decide what the app does when Redis is unavailable (serve without cache? fail?).
- Blocking commands (`BLPOP`, `XREAD BLOCK`, `SUBSCRIBE`) tie up a connection, so give them a dedicated one.
- Serialize values deliberately (JSON or MessagePack) and include a version in the key or payload.
- Use `SET` with an expiry flag (`EX`/`PX`) instead of separate `SET` + `EXPIRE` calls, which aren't atomic. (`SETEX` is legacy.)
