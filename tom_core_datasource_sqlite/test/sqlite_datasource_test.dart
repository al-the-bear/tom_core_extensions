/// The SQLite driver against SQLite: opening a file from configuration, the
/// values a row is read as, the generated key, transactions, the writers of
/// one file queued without blocking the isolate, and the session locks.
library;

import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_datasource_sqlite/tom_core_datasource_sqlite.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

import 'fixtures.dart';
import 'reflection_root.reflection.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

void main() {
  setUpAll(initializeReflection);

  group('a database file', () {
    final db = suiteDatabase();
    late SqliteDatasource sqlite;

    setUpAll(() async {
      final info = await db.register();
      sqlite = info.datasource as SqliteDatasource;
      await TomTestDatabase.execute(sqlite, sqliteTaskDdl);
    });

    tearDownAll(TomDataSourceInfo.closeAll);

    setUp(() => sqlite.executeCommand('DELETE FROM lite_task'));

    test('SDS-01: opened from configuration as the type "sqlite": the file, '
        'WAL, foreign keys, the busy timeout', () async {
      expect(File(db.sqliteFile).existsSync(), isTrue);
      expect(sqlite.databaseFile, File(db.sqliteFile).absolute.path);
      expect(sqlite.dbSystemName, 'sqlite');
      expect(sqlite.sqlDialect, isA<SqliteSqlDialect>());
      Future<String?> pragma(String name, [String? column]) async =>
          (await sqlite.executeResult(
            'PRAGMA $name',
          )).rows.single.text(column ?? name);
      expect(await pragma('journal_mode'), 'wal');
      expect(await pragma('foreign_keys'), '1');
      expect(await pragma('busy_timeout', 'timeout'), '30000');
      expect(sqlite.isOperational(), isTrue);
    });

    test('SDS-02: values are read in the shared text convention; an INSERT '
        'reports its row id and its count', () async {
      final due = DateTime.utc(2030, 1, 2, 3, 4, 5, 6, 7);
      final inserted = await sqlite.executeResult(
        'INSERT INTO lite_task (title, priority, done, weight, due_at) '
        'VALUES (:title, :priority, :done, :weight, :due)',
        {
          'title': "it's \\ here",
          'priority': 3,
          'done': true,
          'weight': 1.5,
          'due': due,
        },
      );
      expect(inserted.affectedRows, 1);
      expect(inserted.generatedId, isPositive);
      final row = (await sqlite.executeResult(
        'SELECT id, title, priority, done, weight, due_at AS dueAt, '
        'NULL AS absent FROM lite_task',
      )).rows.single;
      expect(row.text('ID'), '${inserted.generatedId}');
      expect(row.text('title'), "it's \\ here");
      expect(row.text('priority'), '3');
      expect(row.boolean('done'), isTrue);
      expect(row.text('weight'), '1.5');
      expect(parseSqlInstant(row.temporalText('dueat')!), due);
      expect(row.text('absent'), isNull);

      final select = await sqlite.executeResult(
        'SELECT COUNT(*) AS n FROM '
        'lite_task',
      );
      expect(select.affectedRows, 0, reason: 'a read changes nothing');
      final returning = await sqlite.executeResult(
        'INSERT INTO lite_task (title) VALUES (:t) RETURNING id',
        {'t': 'second'},
      );
      expect(returning.generatedId, inserted.generatedId! + 1);
      expect(
        await sqlite.executeCommand('UPDATE lite_task SET done = 0'),
        BigInt.two,
      );
    });

    test('SDS-03: a transaction commits or rolls back on its connection; a '
        'read-only one refuses a write', () async {
      await TomTransactionManager.runInTransaction((_) async {
        await sqlite.executeCommand(
          "INSERT INTO lite_task (title) VALUES ('kept')",
        );
      });
      await expectLater(
        TomTransactionManager.runInTransaction((_) async {
          await sqlite.executeCommand(
            "INSERT INTO lite_task (title) VALUES ('undone')",
          );
          throw StateError('undo');
        }),
        throwsA(anything),
      );
      final titles = await sqlite.executeResult(
        'SELECT title FROM lite_task ORDER BY id',
      );
      expect(titles.rows.map((r) => r.text('title')), ['kept']);

      await expectLater(
        TomTransactionManager.runInTransaction(
          (_) => sqlite.executeCommand(
            "INSERT INTO lite_task (title) VALUES ('read-only')",
          ),
          isReadOnly: true,
        ),
        throwsA(anything),
      );
      // The connection the read-only transaction ran on writes again.
      await sqlite.executeCommand(
        "INSERT INTO lite_task (title) VALUES ('after')",
      );
      expect(
        (await sqlite.executeResult(
          'SELECT COUNT(*) AS n FROM lite_task',
        )).rows.single.text('n'),
        '2',
      );
    });

    test('SDS-04: two write transactions of one isolate queue for the file '
        'without blocking it; a reader reads beside the writer', () async {
      final first = Completer<void>();
      final release = Completer<void>();
      final order = <String>[];
      final a = TomTransactionManager.runInTransaction((_) async {
        await sqlite.executeCommand(
          "INSERT INTO lite_task (title) VALUES ('a')",
        );
        order.add('a wrote');
        first.complete();
        await release.future;
        order.add('a commits');
      });
      await first.future;
      // A transaction begins with its first statement.
      final b = TomTransactionManager.runInTransaction((_) async {
        await sqlite.executeCommand(
          "INSERT INTO lite_task (title) VALUES ('b')",
        );
        order.add('b wrote');
      });
      // The isolate is free: this read runs while A holds the file.
      final seen = await sqlite.executeResult(
        'SELECT COUNT(*) AS n FROM lite_task',
      );
      expect(seen.rows.single.text('n'), '0', reason: 'A has not committed');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(order, ['a wrote'], reason: 'B waits for A at its BEGIN');
      release.complete();
      await Future.wait([a, b]);
      expect(order, ['a wrote', 'a commits', 'b wrote']);
      expect(
        (await sqlite.executeResult(
          'SELECT COUNT(*) AS n FROM lite_task',
        )).rows.single.text('n'),
        '2',
      );
    });

    test('SDS-05: FOR UPDATE is dropped, REGEXP is Dart\'s', () async {
      await sqlite.executeCommand(
        "INSERT INTO lite_task (title) VALUES ('alpha'), ('beta')",
      );
      final locked = await TomTransactionManager.runInTransaction(
        (_) => sqlite.executeResult(
          "SELECT title FROM lite_task WHERE title = 'alpha' FOR UPDATE",
        ),
      );
      expect(locked.rows.single.text('title'), 'alpha');
      final matched = await sqlite.executeResult(
        "SELECT title FROM lite_task WHERE title REGEXP '^b.t'",
      );
      expect(matched.rows.single.text('title'), 'beta');
    });

    test('SDS-06: a session lock is held in this isolate and in its lock '
        'file; a second taker waits, then gives up', () async {
      final held = Completer<void>();
      final done = Completer<void>();
      final holder = sqlite.withSessionLock('migrate', () async {
        held.complete();
        // Re-entrant within its own zone.
        await sqlite.withSessionLock('migrate', () async {});
        await done.future;
      });
      await held.future;
      expect(Directory('${sqlite.databaseFile}.locks').existsSync(), isTrue);
      await expectLater(
        sqlite.withSessionLock(
          'migrate',
          () async {},
          wait: const Duration(milliseconds: 200),
          poll: const Duration(milliseconds: 20),
        ),
        _throwsKey('error.datasource.session_lock_timeout'),
      );
      expect(await sqlite.withSessionLock('other', () async => 'free'), 'free');
      done.complete();
      await holder;
      expect(
        await sqlite.withSessionLock('migrate', () async => 'again'),
        'again',
      );
    });

    test('SDS-07: a writer that waits longer than the busy timeout is '
        'refused; the writers after it go on', () async {
      final sibling = SqliteDatasource()
        ..databaseName = db.sqliteFile
        ..busyTimeoutMs = 100;
      await sibling.connect();
      addTearDown(sibling.close);
      final hold = Completer<void>();
      final holding = Completer<void>();
      final a = TomTransactionManager.runInTransaction((_) async {
        await sqlite.executeCommand(
          "INSERT INTO lite_task (title) VALUES ('held')",
        );
        holding.complete();
        await hold.future;
      });
      await holding.future;
      // The shared statement path reports the driver's refusal as its root.
      await expectLater(
        sibling.executeCommand("INSERT INTO lite_task (title) VALUES ('late')"),
        throwsA(
          isA<TomServerException>().having(
            (e) => (e.rootException as TomServerException?)?.key,
            'root key',
            'error.datasource.sqlite.busy',
          ),
        ),
      );
      hold.complete();
      await a;
      await sibling.executeCommand(
        "INSERT INTO lite_task (title) VALUES ('next')",
      );
      final titles = await sqlite.executeResult(
        'SELECT title FROM lite_task ORDER BY id',
      );
      expect(titles.rows.map((r) => r.text('title')), ['held', 'next']);
    });
  });

  group('settings', () {
    test('SDS-08: an in-memory database is held on one connection', () async {
      final memory = SqliteDatasource()..databaseName = SqliteDatasource.memory;
      await memory.connect();
      addTearDown(memory.close);
      expect(memory.poolMaxSize, 1);
      await memory.executeCommand('CREATE TABLE t (a INTEGER)');
      await TomTransactionManager.runInTransaction(
        (_) => memory.executeCommand('INSERT INTO t VALUES (1)'),
      );
      expect(
        (await memory.executeResult('SELECT a FROM t')).rows.single.text('a'),
        '1',
      );
      expect(await memory.withSessionLock('x', () async => 'locked'), 'locked');
    });

    test('SDS-09: integer settings may be strings; an unknown journal mode '
        'is refused', () async {
      final file =
          '${Directory.systemTemp.path}/tom_sqlite_settings_'
          '${DateTime.now().microsecondsSinceEpoch}.sqlite';
      addTearDown(() {
        for (final suffix in ['', '-wal', '-shm']) {
          final f = File('$file$suffix');
          if (f.existsSync()) f.deleteSync();
        }
      });
      final configured = SqliteDatasource();
      await configured.initialize({
        'databaseName': file,
        'busyTimeoutMs': '1500',
        'journalMode': 'delete',
        'poolMaxSize': '2',
      });
      addTearDown(configured.close);
      expect(configured.busyTimeoutMs, 1500);
      expect(configured.poolMaxSize, 2);
      expect(
        (await configured.executeResult(
          'PRAGMA journal_mode',
        )).rows.single.text('journal_mode'),
        'delete',
      );

      await expectLater(
        SqliteDatasource().initialize({
          'databaseName': file,
          'busyTimeoutMs': 'soon',
        }),
        _throwsKey('error.initialize.invalid_integer'),
      );

      final wrong = SqliteDatasource()
        ..databaseName = file
        ..journalMode = 'sideways';
      await expectLater(
        wrong.connect(),
        _throwsKey('error.initialize.invalid_journal_mode'),
      );
    });
  });
}
