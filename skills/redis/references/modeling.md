# Redis key and data-structure design

## Key naming. Impact: HIGH
- Use colon-delimited namespaces, from general to specific: `shop:cart:{userId}`, `auth:session:{sid}`, `rl:api:{apiKey}:{window}`.
- Prefix with the app or service name when several apps share an instance (they shouldn't share one if you can avoid it).
- Put a version segment in the key when the encoding may change: `shop:v2:product:{id}`. A new version then just means new keys, and the old ones expire.
- Keep keys reasonably short. Millions of keys × long names adds up to real memory.

## Choose the structure by access pattern. Impact: HIGH
| Need | Structure | Notes |
|---|---|---|
| Cache a serialized object read as a whole | String (JSON/MessagePack) | simplest; one GET |
| Object whose fields update individually | Hash | `HSET`/`HINCRBY`; per-field TTL needs Redis 7.4+ `HEXPIRE` |
| Nested JSON with path updates or queries | JSON (Redis 8 / Redis Stack, or a module) | check your provider supports it |
| Counter, ID generator | String with `INCR`/`INCRBY` | atomic |
| Unique membership, tags | Set | `SISMEMBER` is O(1) |
| Ranking, leaderboard, time-ordered index, delay queue | Sorted set | score = rank or timestamp; `ZRANGE ... BYSCORE`, `ZPOPMIN` |
| Durable queue / event log with consumer groups and acks | Stream | `XADD MAXLEN ~ n`, `XREADGROUP`, `XACK`, `XAUTOCLAIM` |
| Simple FIFO with a blocking pop | List | `LPUSH` / `BRPOP` or `BLMOVE` (reliable-queue pattern) |
| Broadcast to whoever is listening now | Pub/Sub | no persistence, no replay; offline subscribers miss messages |
| Approximate unique counts | HyperLogLog | ~0.81% error, 12 KB max per key |
| Feature flags / bitmaps per user ID | Bitmap (`SETBIT`/`BITCOUNT`) | dense integer IDs only |
| Geo radius queries | Geo (`GEOADD`/`GEOSEARCH`) | sorted set underneath |

## Avoid big keys. Impact: HIGH
**Why:** reading, deleting, migrating or expiring a huge key blocks the server. In a cluster, one big key pins all its memory and traffic to a single shard.
- Keep strings under about 1 MB (ideally KB-sized), and collections under about 10k elements, or always access them with range or paged commands.
- Split by bucket: `followers:{userId}:{bucket}` with `bucket = hash(followerId) % 16`, or by time (`events:{yyyymmddhh}`).
- Find big keys with `redis-cli --bigkeys` / `--memkeys` (sampling, safe in production) and `MEMORY USAGE key`.
- Delete big keys with `UNLINK` (frees memory in the background), or enable `lazyfree-lazy-user-del yes`.

## Avoid hot keys. Impact: HIGH
**Why:** one key on one shard receiving most of the traffic caps throughput at that single thread.
- Find them with `redis-cli --hotkeys` (requires an LFU eviction policy) or client-side metrics.
- Fixes:
  - local in-process caching with a short TTL, or Redis client-side caching (`CLIENT TRACKING`)
  - replicate read-hot keys under N suffixed names (`config:{0..7}`) and read a random one
  - split write-hot counters into N sub-counters and sum them on read

## Hash tags in cluster mode. Impact: HIGH
- Keys `user:{42}:cart` and `user:{42}:profile` hash on `42` only, so they share a slot. That enables `MULTI`, Lua and multi-key commands across them.
- **Don't** hash-tag broadly (e.g. `{app}:...` on every key). That puts all the data in one slot and defeats the cluster.
- Without hash tags, multi-key commands across slots fail with `CROSSSLOT`. Restructure, or split into per-key calls.

## Memory-efficient encodings. Impact: MEDIUM
- Small hashes, sets, zsets and lists use compact encodings (listpack/intset) below thresholds such as `hash-max-listpack-entries` (default 128).
- Many tiny objects stored as separate keys cost more than grouping them into small hashes. For example, bucket `user:{id}` fields into hashes of about 100 items each.
- Compress large values on the client (zstd, gzip) when bandwidth or memory matters.

## Expiration design. Impact: HIGH
- Set a TTL when you create the key: `SET k v EX 300`, or `HSET` followed by `EXPIRE` inside the same pipeline or `MULTI`.
- Writing a key with `SET` without `KEEPTTL` **removes its TTL**. That's a classic source of leaks.
- Add jitter to TTLs on bulk-loaded keys to avoid a mass expiry later.
- Expired keys are removed lazily on access, plus a background sampling sweep, so memory may lag a little behind expiry.
