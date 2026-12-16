/// The SQLite driver, over `package:sqlite3`: [SqliteDatasource].
///
/// Everything a SQL data source does that does not depend on the database —
/// the pool, the transaction a connection is pinned to, the statement paths,
/// the row mapping — is `TomSqlDatasource`'s, shared with the MariaDB and
/// PostgreSQL drivers. What is here is the file: opening a connection to it,
/// running a statement, reading SQLite's values into the text convention the
/// shared mapper reads, and serialising the writers of one file.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart' as sq;
import 'package:tom_core_server/tom_core_server.dart';

/// Thrown for SQLite data-source failures (open, execute, a write that waited
/// too long for the file).
class SqliteDatasourceException extends TomSqlDatasourceException {
  /// Creates the exception with a message [key] and [defaultUserMessage]; the
  /// remaining parameters mirror `TomSqlDatasourceException`.
  SqliteDatasourceException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.stack,
    super.rootException,
    super.autoLog,
  });
}

/// The writers of one database file, one at a time.
///
/// `package:sqlite3` runs a statement synchronously, on the isolate that
/// calls it. Two connections of one isolate that both wanted to write would
/// meet in SQLite's own lock: the second would wait in `busy_timeout` —
/// blocking the isolate — for the first, which cannot go on while the isolate
/// is blocked. So the writers of a file in this isolate queue here, without
/// blocking it: a write transaction holds the gate from its `BEGIN IMMEDIATE`
/// to its `COMMIT` or `ROLLBACK`, a write outside a transaction for its one
/// statement. Readers never wait: a WAL database lets them read beside the
/// writer.
class _WriteGate {
  Future<void> _tail = Future<void>.value();

  /// Waits for the writers before this one, up to [wait]; answers the
  /// release. A waiter that gives up still holds its place, released as soon
  /// as the writer before it is done, so the writers after it are not kept
  /// waiting for one that never came.
  Future<void Function()> acquire(
    Duration wait,
    Never Function() timedOut,
  ) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    try {
      await previous.timeout(wait);
    } on TimeoutException {
      unawaited(previous.whenComplete(done.complete));
      timedOut();
    }
    var released = false;
    return () {
      if (released) return;
      released = true;
      done.complete();
    };
  }
}

/// One pooled SQLite connection and the statements prepared on it.
class _SqliteLink extends TomSqlLink {
  _SqliteLink(this.database);

  final sq.Database database;

  bool _open = true;

  /// Prepared statements, by SQL text.
  final Map<String, sq.PreparedStatement> statements = {};

  /// Statements to close the next time the link is handed back.
  final List<sq.PreparedStatement> pendingDisposal = [];

  /// The write gate's release while this connection holds it.
  void Function()? release;

  /// Whether the transaction open on this connection is read-only.
  bool readOnly = false;

  @override
  bool get connected => _open;

  sq.PreparedStatement statement(String command) => statements[command] ??=
      database.prepare(command, persistent: true, checkNoTail: true);

  void close() {
    if (!_open) return;
    _open = false;
    for (final statement in [...statements.values, ...pendingDisposal]) {
      statement.close();
    }
    statements.clear();
    pendingDisposal.clear();
    database.close();
  }
}

/// A row of a SQLite result, its values read as text in the convention
/// `TomSqlRow` states.
class _SqliteRow implements TomSqlRow {
  _SqliteRow(this.values, this.index);

  final List<Object?> values;

  /// Column position by lower-cased name.
  final Map<String, int> index;

  Object? _value(String column) {
    final at = index[column.toLowerCase()];
    return at == null ? null : values[at];
  }

  @override
  String? text(String column) => switch (_value(column)) {
    null => null,
    String s => s,
    int i => '$i',
    double d => '$d',
    Uint8List bytes => utf8.decode(bytes, allowMalformed: true),
    final Object other => '$other',
  };

  @override
  String? temporalText(String column) => text(column);

  @override
  bool? boolean(String column) => switch (_value(column)) {
    null => null,
    int i => i != 0,
    double d => d != 0,
    String s => s == '1' || s.toLowerCase() == 'true',
    _ => null,
  };
}

/// A SQLite `TomDataSource` driver (registered for the `"sqlite"` type); see
/// `TomSqlDatasource` for the connection, lifecycle and mapping rules every
/// SQL driver shares, and `SqliteSqlDialect` for how the framework's tables
/// and statements read on SQLite.
///
/// **Settings.** [databaseName] is the database file's path — created when
/// missing — or `:memory:` for a database in memory, which lives as long as
/// the data source and is held on one connection (an in-memory database is
/// one connection's own). `host`, `port`, `username` and `password` are not
/// read. [busyTimeoutMs] is how long a statement waits for another process's
/// lock on the file, and a writer of this isolate for the one before it;
/// [journalMode] is `wal` (readers beside the writer; a file database's
/// default) or any mode SQLite knows; [foreignKeys] switches foreign-key
/// enforcement (on).
///
/// **Transactions.** A transaction is `BEGIN IMMEDIATE`: it takes the file's
/// write lock at once, so two writers queue at the start rather than failing
/// at their first write. A read-only transaction is `BEGIN` with the
/// connection set `query_only`, so a write in it is refused. The writers of a
/// file in this isolate wait for each other without blocking it — see
/// [writeGateWait]; another process's writer is waited for by SQLite, up to
/// [busyTimeoutMs].
///
/// **Statements.** `?` placeholders; values are read into the text
/// convention of `TomSqlResultValues`; the generated key is `RETURNING`'s
/// value when the statement asks for one, otherwise the row id an `INSERT`
/// numbered (`last_insert_rowid()`). A `SELECT … FOR UPDATE` is run without
/// its `FOR UPDATE`: SQLite locks the whole file, and a write transaction
/// holds that lock from its `BEGIN IMMEDIATE`. `REGEXP` is Dart's `RegExp`,
/// registered on every connection.
///
/// **Session locks** (`withSessionLock`): SQLite has no named locks, so a
/// lock is held in this isolate and, for a database file, as an exclusive
/// lock on a file of the directory `<database>.locks/` beside it — released
/// with the process that held it, as a server's session lock is with its
/// session. Two isolates of one process share the operating system's file
/// locks, so they are not kept apart from each other: one isolate serves a
/// database file.
///
/// **One schema.** A SQLite file has one schema, `main`: shared tenancy works,
/// schema and database isolation are refused (`SqliteSqlDialect`).
@tomReflector
@TomDatasourceDriver("sqlite")
class SqliteDatasource extends TomSqlDatasource {
  /// A driver with no file yet: set [databaseName], then `connect()` — or
  /// `initialize(settings)` with `databaseName`.
  SqliteDatasource();

  /// The `databaseName` of an in-memory database.
  static const String memory = ':memory:';

  final SqliteSqlDialect _sqlDialect = SqliteSqlDialect();

  @override
  TomStandardSqlDialect get sqlDialect => _sqlDialect;

  /// How long a statement waits for another process's lock on the file, and
  /// a writer of this isolate for the one before it ([writeGateWait]), in
  /// milliseconds.
  int busyTimeoutMs = 30000;

  /// The journal mode of a file database: `wal` (the default), or `delete`,
  /// `truncate`, `persist`, `memory`, `off`.
  String journalMode = "wal";

  /// Whether SQLite enforces foreign keys (`PRAGMA foreign_keys`).
  bool foreignKeys = true;

  /// Whether the database is in memory.
  bool get isMemory => databaseName == memory || databaseName.isEmpty;

  /// The database file's absolute path, or [memory].
  String get databaseFile =>
      isMemory ? memory : File(databaseName).absolute.path;

  /// How long a writer of this isolate waits for the writer before it.
  Duration get writeGateWait => Duration(milliseconds: busyTimeoutMs);

  /// The write gates of the files this isolate writes, by absolute path; an
  /// in-memory database has one of its own.
  static final Map<String, _WriteGate> _gates = {};

  late final _WriteGate _memoryGate = _WriteGate();

  _WriteGate get _gate =>
      isMemory ? _memoryGate : (_gates[databaseFile] ??= _WriteGate());

  @override
  TomSqlDatasource newReplica() => SqliteDatasource();

  @override
  String get driverLabel => "SqliteDatasource";

  @override
  String get dbSystemName => 'sqlite';

  @override
  String get schemaName => 'main';

  @override
  String get preparedStatementLabel => "SqlitePreparedStatement";

  @override
  String get participantPrefix => "Sqlite";

  @override
  String getParticipantId() => '$participantPrefix-$databaseFile';

  /// Only another data source over the same file reaches this one's tables.
  @override
  bool canQualify(TomSqlDatasource other) =>
      other is SqliteDatasource &&
      !isMemory &&
      other.databaseFile == databaseFile;

  @override
  SqliteDatasourceException datasourceException(
    String key,
    String message, {
    Map<String, dynamic>? parameters,
    StackTrace? stack,
    Object? rootException,
    bool autoLog = false,
  }) => SqliteDatasourceException(
    key,
    message,
    parameters: parameters,
    stack: stack,
    rootException: rootException,
    autoLog: autoLog,
  );

  /// An in-memory database is one connection's own, so its pool holds one.
  @override
  Future<void> connect() {
    if (isMemory) {
      poolMaxSize = 1;
      poolMinIdle = 0;
    }
    return super.connect();
  }

  @override
  Future<TomSqlLink> openLink() async {
    final database = isMemory
        ? sq.sqlite3.openInMemory()
        : sq.sqlite3.open(databaseFile);
    try {
      database.execute('PRAGMA busy_timeout = $busyTimeoutMs');
      if (!isMemory) {
        database.execute('PRAGMA journal_mode = ${_journalMode()}');
        database.execute('PRAGMA synchronous = NORMAL');
      }
      database.execute('PRAGMA foreign_keys = ${foreignKeys ? 'ON' : 'OFF'}');
      database.createFunction(
        functionName: 'regexp',
        argumentCount: const sq.AllowedArgumentCount(2),
        deterministic: true,
        function: _regexp,
      );
    } catch (_) {
      database.close();
      rethrow;
    }
    return _SqliteLink(database);
  }

  String _journalMode() {
    const modes = {'wal', 'delete', 'truncate', 'persist', 'memory', 'off'};
    final mode = journalMode.toLowerCase();
    if (modes.contains(mode)) return mode;
    throw datasourceException(
      "error.initialize.invalid_journal_mode",
      "$driverLabel: journalMode '$journalMode' is none of "
          "${modes.join(', ')}.",
      parameters: {"journalMode": journalMode},
    );
  }

  /// SQLite's `X REGEXP Y` is `regexp(Y, X)`: whether the text matches the
  /// pattern; `NULL` when either is.
  static Object? _regexp(List<Object?> arguments) {
    final pattern = arguments[0];
    final text = arguments[1];
    if (pattern == null || text == null) return null;
    return RegExp('$pattern').hasMatch('$text') ? 1 : 0;
  }

  @override
  Future<void> closeLink(TomSqlLink link) async {
    final sqlite = link as _SqliteLink;
    sqlite.release?.call();
    sqlite.release = null;
    try {
      sqlite.close();
    } catch (error) {
      tomLog.warn(
        "$driverLabel ${getParticipantId()}: closing a pooled connection "
        "failed: $error",
      );
    }
  }

  @override
  Future<bool> validateLink(TomSqlLink link) async {
    try {
      (link as _SqliteLink).database.select('SELECT 1');
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> prepareOn(
    TomSqlLink link,
    String command,
    int parameterCount,
  ) async => (link as _SqliteLink).statement(_withoutRowLocks(command));

  @override
  Future<TomSqlResult> runPreparedOn(
    TomSqlLink link,
    String command,
    List<Object?> parameters,
  ) {
    final sqlite = link as _SqliteLink;
    final sql = _withoutRowLocks(command);
    return _run(
      sqlite,
      command,
      () => _resultOf(
        sqlite,
        command,
        sqlite.statement(sql).select(_bind(parameters)),
      ),
    );
  }

  @override
  Future<TomSqlResult> runCommandOn(
    TomSqlLink link,
    String command,
    Map<String, Object?>? params,
  ) {
    final sqlite = link as _SqliteLink;
    final (sql, names) = toPositional(_withoutRowLocks(command));
    final values = [for (final name in names) params?[name]];
    return _run(
      sqlite,
      command,
      () => _resultOf(
        sqlite,
        command,
        sqlite.database.select(sql, _bind(values)),
      ),
    );
  }

  /// Runs [statement] — [command] on [link] — inside the write gate where it
  /// writes: a transaction's `BEGIN IMMEDIATE` takes the gate and its `COMMIT`
  /// or `ROLLBACK` gives it back; a write outside a transaction holds it for
  /// the statement. A read-only transaction's connection is `query_only`.
  Future<TomSqlResult> _run(
    _SqliteLink link,
    String command,
    TomSqlResult Function() statement,
  ) async {
    final verb = command.trim().toUpperCase();
    if (verb == _beginWrite) {
      link.release = await _acquire();
      try {
        return statement();
      } catch (_) {
        _releaseOf(link);
        rethrow;
      }
    }
    if (verb == _beginRead) {
      link.database.execute('PRAGMA query_only = ON');
      link.readOnly = true;
      return statement();
    }
    if (verb == commitStatement || verb == rollbackStatement) {
      try {
        return statement();
      } finally {
        if (link.database.autocommit) {
          _releaseOf(link);
          if (link.readOnly) {
            link.database.execute('PRAGMA query_only = OFF');
            link.readOnly = false;
          }
        }
      }
    }
    if (!link.database.autocommit ||
        TomReplicaRouting.isReadStatement(command)) {
      return statement();
    }
    final release = await _acquire();
    try {
      return statement();
    } finally {
      release();
    }
  }

  void _releaseOf(_SqliteLink link) {
    link.release?.call();
    link.release = null;
  }

  Future<void Function()> _acquire() => _gate.acquire(
    writeGateWait,
    () => throw datasourceException(
      "error.datasource.sqlite.busy",
      "$driverLabel: a write to ${getParticipantId()} waited longer than "
          "${busyTimeoutMs}ms for the writer before it.",
      parameters: {"database": databaseFile, "waitMs": busyTimeoutMs},
    ),
  );

  static final RegExp _rowLocks = RegExp(
    r'\s+FOR\s+UPDATE(?:\s+(?:SKIP\s+LOCKED|NOWAIT))?\s*;?\s*$',
    caseSensitive: false,
  );

  /// [command] without a trailing `FOR UPDATE` — see the class documentation.
  static String _withoutRowLocks(String command) =>
      command.replaceFirst(_rowLocks, '');

  /// The bind values as `package:sqlite3` binds them: a `BigInt` as the
  /// integer it holds; everything else is already a primitive.
  static List<Object?> _bind(List<Object?> values) => [
    for (final value in values) value is BigInt ? value.toInt() : value,
  ];

  @override
  void forgetStatementOn(TomSqlLink link, String command) {
    final sqlite = link as _SqliteLink;
    final statement = sqlite.statements.remove(_withoutRowLocks(command));
    if (statement != null) sqlite.pendingDisposal.add(statement);
  }

  @override
  Future<void> releaseForgottenOn(TomSqlLink link) async {
    final sqlite = link as _SqliteLink;
    for (final statement in sqlite.pendingDisposal) {
      statement.close();
    }
    sqlite.pendingDisposal.clear();
  }

  /// A SQLite connection is a file handle: it is not lost while it is open.
  @override
  bool isLostConnection(Object error, TomSqlLink link) => !link.connected;

  static const String _beginWrite = "BEGIN IMMEDIATE";
  static const String _beginRead = "BEGIN DEFERRED";

  @override
  String beginStatement({required bool readOnly}) =>
      readOnly ? _beginRead : _beginWrite;

  @override
  String get commitStatement => "COMMIT";

  @override
  String get rollbackStatement => "ROLLBACK";

  /// `:name` placeholders to `?`, one slot per occurrence, with backslashes in
  /// string literals read as SQLite reads them — as themselves.
  @override
  (String, List<String>) toPositional(String namedSql) =>
      SqlPlaceholderScan.toPositional(namedSql, backslashEscapes: false);

  static final RegExp _countingVerb = RegExp(
    r'^\s*(?:INSERT|UPDATE|DELETE|REPLACE)\b',
    caseSensitive: false,
  );

  static final RegExp _insert = RegExp(
    r'^\s*(?:INSERT|REPLACE)\b',
    caseSensitive: false,
  );

  static final RegExp _returning = RegExp(
    r'\bRETURNING\b',
    caseSensitive: false,
  );

  /// [rows] in the driver-neutral form the shared mapper reads.
  ///
  /// Only a row-writing statement reports affected rows — SQLite's change
  /// count is the last write's, which a `SELECT` or a `CREATE` would report
  /// again. The generated key is `RETURNING`'s one integer of one row when the
  /// statement asks for it, else the row id an `INSERT` numbered.
  TomSqlResult _resultOf(_SqliteLink link, String command, sq.ResultSet rows) {
    final columns = rows.columnNames;
    final index = <String, int>{
      for (var i = 0; i < columns.length; i++) columns[i].toLowerCase(): i,
    };
    final counts = _countingVerb.hasMatch(command);
    final affected = counts ? link.database.updatedRows : 0;
    int? generatedId;
    if (_insert.hasMatch(command) && affected > 0) {
      if (_returning.hasMatch(command)) {
        if (rows.rows.length == 1 &&
            columns.length == 1 &&
            rows.rows.single.single is int) {
          generatedId = rows.rows.single.single as int;
        }
      } else {
        generatedId = link.database.lastInsertRowId;
      }
    }
    return TomSqlResultValues(
      columns: columns,
      rows: [for (final row in rows.rows) _SqliteRow(row, index)],
      affectedRows: affected,
      generatedId: generatedId,
      caseInsensitiveColumns: true,
    );
  }

  // ---------------------------------------------------------------------------
  // Session locks
  // ---------------------------------------------------------------------------

  /// The session locks this isolate holds, by `<file>#<name>`: the lock
  /// file's handle, or `null` for an in-memory database's.
  static final Map<String, RandomAccessFile?> _sessionLocks = {};

  /// Takes the lock [name] when no session of this isolate holds it and —
  /// for a file database — no other process holds its lock file. The lock
  /// is not the connection's: [link] is not used.
  @override
  Future<bool> tryLockOn(TomSqlLink link, String name) async {
    final key = '$databaseFile#$name';
    if (_sessionLocks.containsKey(key)) return false;
    if (isMemory) {
      _sessionLocks[key] = null;
      return true;
    }
    final directory = Directory('$databaseFile.locks')
      ..createSync(recursive: true);
    final file = await File(
      '${directory.path}${Platform.pathSeparator}${_lockFileName(name)}',
    ).open(mode: FileMode.append);
    try {
      await file.lock(FileLock.exclusive);
    } on FileSystemException {
      await file.close();
      return false;
    }
    _sessionLocks[key] = file;
    return true;
  }

  @override
  Future<void> unlockOn(TomSqlLink link, String name) async {
    final file = _sessionLocks.remove('$databaseFile#$name');
    if (file == null) return;
    try {
      await file.unlock();
    } finally {
      await file.close();
    }
  }

  /// A lock file's name: the lock's name as a 64-bit FNV-1a hash, so any name
  /// is a file name.
  static String _lockFileName(String name) {
    var hash = 0xcbf29ce484222325;
    for (final unit in utf8.encode(name)) {
      hash ^= unit;
      // An int is 64 bits on every platform this driver runs on, so the
      // product wraps as FNV-1a's arithmetic modulo 2^64 does.
      hash *= 0x100000001b3;
    }
    return '${hash.toUnsigned(64).toRadixString(16).padLeft(16, '0')}.lock';
  }

  /// The integer settings, as strings an environment substitution yields,
  /// folded like the shared ones.
  @override
  Map<String, dynamic> normalizeSettings(Map<String, dynamic> settings) {
    final normalized = super.normalizeSettings(settings);
    final raw = normalized['busyTimeoutMs'];
    if (raw is! String) return normalized;
    final parsed = int.tryParse(raw.trim());
    if (parsed == null) {
      throw datasourceException(
        "error.initialize.invalid_integer",
        "$driverLabel: configured busyTimeoutMs '$raw' is not a valid "
            "integer.",
        parameters: {"setting": 'busyTimeoutMs', "value": raw},
      );
    }
    return {...normalized, 'busyTimeoutMs': parsed};
  }

  @override
  void bindSettings(Map<String, dynamic> settings) =>
      tomReflectionInfo.setValues<SqliteDatasource>(this, settings);
}
