# DynamoDB operations, capacity and cost

## Capacity modes. Impact: HIGH
| Mode | Use when | Notes |
|---|---|---|
| On-demand | new, spiky or unpredictable traffic; low-ops teams | pay per request; scales instantly up to previous peaks, and beyond that more gradually; optional max-throughput caps limit cost |
| Provisioned + auto scaling | steady, predictable traffic | cheaper at sustained load; auto scaling reacts in minutes, so sudden spikes throttle; reserved capacity cuts cost further |

You can switch modes, with limits on how often. Check the current quotas.

## Throttling triage
1. CloudWatch: `ThrottledRequests`, `ReadThrottleEvents`/`WriteThrottleEvents` **per table and per GSI**, `ConsumedRead/WriteCapacityUnits`.
2. **CloudWatch Contributor Insights for DynamoDB** shows the most-accessed and most-throttled keys. This is how you find hot partitions.
3. Common causes:
   - a hot partition key, including keys on GSIs
   - a GSI under-provisioned compared with the base table, which back-pressures base writes
   - a large Scan or backfill job competing with production traffic
   - a burst beyond what on-demand has previously handled
4. Fixes: shard the key, rate-limit batch jobs, give GSIs enough capacity, and add caching (DAX or app-level) for read-hot items.

## Cost levers
- Smaller items (cost is rounded up per 1 KB write and 4 KB read), fewer and leaner GSIs (each one costs writes and storage), `KEYS_ONLY` projections.
- Eventually consistent reads cost half as much as strongly consistent ones.
- TTL deletes are free, while explicit deletes consume write capacity.
- Standard-IA table class for large, rarely accessed tables.
- Avoid Scans. Export to S3 for analytics instead.

## TTL. Impact: MEDIUM
- The TTL attribute must be a Number holding epoch **seconds**. Milliseconds put the expiry far in the future, so nothing ever expires.
- Deletion is asynchronous, typically within a few days after expiry. **Filter out expired items in reads** (`#ttl > :now`).
- TTL deletes appear in Streams with a service principal identity, so consumers can tell them apart from user deletes.

## Streams and change data. Impact: MEDIUM
- DynamoDB Streams keep 24 hours of item-level changes, ordered per item. Consume them with Lambda or the KCL. Kinesis Data Streams integration gives longer retention and fan-out.
- Consumers must be idempotent, because there are at-least-once retries.
- Use streams to maintain aggregates, search indexes (OpenSearch) and caches, and for cross-region or audit pipelines.

## Backups and protection. Impact: CRITICAL
- **Deletion protection** (`DeletionProtectionEnabled`) on every table that matters.
- **PITR** (continuous backups, with a configurable recovery period of up to 35 days) on every production table. A restore always creates a **new table**, so plan how you'll cut over (rename in config, re-point IAM and streams).
- On-demand backups (or AWS Backup) before risky bulk operations. Export to S3 (requires PITR) for analytics or archives.

## Security
- Use IAM policies scoped to table **and index** ARNs, with condition keys (`dynamodb:LeadingKeys`) for per-tenant row-level access when using federated identities.
- Use a VPC endpoint for private access. Encryption at rest is always on; use a customer-managed KMS key if compliance requires one.

## Monitoring baseline
Alarms on: throttles (tables and GSIs), `SystemErrors`, consumed vs provisioned capacity, `ReplicationLatency` (global tables), and age of the oldest stream record (Lambda `IteratorAge`).
