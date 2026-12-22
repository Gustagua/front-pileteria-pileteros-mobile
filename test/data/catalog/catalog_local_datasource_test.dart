// El almacén local de catálogos (Hive real): cursor y dueño, reemplazo sin
// vaciar, borrado de una piscina con sus relaciones y limpieza completa.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/catalog_datasource.dart';
import 'package:gpg/infra/storage/adapters/adapters.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

import 'catalog_sync_rig.dart';

void main() {
  late CatalogSyncRig rig;

  setUp(() async => rig = await CatalogSyncRig.open());
  tearDown(() => rig.close());

  Piscina piscina(int id, [String cuenta = 'h1']) =>
      Piscina.fromJson(piscinaJson(id, cuenta));

  test(
    'el cursor y el dueño se guardan juntos y sobreviven a cerrar la app',
    () async {
      await rig.local.setSyncMeta(cursor: '812:34', ownerId: kUserA);

      final meta = await rig.local.getSyncMeta();
      expect(meta.cursor, '812:34');
      expect(meta.ownerId, kUserA);

      // «Cerrar y abrir la app»: el adaptador escribe y lee los campos nuevos.
      await Hive.box<SyncStateModel>('sync_state').close();
      final stored = (await Hive.openBox<SyncStateModel>('sync_state')).values;
      expect(stored.single.serverCursor, '812:34');
      expect(stored.single.ownerId, kUserA);
    },
  );

  test('sin nada guardado no hay cursor ni dueño', () async {
    final meta = await rig.local.getSyncMeta();

    expect(meta.cursor, isNull);
    expect(meta.ownerId, isNull);
  });

  test('dejar el cursor en null conserva el dueño', () async {
    await rig.local.setSyncMeta(cursor: '1:0', ownerId: kUserA);

    await rig.local.setSyncMeta(cursor: null, ownerId: kUserA);

    final meta = await rig.local.getSyncMeta();
    expect(meta.cursor, isNull);
    expect(meta.ownerId, kUserA);
  });

  test(
    'la fila de metadatos no se confunde con la fecha de un catálogo',
    () async {
      await rig.local.setSyncMeta(cursor: '1:0', ownerId: kUserA);
      final now = DateTime.utc(2026, 12, 21);

      await rig.local.setLastSyncDate('piscinas', now);

      expect(await rig.local.getLastSyncDate('piscinas'), now);
      expect((await rig.local.getSyncMeta()).cursor, '1:0');
    },
  );

  group('replaceCatalogs', () {
    test('reemplaza lo que trae el snapshot, borra lo que sobra y no toca lo '
        'que no trae', () async {
      await rig.local.savePiscinas([piscina(1), piscina(2)]);
      await rig.local.saveCuentas([Cuenta.fromJson(cuentaJson('h1'))]);

      await rig.local.replaceCatalogs(
        CatalogSnapshot(piscinas: [piscina(2), piscina(3)]),
      );

      expect(
        (await rig.local.getPiscinas()).map((p) => p.id).toList()..sort(),
        [2, 3],
      );
      expect((await rig.local.getCuentas()).single.id, 'h1');
    });

    test(
      'un snapshot vacío vacía el catálogo (el servidor ya no tiene nada)',
      () async {
        await rig.local.savePiscinas([piscina(1)]);

        await rig.local.replaceCatalogs(const CatalogSnapshot(piscinas: []));

        expect(await rig.local.getPiscinas(), isEmpty);
      },
    );

    test('reemplaza las relaciones con su clave compuesta', () async {
      await rig.local.savePropiedadesPiscina([
        PropiedadPiscina.fromJson(propiedadPiscinaJson(1, 10)),
        PropiedadPiscina.fromJson(propiedadPiscinaJson(1, 11)),
      ]);

      await rig.local.replaceCatalogs(
        CatalogSnapshot(
          propiedadesPiscina: [
            PropiedadPiscina.fromJson(propiedadPiscinaJson(1, 11)),
            PropiedadPiscina.fromJson(propiedadPiscinaJson(2, 10)),
          ],
        ),
      );

      final left = [
        ...await rig.local.getPropiedadesByPiscina('1'),
        ...await rig.local.getPropiedadesByPiscina('2'),
      ].map((p) => '${p.piscinaId}_${p.propiedadId}').toList()..sort();
      expect(left, ['1_11', '2_10']);
    });
  });

  group('deletePiscina', () {
    test('saca la piscina y solo sus relaciones', () async {
      await rig.local.savePiscinas([piscina(1), piscina(2)]);
      await rig.local.savePropiedadesPiscina([
        PropiedadPiscina.fromJson(propiedadPiscinaJson(1, 10)),
        PropiedadPiscina.fromJson(propiedadPiscinaJson(2, 10)),
      ]);
      await rig.local.saveTareasPiscina([
        TareaPiscina.fromJson(tareaPiscinaJson(1, 20)),
        TareaPiscina.fromJson(tareaPiscinaJson(2, 20)),
      ]);

      await rig.local.deletePiscina(1);

      expect((await rig.local.getPiscinas()).single.id, 2);
      expect(await rig.local.getPropiedadesByPiscina('1'), isEmpty);
      expect(await rig.local.getPropiedadesByPiscina('2'), hasLength(1));
      expect(await rig.local.getTareasByPiscina('1'), isEmpty);
      expect(await rig.local.getTareasByPiscina('2'), hasLength(1));
    });
  });

  test('clearAll limpia también los hoteles, el cursor y el dueño', () async {
    await rig.local.saveCuentas([Cuenta.fromJson(cuentaJson('h1'))]);
    await rig.local.savePiscinas([piscina(1)]);
    await rig.local.setSyncMeta(cursor: '1:0', ownerId: kUserA);

    await rig.local.clearAll();

    expect(await rig.local.getCuentas(), isEmpty);
    expect(await rig.local.getPiscinas(), isEmpty);
    final meta = await rig.local.getSyncMeta();
    expect(meta.cursor, isNull);
    expect(meta.ownerId, isNull);
    expect(await rig.local.hasMinimalCatalog(), isFalse);
  });
}
