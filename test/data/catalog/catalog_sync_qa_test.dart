// QA #36 (SYNC-28): casos límite de «Forzar resincronización» y de la bajada,
// con el servidor falso y el almacén Hive real del rig de la bajada.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'catalog_sync_rig.dart';

void main() {
  late CatalogSyncRig rig;

  setUp(() async {
    rig = await CatalogSyncRig.open();
    rig.server
      ..upsert('cuentas', cuentaJson('h1', nombre: 'Hotel Uno'), log: false)
      ..upsert('piscinas', piscinaJson(1, 'h1'), log: false)
      ..upsert('piscinas', piscinaJson(2, 'h1'), log: false)
      ..upsert('propiedades', propiedadJson(10), log: false)
      ..upsert('tareas', tareaJson(20), log: false)
      ..assign(kUserA, 'h1', log: false);
    expect((await rig.repository.syncAll()).isSuccess, isTrue);
  });

  tearDown(() => rig.close());

  group('falla a mitad de la acción', () {
    test('tras un corte, el siguiente «Forzar» con red baja todo (no queda '
        'trabado ni a medias)', () async {
      rig.server
        ..failingFetches.add('fetchTareas')
        ..upsert('piscinas', piscinaJson(3, 'h1'), log: false);
      expect((await rig.repository.forceResync()).isFailure, isTrue);
      expect(await rig.piscinas(), [1, 2]);

      rig.server.failingFetches.clear();
      final retry = await rig.repository.forceResync();

      expect(retry.isSuccess, isTrue);
      expect(await rig.piscinas(), [1, 2, 3]);
      expect(await rig.cursor, rig.server.currentCursor);
    });

    test('un corte en cada una de las lecturas completas deja el catálogo '
        'intacto', () async {
      const lecturas = [
        'fetchCuentas',
        'fetchPiscinas',
        'fetchPropiedades',
        'fetchAllPropiedadesPiscina',
        'fetchTareas',
        'fetchAllTareasPiscina',
        'fetchMarcas',
        'fetchItems',
        'fetchUnidades',
        'fetchMedicionTipos',
        'fetchPropiedadMediciones',
      ];
      final cursor = await rig.cursor;
      for (final lectura in lecturas) {
        rig.server.failingFetches
          ..clear()
          ..add(lectura);

        final result = await rig.repository.forceResync();

        expect(result.isFailure, isTrue, reason: lectura);
        expect(await rig.hoteles(), ['h1'], reason: lectura);
        expect(await rig.piscinas(), [1, 2], reason: lectura);
        expect(await rig.cursor, cursor, reason: lectura);
        expect(await rig.owner, kUserA, reason: lectura);
      }
    });

    test('tiempo de espera agotado en una lectura completa: no vacía nada',
        () async {
      rig.server.offline = TimeoutException('lento');

      final result = await rig.repository.forceResync();

      expect(result.isFailure, isTrue);
      expect(await rig.piscinas(), [1, 2]);
    });
  });

  group('acciones superpuestas', () {
    test('«Forzar» mientras corre una bajada normal espera su turno y ambos '
        'terminan bien', () async {
      rig.server.upsert('piscinas', piscinaJson(7, 'h1'));
      final normal = rig.repository.syncAll();
      final forzada = rig.repository.forceResync();

      final results = await Future.wait([normal, forzada]);

      expect(results.every((r) => r.isSuccess), isTrue);
      expect(await rig.piscinas(), [1, 2, 7]);
      expect(await rig.cursor, rig.server.currentCursor);
    });

    test('dos «Forzar» seguidos (sin la guarda de la pantalla) no se pisan',
        () async {
      final results = await Future.wait([
        rig.repository.forceResync(),
        rig.repository.forceResync(),
      ]);

      expect(results.every((r) => r.isSuccess), isTrue);
      expect(await rig.hoteles(), ['h1']);
      expect(await rig.piscinas(), [1, 2]);
    });

    test('si la bajada que corría falla, la forzada que esperaba igual corre',
        () async {
      rig.server.pageError = const SocketException('se cayó');
      final normal = rig.repository.syncAll();
      final forzada = rig.repository.forceResync();

      final results = await Future.wait([normal, forzada]);

      expect(results[0].isFailure, isTrue);
      expect(results[1].isSuccess, isTrue);
    });
  });

  group('datos límite', () {
    test('nombres largos, con emoji y acentos sobreviven a «Forzar»', () async {
      final largo = 'Hotel ñandú 🏊‍♂️ ${'x' * 5000}';
      rig.server
        ..upsert('cuentas', cuentaJson('h2', nombre: largo), log: false)
        ..upsert('piscinas', piscinaJson(30, 'h2', nombre: 'Pileta 🌊 «sur»'),
            log: false)
        ..assign(kUserA, 'h2', log: false);

      expect((await rig.repository.forceResync()).isSuccess, isTrue);

      final cuentas = await rig.local.getCuentas();
      expect(cuentas.firstWhere((c) => c.id == 'h2').nombre, largo);
      final piscinas = await rig.local.getPiscinas();
      expect(piscinas.firstWhere((p) => p.id == 30).nombre, 'Pileta 🌊 «sur»');
    });

    test('muchos hoteles y piscinas bajan completos', () async {
      for (var h = 0; h < 120; h++) {
        rig.server.upsert('cuentas', cuentaJson('m$h'), log: false);
        rig.server.assign(kUserA, 'm$h', log: false);
        for (var p = 0; p < 10; p++) {
          rig.server.upsert('piscinas', piscinaJson(1000 + h * 10 + p, 'm$h'),
              log: false);
        }
      }

      expect((await rig.repository.forceResync()).isSuccess, isTrue);

      expect(await rig.hoteles(), hasLength(121));
      expect(await rig.piscinas(), hasLength(1202));
    });

    test('un usuario sin ningún hotel asignado: «Forzar» deja la lista vacía '
        'y sin error (no es un fallo)', () async {
      rig.server.assignments[kUserA]!.clear();

      final result = await rig.repository.forceResync();

      expect(result.isSuccess, isTrue);
      expect(await rig.hoteles(), isEmpty);
    });

    test('un hotel dado de baja en el servidor sale del teléfono', () async {
      rig.server.upsert(
        'cuentas',
        cuentaJson('h1', nombre: 'Hotel Uno', activo: false),
        log: false,
      );

      expect((await rig.repository.forceResync()).isSuccess, isTrue);

      final cuentas = await rig.local.getCuentas();
      expect(cuentas.where((c) => c.id == 'h1' && c.activo), isEmpty);
    });
  });

  group('sin sesión', () {
    test('«Forzar» sin sesión no toca nada y no llama al servidor', () async {
      final before = rig.server.receivedCursors.length;
      rig.user = null;

      final result = await rig.repository.forceResync();

      expect(result.isFailure, isTrue);
      expect(await rig.hoteles(), ['h1']);
      expect(rig.server.receivedCursors.length, before);
    });
  });
}
