# MySQL modeling rules (InnoDB)

### Use explicit, compact, ordered primary keys. Impact: HIGH
**Why:** InnoDB clusters rows by PK, and every secondary index stores the PK. Without a PK, InnoDB uses a hidden 6-byte row ID that you can't use, and replication tools (gh-ost, Group Replication) need a PK.
```sql
-- Bad: random, 36 bytes, copied into every secondary index
id CHAR(36) PRIMARY KEY            -- UUIDv4 text
-- Good
id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY
-- or time-ordered UUIDs, stored compactly
id BINARY(16) PRIMARY KEY          -- UUIDv7 generated in the app; or UUID_TO_BIN(UUID(), 1) for v1 with swapped time fields
```
Keep composite PKs short. Their columns are repeated in every secondary index.

### Use utf8mb4 everywhere. Impact: HIGH
`utf8` in MySQL means `utf8mb3`, which stores at most 3 bytes per character, so it can't hold emoji and some CJK characters. Set the server, database, table and **connection** charset to utf8mb4 (`charset=utf8mb4` in the DSN). Collation:
- `utf8mb4_0900_ai_ci`: MySQL 8 default, case- and accent-insensitive.
- `utf8mb4_bin`: exact comparisons.
- `utf8mb4_unicode_ci` or `uca1400`: MariaDB.

Collation changes how UNIQUE behaves: under `_ci`, `'A'` and `'a'` collide.

### Choose types carefully. Impact: HIGH
| Data | Use | Avoid |
|---|---|---|
| Money | `DECIMAL(19,4)` or `BIGINT` minor units | `FLOAT`, `DOUBLE` |
| Point in time | `DATETIME(3)` storing UTC (app converts), or `TIMESTAMP(3)` with a fixed session `time_zone='+00:00'` | `TIMESTAMP` for dates beyond 2038 |
| Booleans | `TINYINT(1)` / `BOOLEAN` | `CHAR(1)` 'Y'/'N' |
| Short strings | `VARCHAR(n)` with a real limit | `TEXT` for indexed or sorted columns (needs a prefix index) |
| Enums that change | lookup table, or `VARCHAR` + CHECK (enforced since 8.0.16) | `ENUM` (reordering or removing values needs ALTER) |
| JSON payloads | `JSON` (validated, binary format), with generated columns + indexes for queried keys | `TEXT` holding JSON |
| IP addresses | `VARBINARY(16)` with `INET6_ATON` | `VARCHAR(45)` when you need range queries |

### Keep strict SQL mode. Impact: HIGH
Without `STRICT_TRANS_TABLES`, MySQL silently truncates strings, turns invalid dates into `0000-00-00`, and clips numbers. Never "fix" an insert error by relaxing `sql_mode`; fix the data. Also keep `ONLY_FULL_GROUP_BY`, which stops non-deterministic `GROUP BY` results.

### Constraints are real in MySQL 8. Impact: MEDIUM
- `NOT NULL` by default.
- `UNIQUE` for natural keys.
- FKs: InnoDB creates the index on the child column automatically if none exists.
- `CHECK` constraints are enforced since 8.0.16; earlier versions parsed and ignored them.
- PlanetScale and Vitess historically discouraged FKs, so check the current support for your setup.

### Index JSON fields through generated columns. Impact: MEDIUM
```sql
ALTER TABLE events
  ADD COLUMN customer_id BIGINT AS (payload->>'$.customer_id') STORED,
  ADD INDEX idx_customer (customer_id);
```
MySQL 8.0.17+ also supports multi-valued indexes for JSON arrays (`CAST(... AS UNSIGNED ARRAY)`, queried with `MEMBER OF`).

### Partition only for retention or management. Impact: MEDIUM
- `PARTITION BY RANGE` on a date makes dropping old data instant (`ALTER TABLE ... DROP PARTITION`).
- Every unique key, including the PK, must include the partition column. FKs aren't supported on partitioned tables.
- Partitioning rarely speeds up queries compared with a good index.

### Multi-tenancy. Impact: MEDIUM
Put `tenant_id` first in the PK or in the relevant indexes (`PRIMARY KEY (tenant_id, id)`) for locality and efficient tenant-scoped queries. Enforce tenant filters in a data-access layer, because MySQL has no row-level security.
