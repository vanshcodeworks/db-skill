# MongoDB modeling rules

## Embed or reference
| Relationship / access | Choose | Example |
|---|---|---|
| One-to-few, read together, bounded | **Embed** | user → addresses (≤ 10) |
| One-to-many, bounded and small, rarely updated alone | Embed, or embed a subset | product → top 10 reviews |
| One-to-many, unbounded or large | **Reference** (child stores the parent `_id`) | post → comments; device → readings |
| Many-to-many | Reference with arrays of IDs on the smaller side, or a link collection | students ↔ courses |
| Data updated independently and frequently by different writers | Reference | inventory counts vs product description |
| Data needed in a list view from another entity | **Extended reference** (copy a few stable fields) | order embeds `{customerId, name}` |

**Rule of thumb:** if you'd ever need to query the child items on their own, paginate them or let them grow, put them in their own collection.

## Rules

### Bound every array. Impact: CRITICAL
**Why:** unbounded arrays push documents toward the 16 MB limit. Every update rewrites the document, and multikey indexes on huge arrays get very large.
```js
// Bad: grows forever
{ _id: postId, comments: [ /* thousands */ ] }
// Good: subset pattern. Keep the latest N inline, all of them in their own collection
db.posts.updateOne({ _id: postId },
  { $push: { recentComments: { $each: [c], $slice: -20 } }, $inc: { commentCount: 1 } })
db.comments.insertOne({ postId, ...c })
```

### Use the bucket pattern or time-series collections for high-volume measurements. Impact: HIGH
- For metrics, IoT or events, use native **time-series collections** (`timeseries: { timeField, metaField, granularity }`, 5.0+). They store data columnar-compressed.
- Otherwise, bucket manually: one document per `(sensorId, hour)` holding a bounded array plus summary fields (`count`, `min`, `max`).

### One collection per entity type, not per tenant or per day. Impact: HIGH
**Why:** every collection and index is a set of files in WiredTiger. Tens of thousands of collections slow down startup, replication and backups. Put a `tenantId` field in the document and lead your indexes with it. Use a database per tenant only for a small number of large or isolated tenants.

### Choose `_id` deliberately. Impact: MEDIUM
`ObjectId` is fine by default: it's roughly time-ordered and generated client-side. Use a natural key as `_id` when it's truly immutable and unique (this saves an index). Never use a mutable value, because `_id` can't change.

### Use the attribute pattern for many sparse, queryable fields. Impact: MEDIUM
```js
// Instead of 50 optional fields that each need an index:
{ attrs: [ { k: "color", v: "red" }, { k: "size", v: "M" } ] }
db.products.createIndex({ "attrs.k": 1, "attrs.v": 1 })
```

### Polymorphic documents in one collection when they're queried together. Impact: MEDIUM
Different shapes (e.g. `type: "book" | "movie"`) can share a collection when they're listed and searched together. Use a discriminator field, and partial indexes per type when needed.

### Precompute what's expensive to compute on every read. Impact: MEDIUM
Computed pattern: maintain `commentCount`, `rating.avg`, `rating.count` with `$inc` at write time instead of aggregating on every read. Accept that these values may be slightly stale or need occasional repair.

### Version your document schema. Impact: MEDIUM
Include `schemaVersion: 2`. Code reads every live version and writes only the latest. See migrations.md.

### Validate with `$jsonSchema`. Impact: MEDIUM
**Why:** "schemaless" means the schema lives in code, and multiple services or code versions drift. Validation catches bad writes at the database.
```js
db.runCommand({ collMod: "users", validator: { $jsonSchema: {
  bsonType: "object", required: ["email", "createdAt"],
  properties: { email: { bsonType: "string" }, createdAt: { bsonType: "date" } } } },
  validationLevel: "moderate", validationAction: "warn" })   // switch to "error" once clean
```

### Store dates as BSON `Date` and money as `Decimal128`. Impact: HIGH
Never store dates as strings (they sort and compare wrongly, and can't use date operators) or money as doubles (rounding drift). Use the same type for a field across all documents. `"42"` and `42` don't match each other in queries.

### Trees and hierarchies. Impact: LOW
- Parent reference (`parentId`) suits simple trees; traverse with `$graphLookup`.
- Materialized paths (`path: ",root,a,b,"` plus an index, prefix regex `^,root,a,`) suit subtree queries.
- An ancestors array (`ancestors: [rootId, aId]`) gives fast breadcrumbs.
