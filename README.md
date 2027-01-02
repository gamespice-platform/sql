[![SQL - GameSpice addon](https://raw.githubusercontent.com/gamespice-platform/sql/main/docs/banner.png)](https://moddingcommunity.com/a/82-gs-sql)

Lets GameSpice addons keep their data in SQLite, PostgreSQL or MySQL/MariaDB, so records, statistics, achievements and bans can live in a real database that several servers share. Godot has no database client of its own; this is the layer that supplies one.

Requires Godot 4.7+.

A GameSpice addon, MIT, built with Claude Code. The headless suites are `examples/sql_selftest.tscn` (no database) and `examples/sql_live.tscn` (real databases). It sits under the games in [Zee's Games](https://zeesgames.com), which are built on GameSpice addons and run on live servers. Bug reports go to the [issue tracker](https://github.com/gamespice-platform/sql/issues).

## Install / Getting started

1. Get [Godot 4.7+](https://godotengine.org/download).
2. Either use [GameSpice Bootstrap](https://github.com/gamespice-platform/bootstrap), which clones every project and links the addons, or copy `addons/gs_sql/` and [GameSpice Core](https://github.com/gamespice-platform/core)'s `addons/gs_core/` into your project and enable gs-sql in *Project > Project Settings > Plugins*.
3. For SQLite, run `tools/fetch_sqlite.sh <your project>`. It installs a pinned, checksummed release of [godot-sqlite](https://github.com/2shady4u/godot-sqlite) (MIT) into `addons/godot-sqlite`. This addon does not ship it.

GameSpice Core is the only dependency.

```bash
git clone https://github.com/gamespice-platform/sql
cp -r sql/addons/gs_sql your-project/addons/
sql/tools/fetch_sqlite.sh your-project   # only for SQLite: installs a pinned godot-sqlite
```

## What it does

| Piece | What it is | State |
| --- | --- | --- |
| `GSSqlDriverSqlite` | SQLite through godot-sqlite. One server, one file. | Works |
| `GSSqlDriverGateway` | PostgreSQL, MySQL/MariaDB or SQLite through a small HTTP gateway running beside the database. Several servers, one database. | Works |
| `tools/sql_gateway.py` | A reference gateway in Python. It handles one request at a time: fine for a few servers, meant to be copied rather than scaled. | Works |
| `GSSqlDialect` | Everywhere the databases differ: column types, upserts, placeholders, reserved words. | Works |
| `GSSqlSchema` | Tables described as data and turned into SQL for each database. | Works |
| `GSSqlMigrator` | Versioned schema changes, one counter per asset. | Works |
| `GSSql.from_config` | Builds a driver from a config dictionary, so a server picks its database in a file. | Works |

## Use

```gdscript
# One SQLite file on this server:
var made := GSSql.from_config({"driver": "sqlite", "path": "user://game.db"}, self)

# A shared MySQL or PostgreSQL database through the gateway:
var made := GSSql.from_config({
    "driver": "gateway", "dialect": "mysql",
    "url": "http://10.0.0.5:8780", "token": "from your config file",
}, self)

var store := GSTimerStoreSql.new(made.value)
await store.open()          # creates or migrates its tables
timers.store = store
```

Keep the token in the config file. Environment variables and command lines are readable by every process on the machine.

Run the reference gateway:

```bash
pip install "psycopg[binary]" pymysql      # only the one you need
echo "a long random token" > gateway.token
python3 tools/sql_gateway.py --dialect mysql --dsn mysql://user:pass@127.0.0.1:3306/game --token-file gateway.token
```

The gateway takes a bearer token on every request. Keep it on a private address or put TLS in front. A token over plain `http://` is refused unless the host is local or private; `"allow_plain_http": true` overrides that. It is the safer setup anyway: the database password stays on the gateway's machine, and the gateway can connect as a user that only touches the game's tables.

## Other addons do not need this one

GameSpice Timer, GameSpice Moderation, GameSpice Leaderboard, GameSpice Achievements and GameSpice Stats each have a SQL store. They hold the driver in an untyped variable and call five methods on it (`query`, `execute`, `batch`, `upsert_sql`, `migrate`), so they load without GameSpice SQL.

## Testing

| Scene | Checks |
| --- | --- |
| `examples/sql_selftest.tscn` | Dialects, placeholders, table specs, upserts, migrations and config, with no database. |
| `examples/sql_live.tscn` | Real tables, upserts, emoji and quotes, transactions and migrations against a real database. |

Import the project once, then run each scene headless with Godot. `tools/test_live.sh` runs the live suite on SQLite; set `GS_SQL_PG_DSN` and `GS_SQL_MYSQL_DSN` to include PostgreSQL and MySQL. It also runs other addons' live suites, such as `tools/test_live.sh ../gs-timer res://examples/timer_sql_live.tscn`.

## Documentation

- [`docs/design.md`](docs/design.md): GameSpice SQL design.
- [`docs/history.md`](docs/history.md): GameSpice SQL history.

## Used by

### Zee's Games

Zee's Games is a collection of games I made on GameSpice, for demonstration and for fun. They show what the platform can do, and they run on live servers you can join. Anybody can create games on GameSpice, and each addon is its own repository and can be used separately from the games and from the rest of GameSpice.

These games vendor this addon:

- [Fatal Contact](https://zeesgames.com/fatal-contact)
- [Airdrift](https://zeesgames.com/airdrift)
- [Playlot](https://zeesgames.com/playlot)
- [Hungario](https://zeesgames.com/hungario)
- [Buses From Hell](https://zeesgames.com/buses-from-hell)
- [Smash Copter](https://zeesgames.com/smash-copter)
- [Zombie Zone](https://zeesgames.com/zombie-zone)
- [Hide n Seek](https://zeesgames.com/hide-n-seek)
- [Prop Hunt](https://zeesgames.com/prop-hunt)
- [Murder Mystery](https://zeesgames.com/murder-mystery)
- [Deathrun](https://zeesgames.com/deathrun)
- [Dangerous Delivery](https://zeesgames.com/dangerous-delivery)
- [Look At Me](https://zeesgames.com/look-at-me)

The whole collection is at [zeesgames.com](https://zeesgames.com).

## Status

GameSpice is still a big work in progress and in active development. A lot of it works, but it is not ready yet.

GameSpice and the games built on it are now over 1.5 million lines of code as a whole. There is a lot to it, and that is a big part of why things take time. It is developed by one person right now, [gamemann](https://github.com/gamemann).

Expect rough edges and breaking changes. No dates are promised. Report problems on the [issue tracker](https://github.com/gamespice-platform/sql/issues).

## Licence

MIT licence, see [LICENSE](LICENSE). The only closed part of the [**GameSpice**](https://gamespice.net) platform is the web back end; you can use your own instead of GameSpice's.
