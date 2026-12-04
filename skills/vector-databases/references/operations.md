# Vector index operations: tuning, memory, scaling

## Index types
| Index | Strengths | Costs | Key parameters |
|---|---|---|---|
| **HNSW** | high recall at low latency; incremental inserts | RAM-heavy; slow builds; deletes leave tombstones | `m` (graph degree, 16 is typical), `ef_construction` (64–200), query-time `ef_search` / `ef` |
| **IVF / IVFFlat** | smaller and faster to build | needs representative data before building; recall depends on probes | `lists` (about rows/1000 up to 1M rows, about √rows beyond); `probes` (about √lists) |
| **DiskANN / SSD-based** | billions of vectors on SSD | engine-specific tuning | engine docs |
| **Flat / exact** | perfect recall | O(N) per query | use for small sets (under ~10k–100k) or very selective filters |

## Measure recall before tuning. Impact: HIGH
1. Take about 100–1000 representative queries.
2. Compute the exact top-k with brute force (in pgvector: `SET enable_indexscan = off`, or exact search in the engine).
3. Compute the ANN top-k, and recall@k = overlap / k. Track p95 latency alongside it.
4. Raise `ef_search`/probes until recall meets the target (e.g. ≥ 0.95), then check that latency still fits.
5. Rerun after quantization changes, big data growth, or filter changes.

## Memory planning. Impact: HIGH
- Raw float32 vectors: `N × dims × 4 bytes` (10M × 1536 dims ≈ 61 GB). HNSW graph overhead comes on top, very roughly `N × m × 2 × 4–8 bytes`.
- Reduce it with:
  - **Half precision:** pgvector `halfvec` (2×, up to 4000 dims indexed), float16 in other engines.
  - **Scalar/int8 quantization** (about 4×), with small recall loss.
  - **Binary quantization** (about 32×). Needs oversampling plus re-scoring with full vectors, and suits models trained for it.
  - **Product quantization** (high compression), with more recall loss.
  - **Fewer dimensions:** Matryoshka-capable models can be truncated (e.g. 3072 → 1024). Re-measure recall.
- Keep the full-precision vectors on disk for re-scoring when quantizing.

## pgvector specifics. Impact: HIGH
- Build HNSW **after** bulk loading. Raise `maintenance_work_mem` so the graph fits in memory during the build, and use `max_parallel_maintenance_workers` for parallel builds. Use `CREATE INDEX CONCURRENTLY` on live tables.
- `vector` columns can be indexed up to 2000 dimensions, `halfvec` up to 4000, and `bit` up to 64,000 (binary quantization via expression indexes).
- Updates and deletes leave dead tuples in the table and graph, so vacuum regularly. Heavy churn degrades the graph; `REINDEX CONCURRENTLY` periodically.
- Per-query tuning: `SET LOCAL hnsw.ef_search = 100;` inside the transaction.

## Dedicated engines: what to watch. Impact: MEDIUM
- Shard and replica counts are fixed at creation in some engines and can change in others; check before you need to scale.
- Segment optimization and merging (e.g. Qdrant optimizers, Milvus compaction) runs in the background after heavy writes. Searches may be slower until it settles.
- On-disk vs in-memory storage options per collection (memmap, on-disk payloads) trade latency for cost.
- Serverless offerings (e.g. Pinecone serverless) price by reads, writes and storage. Model the query volume, the `top_k` and the metadata size.

## Backups. Impact: HIGH
- pgvector: regular Postgres backups / PITR (see the postgresql skill).
- Dedicated engines: native snapshots (Qdrant snapshots, Milvus backup, Weaviate backups) to object storage. Managed services offer backups or collections.
- Even with backups, keep the **re-embedding pipeline** runnable from the source of truth. It's the ultimate recovery path and is also how model upgrades happen.

## Monitoring
Track p50/p95/p99 search latency, QPS, recall on a canary query set (run on a schedule), index build and optimization status, memory, disk, and the empty-result rate (a sign of filter or ANN interaction problems).
