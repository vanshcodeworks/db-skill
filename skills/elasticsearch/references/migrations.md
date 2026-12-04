# Elasticsearch / OpenSearch: mapping changes and reindexing

## What can change in place
| Change | In place? |
|---|---|
| Add a new field to the mapping | yes (`PUT idx/_mapping`) |
| Add a multi-field to an existing field | yes, but existing documents aren't indexed into it until reindexed or updated (`_update_by_query` with no script works) |
| Change a field's type, analyzer, or `index`/`doc_values` settings | **no**: reindex |
| Rename a field | **no**: add a new field + reindex, or an `alias` field type for reads |
| Change the number of primary shards | `_split`/`_shrink` with constraints, otherwise reindex |
| Update search-time synonyms (reloadable) | yes, with a reload |

## Zero-downtime reindex behind an alias. Impact: CRITICAL
1. The application already reads and writes through aliases, e.g. `products` (read) and `products-write` (write), both pointing at `products-v1`.
2. Create `products-v2` with the new mapping. For speed: `refresh_interval: -1`, `number_of_replicas: 0`.
3. Copy the data:
   - **From the source of truth** (preferred): run the full rebuild job into `products-v2`, or
   - **`_reindex`** from v1: `POST _reindex?wait_for_completion=false&slices=auto&requests_per_second=...` with `{ "source": { "index": "products-v1" }, "dest": { "index": "products-v2", "version_type": "external" } }`, monitored and cancellable through the `_tasks` API.
4. **Catch up on changes** made during the copy: replay the outbox or CDC from the copy's start position into v2, or point the writer at both indexes during the migration.
5. Restore the replica count and refresh interval, and wait for green. Verify: `_count` parity, a sample of documents, and a relevance smoke test (`_rank_eval`).
6. **Atomically swap the aliases** in one `_aliases` request (remove v1 + add v2 for both read and write).
7. Keep v1 for a rollback window (swap the aliases back if needed), then delete it with explicit sign-off.

## Version upgrades and migrating between ES and OpenSearch. Impact: HIGH
- An index created in major version N is readable by N+1 only. Before upgrading two majors, reindex old indices or restore them into the new cluster through reindex-from-remote.
- Migrating between Elasticsearch and OpenSearch: snapshot/restore works only from compatible versions (ES ≤ 7.10 to OpenSearch). Beyond that, reindex from remote or rebuild from the source of truth. Re-test queries, because newer features have diverged.

## By-query operations. Impact: HIGH
- `_update_by_query` / `_delete_by_query`:
  1. Run `_count` with the same query first.
  2. Execute asynchronously (`wait_for_completion=false`) with `requests_per_second` throttling and `conflicts=proceed` if appropriate.
  3. Monitor through `_tasks`, and cancel there if needed.
- They aren't atomic: a failure midway leaves partial results.

## Pre-flight checklist
- [ ] Every client uses aliases. The new index mapping is tested with `_analyze` and sample queries.
- [ ] Catch-up for writes during the copy is planned (outbox/CDC replay or dual write).
- [ ] Parity checks are defined (counts, samples, relevance judgments).
- [ ] A snapshot is taken before destructive steps. The old index is kept until the rollback window passes.
- [ ] Deleting indices (especially with wildcards) has explicit human sign-off.
