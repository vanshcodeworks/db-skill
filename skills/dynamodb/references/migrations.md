# DynamoDB schema evolution and data migrations

## What can change in place
| Change | How |
|---|---|
| Add attributes to items | just write them. Code must handle items that don't have them yet |
| Add a GSI | `UpdateTable`. It backfills online, consumes write capacity, and can take hours on large tables |
| Delete a GSI | `UpdateTable`. Make sure no code queries it (check CloudWatch metrics for reads) |
| Change the table's PK/SK, or add an LSI | **not possible.** Use a new table + migration |
| Change capacity mode or table class | `UpdateTable`, subject to frequency limits |

## Add an access pattern. Impact: HIGH
1. Can an existing key or GSI serve it with a new SK prefix or a sparse attribute? If so, write the new attributes for new items, and backfill old ones.
2. If not, add a GSI. Backfill the GSI key attributes onto existing items (see below). The GSI populates itself as items gain the attributes.
3. Deploy the reader only after the backfill completes and is verified.

## Backfilling attributes. Impact: HIGH
- Use a parallel `Scan` (`Segment`/`TotalSegments`), rate-limited to a fraction of capacity, and `UpdateItem` each item with a **condition** (e.g. `attribute_not_exists(GSI1PK)` or a version check) so it never clobbers concurrent application writes.
- The job must be idempotent and resumable: persist `LastEvaluatedKey` per segment.
- Alternatives at scale: AWS Glue, an EMR job, or Step Functions distributed map.

## Change the primary key, or move to a new table. Impact: CRITICAL
1. Create the new table (with deletion protection and PITR) and its GSIs.
2. **Dual write:** the application writes to both tables, or a Streams-driven Lambda replicates changes from old to new, transforming keys along the way.
3. **Backfill** history:
   - Export to S3 (from PITR) → transform → **import from S3** (which only creates a new table, so import first, then replay the stream changes since the export time), or
   - a rate-limited scan-and-write job.
4. **Reconcile:** compare counts and sample items. Re-run the transform for any differences.
5. Switch reads, then switch writes, then stop replication. Keep the old table (with deletion protection) until you're confident it's no longer needed.

## Item schema versioning. Impact: MEDIUM
- Add a `schemaVersion` attribute. Readers handle every live version; writers write only the latest.
- Convert lazily on write, or with a backfill job. Libraries like ElectroDB help with typed entity definitions.

## Bulk deletes. Impact: CRITICAL
- Prefer TTL: set the TTL attribute on the items to expire them for free.
- Explicit deletes: `BatchWriteItem` delete requests with rate limiting and retries on unprocessed items. Count first with `Select=COUNT`.
- Deleting the entire table: `DeleteTable` is irreversible (unless backups exist), and it's blocked by deletion protection. Needs explicit human sign-off naming the table and the account or region.

## Pre-flight checklist
- [ ] The new patterns are validated against the key design. GSI keys are checked for hotness.
- [ ] The backfill is conditional, idempotent, resumable and rate-limited, with throttle alarms watched.
- [ ] PITR is on, and an on-demand backup is taken before bulk changes.
- [ ] Readers handle both old and new item shapes during the transition.
- [ ] Destructive operations (DeleteTable, GSI deletion, mass deletes) have explicit human sign-off.
