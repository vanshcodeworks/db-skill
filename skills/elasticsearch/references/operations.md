# Elasticsearch / OpenSearch operations

## Triage
1. `GET _cluster/health`:
   - **green**: all shards allocated.
   - **yellow**: some replicas are unassigned (single-node clusters are always yellow if replicas > 0).
   - **red**: a primary is unassigned, so some data is unavailable.
2. `GET _cluster/allocation/explain` tells you why a shard isn't allocated. Common reasons: the disk watermark, allocation filtering, or a node that left the cluster.
3. `GET _cat/nodes?v&h=name,heap.percent,ram.percent,cpu,load_1m,disk.used_percent,node.role` and `GET _cat/shards?v&s=store:desc`.
4. `GET _nodes/hot_threads` for CPU spikes, plus `GET _nodes/stats/breaker` to see whether circuit breakers are tripping (heap pressure).
5. Search and indexing slow logs, and `GET _tasks?detailed&actions=*search*` for long-running work.

## Disk watermarks. Impact: CRITICAL
| Threshold (defaults) | Effect |
|---|---|
| low: 85% | no new shards are allocated to the node |
| high: 90% | shards start moving away from the node |
| flood_stage: 95% | indices with a shard on that node become **read-only** (`index.blocks.read_only_allow_delete`) |

Fix the disk problem first (delete old indices through lifecycle policies, add nodes or disk). Recent versions remove the block automatically once usage drops; older ones need it cleared manually.

## Shard sizing. Impact: HIGH
- Aim for about **10–50 GB per shard** and under about 200M documents per shard. Too many small shards waste heap and slow cluster state updates. Too few huge shards slow down recovery and rebalancing.
- Time-based data (logs, events): use **data streams** with rollover, sized by age or size, managed by ILM (Elasticsearch) or ISM (OpenSearch). Move data hot → warm → cold or frozen → delete.
- Small indexes (under a few GB) need **1 primary shard**.
- Shard counts can't be changed in place except through `_split` / `_shrink` (which have constraints) or a reindex.

## Heap and nodes. Impact: HIGH
- Set the JVM heap to about 50% of RAM, at most about 31 GB (to stay under the compressed-oops limit). The rest of the RAM goes to the filesystem cache, which Lucene relies on.
- Run **3 dedicated master-eligible nodes** for production clusters of any real size. Never run 2: no quorum is possible.
- Separate the node roles (master, data_hot/warm/cold, ingest, ml) as the cluster grows.

## Snapshots. Impact: CRITICAL
- Register a snapshot repository (S3, GCS, Azure, shared filesystem) and use **SLM** (Elasticsearch) or **ISM snapshot management** (OpenSearch) for schedules and retention.
- Snapshots are incremental at the segment level. Test restoring to a separate cluster.
- Even when the index is rebuildable from the primary database, snapshots shorten recovery time dramatically.

## Rolling restarts and upgrades
1. Set `cluster.routing.allocation.enable: primaries`, then flush.
2. Restart or upgrade one node, and wait for it to rejoin.
3. Re-enable allocation, and wait for green.
4. Repeat for the next node.

Upgrade path: an index can only be read by the next major version. Indices created two majors ago must be reindexed (or archived) before upgrading. Run the upgrade assistant or deprecation API first. Upgrade clients alongside the cluster.

## Security baseline. Impact: CRITICAL
- Never expose port 9200 publicly. Security (TLS + authentication) is on by default in Elasticsearch 8.x and with the OpenSearch security plugin; keep it on.
- Use least-privilege roles per application and index pattern. Agents get read-only roles.
- API keys with expiry for services. Audit logging where compliance requires it.
