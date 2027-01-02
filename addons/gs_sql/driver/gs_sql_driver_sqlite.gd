@tool
class_name GSSqlDriverSqlite
extends GSSqlDriver

## SQLite, through the `godot-sqlite` GDExtension (github.com/2shady4u/godot-sqlite).
##
## [b]The extension is reached by name and never by identifier.[/b] `ClassDB.instantiate`
## plus `Object.call`, as `GSTransportENet` reaches ENet and for the same reason: a script
## that merely mentions a class the project does not have fails to compile, and takes
## every script that references it down too. So this file compiles with no extension
## installed and says so when asked.
##
## [codeblock]
## var driver := GSSqlDriverSqlite.new("user://records.db")
## var opened := await driver.open()
## [/codeblock]
##
## [b]One process, one file.[/b] SQLite is the right answer for one server keeping its own
## records and the wrong one for five servers sharing them; that is
## [GSSqlDriverGateway]'s job. WAL mode lets a web panel read while the server writes.
##
## [b]What the suite covers.[/b] `tools/fetch_sqlite.sh` installs a pinned godot-sqlite
## release, and with it present `tools/test_live.sh` runs the live suite through this driver
## as well as through the gateway. WAL plus the extension's default `synchronous=FULL`
## means a committed write survives the process being killed, which on a headless server
## is how it always stops: Godot runs no exit notification on SIGINT or SIGTERM.

const EXTENSION_CLASS := "SQLite"

var path: String = default_path()

## The extension's own statement logging. For a bad afternoon.
var verbose: bool = false

var _db: Object = null


func _init(p_path: String = "") -> void:
	path = p_path if p_path != "" else default_path()


## The default database file. TEMPORARY read-only alias: a server that used the default before the
## Dot-to-GS rename has its data in user://dot.db, so that file is still opened while user://gs.db
## does not exist. Remove once every deployed server has been moved to user://gs.db.
static func default_path() -> String:
	if not FileAccess.file_exists("user://gs.db") and FileAccess.file_exists("user://dot.db"):
		return "user://dot.db"
	return "user://gs.db"


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func dialect() -> int:
	return GSSqlDialect.Kind.SQLITE


func driver_name() -> String:
	return "sqlite"


func is_available() -> GSResult:
	if not ClassDB.class_exists(EXTENSION_CLASS):
		return GSResult.fail(
			GSError.CODE_UNSUPPORTED,
			"The SQLite GDExtension is not installed.",
			"run gs-sql's tools/fetch_sqlite.sh <project> and then --import it (Godot loads only the extensions .godot/extension_list.cfg names, and only an import writes that), or point the store at a SQL gateway"
		)
	if not ClassDB.can_instantiate(EXTENSION_CLASS):
		return GSResult.fail(
			GSError.CODE_UNSUPPORTED,
			"The SQLite class exists but cannot be instantiated on this platform.",
			"a GDExtension ships a binary per platform, and the web is usually the one it does not"
		)
	return GSResult.success(true)


func open() -> GSResult:
	if _db != null:
		return GSResult.success(true)

	var available := is_available()
	if not available.ok:
		return available

	# SQLite creates the file but not the directory it goes in, and says only "unable to
	# open database file". A game's default is a path under a directory of its own
	# (user://airdrift/records.db), which on a fresh server does not exist yet, so every
	# first boot fell back to whatever the store does without a database.
	if path != ":memory:":
		var dir := path.get_base_dir()
		if dir != "" and not DirAccess.dir_exists_absolute(dir):
			var made := DirAccess.make_dir_recursive_absolute(dir)
			if made != OK:
				return GSResult.fail(GSError.CODE_IO, "Could not create the database's directory.", "%s: %s" % [dir, error_string(made)])

	_db = ClassDB.instantiate(EXTENSION_CLASS)
	if _db == null:
		return GSResult.fail(GSError.CODE_INTERNAL, "The SQLite extension would not instantiate.")

	# The extension resolves `user://` itself and wants the Godot path, not an OS one.
	_db.set("path", path)
	_db.set("verbosity_level", 2 if verbose else 0)

	if not bool(_db.call("open_db")):
		var why := str(_db.get("error_message"))
		_db = null
		return GSResult.fail(GSError.CODE_IO, "Could not open the SQLite database.", "%s: %s" % [path, why])

	_db.call("query", "PRAGMA journal_mode=WAL")
	# Without this SQLite does not enforce foreign keys, which makes them decoration.
	_db.call("query", "PRAGMA foreign_keys=ON")
	# A second process holding the write lock is a wait, not an immediate SQLITE_BUSY.
	_db.call("query", "PRAGMA busy_timeout=2000")

	GSLog.info(CHANNEL, "sqlite open", {"path": path})
	return GSResult.success(true)


func close() -> void:
	if _db == null:
		return
	_db.call("close_db")
	_db = null


func is_open() -> bool:
	return _db != null


func supports_transactions() -> bool:
	return true


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func _execute(sql: String, params: Array) -> GSResult:
	if _db == null:
		return GSResult.fail(GSError.CODE_STATE, "The database is not open.")
	if not bool(_db.call("query_with_bindings", sql, params)):
		return GSResult.fail(GSError.CODE_IO, "A statement failed.", str(_db.get("error_message")))
	# The rows the statement changed, as the gateway reports them: the contract callers
	# rely on (GameSpice Stats' revision guard, a store's "was there anything to remove").
	# `true` here read as success to every one of them, so a lost race on a shared
	# SQLite file was never detected.
	_db.call("query", "SELECT changes() AS n")
	var counted: Variant = _db.get("query_result")
	if counted is Array and not (counted as Array).is_empty() and (counted as Array)[0] is Dictionary:
		return GSResult.success(int(((counted as Array)[0] as Dictionary).get("n", 0)))
	return GSResult.success(0)


func _query(sql: String, params: Array) -> GSResult:
	if _db == null:
		return GSResult.fail(GSError.CODE_STATE, "The database is not open.")
	if not bool(_db.call("query_with_bindings", sql, params)):
		return GSResult.fail(GSError.CODE_IO, "A query failed.", str(_db.get("error_message")))
	var rows: Variant = _db.get("query_result")
	# The extension reuses its result array between queries; a caller holding the last
	# answer would see it change under them.
	return GSResult.success((rows as Array).duplicate(true) if rows is Array else [])


func batch(statements: Array) -> GSResult:
	var checked := validate_statements(statements)
	if not checked.ok:
		return checked
	var begun := _open_transaction()
	if not begun.ok:
		return begun
	var done := 0
	for pair: Array[Variant] in checked.value:
		var result: GSResult = await execute(pair[0], pair[1])
		if not result.ok:
			_db.call("query", "ROLLBACK")
			return result.wrap("Statement %d of %d failed; rolled back." % [done + 1, statements.size()])
		done += 1
	return _close_transaction(done)


# hot-script: rules once per transaction, opens it on the plugin
func _open_transaction() -> GSResult:
	if _db == null:
		return GSResult.fail(GSError.CODE_STATE, "The database is not open.")
	if not bool(_db.call("query", "BEGIN")):  # perf-lint: allow all once per transaction; the plugin class is optional
		return GSResult.fail(GSError.CODE_IO, "Could not begin a transaction.", str(_db.get("error_message")))  # perf-lint: allow all once per transaction; the plugin class is optional
	return GSResult.success(true)


## Commits, answering [param done]. A refused COMMIT leaves the transaction open, with
## every later write inside it, so it is rolled back and reported.
# hot-script: rules once per transaction, commits or rolls back
func _close_transaction(done: int) -> GSResult:
	if bool(_db.call("query", "COMMIT")):  # perf-lint: allow all once per transaction; the plugin class is optional
		return GSResult.success(done)
	var why := str(_db.get("error_message"))  # perf-lint: allow all once per transaction; the plugin class is optional
	_db.call("query", "ROLLBACK")  # perf-lint: allow all once per transaction; the plugin class is optional
	return GSResult.fail(GSError.CODE_IO, "The commit failed; rolled back.", why)


func describe() -> Dictionary:
	var out := super.describe()
	out["path"] = path
	out["available"] = is_available().ok
	return out
