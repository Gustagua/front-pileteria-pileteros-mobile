// SYNC-28 (D-23, D-24, D-25, T-20): la bajada de catálogos con el cursor del
// servidor. Servidor falso con registro de cambios y almacén Hive real.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gustagua_core/gustagua_core.dart';

import 'catalog_sync_rig.dart';

void main() {
  late CatalogSyncRig rig;

  setUp(() async {
    rig = await CatalogSyncRig.open();
    // Estado inicial del servidor: el piletero A tiene el hotel h1 con 2
    // piscinas, una propiedad y una tarea.
    rig.server
      ..upsert('cuentas', cuentaJson('h1', nombre: 'Hotel Uno'), log: false)
      ..upsert('piscinas', piscinaJson(1, 'h1'), log: false)
      ..upsert('piscinas', piscinaJson(2, 'h1'), log: false)
      ..upsert('propiedades', propiedadJson(10), log: false)
      ..upsert('tareas', tareaJson(20), log: false)
      ..upsert('propiedades_piscina', propiedadPiscinaJson(1, 10), log: false)
      ..upsert('tareas_piscina', tareaPiscinaJson(1, 20), log: false)
      ..assign(kUserA, 'h1', log: false);
  });

  tearDown(() => rig.close());

  group('primera bajada', () {
    test(
      'sin cursor baja todo, guarda el cursor del servidor y el dueño',
      () async {
        final result = await rig.repository.syncAll();

        expect(result.isSuccess, isTrue);
        expect(await rig.hoteles(), ['h1']);
        expect(await rig.piscinas(), [1, 2]);
        expect(await rig.cursor, rig.server.currentCursor);
        expect(await rig.owner, kUserA);
        expect(rig.server.receivedCursors.first, isNull);
      },
    );

    test(
      'la siguiente bajada manda el cursor guardado, no la hora del teléfono',
      () async {
        await rig.repository.syncAll();
        final cursor = await rig.cursor;

        await rig.repository.syncAll();

        expect(rig.server.receivedCursors.last, cursor);
      },
    );
  });

  group('una lectura fallida no avanza la marca (T-20)', () {
    setUp(() => rig.repository.syncAll());

    test('sin red en la lectura de cambios: el cursor queda y el cambio llega '
        'en la bajada siguiente', () async {
      final before = await rig.cursor;
      rig.server.upsert('piscinas', piscinaJson(3, 'h1'));
      rig.server.pageError = const SocketException('sin red');

      final failed = await rig.repository.syncAll();

      expect(failed.isFailure, isTrue);
      expect(failed.error, isA<NetworkFailure>());
      expect(await rig.cursor, before);
      expect(await rig.piscinas(), [1, 2]);

      final retried = await rig.repository.syncAll();

      expect(retried.isSuccess, isTrue);
      expect(await rig.piscinas(), [1, 2, 3]);
      expect(await rig.cursor, rig.server.currentCursor);
    });

    test('tiempo de espera agotado: tampoco avanza', () async {
      final before = await rig.cursor;
      rig.server.upsert('piscinas', piscinaJson(3, 'h1'));
      rig.server.pageError = TimeoutException('lento');

      final failed = await rig.repository.syncAll();

      expect(failed.error, isA<NetworkFailure>());
      expect(await rig.cursor, before);
    });

    test(
      'falla la bajada de lo que cuelga de un hotel asignado: el cursor '
      'no avanza y al reintentar aparece el hotel con sus piscinas',
      () async {
        final before = await rig.cursor;
        rig.server
          ..upsert('cuentas', cuentaJson('h2', nombre: 'Hotel Dos'))
          ..upsert('piscinas', piscinaJson(5, 'h2'))
          ..assign(kUserA, 'h2');
        rig.server.failingFetches.add('fetchPiscinas');

        final failed = await rig.repository.syncAll();

        expect(failed.isFailure, isTrue);
        expect(await rig.cursor, before);
        expect(await rig.hoteles(), ['h1']);

        rig.server.failingFetches.clear();
        final retried = await rig.repository.syncAll();

        expect(retried.isSuccess, isTrue);
        expect(await rig.hoteles(), ['h1', 'h2']);
        expect(await rig.piscinas(), [1, 2, 5]);
      },
    );

    test('un error del servidor (no de red) tampoco lo avanza', () async {
      final before = await rig.cursor;
      rig.server.pageError = StateError('respuesta rara');

      final failed = await rig.repository.syncAll();

      expect(failed.isFailure, isTrue);
      expect(await rig.cursor, before);
    });
  });

  group('páginas', () {
    setUp(() async {
      await rig.repository.syncAll();
      // 1.100 cambios: páginas de 500, 500 y 100.
      for (var id = 100; id < 1200; id++) {
        rig.server.upsert('piscinas', piscinaJson(id, 'h1'));
      }
    });

    test('lee todas las páginas y deja el cursor del final', () async {
      final result = await rig.repository.syncAll();

      expect(result.isSuccess, isTrue);
      expect((await rig.piscinas()).length, 1102);
      expect(await rig.cursor, rig.server.currentCursor);
    });

    test('si falla la segunda página se conserva el avance de la primera y no '
        'se pierde nada', () async {
      final before = rig.server.pageCalls;
      rig.server.failAtCall = before + 2;

      final failed = await rig.repository.syncAll();

      expect(failed.isFailure, isTrue);
      // El servidor entregó los primeros 500 cambios: ese es el cursor.
      expect(await rig.cursor, '500:0');
      expect((await rig.piscinas()).length, 502);

      final retried = await rig.repository.syncAll();

      expect(retried.isSuccess, isTrue);
      expect((await rig.piscinas()).length, 1102);
      expect(await rig.cursor, rig.server.currentCursor);
    });
  });

  group('los borrados y las bajas se aplican (D-24)', () {
    setUp(() => rig.repository.syncAll());

    test('un borrado de piscina la saca, con sus relaciones', () async {
      rig.server.remove('piscinas', {'id': 1});
      rig.server.remove('propiedades_piscina', propiedadPiscinaJson(1, 10));
      rig.server.remove('tareas_piscina', tareaPiscinaJson(1, 20));

      await rig.repository.syncAll();

      expect(await rig.piscinas(), [2]);
      expect(await rig.local.getPropiedadesByPiscina('1'), isEmpty);
      expect(await rig.local.getTareasByPiscina('1'), isEmpty);
    });

    test('borrar una piscina saca también sus relaciones aunque el borrado '
        'de ellas no llegue', () async {
      rig.server.remove('piscinas', {'id': 1}, log: true);

      await rig.repository.syncAll();

      expect(await rig.local.getPropiedadesByPiscina('1'), isEmpty);
      expect(await rig.local.getTareasByPiscina('1'), isEmpty);
    });

    test(
      'dar de baja (activo = false) saca piscina, propiedad y tarea',
      () async {
        rig.server
          ..upsert('piscinas', piscinaJson(2, 'h1', activo: false))
          ..upsert('propiedades', propiedadJson(10, activo: false))
          ..upsert('tareas', tareaJson(20, activo: false));

        await rig.repository.syncAll();

        expect(await rig.piscinas(), [1]);
        expect(await rig.local.getPropiedades(), isEmpty);
        expect(await rig.local.getTareas(), isEmpty);
      },
    );

    test('un hotel que se borra sale del teléfono', () async {
      rig.server.remove('cuentas', {'id': 'h1'});

      await rig.repository.syncAll();

      expect(await rig.hoteles(), isEmpty);
    });

    test('una marca borrada y una modificada', () async {
      rig.server.upsert('marcas', marcaJson(1));
      await rig.repository.syncAll();
      expect((await rig.local.getMarcas()).length, 1);

      rig.server.remove('marcas', {'id': 1});
      await rig.repository.syncAll();
      expect(await rig.local.getMarcas(), isEmpty);
    });

    test('dos veces el mismo cambio es inocuo', () async {
      rig.server.remove('piscinas', {'id': 1});
      await rig.repository.syncAll();
      final cursor = await rig.cursor;

      // Un «bajá todo» vuelve a leer lo ya aplicado.
      rig.server.forceFullNext = true;
      final again = await rig.repository.syncAll();

      expect(again.isSuccess, isTrue);
      expect(await rig.piscinas(), [2]);
      expect(await rig.cursor, isNot(isNull));
      expect(cursor, isNotNull);
    });
  });

  group('hoteles y asignaciones (D-24)', () {
    setUp(() => rig.repository.syncAll());

    test('asignar un hotel nuevo trae el hotel y sus piscinas, que no se '
        'vuelven a emitir', () async {
      // Las piscinas del hotel existían antes de la asignación: solo se
      // registra la asignación.
      rig.server
        ..upsert('cuentas', cuentaJson('h2', nombre: 'Hotel Dos'), log: false)
        ..upsert('piscinas', piscinaJson(7, 'h2'), log: false)
        ..upsert('piscinas', piscinaJson(8, 'h2'), log: false)
        ..upsert('tareas_piscina', tareaPiscinaJson(7, 20), log: false)
        ..assign(kUserA, 'h2');

      final result = await rig.repository.syncAll();

      expect(result.isSuccess, isTrue);
      expect(await rig.hoteles(), ['h1', 'h2']);
      expect(await rig.piscinas(), [1, 2, 7, 8]);
      expect((await rig.local.getTareasByPiscina('7')).length, 1);
    });

    test('quitar la asignación saca el hotel y sus piscinas', () async {
      rig.server.unassign(kUserA, 'h1');

      await rig.repository.syncAll();

      expect(await rig.hoteles(), isEmpty);
      expect(await rig.piscinas(), isEmpty);
    });

    test('una asignación de otro usuario no dispara nada', () async {
      rig.server.assign(kUserB, 'h1');
      final calls = rig.remote.fetchCalls['fetchCuentas'] ?? 0;

      await rig.repository.syncAll();

      expect(rig.remote.fetchCalls['fetchCuentas'] ?? 0, calls);
    });
  });

  group('«Forzar resincronización» (D-25)', () {
    setUp(() => rig.repository.syncAll());

    test('sin red no vacía el catálogo ni toca el cursor', () async {
      final cursor = await rig.cursor;
      rig.server.offline = const SocketException('modo avión');

      final result = await rig.repository.forceResync();

      expect(result.isFailure, isTrue);
      expect(result.error, isA<NetworkFailure>());
      expect(await rig.hoteles(), ['h1']);
      expect(await rig.piscinas(), [1, 2]);
      expect(await rig.cursor, cursor);
    });

    test(
      'si se corta a mitad de la descarga tampoco toca lo que hay',
      () async {
        final cursor = await rig.cursor;
        rig.server.failingFetches.add('fetchUnidades'); // casi al final

        final result = await rig.repository.forceResync();

        expect(result.isFailure, isTrue);
        expect(await rig.hoteles(), ['h1']);
        expect(await rig.piscinas(), [1, 2]);
        expect(await rig.local.getPropiedades(), hasLength(1));
        expect(await rig.cursor, cursor);
      },
    );

    test('con red baja todo de cero y reemplaza al final', () async {
      // El servidor cambió sin que el teléfono se enterara (sin registro).
      rig.server
        ..remove('piscinas', {'id': 2}, log: false)
        ..upsert('piscinas', piscinaJson(9, 'h1'), log: false);

      final result = await rig.repository.forceResync();

      expect(result.isSuccess, isTrue);
      expect(await rig.piscinas(), [1, 9]);
      expect(await rig.cursor, rig.server.currentCursor);
      expect(rig.server.receivedCursors.contains(null), isTrue);
    });

    test(
      '«forzar» ignora el cursor guardado y sigue desde el del servidor',
      () async {
        await rig.repository.forceResync();

        final cursors = rig.server.receivedCursors;
        expect(cursors[cursors.length - 2], isNull);
        expect(cursors.last, rig.server.currentCursor);
      },
    );
  });

  group('cambiar de usuario descarta el catálogo anterior', () {
    setUp(() async {
      rig.server
        ..upsert('cuentas', cuentaJson('h9', nombre: 'Hotel de B'), log: false)
        ..upsert('piscinas', piscinaJson(90, 'h9'), log: false)
        ..assign(kUserB, 'h9', log: false);
      await rig.repository.syncAll();
    });

    test('lo bajado se guarda con su dueño', () async {
      expect(await rig.owner, kUserA);
    });

    test('al entrar otro usuario se descarta lo del anterior y baja lo suyo '
        'desde cero (sin usar el cursor del anterior)', () async {
      final cursorOfA = await rig.cursor;
      final sentBefore = rig.server.receivedCursors.length;
      rig.user = kUserB;

      final result = await rig.repository.syncAll();

      expect(result.isSuccess, isTrue);
      expect(await rig.hoteles(), ['h9']);
      expect(await rig.piscinas(), [90]);
      expect(await rig.owner, kUserB);
      // Lo primero que le pidió al servidor para B fue «todo», sin el cursor de A.
      expect(rig.server.receivedCursors[sentBefore], isNull);
      expect(cursorOfA, isNotNull);
    });

    test('si no hay red, el catálogo de A no se le muestra a B', () async {
      rig.user = kUserB;
      rig.server.offline = const SocketException('sin red');

      final result = await rig.repository.syncAll();

      expect(result.isFailure, isTrue);
      expect(await rig.hoteles(), isEmpty);
      expect(await rig.repository.hasMinimalLocalData(), isFalse);
    });

    test('hasMinimalLocalData descarta lo de otro usuario antes de decir que '
        'hay datos', () async {
      expect(await rig.repository.hasMinimalLocalData(), isTrue);

      rig.user = kUserB;

      expect(await rig.repository.hasMinimalLocalData(), isFalse);
      expect(await rig.piscinas(), isEmpty);
    });

    test('el mismo usuario que vuelve conserva su catálogo', () async {
      rig.user = kUserA;

      expect(await rig.repository.hasMinimalLocalData(), isTrue);
    });

    test('si el usuario cambia a mitad de la descarga, no se guarda nada de '
        'la sesión anterior', () async {
      rig.server.forceFullNext = true;
      rig.server.beforeFetch = (name) {
        if (name == 'fetchPiscinas') rig.user = kUserB;
      };

      final result = await rig.repository.syncAll();

      expect(result.isFailure, isTrue);
      expect(result.error, isA<AuthFailure>());
      // Nada se reemplazó: sigue lo que había.
      expect(await rig.hoteles(), ['h1']);
      expect(await rig.piscinas(), [1, 2]);
    });
  });

  group('datos de una versión vieja de la app (sin dueño ni cursor)', () {
    test('se conservan para usarlos sin red, y la primera bajada completa los '
        'reemplaza', () async {
      await rig.local.saveCuentas([Cuenta.fromJson(cuentaJson('h1'))]);
      // Una piscina que el servidor ya no tiene.
      await rig.local.savePiscinas([Piscina.fromJson(piscinaJson(77, 'h1'))]);
      expect(await rig.repository.hasMinimalLocalData(), isTrue);
      expect(await rig.owner, isNull);

      final result = await rig.repository.syncAll();

      expect(result.isSuccess, isTrue);
      expect(await rig.piscinas(), [1, 2]);
      expect(await rig.owner, kUserA);
    });

    test('sin red se siguen usando', () async {
      await rig.local.saveCuentas([Cuenta.fromJson(cuentaJson('h1'))]);
      await rig.local.savePiscinas([Piscina.fromJson(piscinaJson(77, 'h1'))]);
      rig.server.offline = const SocketException('sin red');

      final result = await rig.repository.syncAll();

      expect(result.isFailure, isTrue);
      expect(await rig.piscinas(), [77]);
    });
  });

  group('cambio ilegible', () {
    test('no se saltea: se baja todo y el cursor avanza', () async {
      await rig.repository.syncAll();
      rig.server
        ..upsert('piscinas', piscinaJson(3, 'h1'))
        ..recordBroken('piscinas');

      final result = await rig.repository.syncAll();

      expect(result.isSuccess, isTrue);
      expect(await rig.piscinas(), [1, 2, 3]);
      expect(await rig.cursor, rig.server.currentCursor);
    });
  });

  group('una bajada a la vez', () {
    test('dos pedidos juntos comparten la misma bajada', () async {
      final a = rig.repository.syncAll();
      final b = rig.repository.syncAll();

      final results = await Future.wait([a, b]);

      expect(results.every((r) => r.isSuccess), isTrue);
      expect(rig.server.receivedCursors.where((c) => c == null).length, 1);
    });

    test('sin sesión no baja nada', () async {
      rig.user = null;

      final result = await rig.repository.syncAll();

      expect(result.isFailure, isTrue);
      expect(result.error, isA<AuthFailure>());
      expect(rig.server.receivedCursors, isEmpty);
    });
  });

  group('invalidar un catálogo', () {
    test('deja la próxima bajada como completa (lo borrado no vuelve por '
        'cambios)', () async {
      await rig.repository.syncAll();

      await rig.repository.invalidateCatalog('piscinas');

      expect(await rig.cursor, isNull);
      expect(await rig.owner, kUserA);
      await rig.repository.syncAll();
      expect(await rig.piscinas(), [1, 2]);
    });
  });
}
