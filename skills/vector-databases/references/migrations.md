# Vector migrations: model changes, re-indexing, moving stores

## Change the embedding model (or dimension). Impact: CRITICAL
Old and new vectors are incompatible, so this is always a full parallel rebuild:
1. **Create a new target:** a new collection or index (`chunks_v2`), or a new column (`embedding_v2 vector(1024)`) with its own index. Record the new `embed_model`.
2. **Dual write:** new or updated content is embedded with both models (or just the new one, plus a backlog marker for the old).
3. **Backfill:** re-embed every chunk from the **source text**, in batches, respecting the embedding API's rate limits. Make it resumable (track the last processed ID), and skip unchanged content via `content_hash`. Budget the API cost up front: tokens × price.
4. **Evaluate** on a retrieval test set (recall@k, MRR, or answer quality) **before** switching. Better benchmark scores don't guarantee better retrieval on your data.
5. **Switch reads** with an alias or config flag (Qdrant/Weaviate aliases, a view or column switch in SQL). Keep the query-side model in lockstep: queries must be embedded with the new model at the same moment.
6. **Contract:** stop dual writes, then drop the old collection or column after the rollback window, with explicit sign-off.

## Change index parameters or the index type. Impact: HIGH
- pgvector: build the new index with `CREATE INDEX CONCURRENTLY`, verify the query plans use it, then `DROP INDEX CONCURRENTLY` the old one.
- Dedicated engines: some parameters (HNSW `m`, quantization) can be updated in place, triggering a background rebuild. Others need a new collection plus re-upload. Check the engine's docs, and prefer the parallel-collection + alias approach for production.

## Move between stores (e.g. pgvector → Qdrant, or the reverse). Impact: HIGH
1. Map the schema: vector, payload fields, payload indexes, tenant layout, and IDs (keep stable IDs so references survive).
2. Export vectors directly if the model is unchanged. That's cheaper than re-embedding, as long as the precision and metric match.
3. Dual write during the transition. Compare top-k overlap between the old and new store on a query sample. Small differences are normal with ANN; large ones mean a metric, normalization or filter mismatch.
4. Switch reads, keep the old store for rollback, and decommission it with sign-off.

## Deletes and data subject requests. Impact: HIGH
- Propagate source deletes to the vectors (FK `ON DELETE CASCADE` in pgvector; delete-by-filter on `doc_id` in dedicated engines), and verify with a count.
- Some engines delete logically first and purge on optimization or compaction. For compliance-driven deletion, confirm when the data is physically removed, including from snapshots and backups, per your retention policy.

## Pre-flight checklist
- [ ] Model, dimension and metric are recorded for both the old and new targets. Query-side embedding switches atomically with the read switch.
- [ ] The backfill is resumable, rate-limited and cost-estimated, and skips unchanged content.
- [ ] Retrieval evals on the new target meet or beat the old one before the switch.
- [ ] Alias or config-based cutover, with the old target kept for rollback.
- [ ] Dropping collections, indexes or columns has explicit human sign-off.
