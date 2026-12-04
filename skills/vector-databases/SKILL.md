---
name: vector-databases
description: Vector storage and similarity search design for RAG, semantic search and recommendations. Covers embeddings and metadata schema, chunking, distance metrics, ANN indexes (HNSW, IVF, DiskANN), filtered and hybrid search, recall tuning, quantization, multi-tenancy, scaling and re-embedding migrations, across pgvector and dedicated engines (Qdrant, Pinecone, Weaviate, Milvus, Chroma) plus vector features in Elasticsearch/OpenSearch, MongoDB Atlas and Redis. Use when storing or querying embeddings, building a RAG retrieval layer, choosing pgvector vs a vector database, tuning HNSW or recall, or changing embedding models. Not for general Postgres tuning (use postgresql) or choosing a primary database (use choosing-a-database).
license: MIT
metadata:
  version: "0.1.0"
  targets: "pgvector 0.8+, Qdrant 1.x, Pinecone serverless, Weaviate 1.x, Milvus 2.x"
---

# Vector databases

## Mental model
- **An embedding is a fixed-length vector produced by one specific model.** Vectors from different models (or model versions) aren't comparable. **Changing the model means re-embedding everything.**
- **Similarity is a distance metric** (cosine, dot product, L2). It must match how the model was trained. For normalized vectors, cosine and dot product rank identically, and dot product is cheaper to compute.
- **ANN indexes trade recall for speed.**
  - HNSW is a graph: fast and high-recall, but memory-hungry.
  - IVF is clustering: cheaper, but needs training and probe tuning.
  - DiskANN and other SSD-based indexes suit huge datasets.
  - None of them guarantees the true top-k.
- **Filtering interacts with ANN.** Filtering *after* the ANN search can return too few, or zero, results. Engines with filter-aware search (payload indexes, pre-filtering, iterative scans) avoid that.
- **Vectors are derived data.** The source text and metadata live in a system of record, and the vector store must be rebuildable from it.

## Critical rules (ordered by impact)
1. **CRITICAL.** Store the embedding model name, version and dimension with the data. Never mix models in one index. A model change means a new index or column, a backfill, then a swap. See [migrations](references/migrations.md).
2. **CRITICAL.** Apply tenant and permission filters **inside** the vector query (payload, metadata or WHERE filter), never by post-filtering in the app. Post-filtering leaks data and loses results. See [queries](references/queries.md).
3. **CRITICAL.** The metric must match the model, and in pgvector the index operator class must match the query operator (`vector_cosine_ops` ↔ `<=>`). Otherwise the index is silently not used. See [queries](references/queries.md).
4. **HIGH.** Measure recall@k against exact (brute-force) search on a sample, then tune `ef_search`, probes or quantization. Don't assume. See [operations](references/operations.md).
5. **HIGH.** Use hybrid search (BM25/keyword plus vector, fused with RRF) for queries with names, codes, IDs or rare terms. Pure vector search misses them. See [queries](references/queries.md).
6. **HIGH.** Chunk deliberately: size within the model's limits, small overlap, structure-aware boundaries, and source IDs plus chunk position stored as metadata. See [modeling](references/modeling.md).
7. **HIGH.** Use pgvector while you're on Postgres and up to tens of millions of vectors. Move to a dedicated engine for larger scale, heavy filtered ANN or many tenants. See [modeling](references/modeling.md).
8. **MEDIUM.** Plan memory. HNSW wants the vectors plus the graph in RAM. Quantization (scalar/int8, binary, PQ, `halfvec`) with re-scoring cuts memory 2–32×. See [operations](references/operations.md).
9. **MEDIUM.** Bulk load first, then build the index. Batch upserts, and handle deletes and updates (tombstones, optimization or vacuum). See [operations](references/operations.md).

## By task
- Schema, metadata, chunking, multi-tenancy, pgvector vs dedicated engines: [references/modeling.md](references/modeling.md)
- Similarity queries, filtering, hybrid search, re-ranking, client code: [references/queries.md](references/queries.md)
- Index parameters, recall tuning, quantization, memory, scaling, backups: [references/operations.md](references/operations.md)
- Changing embedding models or dimensions, re-indexing, moving between stores: [references/migrations.md](references/migrations.md). Also follow `database-safety` if it is installed.

## Review checklist
- [ ] Model and version are recorded per vector or collection. Query embeddings use the same model, and the same instruction prefix where models need one (e.g. `query:` vs `passage:`).
- [ ] The metric matches the model, and the index type and operator class match the query operator.
- [ ] Tenant and ACL filters run inside the vector search, with an index on the filter fields (payload index / B-tree).
- [ ] Recall is measured on a labeled or brute-force sample, and the result count is verified under selective filters.
- [ ] Hybrid or keyword fallback exists for exact-term queries. A re-ranker is used where precision matters.
- [ ] Chunks store `doc_id`, `chunk_index`, source and an updated timestamp, and deletes propagate from the source.
- [ ] Memory and quantization are planned for the target vector count.
- [ ] Retrieved text is treated as untrusted input when it's placed into prompts (prompt injection).

## Go deeper (optional, vendor-specific)
- Qdrant, Pinecone, Weaviate, Milvus, Elastic, MongoDB (Atlas Vector Search), Redis (`redis/agent-skills`) and Supabase (pgvector) publish official docs, MCP servers and in some cases agent skills for their own APIs.
