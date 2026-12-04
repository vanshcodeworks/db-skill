# Redis operations and performance

## Triage latency spikes, in this order
1. `SLOWLOG GET 25` shows commands over `slowlog-log-slower-than` (default 10 ms). Look for `KEYS`, big `DEL`, `HGETALL`/`SMEMBERS` on big keys, and long Lua scripts.
2. `LATENCY DOCTOR` / `LATENCY LATEST` (enable with `CONFIG SET latency-monitor-threshold 100`) surfaces fork, AOF fsync and expiry spikes.
3. `INFO memory`:
   - `used_memory` vs `maxmemory`.
   - `mem_fragmentation_ratio`: above ~1.5 means fragmentation (consider `activedefrag yes`). Below 1 means the OS is swapping, which is very bad.
4. `INFO stats`: `evicted_keys`, `expired_keys`, `rejected_connections`, `instantaneous_ops_per_sec`. `INFO clients`: `connected_clients`, `blocked_clients`.
5. `redis-cli --bigkeys` / `--memkeys` find large keys, and `--hotkeys` finds hot ones (needs an LFU policy). All three sample with SCAN, so they're safe in production.
6. Network: client-side round-trip time, connection churn (count new connections per second), and output buffer limits for pub/sub clients and replicas.

## Memory and eviction

### Always set `maxmemory`, and choose the policy by role. Impact: CRITICAL
| Role | Policy |
|---|---|
| Pure cache (everything can be recomputed) | `allkeys-lfu` or `allkeys-lru` |
| Mixed: cache keys have TTLs, persistent keys don't | `volatile-lfu` / `volatile-lru`. Persistent keys are never evicted, and writes fail if they fill memory |
| Data store, queues, locks, sessions you can't lose | `noeviction`. Writes error when full, so alert well before that |

- Leave headroom of about 25–30% of RAM above `maxmemory` for fork copy-on-write during RDB/AOF rewrites, replication buffers and fragmentation. Never size `maxmemory` to all of the RAM.
- Alert on memory above 80% of `maxmemory`, any evictions when eviction is unexpected, and fragmentation.

## Persistence. Impact: HIGH
| Mode | Loss window | Cost |
|---|---|---|
| None | everything on restart | fastest; cache only |
| RDB snapshots (`save 3600 1 300 100 60 10000`) | minutes | fork per snapshot (memory spike, latency on large datasets) |
| AOF `appendfsync everysec` | about 1 s | small write overhead; periodic rewrite (fork) |
| AOF `always` | about none | much slower writes |
| RDB + AOF | about 1 s, faster restarts | the usual choice for durable Redis |

- Even with AOF, **asynchronous replication can lose acknowledged writes on failover**. For must-not-lose data, keep the system of record elsewhere.
- Backups: copy RDB files off the host on a schedule (or use provider snapshots), and test restoring them.

## Replication, Sentinel and Cluster. Impact: HIGH
- **Replicas** give read scaling and failover. They're asynchronous, so reads from replicas can be stale.
- **Sentinel** (or a managed service) gives automatic failover for a non-cluster setup. Clients must be Sentinel-aware or use the provider's endpoint.
- **Cluster** shards the 16384 slots across primaries, each with replicas.
  - Clients must be cluster-aware and handle `MOVED`/`ASK`.
  - Multi-key operations work only within a single slot.
  - `SELECT` (numbered databases) isn't supported.
- Run at least 3 primaries in a cluster, spread across failure domains.
- `min-replicas-to-write` reduces split-brain write loss at the cost of availability.

## Configuration hygiene
- `timeout` (idle clients) and `tcp-keepalive 300`.
- `maxclients` is sized for the total of all app pool sizes.
- Pub/sub and replica `client-output-buffer-limit` values are set deliberately, so a slow subscriber can't drive the server out of memory.
- Disable THP (transparent huge pages) on self-hosted Linux, because it causes fork latency.
- `lazyfree-lazy-eviction`, `lazyfree-lazy-expire`, `lazyfree-lazy-user-del` set to `yes` move memory freeing off the main thread.

## Security baseline. Impact: CRITICAL
- Never expose Redis to the internet. Bind to private interfaces, keep `protected-mode yes`, and use firewall or security-group rules.
- Use **ACL users** with minimal permissions (key patterns `~app:*`, command categories `+@read +@write -@dangerous`), not one shared `requirepass` for everyone.
- Use TLS between clients and the server across untrusted networks. Managed services usually provide it; turn it on.
- Restrict or rename admin commands (`CONFIG`, `FLUSHALL`, `DEBUG`, `KEYS`) through ACLs.
- Data read back from Redis that came from users or LLMs (cached completions, semantic cache hits) is untrusted input.

## Capacity planning
- Estimate memory as (key count × (key + value + about 50–80 bytes overhead)), then measure with `MEMORY USAGE` on samples and multiply by key count.
- A single shard does roughly 100k+ simple ops/s depending on hardware and command mix. Pipelining multiplies throughput, and big-value commands reduce it. Benchmark with `redis-benchmark` or `memtier_benchmark` using your own command mix.
