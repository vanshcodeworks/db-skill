# DynamoDB data modeling

## The process
1. **Entities and relationships:** sketch an ER diagram.
2. **Access patterns table:** for every read and write, list the pattern, its inputs, its frequency, and whether results must be sorted or strongly consistent.
3. **Design keys** so each pattern is a GetItem or Query. Use GSIs only for patterns the primary key can't serve.
4. **Validate** every pattern against the design. Estimate item sizes and request rates per key to find hot spots.

## Example: single table, with item collections fetched together
| Pattern | Key condition |
|---|---|
| Get customer | `PK = CUST#123, SK = PROFILE` |
| Customer's orders, newest first | `PK = CUST#123, SK begins_with ORDER#`, `ScanIndexForward=false` |
| Order with its items | `PK = ORDER#987` (items: `SK = ITEM#...`, header: `SK = META`) |
| Orders by status for a day (ops) | GSI1: `GSI1PK = STATUS#SHIPPED#2026-12-04`, `GSI1SK = <ts>` (shard the key if volume is high) |

```text
PK            SK                     attrs
CUST#123      PROFILE                name, email
CUST#123      ORDER#2026-12-04#987   total, status          (SK = ORDER#<date>#<id>; sortable)
ORDER#987     META                   customerId, status, GSI1PK, GSI1SK
ORDER#987     ITEM#1                 sku, qty, price
```

## Rules

### Make partition keys high-cardinality and evenly accessed. Impact: CRITICAL
- Good: `userId`, `orderId`, `deviceId`.
- Bad: `status`, `date`, `country`, `"GLOBAL"`.
- **Write sharding** for unavoidable hot keys: `PK = LEADERBOARD#2026-12#<n>` where `n = hash(item) % 10`. Query all N shards and merge.
- GSIs have their own partitions. A GSI keyed on status is just as hot, and a throttled GSI **throttles writes to the base table**.

### Single-table vs multi-table. Impact: HIGH
- **Single table pays off** when several entity types are retrieved together in one Query (an item collection), and when the access patterns are stable.
- **Multiple tables are fine** when entities are accessed independently, the team finds them easier to reason about, or you need different capacity, backup or stream settings per entity. Don't adopt single-table design just because others do.
- Either way: generic key names (`PK`, `SK`, `GSI1PK`, ...) plus an entity `type` attribute keep a single-table design evolvable. Libraries like ElectroDB and DynamoDB Toolbox manage key composition for you.

### Sort keys encode hierarchy and order. Impact: HIGH
- Compose sort keys like `COUNTRY#STATE#CITY` or `ORDER#<ISO date>#<id>` to support `begins_with` and `BETWEEN` queries.
- Zero-pad numbers inside string sort keys (`#000042`) so they sort correctly.

### GSIs: sparse, minimal projection, eventually consistent. Impact: HIGH
- **Sparse index:** only items that have the GSI key attributes are indexed. Use this for "open tickets" or "flagged users".
- **Projection:** `KEYS_ONLY` / `INCLUDE` keep storage and write costs down. `ALL` doubles storage for that index.
- GSI reads can't be strongly consistent. Design read-after-write flows around that.
- **LSIs** must be created with the table, share the partition key, cap each item collection at 10 GB, and allow strongly consistent reads. Rarely the right choice; prefer GSIs.

### Item size and shape. Impact: HIGH
- 400 KB is the hard limit, but cost scales per 1 KB written and per 4 KB read, so keep hot items small.
- Store blobs in S3 with a pointer. Split rarely-read attributes into a separate item (vertical partitioning).
- Don't use ever-growing lists or maps inside one item (comment threads, event logs). Use separate items in the same collection instead.

### Uniqueness on non-key attributes. Impact: MEDIUM
To enforce a unique email: in one transaction, write the user item plus a marker item `PK = EMAIL#a@b.c` with `attribute_not_exists(PK)`.

### Time-ordered and expiring data. Impact: MEDIUM
- Time series: PK = `deviceId#YYYY-MM-DD` (bucketed), SK = timestamp. Use TTL for retention. For heavy analytics, export to S3 and Athena, or stream to an analytics store.
