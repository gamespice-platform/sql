<p align="right"><a href="../README.md">← Back to README</a></p>

# GameSpice SQL design

Why the addon is shaped the way it is, and why the obvious alternative is wrong at each point. The rules are one line each in [CLAUDE.md](../CLAUDE.md).

## Stores reach a driver duck-typed

Every addon with a SQL store (gs-timer, gs-moderation, gs-leaderboard, gs-achievements, gs-stats) holds its driver in an untyped variable and calls `query`, `execute`, `batch`, `upsert_sql`, `migrate` and `ensure_table` on it. None of them names a `GSSql*` class. In GDScript naming a `class_name` the project lacks is a parse error that takes every referencing script down with it, so a store that typed its driver as `GSSqlDriver` would make its whole addon fail to load in a project without gs-sql. Duck-typed, SQL is a thing a host adds. Only examples (suites) name gs-sql classes, and a repository whose suites do lists `/addons/gs_sql` in its `.gitignore` as a test dependency. No addon depends on gs-sql, and that is the design.

The same rule reaches games: a game delivered as a pack must not name `GSSql` either, because a pack parses against whatever addons the host build carries. game-airdrift loads `res://addons/gs_sql/core/gs_sql.gd` by path and calls `from_config` on the script.

**The contract, as plain data:** statements use `?` in every dialect; `query` answers an Array of Dictionary rows; numbers may come back as float (a gateway's JSON has one number type), so a row mapper wraps integers in `int()`; JSON columns may come back as text; booleans may come back as bool, int, float or string; every method returns a `GSResult` and is a coroutine, so callers always `await`.

**The dialect integers are frozen** (`GSSqlDialect.Kind`: `SQLITE = 0`, `POSTGRES = 1`, `MYSQL = 2`). mg-dangerous-delivery's bank and GameSpice Moderation's schema compare against them without naming this class.

## Where the three differ, handled once

| Difference | Handled in |
| --- | --- |
| MySQL cannot index TEXT without a prefix | `key` columns are VARCHAR(191) there (191 x 4 bytes fits the 767-byte key limit) |
| MySQL has no `CREATE INDEX IF NOT EXISTS` | indexes go inside the CREATE TABLE on MySQL |
| Postgres REAL is single precision | `real` is DOUBLE PRECISION there, or a four-hour run loses its thousandths |
| Postgres numbers placeholders | `GSSqlDialect.numbered()` for a native driver; the gateway contract is `?` |
| Upsert spelling | `GSSqlDialect.upsert()`: ON CONFLICT … excluded, or ON DUPLICATE KEY … VALUES() |
| Reserved words | `RESERVED`, refused by `is_safe_identifier`, so `key` and `rank` never become columns |
| Charset | utf8mb4 on MySQL, or a name with an emoji fails the insert |
| MySQL evaluates `SET a = …, b = a + 1` left to right with the new `a` | not here: stores bind computed values instead. GameSpice Timer's `note_progress` is the example |

The reserved-word and index rows are not hypothetical ([history](history.md#a-column-named-key)).

## Migrations

`GSSqlMigrator` keeps one row per component in `gs_sql_migrations`. A component's steps are an Array; step N brings version N to N+1. A step is a list of SQL strings, `[sql, params]` pairs, table specs, or Callables taking the driver (for a step that differs per dialect). Append a step, never edit one. A database at a version higher than the code knows is refused with `CODE_VERSION`. Two servers migrating one database at once is normal: a failed step re-reads the counter and carries on if the other server got there first. Stores name their component `<addon>:<prefix or table>` so two copies with different table names keep separate versions.

## The gateway

`GSSqlDriverGateway` posts `{sql, params, dialect}` to `/query` and `{statements}` to `/batch` (one transaction). A refused statement is a 200 carrying `error`, because `GSHttp` retries every non-2xx and a failed statement fails the same way twice more. The gateway's `GSHttp` must not retry (`GSSql.from_config` builds one with `max_retries = 0`, and the driver warns if it does): a timed-out write may have committed, and retried, `points = points + 3` adds six.

`tools/sql_gateway.py` is the reference: stdlib plus psycopg or pymysql, one connection, a bearer token from a file (argv is in `ps`), binds 127.0.0.1 by default, and rewrites `?` to `%s` while doubling literal `%` (both client libraries use %-formatting when given parameters, so `LIKE 'p%'` would otherwise be read as a placeholder). Its fence is the database user it connects as, not SQL parsing.

## SQLite through the extension

`GSSqlDriverSqlite` drives godot-sqlite (MIT), which `tools/fetch_sqlite.sh <project>` installs into `addons/godot-sqlite` (gitignored), pinned to v4.9 (`compatibility_minimum = "4.7"`) by the archive's sha256 and without its iOS frameworks.

SQLite is here for durability. Godot 4.7 headless dies on SIGINT and SIGTERM without a single notification, so a store that writes at exit writes nothing on a panel's stop (`^C`) or a `docker stop`. With the extension, `journal_mode` is `wal` and `synchronous` is FULL, and rows inserted before a `kill -9` survive it with `integrity_check` ok.

SQLite creates the database file but not its directory, so `open()` makes the directory first ([history](history.md#the-database-directory-did-not-exist)).

## Deliberately not here

- **A native Postgres or MySQL client.** A half-finished protocol implementation is a security problem; the gateway is the answer.
- **An ORM or a query builder.** Stores write their own parameterised SQL against a few helpers. A builder general enough for five stores is a second language to learn and to get wrong.
- **Connection pooling.** The gateway's job, if a deployment needs one.
