# Cassandra / ScyllaDB operations

## Repairs keep the data correct. Impact: CRITICAL
- Run anti-entropy repair on every node, covering every token range, **more often than `gc_grace_seconds`** (default 864000 s, 10 days).
- Otherwise a tombstone can be purged on one replica while another replica still holds the old value, and the deleted data comes back ("zombie" data).
- Tools:
  - **Cassandra Reaper**: schedules incremental or subrange repairs.
  - **Scylla Manager**: handles ScyllaDB.
  - `nodetool repair -pr`, run on each node in turn.
- After raising the replication factor or adding a datacenter, run a full repair (or `nodetool rebuild` for a new DC).

## Triage slow reads and timeouts
1. `nodetool status`: all nodes `UN` (up and normal), and load balanced across them.
2. `nodetool tablehistograms ks table`: partition size and cell count percentiles (look for huge partitions), plus SSTables read per query (many means a compaction problem).
3. `nodetool tablestats ks.table`: tombstones per slice, pending compactions, and read/write latency.
4. Logs: `Read N live rows and M tombstone cells` warnings, large-partition warnings, GC pauses (Cassandra JVM), dropped mutations.
5. `nodetool tpstats`: dropped messages or blocked thread pools, which mean overload.
6. `nodetool proxyhistograms`: coordinator latency vs per-table latency (network or coordinator issues).
7. ScyllaDB: the Scylla Monitoring Stack (Grafana dashboards per shard). Look for per-shard imbalance, which signals hot partitions.

## Compaction strategy. Impact: HIGH
| Strategy | Best for | Cost |
|---|---|---|
| STCS (SizeTiered), the classic default | write-heavy, rarely updated data | needs up to ~50% free disk for large compactions; reads may touch many SSTables |
| LCS (Leveled) | read-heavy, frequently updated rows | more compaction I/O; predictable reads |
| TWCS (TimeWindow) | time series written in time order with TTL | whole SSTables expire at once; don't update or delete out of order |
| UCS (Unified, Cassandra 5.0+) | a tunable general replacement | configure per workload |
| ScyllaDB ICS (Incremental) | STCS-like workloads with much lower space amplification | Scylla only |

## Capacity and disk
- Keep disk usage under about 50% with STCS, or under about 70% with LCS, TWCS or ICS, so compaction has room to run.
- Add nodes before you need them. Streaming new nodes in takes time and adds load. Scylla tablets make scaling faster.
- RF = 3 per datacenter is the standard. RF = 1 means any node failure loses data.

## Tombstone management
- `gc_grace_seconds` can be lowered for tables with TTL-only data (no explicit deletes) and TWCS, but **only if** repairs run more often than the new value.
- Never lower it as a quick fix for tombstone warnings without first fixing the repair cadence.
- Fix the data model rather than raising `tombstone_failure_threshold`.

## Backups
- `nodetool snapshot` creates hard-linked, point-in-time SSTable copies per node. Copy them off the node (Medusa for Cassandra, Scylla Manager backups to S3), and keep the schema too.
- Incremental backups or commit-log archiving give finer recovery points.
- Test restores, including restoring to a cluster with a different topology.

## Upgrades
- Do rolling upgrades one node at a time: drain (`nodetool drain`), upgrade, restart, then `nodetool upgradesstables` if the release notes require it.
- Don't run schema changes or repairs in the middle of an upgrade.
- Read the release notes for removed features and changed defaults.

## JVM (Cassandra only)
- Use G1 or ZGC, with a heap sized per the docs (usually 8–31 GB). Don't oversize it.
- Long GC pauses look like node flapping and timeouts. ScyllaDB has no JVM.
