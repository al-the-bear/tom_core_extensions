/// tom_core_server's framework on SQLite: a repository, the reference
/// migrations in SQLite's words applied by the migration orchestrator, the
/// tables the stores create on first use, and the job queue working on them —
/// each schema checked against the framework's declarations — and the
/// versioning table's down script checksum, added to a table written before it
/// and checked by a rollback.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

import 'fixtures.dart';
import 'reflection_root.reflection.dart';

void main() {
  setUpAll(initializeReflection);

  group('the framework on a SQLite file', () {
    final db = suiteDatabase();
    late TomDataSourceInfo dsi;
    final check = TomFrameworkSchemaCheck();

    setUpAll(() async {
      dsi = await db.register();
      await TomTestDatabase.execute(dsi.datasource, sqliteTaskDdl);
    });

    tearDownAll(TomDataSourceInfo.closeAll);

    test(
      'SFW-01: a repository saves, finds, queries, updates and deletes',
      () async {
        final tasks = SqliteTaskRepository();
        final due = DateTime.utc(2031, 5, 6, 7, 8, 9, 10, 11);
        final saved = await tasks.save(
          SqliteTask()
            ..title = 'write the driver'
            ..priority = 2
            ..done = false
            ..weight = 0.25
            ..dueAt = due,
        );
        expect(saved.id, isPositive);
        await tasks.save(
          SqliteTask()
            ..title = 'second'
            ..priority = 5,
        );

        final found = (await tasks.findById(saved.id!))!;
        expect(found.title, 'write the driver');
        expect(found.priority, 2);
        expect(found.done, isFalse);
        expect(found.weight, 0.25);
        expect(found.dueAt, due);

        found
          ..done = true
          ..title = 'driver written';
        await tasks.save(found);
        final again = (await tasks.findById(saved.id!))!;
        expect(again.done, isTrue);
        expect(again.title, 'driver written');

        expect(await tasks.findAll(), hasLength(2));
        await tasks.deleteById(saved.id!);
        expect(await tasks.findById(saved.id!), isNull);
        expect((await tasks.findAll()).single.title, 'second');
      },
    );

    test('SFW-02: the reference migrations apply through the orchestrator, '
        'and build the tables the framework declares', () async {
      final root = referenceMigrationRoot(sqliteTestDatasource, 'tomcore');
      addTearDown(() => root.deleteSync(recursive: true));
      final result = await TomDbMigrations.migrateAll(root.path);
      expect(result.failed, isEmpty, reason: '$result');

      final report = await check.verifyLive(
        dsi.datasource,
        frameworkOwnedTables(),
      );
      expect(report.converged, isTrue, reason: report.describe());

      // Applied once: a second run finds every version recorded.
      final second = await TomDbMigrations.migrateAll(root.path);
      expect(second.failed, isEmpty, reason: '$second');
    });

    test('SFW-03: the tables the stores create on first use are the tables '
        'the framework declares', () async {
      for (final table in [
        defaultJobRunTable,
        defaultLeaseTable,
        defaultSchedulerNodeTable,
        defaultBlobChunkTable,
        defaultBlobManifestTable,
        defaultAddressBlockTable,
      ]) {
        await dsi.datasource.executeCommand('DROP TABLE IF EXISTS $table');
      }
      await TomSqlJobStore(dsi.datasource).ensureSchema();
      await TomSqlLeaseLock(dsi.datasource).ensureSchema();
      await TomSqlSchedulerNodes(
        dsi.datasource,
        nodeId: 'node-a',
        checkinInterval: const Duration(seconds: 5),
      ).ensureSchema();
      await TomDatabaseBlobStore(dsi.datasource).ensureSchema();
      await TomSqlAddressBlockStore(dsi.datasource).ensureSchema();
      final report = await check.verifyLive(dsi.datasource, [
        jobRunTable(defaultJobRunTable),
        leaseTable(defaultLeaseTable),
        schedulerNodeTable(defaultSchedulerNodeTable),
        blobManifestTable(defaultBlobManifestTable),
        blobChunkTable(defaultBlobChunkTable),
        addressBlockTable(defaultAddressBlockTable),
      ]);
      expect(report.converged, isTrue, reason: report.describe());
    });

    test(
      'SFW-07: an address block is kept in the file across a restart',
      () async {
        var now = DateTime.utc(2030, 5, 6, 7, 8, 9, 10, 11);
        TomAddressBlocks node() => TomAddressBlocks(
          store: TomSqlAddressBlockStore(dsi.datasource),
          clock: () => now,
          cacheFor: Duration.zero,
        );
        await TomSqlAddressBlockStore(dsi.datasource).deleteAll();
        final first = await node().block('198.51.100.9', rule: 'burst');
        final restarted = node();
        expect(await restarted.blockedUntil('198.51.100.9'), first.until);
        expect((await restarted.list()).single.blockedAt, first.blockedAt);
        now = first.until;
        expect((await restarted.block('198.51.100.9')).count, 2);
        expect(await node().lift('198.51.100.9'), isTrue);
        expect(await restarted.list(), isEmpty);
      },
    );

    test(
      'SFW-04: the job queue numbers its runs and claims each once',
      () async {
        final store = TomSqlJobStore(dsi.datasource);
        await store.deleteAll();
        final now = DateTime.utc(2030, 1, 1, 12);
        for (final id in ['one', 'two']) {
          await store.enqueue(
            TomJobRun(
              id: id,
              // Two jobs: one job's runs of one instant are one window, and
              // the queue keeps one run per window.
              jobName: 'job-$id',
              scheduledFor: now,
              runAt: now,
            ),
          );
        }
        final seqs = await (dsi.datasource as TomSqlDatasource).executeResult(
          'SELECT seq FROM $defaultJobRunTable ORDER BY seq',
        );
        expect(seqs.rows.map((r) => int.parse(r.text('seq')!)), [1, 2]);

        final first = await store.claimDue(now, 'node-a');
        expect(first.map((c) => c.run.id), unorderedEquals(['one', 'two']));
        expect(await store.claimDue(now, 'node-b'), isEmpty);
        await store.complete(first.first, now);
        expect(
          (await store.findRun(first.first.run.id))!.state.name,
          'succeeded',
        );
      },
    );

    test('SFW-05: a framework table created before a column was added gains '
        'it when its store creates it', () async {
      await dsi.datasource.executeCommand('DROP TABLE IF EXISTS tom_tenant');
      await TomTestDatabase.execute(dsi.datasource, '''
CREATE TABLE tom_tenant (
  id            VARCHAR(32)  NOT NULL,
  type          VARCHAR(64)  NOT NULL,
  name          VARCHAR(191) NULL,
  isolation     VARCHAR(16)  NULL,
  schema_name   VARCHAR(64)  NULL,
  datasources   TEXT         NULL,
  status        VARCHAR(32)  NOT NULL,
  status_detail TEXT         NULL,
  migrated      TEXT         NULL,
  created_at    DATETIME(6)  NOT NULL,
  updated_at    DATETIME(6)  NOT NULL,
  PRIMARY KEY (id)
)''');
      final registry = TomSqlTenantRegistry(dsi.datasource);
      final at = DateTime.utc(2030, 2, 3);
      await registry.put(
        TomTenantRecord(
          id: 'acme',
          status: TomTenantStatus.active,
          createdAt: at,
          updatedAt: at,
          attributes: const {'plan': 'gold'},
        ),
      );
      expect((await registry.find('acme'))!.attributes, {'plan': 'gold'});
      final report = await check.verifyLive(dsi.datasource, [
        tenantTable(defaultTenantTable),
      ]);
      expect(report.converged, isTrue, reason: report.describe());
    });

    test('SFW-06: a column an existing row cannot fill is refused, not '
        'added', () async {
      const table = 'lite_grown';
      await dsi.datasource.executeCommand('DROP TABLE IF EXISTS $table');
      await TomTestDatabase.execute(
        dsi.datasource,
        'CREATE TABLE $table (id VARCHAR(32) NOT NULL, PRIMARY KEY (id))',
      );
      await expectLater(
        TomFrameworkTable(
          name: table,
          origin: 'test',
          kind: TomTableKind.system,
          columns: const [
            TomFrameworkColumn('id', 'VARCHAR(32)'),
            TomFrameworkColumn('owner', 'VARCHAR(64)'),
          ],
          primaryKey: const ['id'],
        ).create(dsi.datasource),
        throwsA(
          isA<TomServerException>().having(
            (e) => e.key,
            'key',
            'error.datasource.framework_table.missing_column',
          ),
        ),
      );
    });

    test('SFW-08: the database blob store writes conditionally on a SQLite '
        'file: one creator and one swapper of a version win', () async {
      final store = TomDatabaseBlobStore(dsi.datasource, chunkSize: 4);
      expect(store.supportsConditionalWrites, isTrue);
      final base = await store.putIfAbsent('sfw/k', utf8.encode('base'));
      await expectLater(
        store.putIfAbsent('sfw/k', utf8.encode('again')),
        throwsA(predicate(TomBlobStore.isPreconditionFailed)),
      );
      final outcomes = await Future.wait([
        for (final text in ['left', 'right'])
          store
              .putIfMatch('sfw/k', base, utf8.encode(text))
              .then<Object>((v) => text, onError: (Object e) => e),
      ]);
      expect(outcomes.whereType<String>(), hasLength(1));
      final now = (await store.getVersioned('sfw/k'))!;
      expect(utf8.decode(now.bytes), outcomes.whereType<String>().single);
      await expectLater(
        store.deleteIfMatch('sfw/k', base),
        throwsA(predicate(TomBlobStore.isPreconditionFailed)),
      );
      await store.deleteIfMatch('sfw/k', now.version);
      expect(await store.exists('sfw/k'), isFalse);
      expect(await store.purgeOrphanedChunks(), 0);
    });

    test(
      'SFW-09: the workload replay guard on a SQLite file: a proof one '
      'node accepted refused by another, one of four racing claims wins, a '
      'lapsed record refuses nothing, the table is the declared one',
      () async {
        await dsi.datasource.executeCommand(
          'DROP TABLE IF EXISTS $defaultWorkloadProofTable',
        );
        var now = DateTime.utc(2030, 1, 1, 12);
        TomSqlWorkloadReplayGuard node() =>
            TomSqlWorkloadReplayGuard(dsi.datasource, clock: () => now);
        final notAfter = now.add(const Duration(minutes: 10));
        expect(await node().claim('aws:sig-1', notAfter), isTrue);
        expect(await node().claim('aws:sig-1', notAfter), isFalse);
        final race = await Future.wait([
          for (var i = 0; i < 4; i++) node().claim('aws:race', notAfter),
        ]);
        expect(race.where((won) => won), hasLength(1), reason: '$race');
        now = notAfter;
        final next = now.add(const Duration(minutes: 10));
        expect(await node().claim('aws:sig-1', next), isTrue);
        expect(await node().claim('aws:sig-1', next), isFalse);
        expect(await node().expire(), 1, reason: 'aws:race lapsed');
        final report = await check.verifyLive(dsi.datasource, [
          workloadProofTable(defaultWorkloadProofTable),
        ]);
        expect(report.converged, isTrue, reason: report.describe());
      },
    );

    test('SFW-11: the SAML sign-on store on a SQLite file: a sign-on written '
        'over, found by session and by NameID, forgotten with its session, the '
        'table is the declared one', () async {
      await dsi.datasource.executeCommand(
        'DROP TABLE IF EXISTS $defaultSamlParticipantTable',
      );
      final store = TomSqlSamlParticipants.over(dsi.datasource);
      const issuer = TomOidcIssuer(
        tenant: '',
        segment: 'lite',
        issuer: 'https://idp.test/t/lite',
      );
      TomSamlParticipant signOn(String session, String sp, String index) =>
          TomSamlParticipant(
            sessionId: session,
            serviceProvider: sp,
            nameId: 'alice@$sp',
            nameIdFormat: TomSamlNameIdFormat.emailAddress,
            sessionIndex: index,
            subject: 'alice',
          );
      await store.record(issuer, signOn('s1', 'sp-a', 'i1'));
      await store.record(issuer, signOn('s1', 'sp-a', 'i2'));
      await store.record(issuer, signOn('s1', 'sp-b', 'i3'));
      await store.record(issuer, signOn('s2', 'sp-a', 'i4'));

      final ofS1 = await store.ofSession(issuer, 's1');
      expect([for (final p in ofS1) p.serviceProvider], ['sp-a', 'sp-b']);
      expect(ofS1.first.sessionIndex, 'i2', reason: 'written over');
      expect(ofS1.first.nameIdFormat, TomSamlNameIdFormat.emailAddress);
      final named = await store.byNameId(issuer, 'sp-a', 'alice@sp-a');
      expect({for (final p in named) p.sessionId}, {'s1', 's2'});

      await store.forgetSession('s1');
      expect(await store.ofSession(issuer, 's1'), isEmpty);
      expect(await store.ofSession(issuer, 's2'), hasLength(1));

      final report = await check.verifyLive(dsi.datasource, [
        samlParticipantTable(defaultSamlParticipantTable),
      ]);
      expect(report.converged, isTrue, reason: report.describe());
      await store.deleteAll();
    });

    test('SFW-10: a versioning table written before the down script '
        'checksum gains the column, records the down scripts, and a rollback '
        'refuses a down script edited since', () async {
      const schema = 'lite_rb';
      final table = '${schema}_versioning';
      for (final t in [table, 'lite_rb_one', 'lite_rb_two']) {
        await dsi.datasource.executeCommand('DROP TABLE IF EXISTS $t');
      }
      // The versioning table as the adaptor wrote it before the column.
      await dsi.datasource.executeCommand('''
CREATE TABLE $table (
  installedRank INTEGER PRIMARY KEY AUTOINCREMENT,
  version INTEGER NOT NULL DEFAULT -1,
  description VARCHAR(500) NOT NULL DEFAULT '',
  script TEXT NOT NULL DEFAULT '',
  checksum VARCHAR(200) NOT NULL DEFAULT '',
  installedBy VARCHAR(63) NOT NULL DEFAULT '',
  installedOn DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  executionTimeMs INTEGER NOT NULL DEFAULT 0,
  success INTEGER NOT NULL DEFAULT 0
)''');
      final root = Directory.systemTemp.createTempSync('lite_rollback_');
      addTearDown(() => root.deleteSync(recursive: true));
      final dir = Directory('${root.path}/system/$sqliteTestDatasource/$schema')
        ..createSync(recursive: true);
      void file(String name, String sql) =>
          File('${dir.path}/$name').writeAsStringSync(
            name.contains('.down.') ? sql : '-- tom:expand\n$sql',
          );
      file('[0]-create_one.sql', 'CREATE TABLE lite_rb_one (id INTEGER);');
      file('[0]-create_one.down.sql', 'DROP TABLE lite_rb_one;');
      file('[1]-create_two.sql', 'CREATE TABLE lite_rb_two (id INTEGER);');
      file('[1]-create_two.down.sql', 'DROP TABLE lite_rb_two;');

      TomDbMigrations.resetRuns();
      final result = await TomDbMigrations.migrateAll(root.path);
      expect(result.failed, isEmpty, reason: '$result');
      final recorded = await dsi.datasource.executeQuery<TomDbVersion>(
        'SELECT installedRank, version, description, checksum, downChecksum, '
        'installedBy, installedOn, executionTimeMs, success, script '
        'FROM $table ORDER BY installedRank',
      );
      expect(recorded.map((v) => v.downChecksum), [
        TomSqlMigrationAdaptor.checksumOf('DROP TABLE lite_rb_one;'),
        TomSqlMigrationAdaptor.checksumOf('DROP TABLE lite_rb_two;'),
      ]);

      file('[1]-create_two.down.sql', 'DROP TABLE lite_rb_one;');
      await expectLater(
        TomDbMigrations.rollback(
          root.path,
          datasource: sqliteTestDatasource,
          schema: schema,
          toVersion: 0,
        ),
        throwsA(
          isA<TomServerException>().having(
            (e) => e.key,
            'key',
            'sqlite_migration.rollback_migration.down_script_changed',
          ),
        ),
      );
      file('[1]-create_two.down.sql', 'DROP TABLE lite_rb_two;');
      expect(
        await TomDbMigrations.rollback(
          root.path,
          datasource: sqliteTestDatasource,
          schema: schema,
          toVersion: 0,
        ),
        [1],
      );
    });
  });
}
