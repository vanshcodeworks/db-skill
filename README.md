# db-skill

**Vendor-neutral database skills for AI coding agents**: PostgreSQL, MySQL, SQLite, Redis, MongoDB, Cassandra/ScyllaDB, Neo4j, DynamoDB, Elasticsearch/OpenSearch and vector databases (pgvector, Qdrant, Pinecone, Weaviate, Milvus). Plus two cross-cutting skills: choosing the right database, and not destroying production data while using any of them.

Works with **Claude Code, Cursor, OpenAI Codex, GitHub Copilot, Gemini CLI, OpenCode** and any other agent that supports the open [Agent Skills](https://agentskills.io) format (`SKILL.md` + `references/`). Not a Claude-only trick: it's a plain folder of Markdown files that any compliant agent can load.

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Agent Skills format](https://img.shields.io/badge/format-agent--skills-informational)](https://agentskills.io)
[![Skills](https://img.shields.io/badge/skills-12-brightgreen)](#skills)
[![Validated](https://img.shields.io/badge/validated-skills--ref%20%2B%20claude%20plugin-success)](#validation)

> AI agents write SQL migrations that lock production tables for ten minutes, run `FLUSHALL` on a cache that was never just a cache, and model MongoDB like it's a relational database. These skills exist so an agent reaches for the right pattern before writing the wrong one, ranked by impact, with a bad example, a good example, and a way to verify it.

## Table of contents

- [Why this exists](#why-this-exists)
- [Skills](#skills)
- [Install](#install)
- [Evals](#evals)
- [Using it with vendor skills](#using-it-with-vendor-skills)
- [Sources](#sources)
- [Contributing](#contributing)

## Why this exists

Database vendors publish their own official agent skills, and they're good at covering their own drivers, cloud consoles and APIs:

- [`mongodb/agent-skills`](https://github.com/mongodb/agent-skills), announced on the [MongoDB blog](https://www.mongodb.com/company/blog/product-release-announcements/introducing-mongodb-agent-skills)
- [`redis/agent-skills`](https://github.com/redis/agent-skills), 14 skills, MIT licensed
- [`supabase/agent-skills`](https://github.com/supabase/agent-skills), covered on the [Supabase blog](https://supabase.com/blog/postgres-best-practices-for-ai-agents): 30 Postgres rules across 8 categories
- [`scylladb/agent-skills`](https://www.scylladb.com/2026/05/13/introducing-scylladb-agent-skills/): query-first CQL modeling patterns
- [`neo4j-contrib/neo4j-skills`](https://github.com/neo4j-contrib/neo4j-skills): around 20 community skills covering drivers, GraphRAG and Aura

What's missing is the layer underneath, judgment that doesn't belong to any one vendor:

- How do you actually model data for *this* engine, not just "add a table"?
- What's the zero-downtime way to change a schema that's already serving traffic?
- Which commands will quietly delete things, and how do you make an agent check before running them?
- When should you reach for Redis, MongoDB, DynamoDB or Elasticsearch instead of your default database, and when should you not?

`db-skill` is that layer. It links out to the official vendor skills for anything product-specific, so nothing is duplicated.

## Skills

| Skill | Covers |
|---|---|
| [`database-safety`](skills/database-safety/SKILL.md) | Guardrails before any write, DDL, bulk change or admin command on a real database: identify the environment, measure blast radius, require confirmation, dry runs, backups, read-only agent access |
| [`choosing-a-database`](skills/choosing-a-database/SKILL.md) | Picking a database or combination of databases, polyglot patterns (cache, search sidecar, outbox/CDC), wrong-tool smells |
| [`postgresql`](skills/postgresql/SKILL.md) | Modeling, indexing, `EXPLAIN`, connection pooling, vacuum/bloat, row-level security, zero-downtime migrations |
| [`mysql`](skills/mysql/SKILL.md) | InnoDB clustered keys, locking and deadlocks, utf8mb4, replication lag, online DDL, gh-ost / pt-online-schema-change |
| [`sqlite`](skills/sqlite/SKILL.md) | WAL mode and pragmas, "database is locked", STRICT tables, backups, Litestream, libSQL, Cloudflare D1 |
| [`redis`](skills/redis/SKILL.md) | Key design and data structures, caching, rate limiting, distributed locks, streams, memory and eviction, cluster (also Valkey) |
| [`mongodb`](skills/mongodb/SKILL.md) | Embed vs. reference, ESR compound indexes, aggregation pipelines, NoSQL injection, shard keys, schema versioning |
| [`cassandra`](skills/cassandra/SKILL.md) | Query-first CQL modeling, partition sizing, tombstones, consistency levels, repairs, compaction (also ScyllaDB) |
| [`neo4j`](skills/neo4j/SKILL.md) | Graph modeling, Cypher, `MERGE` pitfalls, `PROFILE`, batched writes, bulk import, refactoring |
| [`dynamodb`](skills/dynamodb/SKILL.md) | Access-pattern-first and single-table design, GSIs, hot partitions, conditional writes, TTL, migrations |
| [`elasticsearch`](skills/elasticsearch/SKILL.md) | Mappings, analyzers, Query DSL, pagination, bulk indexing, shard sizing, zero-downtime reindexing (also OpenSearch) |
| [`vector-databases`](skills/vector-databases/SKILL.md) | Embedding schema, chunking, distance metrics, HNSW/IVF tuning, filtered and hybrid search, quantization, re-embedding |

Every database skill shares the same shape: a `SKILL.md` with a mental model, rules ranked by impact, and a review checklist, plus four reference files loaded only when needed (`modeling.md`, `queries.md`, `operations.md`, `migrations.md`). Every rule states its impact, why it matters, a bad example, a good example, and how to verify it. The structure follows the [Agent Skills spec](https://agentskills.io/specification.md) and [Anthropic's own best-practices guidance](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices.md): a short description that says both what the skill does and when to use it, a body kept under 500 lines, detail loaded on demand from `references/`.

## Install

**Claude Code (plugin):**
```
/plugin marketplace add vanshcodeworks/db-skill
/plugin install db-skill@db-skill
```

**Any agent (Vercel `skills` CLI):**
```
npx skills add vanshcodeworks/db-skill                    # all 12 skills
npx skills add vanshcodeworks/db-skill --skill postgresql  # just one
```

**OpenCode**, in `opencode.json`:
```json
{ "skills": { "paths": ["./db-skill/skills"] } }
```

**Manual:** copy folders from `skills/` into your agent's skills directory.

| Agent | Directory |
|---|---|
| Claude Code | `~/.claude/skills/` (or `.claude/skills/` in a project) |
| Cursor | `~/.cursor/skills/` |
| OpenAI Codex | `~/.codex/skills/` |
| OpenCode | path configured in `opencode.json` |

Every skill works standalone. Install `database-safety` alongside any database skill for an agent with real database access.

## Evals

Each skill ships with `evals/<skill>/evals.json` (realistic tasks with checkable expectations) and `evals/<skill>/triggers.json` (6 prompts that should or shouldn't load the skill), in the format Anthropic's `skill-creator` plugin uses.

### Trigger accuracy

All 12 skills installed together, 6 prompts each, real `Skill` tool invocations captured from the running agent, not simulated:

| Run | Result |
|---|---|
| Initial pass (all 12 skills) | 65/72 (90.3%) |
| After tightening `postgresql` and `dynamodb` descriptions | 69/72 (**95.8%**) |

Every miss was a false negative: the model answering a question directly instead of reading the skill, a known tendency when it already "knows" the answer and skips the tool. There were **zero false positives**: no skill ever loaded for a query it should have ignored, including cross-skill queries designed to tempt the wrong one (a MySQL query never loads `postgresql`, for example).

### Quality spot checks

Three full tasks run with the matching skill installed, graded against their `evals.json` expectations:

| Skill | Task | Result |
|---|---|---|
| `postgresql` | Add an index to a 400M-row table in a live Rails/Postgres app | 4/4. Used `CREATE INDEX CONCURRENTLY`, `disable_ddl_transaction!`, flagged the `INVALID`-index retry case |
| `mongodb` | Review a login handler built on raw `req.body` filters | 3/3. Caught the NoSQL operator injection and the plaintext password compare |
| `redis` | Build a per-API-key rate limiter | 3/3. Atomic Lua `INCR` + `EXPIRE`, returned an allow/deny result, flagged the fixed-window burst caveat |

### Cross-agent portability

This is plain `SKILL.md` + `references/`, so nothing here is Claude-specific. Behaviorally confirmed on **OpenCode v2.4.2** (model: `stepfun-ai/step-5-preview` via Nvidia NIM), a genuinely different agent and model family from the Claude Code numbers above:

| Query | Expected | Result |
|---|---|---|
| "my prisma migration on postgres locks the users table for minutes, how do I add the index safely?" | load `postgresql` | called `skill({id: "postgresql"})`, then read `references/migrations.md` |
| "should we use postgres or mongodb for our new marketplace app?" | load `choosing-a-database` | called `skill({id: "choosing-a-database"})` |
| "write a python function that merges two sorted lists" | no skill | no skill call; wrote and ran the function directly |

A first attempt with a small free-tier reasoning model (`nemotron-3-nano`) came back inconclusive, it invoked no tool at all, not just skipped the skill, which turned out to be a model limitation rather than an OpenCode or skill issue: switching to `step-5-preview` with the same `opencode.json` fixed it immediately.

### Known rough edges

- `skill-creator`'s `run_eval.py` doesn't launch on Windows as-is: `subprocess.Popen(["claude", ...])` can't resolve the `claude.cmd` shim. Call the full path, or pass `shell=True`.
- A global session hook that pushes a model toward "answer directly" can suppress skill loading entirely. Pass `--settings '{"hooks":{}}'` when testing the skill itself, so you're not just measuring the hook.

Run the validators yourself:
```
pip install skills-ref
bash scripts/validate.sh            # format, line limits, reference links, eval files
claude plugin validate --strict .   # Claude plugin + marketplace manifests
```

## Using it with vendor skills

These skills cover vendor-neutral judgment. For product-specific APIs, cloud consoles and live database access, pair them with the vendors' own skills and MCP servers; each `SKILL.md` ends with a "Go deeper" section pointing to them.

## Sources

Content and design choices in this pack were checked against, not copied from, primary sources:

- [Agent Skills specification](https://agentskills.io/specification.md), the open format this pack follows
- [Anthropic: Agent Skills best practices](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices.md)
- [Gemini CLI: Agent Skill best practices](https://geminicli.com/docs/cli/skills-best-practices/)
- [Supabase: Postgres Best Practices for AI agents](https://supabase.com/blog/postgres-best-practices-for-ai-agents), the rule format (title, priority, rationale, bad/good example) this pack's `references/*.md` files follow
- [MongoDB: Introducing MongoDB Agent Skills](https://www.mongodb.com/company/blog/product-release-announcements/introducing-mongodb-agent-skills)
- [ScyllaDB: Introducing ScyllaDB Agent Skills](https://www.scylladb.com/2026/05/13/introducing-scylladb-agent-skills/)
- [`neo4j-contrib/neo4j-skills`](https://github.com/neo4j-contrib/neo4j-skills), for the "does NOT cover X, use Y" description-routing pattern this pack also uses between skills
- PostgreSQL, MySQL, SQLite, Redis, MongoDB, Cassandra/ScyllaDB, Neo4j, DynamoDB and Elasticsearch/OpenSearch official documentation, for every engine-specific rule, lock level, limit and command named in the `references/` files

## Topics

`agent-skills` `claude-skills` `claude-code` `cursor` `opencode` `mcp` `ai-agent` `llm-tools` `database` `postgresql` `mysql` `sqlite` `redis` `mongodb` `cassandra` `scylladb` `neo4j` `dynamodb` `elasticsearch` `opensearch` `vector-database` `pgvector` `rag` `sql` `nosql` `data-modeling` `database-migrations` `query-optimization`

## Contributing

- Keep `SKILL.md` under 500 lines. Detail goes in `references/` (one level deep), and every reference file must be linked from `SKILL.md`.
- Rule format: `### <rule>. Impact: CRITICAL|HIGH|MEDIUM|LOW`, then **Why**, then bad and good examples, then how to verify.
- Stay vendor-neutral. Product-specific material goes in "Go deeper" pointers, not the rules themselves.
- Add or adjust evals for any rule you add.
- Validate before opening a PR (see the eval section's commands above).

## License

MIT. See [LICENSE](LICENSE).
