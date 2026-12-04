# MongoDB safe schema evolution

There's no `ALTER TABLE`. The "schema" is whatever the code writes, so migrations are about getting code versions and document versions to coexist.

## Change a document's shape: expand → migrate → contract. Impact: CRITICAL
1. **Expand.** Deploy code that reads **both** shapes (v1 and v2) and writes v2, stamping `schemaVersion: 2`.
2. **Migrate.** Choose one approach:
   - **Lazy:** convert a document when it's next read or written. Fine for rarely-read data, but old shapes live on indefinitely.
   - **Batch:** a background job converts old documents in `_id` order with `bulkWrite`. Example: `{ schemaVersion: { $lt: 2 } }`, batch 1000, pause, repeat. The job must be resumable (store the last `_id`) and idempotent.
3. **Verify.** `countDocuments({ schemaVersion: { $lt: 2 } })` returns 0.
4. **Contract.** Remove the v1 read path in a later release, then tighten validation.

### Renaming a field
`$rename` in batches, plus code that reads `newName ?? oldName` during the transition. Never rename in one step while old code is still running.

### Changing a field's type
Write the new field next to the old one (e.g. `priceDecimal` next to `price`), backfill it, switch readers, then drop the old field. Mixed types in one field break equality queries and sorting.

## Indexes on live collections. Impact: HIGH
- Since 4.2, index builds hold an exclusive lock only briefly at the start and end. Building still consumes CPU, I/O and cache on a large collection, so schedule big builds off-peak and monitor them with `db.currentOp({ "command.createIndexes": { $exists: true } })`.
- On replica sets (4.4+), builds run on all data-bearing members together, and the commit needs a quorum of voting members to finish.
- For very large collections, consider a **rolling index build**: take one member out of the set at a time, build the index, and rejoin. This avoids the cluster-wide impact.
- **Unique indexes** fail if duplicates exist. Find duplicates with `$group` + `$match: { count: { $gt: 1 } }` and clean them up first.
- **Dropping indexes:** check `$indexStats` on every member, then `hideIndex` and watch for regressions for days before you `dropIndex`.
- Create indexes in versioned migrations, not via ODM `autoIndex` on app startup.

## Adding or tightening validation. Impact: MEDIUM
1. `collMod` with `validationAction: "warn"`, and check the logs for violations.
2. Fix the violating documents in batches.
3. Switch to `validationAction: "error"`. Use `validationLevel: "moderate"` to skip validating existing invalid documents on update, if some must remain.

## Bulk deletes and data fixes. Impact: HIGH
- Count first with the identical filter (`countDocuments(filter)`) and sample a few with `find(filter).limit(5)`. Back up the affected documents with `mongodump --query`.
- Delete in `_id`-ranged batches, not with one `deleteMany` over millions of documents (oplog burst, replication lag, cache churn).
- For recurring expiry, use a TTL index instead of a cron delete job.
- For large retention drops, dropping a whole collection (or a time-bucketed collection) is far cheaper than deleting documents.

## Shard key changes. Impact: HIGH
- `refineCollectionShardKey` (4.4+) can only add suffix fields to the existing key. It's cheap.
- `reshardCollection` (5.0+) rewrites the whole collection. Needs: free disk space of about 1.2× the collection size, a low write load, and monitoring. Plan it as a maintenance project.

## Pre-flight checklist
- [ ] Code deployed before and after the migration handles both document shapes.
- [ ] The migration job is idempotent and resumable, batched by `_id`, and throttled on replication lag.
- [ ] Backup or snapshot confirmed. Rollback means redeploying the old code, which still reads v1 documents, so v1 data must not be destroyed until the contract phase.
- [ ] Index builds are scheduled, with duplicate checks done before any unique index.
- [ ] Destructive steps (drop collection, unset fields, `deleteMany`) have explicit human sign-off.
