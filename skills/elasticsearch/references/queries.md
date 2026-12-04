# Elasticsearch / OpenSearch queries, relevance and indexing

### Filter context vs query context. Impact: HIGH
```json
GET products/_search
{
  "query": {
    "bool": {
      "must":   [ { "multi_match": { "query": "running shoes", "fields": ["title^3", "description"] } } ],
      "filter": [ { "term": { "brand": "acme" } },
                  { "range": { "price": { "lte": 100 } } },
                  { "term": { "in_stock": true } } ]
    }
  },
  "size": 20
}
```
- `filter` clauses don't score and can be cached. Put every yes/no condition there: tenant, permissions, status, ranges.
- `term` matches against **keyword** fields. A `term` query on a `text` field silently fails to match, because the indexed tokens are analyzed.
- `match` queries against **text** fields.

### Relevance tuning. Impact: MEDIUM
- Boost fields (`title^3`) and use `multi_match` types (`best_fields`, `cross_fields`, `most_fields`) deliberately.
- Business signals: `function_score` or `rank_feature` fields (popularity, recency), applied gently.
- Build a small judgment set (queries + expected top results) and use the `_rank_eval` API before and after changes.
- Hybrid lexical + vector search: combine the two with reciprocal rank fusion (retrievers in ES 8.x+, hybrid query in OpenSearch). See the vector-databases skill.

### Pagination. Impact: HIGH
- `from + size` is fine for the first few pages. It's capped at `index.max_result_window` (10k). Don't raise that limit; deep pages are expensive on every shard.
- Deep pagination and exports: open a **point in time** (`POST idx/_pit?keep_alive=1m`), then use `search_after` with the sort values of the last hit, plus a tiebreaker (`_shard_doc`). Close the PIT when done.
- `scroll` still works for one-off exports, but PIT + `search_after` is the recommended replacement.

### Expensive queries to avoid on hot paths. Impact: HIGH
- Leading wildcards (`*shoe`), `regexp`, `fuzzy` with high edit distances, and `script` queries over large indexes.
- High-cardinality `terms` aggregations with a huge `size`. Use `composite` aggregations to page through buckets.
- `track_total_hits: true` on big result sets. The default counts accurately only up to 10,000; keep that unless you need an exact count.
- `"profile": true` shows where time goes, and the search slow log catches offenders in production.

### Bulk indexing. Impact: HIGH
```text
POST _bulk
{ "index": { "_index": "products", "_id": "123", "version": 17, "version_type": "external" } }
{ "id": "123", "title": "...", ... }
```
- Aim for about 5–15 MB per request. Run several concurrent bulk workers and back off on `429 Too Many Requests` (`es_rejected_execution_exception`).
- **Check `errors: true` and the per-item results.** A bulk request can return HTTP 200 while some documents failed.
- For a large initial load: set `refresh_interval: -1` and `number_of_replicas: 0` on the new index, load it, then restore both settings and wait for green.
- Use `refresh=wait_for` only when the caller must immediately read its own write. Never `refresh=true` per request at volume.

### Aggregations. Impact: MEDIUM
- Aggregate on `keyword`, numeric or date fields (they use doc values). Aggregating on `text` needs fielddata, which is disabled by default and memory-hungry. Use the `.keyword` subfield instead.
- `cardinality` is approximate (HyperLogLog++), and `terms` bucket counts on multi-shard indexes can be approximate too. Read `doc_count_error_upper_bound`.

### Client usage. Impact: MEDIUM
- Create one client per process (connection pooling, node sniffing as appropriate). Use the official client that matches your server major version: Elasticsearch and OpenSearch clients aren't interchangeable for newer versions.
- Set request timeouts and retry on 429/503 with backoff.
- Escape user input. Use `match`/`simple_query_string` for user text, never raw `query_string` (it has its own query syntax, which allows injection-style abuse and errors).
