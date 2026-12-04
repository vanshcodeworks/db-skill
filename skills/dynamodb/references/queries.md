# DynamoDB reads, writes and SDK usage

### Query, don't Scan. Impact: CRITICAL
```js
// Good: one partition, sorted, paginated
const res = await ddb.send(new QueryCommand({
  TableName: "app",
  KeyConditionExpression: "PK = :pk AND begins_with(SK, :sk)",
  ExpressionAttributeValues: { ":pk": `CUST#${id}`, ":sk": "ORDER#" },
  ScanIndexForward: false, Limit: 20, ExclusiveStartKey: cursor,
}));
```
- `Scan` reads every item, consuming capacity for all of them. It's acceptable only for batch jobs, run with rate limiting (and `Segment`/`TotalSegments` for parallel scans).
- `FilterExpression` is applied after the read. You pay for items that get filtered out, and pages may come back nearly empty. If you filter heavily on an attribute, it belongs in a key or a GSI.

### Paginate correctly. Impact: HIGH
- Loop while `LastEvaluatedKey` is present. One response is at most 1 MB, *before* filtering.
- `Limit` caps the number of items *evaluated*, not returned after filtering.
- For APIs, encode `LastEvaluatedKey` as an opaque (base64, ideally signed or encrypted) cursor.

### Conditional writes for correctness. Impact: HIGH
```js
// Create only if absent
ConditionExpression: "attribute_not_exists(PK)"
// Optimistic locking
UpdateExpression: "SET #s = :s, version = version + :one",
ConditionExpression: "version = :expected"
```
- Handle `ConditionalCheckFailedException` as a normal outcome, not a crash.
- Use `UpdateItem` with `SET`/`ADD` expressions for atomic counters and partial updates. `PutItem` replaces the whole item.
- `ReturnValuesOnConditionCheckFailure: ALL_OLD` shows why the condition failed without a second read.

### Transactions. Impact: MEDIUM
- `TransactWriteItems` / `TransactGetItems` take up to 100 items across tables, and cost **2×** capacity.
- Use them for invariants that span items: uniqueness markers, transfers, counters plus records. Don't use them for bulk work.
- Pass a `ClientRequestToken` for idempotent retries (valid for 10 minutes).
- Conflicts surface as `TransactionCanceledException`; check the cancellation reasons.

### Batch operations. Impact: MEDIUM
- `BatchGetItem` takes up to 100 keys. `BatchWriteItem` takes up to 25 puts or deletes, with no conditions and no updates.
- Always retry `UnprocessedKeys`/`UnprocessedItems` with exponential backoff and jitter. They are partial successes, not errors.

### Consistency. Impact: MEDIUM
- Reads are eventually consistent by default. `ConsistentRead: true` costs 2× and isn't available on GSIs.
- Global tables (multi-region) resolve conflicting writes with last-writer-wins, unless you configure the multi-region strong consistency mode where it's supported.

### SDK usage. Impact: MEDIUM
- Create the client once per process, outside the Lambda handler.
- Use the Document Client / `lib-dynamodb` (JS) or the boto3 resource layer for native types, and convert numbers deliberately: JS numbers lose precision beyond 2^53; use `wrapNumbers` or strings for big IDs.
- Use `ExpressionAttributeNames` (`#name`) for reserved words, and always use expression attribute values rather than string-building expressions.
- Use the SDK's adaptive retry mode for throttling. Fix the hot key rather than just retrying harder.
