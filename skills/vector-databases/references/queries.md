# Vector queries: similarity, filtering, hybrid, re-ranking

### Match the metric, operator and index (pgvector). Impact: CRITICAL
| Metric | Query operator | Index opclass (HNSW/IVFFlat) |
|---|---|---|
| cosine distance | `<=>` | `vector_cosine_ops` |
| inner product (returns the *negative*) | `<#>` | `vector_ip_ops` |
| L2 / Euclidean | `<->` | `vector_l2_ops` |
| L1 | `<+>` | `vector_l1_ops` (HNSW only) |

```sql
SELECT id, content, embedding <=> $1 AS distance
FROM chunks
WHERE tenant_id = $2
ORDER BY embedding <=> $1      -- must be ORDER BY <operator> ... LIMIT for the index to be used
LIMIT 10;
```
Check `EXPLAIN` for an `Index Scan using ..._hnsw`. A mismatched operator silently falls back to a sequential scan.

### Filter inside the search. Impact: CRITICAL
- **pgvector:** with an HNSW index, the `WHERE` filter is applied to the candidates the index returns (`hnsw.ef_search`, default 40). A selective filter can therefore return fewer than k rows. Fixes:
  - `SET hnsw.iterative_scan = relaxed_order` (or `strict_order`), from pgvector 0.8.0, keeps scanning until enough rows pass the filter.
  - Raise `hnsw.ef_search` for that query (`SET LOCAL`).
  - Use partial indexes per hot filter value, or partitioning by tenant.
  - For very selective filters (a small tenant), a B-tree filter plus exact distance on a few thousand rows beats ANN.
- **Dedicated engines:** create payload or metadata indexes on the filter fields so the engine uses filter-aware search (e.g. Qdrant payload indexes, Milvus scalar indexes, Pinecone metadata filtering, Weaviate filters).
- **Never** fetch the top-k globally and then drop the rows the user can't see. That leaks existence and returns too few results.

### Hybrid search. Impact: HIGH
Pure semantic search misses exact identifiers, product codes, names and rare terms. Combine the two:
1. Run a lexical search (BM25: Postgres full-text, Elasticsearch/OpenSearch, sparse vectors) and a vector search, each returning the top ~50.
2. Fuse them with **Reciprocal Rank Fusion**, `score = Σ 1 / (60 + rank)`, or the engine's native hybrid query (ES retrievers/RRF, OpenSearch hybrid query, Qdrant/Milvus/Weaviate/Pinecone hybrid).
3. Optionally **re-rank** the top 20–50 with a cross-encoder or re-ranking model, which is much more precise.

### Query hygiene. Impact: MEDIUM
- Embed the query with the **same model and the same instruction prefix** as the documents. Some models require asymmetric prefixes (`query:` / `passage:`) or task types.
- Return the IDs and fields you need, not the stored vectors: they're large.
- Use a similarity threshold (or the re-ranker score) to drop irrelevant results, instead of always returning k.
- Deduplicate near-identical chunks from the same document. Optionally group by `doc_id` (Qdrant groups, or a window function in SQL).
- Cache query embeddings for repeated queries.

### Treat retrieved text as untrusted. Impact: HIGH
Content retrieved for RAG can carry prompt-injection payloads. Delimit it as data in prompts, never execute instructions found in it, and keep ACL filtering server-side.

### Client usage. Impact: MEDIUM
- Batch upserts (hundreds to thousands of points per request), and use async or parallel uploads for backfills.
- Use deterministic IDs (e.g. a hash of `doc_id` + `chunk_index`) so re-runs upsert instead of duplicating.
- Set timeouts and retries. Writes to most engines become searchable after a short delay (eventual consistency or indexing lag).
