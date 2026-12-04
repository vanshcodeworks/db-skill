# Elasticsearch / OpenSearch mapping and document design

### Define mappings explicitly. Impact: CRITICAL
```json
PUT products-v1
{
  "settings": { "number_of_shards": 1, "number_of_replicas": 1 },
  "mappings": {
    "dynamic": "strict",
    "properties": {
      "id":         { "type": "keyword" },
      "title":      { "type": "text", "analyzer": "english",
                      "fields": { "keyword": { "type": "keyword", "ignore_above": 256 } } },
      "brand":      { "type": "keyword" },
      "price":      { "type": "scaled_float", "scaling_factor": 100 },
      "tags":       { "type": "keyword" },
      "created_at": { "type": "date" },
      "attrs":      { "type": "flattened" }
    }
  }
}
```
- Dynamic mapping guesses wrong: dates arrive as strings, numbers as `long` when they're IDs, and every string gets mapped twice as `text` + `keyword`.
- **Mapping explosion:** documents with arbitrary user keys (`{"metadata": {"<any key>": ...}}`) create a new field per key. That hits `index.mapping.total_fields.limit` (default 1000) and bloats cluster state. Use `flattened`, `dynamic: false` on that object (stored but not indexed), or the key/value nested pattern.

### Choose types by how fields are queried. Impact: HIGH
| Field use | Type |
|---|---|
| Full-text search | `text` (pick an analyzer: language, standard, custom) |
| Exact match, filters, aggregations, sort (IDs, enums, tags, emails) | `keyword` (use a `lowercase` normalizer for case-insensitive matching) |
| Both | `text` + a `keyword` multi-field |
| Numbers used in ranges or math | `integer`/`long`/`scaled_float`/`double` |
| Numeric IDs only matched exactly | `keyword` (term queries on keyword are faster than on numeric types) |
| Autocomplete | `search_as_you_type`, or an `edge_ngram` analyzer at index time |
| Substring or wildcard on codes and logs | `wildcard` field type |
| Arbitrary key/value metadata | `flattened` |
| Vectors | `dense_vector` (ES) / `knn_vector` (OpenSearch); see the vector-databases skill |

### Denormalize at index time; avoid joins. Impact: HIGH
- Build one document per search result from the primary database: copy the brand name, category path, etc. into the product document.
- `nested` makes every array element a hidden document. It's needed for correct matching on arrays of objects (e.g. variants with color + size), but it's costly and you have to query it with `nested` queries.
- `join` (parent/child) is slow at query time. Use it only when children update very frequently and independently.

### Disable what you don't need. Impact: MEDIUM
- `"index": false` for fields that are only displayed.
- `"doc_values": false` for fields never sorted or aggregated.
- `"enabled": false` for opaque objects.
- Store large display-only blobs in the primary database, not in `_source`.

### Analyzers are part of the contract. Impact: MEDIUM
- Test analyzers with `_analyze` before indexing.
- Changing the analyzer on an existing field requires a reindex.
- Synonyms: use updateable search-time synonym sets (`synonym_graph` with reloadable sets), so they can change without reindexing.

### Syncing from the system of record. Impact: CRITICAL
- Index from an **outbox or CDC stream**, never with best-effort dual writes in request handlers.
- Use the source ID as `_id`, and `version_type: external` with the source's version or `updated_at`. Then out-of-order or replayed events can't overwrite newer data.
- Deletes: propagate tombstone events, or use soft-delete flags plus periodic cleanup.
- Keep a **full rebuild job** (source → new index → alias swap) that you've tested and timed.
