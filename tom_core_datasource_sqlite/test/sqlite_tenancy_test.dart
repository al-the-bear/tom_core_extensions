/// Tenancy on a SQLite file: the SQL tenant registry with its attributes and
/// a purged tenant's kept record, shared tenants side by side in the one
/// schema, and schema isolation refused.
library;

import 'dart:async';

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

  group('tenancy on a SQLite file', () {
    final db = suiteDatabase();
    late TomDataSourceInfo base;

    setUpAll(() async {
      base = await db.register();
      await TomTestDatabase.execute(base.datasource, sqliteTenantNoteDdl);
    });

    tearDownAll(() async {
      await TomTenancy.reset();
      await TomDataSourceInfo.closeAll();
    });

    setUp(() async {
      await TomTenancy.reset();
      await TomSqlTenantRegistry.named(sqliteTestDatasource).deleteAll();
      await base.datasource.executeCommand('DELETE FROM lite_tenant_note');
    });

    test('STN-01: the registry keeps every field, attributes included, and a '
        'purged record', () async {
      final registry = TomSqlTenantRegistry.named(sqliteTestDatasource);
      final at = DateTime.utc(2030, 4, 5, 6, 7, 8, 9, 10);
      await registry.put(
        TomTenantRecord(
          id: 'acme',
          name: 'Acme',
          status: TomTenantStatus.provisioning,
          migrated: const {'sqlite_test/app': 3},
          createdAt: at,
          updatedAt: at,
          attributes: const {
            'displayName': 'Acme Corp',
            'policy': {
              'realms': 2,
              'storage': ['directory'],
            },
          },
        ),
      );
      final read = (await registry.find('acme'))!;
      expect(read.name, 'Acme');
      expect(read.migrated, {'sqlite_test/app': 3});
      expect(read.createdAt, at);
      expect(read.attributes, {
        'displayName': 'Acme Corp',
        'policy': {
          'realms': 2,
          'storage': ['directory'],
        },
      });
      final later = at.add(const Duration(hours: 1));
      await registry.setAttributes('acme', {'realms': 4}, at: later);
      await registry.setStatus('acme', TomTenantStatus.purged, at: later);
      final purged = (await registry.find('acme'))!;
      expect(purged.status, TomTenantStatus.purged);
      expect(purged.attributes, {'realms': 4});
      expect(purged.updatedAt, later);
    });

    test(
      'STN-02: shared tenants read and write their own rows of one table; '
      'a purge that keeps the record deletes the rows and answers purged',
      () async {
        final tenancy = TomTenancy(
          tenants: [
            TomTenant('acme', isolation: TomTenantIsolation.shared),
            TomTenant('globex', isolation: TomTenantIsolation.shared),
          ],
          datasources: {sqliteTestDatasource},
          registry: TomSqlTenantRegistry.named(sqliteTestDatasource),
        );
        await TomTenancy.install(tenancy);
        final notes = SqliteTenantNoteRepository();
        Future<T> inTenant<T>(String id, FutureOr<T> Function() body) =>
            tenancy.runFor(id, body);

        await inTenant('acme', () async {
          await notes.save(SqliteTenantNote()..text = 'acme 1');
          await notes.save(SqliteTenantNote()..text = 'acme 2');
        });
        final globex = await inTenant(
          'globex',
          () => notes.save(SqliteTenantNote()..text = 'globex 1'),
        );
        expect(globex.tenantId, 'globex');
        expect(
          (await inTenant('acme', notes.findAll)).map((n) => n.text),
          unorderedEquals(['acme 1', 'acme 2']),
        );
        expect((await inTenant('globex', notes.findAll)).map((n) => n.text), [
          'globex 1',
        ]);

        await tenancy.setAttributes('acme', {'displayName': 'Acme'});
        await tenancy.removeTenant('acme');
        final report = await tenancy.purgeTenant(
          'acme',
          force: true,
          keepRecord: true,
        );
        expect(report.deleted['lite_tenant_note'], 2);
        expect(
          (await TomSqlTenantRegistry.named(
            sqliteTestDatasource,
          ).find('acme'))!.status,
          TomTenantStatus.purged,
        );
        expect(await tenancy.attributesOf('acme'), {'displayName': 'Acme'});
        expect((await inTenant('globex', notes.findAll)).map((n) => n.text), [
          'globex 1',
        ], reason: 'the other tenant keeps its rows');
        expect(
          () => tenancy.runFor('acme', () {}),
          _throwsKey('tenancy.tenant.unknown'),
        );
      },
    );

    test('STN-03: schema and database isolation are refused before anything '
        'is provisioned — a SQLite file has one schema', () async {
      final tenancy = TomTenancy(
        tenants: const [],
        datasources: {sqliteTestDatasource},
        createSchemas: true,
      );
      await TomTenancy.install(tenancy);
      await expectLater(
        tenancy.addTenant(
          TomTenant('initech', isolation: TomTenantIsolation.schema),
        ),
        _throwsKey('tenancy.config.isolation_unsupported'),
      );
      await expectLater(
        tenancy.addTenant(
          TomTenant(
            'umbrella',
            isolation: TomTenantIsolation.database,
            datasources: {
              sqliteTestDatasource: {
                'type': 'sqlite',
                'databaseName': SqliteDatasource.memory,
              },
            },
          ),
        ),
        _throwsKey('tenancy.config.isolation_unsupported'),
      );
      expect(tenancy.tenants, isEmpty, reason: 'nothing was served');
      expect(
        await tenancy.registry.all(),
        isEmpty,
        reason: 'nothing was recorded',
      );
    });
  });
}
