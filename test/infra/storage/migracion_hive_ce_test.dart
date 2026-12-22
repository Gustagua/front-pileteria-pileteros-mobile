// test/infra/storage/migracion_hive_ce_test.dart
//
// SYNC-43 (mobile#45, G-28): pasar de Hive 2.2.3 a hive_ce no puede perder lo
// que el teléfono ya tiene guardado: la cola pendiente, los borradores, el
// estado de los catálogos y las marcas.
//
// Los boxes de `test/fixtures/hive2/` los escribió Hive 2.2.3 con los
// adaptadores de antes del cambio (cómo se regeneran: `tool/hive2_fixtures`).
// Acá se abren con hive_ce, que es lo que corre la app tras actualizar.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/core/di/hive_adapters.dart';
import 'package:gpg/infra/storage/adapters/adapters.dart';
import 'package:gpg/infra/storage/hive_boxes.dart';
import 'package:gpg/infra/sync/store/hive_job_store.dart';
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';

/// La clave con la que `tool/hive2_fixtures` cifró `encrypted_credentials`.
final List<int> _claveDePrueba = List<int>.generate(32, (i) => i * 7 % 256);

void main() {
  late Directory dir;

  setUpAll(registerHiveAdapters);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('migracion_hive_ce_');
    // El teléfono ya tenía estos archivos: se copian como estaban.
    for (final f in Directory('test/fixtures/hive2').listSync().whereType<File>()) {
      await f.copy('${dir.path}/${f.uri.pathSegments.last}');
    }
    Hive.init(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('hay fixtures de todos los boxes que la app abre con datos', () {
    final nombres = dir
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .toSet();
    expect(
      nombres,
      containsAll([
        'report_drafts_box.hive',
        'sync_jobs_box.hive',
        'sync_state.hive',
        'mappings.hive',
        'settings_box.hive',
        'encrypted_credentials.hive',
      ]),
    );
  });

  group('borradores (box tipado con adaptadores generados)', () {
    test('abren y conservan cada campo, también los anidados', () async {
      final box = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);

      expect(box.keys, unorderedEquals(['borrador-completo', 'borrador-vacio']));
      final d = box.get('borrador-completo')!;
      expect(d.localId, 'borrador-completo');
      expect(d.piscinaId, 'p-1');
      expect(d.cuentaId, 'c-1');
      expect(d.fechaVisita.toUtc(), DateTime.utc(2026, 12, 20, 14, 30));
      expect(d.status, DraftStatus.complete);
      expect(d.observacionGeneral, 'Agua turbia, ñandú áéíóú 🙂');
      expect(d.fotosPaths, ['fotos/a.jpg', 'fotos/b.jpg']);
      expect(d.estadoPiscina, 2);
      expect(d.marcaId, 9);
      expect(d.ownerId, 'usuario-1');
      expect(d.schemaVersion, 2);
      expect(d.createdAt.toUtc(), DateTime.utc(2026, 12, 20, 14));
      expect(d.updatedAt.toUtc(), DateTime.utc(2026, 12, 20, 15));

      expect(d.propiedades.single.propiedadId, 'prop-1');
      expect(d.propiedades.single.valor, 7.4);
      expect(d.propiedades.single.observacion, 'ph alto');
      expect(d.tareas, hasLength(2));
      expect(d.tareas.first.completada, isTrue);
      expect(d.tareas.first.valor, 2.0);
      expect(d.tareas.last.completada, isFalse);
      expect(d.productos.single.cantidad, 1.5);
      expect(d.productos.single.unidadMedidaId, 'u-1');
      expect(d.mediciones, hasLength(2));
      expect(d.mediciones.first.medicionTipoId, 3);
      expect(d.mediciones.first.valorNumerico, 7.2);
      expect(d.mediciones.last.valorEnum, 'bueno');
    });

    test('un borrador casi vacío conserva sus nulos y sus listas vacías', () async {
      final box = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);

      final d = box.get('borrador-vacio')!;

      expect(d.status, DraftStatus.empty);
      expect(d.ownerId, isNull);
      expect(d.observacionGeneral, isNull);
      expect(d.estadoPiscina, isNull);
      expect(d.propiedades, isEmpty);
      expect(d.mediciones, isEmpty);
      expect(d.fotosPaths, isEmpty);
    });

    test('se puede seguir editando: lo viejo y lo nuevo sobreviven a reabrir', () async {
      var box = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
      final d = box.get('borrador-completo')!;
      await box.put('borrador-completo', d.copyWith(observacionGeneral: 'editado'));
      await box.put(
        'borrador-nuevo',
        ReportDraftModel(
          localId: 'borrador-nuevo',
          piscinaId: 'p-3',
          cuentaId: 'c-3',
          fechaVisita: DateTime.utc(2026, 12, 22),
          createdAt: DateTime.utc(2026, 12, 22),
          updatedAt: DateTime.utc(2026, 12, 22),
          ownerId: 'usuario-1',
        ),
      );
      await box.compact();
      await box.close();

      box = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);

      expect(box.keys, hasLength(3));
      expect(box.get('borrador-completo')!.observacionGeneral, 'editado');
      expect(box.get('borrador-completo')!.mediciones, hasLength(2));
      expect(box.get('borrador-vacio'), isNotNull);
      expect(box.get('borrador-nuevo')!.piscinaId, 'p-3');
    });
  });

  test('el estado de los catálogos abre con su cursor y su dueño', () async {
    final box = await Hive.openBox<SyncStateModel>('sync_state');

    final s = box.get('piscinas')!;

    expect(s.catalogName, 'piscinas');
    expect(s.status, SyncStatus.success);
    expect(s.syncCount, 4);
    expect(s.itemCount, 120);
    expect(s.localVersion, 17);
    expect(s.serverCursor, 'cursor-xyz');
    expect(s.ownerId, 'usuario-1');
    expect(s.lastSyncAt!.toUtc(), DateTime.utc(2026, 12, 21, 8));
    expect(s.lastSyncDuration, isNull);
  });

  group('cola del motor (la que no se puede perder)', () {
    test('abre sin avisos y conserva cada trabajo pendiente', () async {
      final opening = await HiveJobStore.open(directoryPath: dir.path);

      expect(opening.quarantinedPath, isNull);
      expect(opening.needsNotice, isFalse);
      expect(opening.unreadableKeys, isEmpty);

      final store = opening.store;
      final todos = await store.list();
      expect(todos.map((j) => j.id), [
        'borrador-completo',
        'foto-a',
        'producto-1',
      ]);
      expect(todos.every((j) => j.state == JobState.pending), isTrue);

      final reporte = (await store.get('borrador-completo'))!;
      expect(reporte.type, JobType.report);
      expect(reporte.ownerId, 'usuario-1');
      expect(reporte.group, 'borrador-completo');
      expect(reporte.payload['p_observacion'], 'Agua turbia, ñandú áéíóú 🙂');
      expect(reporte.payload['p_mediciones'], [
        {'tipo': 3, 'valor': 7.2},
      ]);

      final foto = (await store.get('foto-a'))!;
      expect(foto.dependsOn, ['borrador-completo']);
      expect(foto.payload['bytes'], 4200000);

      expect(await store.list(ownerId: 'usuario-2'), hasLength(1));
    });

    test('la secuencia sigue donde estaba: lo nuevo va después de lo viejo', () async {
      final store = (await HiveJobStore.open(directoryPath: dir.path)).store;
      final ultima = (await store.get('producto-1'))!.sequence;

      final nuevo = await store.enqueue(
        NewJob(
          id: 'nuevo',
          type: JobType.product,
          ownerId: 'usuario-1',
          createdAt: DateTime.utc(2026, 12, 22),
        ),
      );

      expect(nuevo.sequence, greaterThan(ultima));
    });

    test('lo viejo se puede enviar: sale en orden y se marca hecho', () async {
      var opening = await HiveJobStore.open(directoryPath: dir.path);
      var store = opening.store;
      final now = DateTime.utc(2026, 12, 22, 12);

      final tomados = await store.claimReady(
        ownerId: 'usuario-1',
        now: now,
        limit: 5,
      );
      // El reporte sale primero; la foto espera a que el reporte termine.
      expect(tomados.map((j) => j.id), ['borrador-completo']);
      await store.markDone(
        'borrador-completo',
        at: now,
        result: const {'estado': 'vinculada'},
      );
      await store.close();

      opening = await HiveJobStore.open(directoryPath: dir.path);
      store = opening.store;

      expect((await store.get('borrador-completo'))!.state, JobState.done);
      final siguiente = await store.claimReady(
        ownerId: 'usuario-1',
        now: now,
        limit: 5,
      );
      expect(siguiente.map((j) => j.id), ['foto-a']);
    });
  });

  test('las marcas y los ajustes (boxes sin tipo) conservan cada valor', () async {
    final marcas = await Hive.openBox<dynamic>(HiveBoxes.mappings);
    final ajustes = await Hive.openBox<dynamic>(HiveBoxes.settings);

    expect(marcas.get('report_enqueued_borrador-completo'), isTrue);
    expect(marcas.get('report_borrador-completo'), 'enviado');
    expect(marcas.get('contador'), 41);
    expect(Map<String, dynamic>.from(marcas.get('mapa') as Map), {
      'a': 1,
      'b': [1, 2, 3],
    });
    expect(ajustes.get('photos_wifi_only'), isTrue);
    expect((ajustes.get('ultima_vez') as DateTime).toUtc(), DateTime.utc(2026, 12, 21, 10));
    expect(ajustes.get('umbral'), 0.75);
    expect(ajustes.get('bytes'), [0, 1, 2, 250, 255]);
  });

  group('box cifrado', () {
    test('abre con la misma clave y devuelve lo guardado', () async {
      final box = await Hive.openBox<dynamic>(
        'encrypted_credentials',
        encryptionCipher: HiveAesCipher(_claveDePrueba),
      );

      expect(box.get('usuario'), 'piletero@example.com');
      expect(box.get('intentos'), 3);
    });

    test('con otra clave no abre y el archivo no se toca', () async {
      final archivo = File('${dir.path}/encrypted_credentials.hive');
      final antes = await archivo.readAsBytes();

      await expectLater(
        Hive.openBox<dynamic>(
          'encrypted_credentials',
          encryptionCipher: HiveAesCipher(List<int>.filled(32, 1)),
          crashRecovery: false,
        ),
        throwsA(anything),
      );

      expect(await archivo.readAsBytes(), antes);
    });
  });
}
