# MongoDB query, index and app-code rules

## Safety

### Prevent operator injection. Impact: CRITICAL
```js
// Bad: body = { "email": "a@b.c", "password": { "$ne": null } } logs in as anyone
db.users.findOne({ email: req.body.email, password: req.body.password })
// Good: force scalar types
const email = String(req.body.email)
db.users.findOne({ email })   // then compare password hashes in code
```
- Validate request input with a schema library (zod, joi, pydantic).
- Strip keys that start with `$` or contain `.`. Mongoose `sanitizeFilter` or `mongo-sanitize` can help.
- Never build `$where`, `$function` or `$accumulator` code from user input. Disable server-side JS (`security.javascriptEnabled: false`) if it isn't used.

## Index design

### Compound indexes follow ESR: Equality, Sort, Range. Impact: HIGH
```js
// Query: { tenantId: X, status: "open", createdAt: { $gte: d } } sort { priority: -1 }
db.tickets.createIndex({ tenantId: 1, status: 1, priority: -1, createdAt: 1 })
//                       ^ equality      ^ equality  ^ sort         ^ range
```
- Putting the range field before the sort field forces an in-memory `SORT`.
- An index `{a, b, c}` also serves queries on `{a}` and `{a, b}` (prefixes), so drop separate indexes that are redundant prefixes.

### Read `explain("executionStats")` before and after adding an index. Impact: HIGH
| Signal | Meaning |
|---|---|
| `COLLSCAN` | no usable index |
| `totalDocsExamined` ≫ `nReturned` | the index isn't selective; reorder fields or add the missing ones |
| a `SORT` stage (in memory) | the index doesn't cover the sort order |
| `FETCH` after `IXSCAN` where a covered query was expected | the projection includes fields not in the index (exclude `_id` if it isn't indexed) |
| several plans and the slow one wins | stale plan cache; check `$planCacheStats` and add a better index rather than hint |

### Use specialized indexes. Impact: MEDIUM
- **Partial**: `{ partialFilterExpression: { status: "active" } }` indexes only the hot subset. Queries must include the filter.
- **Unique + partial**: uniqueness among live documents only (soft-deleted ones excluded).
- **TTL**: `createIndex({ expireAt: 1 }, { expireAfterSeconds: 0 })` for automatic expiry. The TTL monitor runs about every 60 s, so it isn't exact.
- **Collation index** for case-insensitive equality. A case-insensitive `$regex` can't use an index efficiently. An anchored, case-sensitive prefix regex (`/^abc/`) can.
- **Multikey** indexes cover arrays, but a single compound index can't contain two array fields.
- **Wildcard indexes** (`$**`) suit unpredictable field queries, but they aren't a replacement for designed compound indexes.

### Every index costs RAM and write time. Impact: MEDIUM
Find unused indexes with `$indexStats` (check every member, since the stats are per-node). Hide an index (`hideIndex`) to test the impact before dropping it.

## Query patterns

### Use atomic updates, not read-modify-write. Impact: HIGH
```js
// Bad: lost updates under concurrency
const p = await Product.findById(id); p.stock -= 1; await p.save();
// Good: atomic and conditional
db.products.updateOne({ _id: id, stock: { $gte: 1 } }, { $inc: { stock: -1 } })
```
- Upserts race without a unique index on the filter fields. Two concurrent upserts can insert duplicates, so always back them with a unique index.
- Use `findOneAndUpdate` (with `returnDocument: "after"`) to claim work items atomically.

### Paginate by range, not `skip`. Impact: HIGH
```js
db.posts.find({ createdAt: { $lt: lastCreatedAt } })   // tie-break on _id for duplicates
  .sort({ createdAt: -1, _id: -1 }).limit(20)
```
`skip(n)` walks n index entries or documents on every call.

### Avoid N+1 queries. Impact: HIGH
- Replace per-item `findOne` calls in a loop with one `find({ _id: { $in: ids } })`.
- Mongoose `populate()` runs one extra query per path, which is fine. Calling it per document in a loop is not.
- Use `$lookup` only on an indexed `foreignField`. If you need the joined data on every read, denormalize it.

### Order aggregation pipeline stages deliberately. Impact: HIGH
- Put `$match` (on indexed fields) and `$sort` + `$limit` as early as possible, so they use indexes and shrink the data. `$project` or `$unset` fields you don't need early.
- `$group`, `$sort` without an index, and `$lookup` are memory-heavy. Each stage has a 100 MB memory limit before it spills to disk; `allowDiskUse` defaults to true from 6.0.
- `$facet` and `$lookup` subpipelines don't use the outer pipeline's indexes. Test them with explain.
- For heavy analytics on production data, run on an analytics node or secondary, or export to a warehouse.

### Counting. Impact: MEDIUM
- `estimatedDocumentCount()` uses metadata, so it's instant for a whole collection.
- `countDocuments(filter)` actually runs the query, so it needs an index on the filter.
- Avoid exact counts on large filtered sets in hot paths.

### Bulk writes. Impact: MEDIUM
- Use `bulkWrite([...], { ordered: false })` for independent operations. It's faster, and one failure doesn't stop the rest.
- Batch in chunks of about 1k operations.
- Retryable writes are on by default in modern drivers. Make application-level retries idempotent anyway.

### ODM pitfalls (Mongoose and similar). Impact: MEDIUM
- `.lean()` for read-only queries. Hydrating full documents is several times slower.
- `autoIndex: false` in production. Index builds triggered on app startup are an outage risk; create indexes through migrations.
- Schema defaults and validators run only through the ODM. Raw driver writes and other services bypass them, which is another reason for `$jsonSchema`.
