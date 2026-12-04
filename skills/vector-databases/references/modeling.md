# Vector data modeling

## Where to store vectors
| Situation | Choice |
|---|---|
| Already on Postgres; up to tens of millions of vectors; need joins and transactions with app data | **pgvector** (or a managed Postgres with it) |
| Already on Elasticsearch/OpenSearch, MongoDB Atlas or Redis, and the vector count and QPS are moderate | that engine's vector features: one less system to run |
| Hundreds of millions or billions of vectors, heavy filtered ANN, high QPS, many tenants, or advanced features (multi-vector, sparse + dense, quantization controls) | a **dedicated engine** (Qdrant, Milvus, Weaviate, Pinecone) |
| Local prototyping, notebooks, single-process apps | Chroma, LanceDB, sqlite-vec, or pgvector in Docker |

## Schema: always store more than the vector
```sql
-- pgvector example
CREATE TABLE chunks (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tenant_id     bigint NOT NULL,
  doc_id        bigint NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  chunk_index   int    NOT NULL,
  content       text   NOT NULL,
  content_hash  bytea  NOT NULL,              -- skip re-embedding unchanged chunks
  embedding     vector(1536) NOT NULL,        -- dimension fixed by the model
  embed_model   text   NOT NULL,              -- e.g. 'text-embedding-3-small@2024-01'
  updated_at    timestamptz NOT NULL DEFAULT now(),
  UNIQUE (doc_id, chunk_index)
);
CREATE INDEX ON chunks USING hnsw (embedding vector_cosine_ops);
CREATE INDEX ON chunks (tenant_id);
```
Dedicated engines follow the same idea: vector + payload/metadata (`tenant_id`, `doc_id`, `chunk_index`, `source`, `acl`, `lang`, `created_at`, `embed_model`), with **payload indexes on every filter field**.

## Rules

### One embedding model per index or column. Impact: CRITICAL
Mixing models (or dimensions) yields meaningless distances. Keep the model ID in the schema and in configuration, and assert it at query time.

### Chunking. Impact: HIGH
- Size: start around 200–800 tokens with about 10–20% overlap, then tune with retrieval evals. Smaller chunks are more precise but carry less context.
- Split on structure (headings, paragraphs, code blocks, table rows) rather than fixed character counts.
- Prepend context to each chunk (document title or section path) to improve retrieval. Store the raw chunk separately for display.
- Keep chunk → document lineage so deletes and updates propagate, and so answers can cite their source.

### Multi-tenancy. Impact: CRITICAL
| Approach | Use when |
|---|---|
| Shared collection + `tenant_id` filter (indexed; Qdrant `is_tenant` payload index, Milvus partition key) | many small tenants |
| Namespace or partition per tenant (Pinecone namespaces, Weaviate native multi-tenancy, Postgres partitions) | medium-to-large tenants, isolation, easy per-tenant delete |
| Collection or database per tenant | few large tenants with strict isolation requirements |

Whatever the layout, the tenant filter must be applied server-side on every query, and tested.

### Normalize vectors when using cosine or dot product. Impact: MEDIUM
Many models already output unit vectors. If yours doesn't, normalize at write and query time, then use inner product for speed. Check the model card.

### Sparse and multi-vector representations. Impact: LOW
- Sparse vectors (SPLADE, BM25-like) give hybrid retrieval inside one engine (Qdrant, Milvus, Pinecone, pgvector `sparsevec`).
- Multi-vector (late interaction, ColBERT-style) improves precision at a storage cost.
- Add these only after baseline evals show a gap.
