// Genera con Hive 2.2.3 los boxes que la prueba de migración a hive_ce abre
// (test/infra/storage/migracion_hive_ce_test.dart). Son archivos binarios que
// se versionan: se regeneran solo si cambia lo que se quiere probar.
//
//   cd tool/hive2_fixtures && dart pub get && dart run bin/generar.dart ../../test/fixtures/hive2
//
// Los adaptadores de lib/ son los de antes de hive_ce (copia del commit previo
// a mobile#45): escriben exactamente lo que escribía la app instalada.

import 'dart:convert';
import 'dart:io';

import 'package:hive/hive.dart';
import 'package:hive2_fixtures/report_draft_model.dart';
import 'package:hive2_fixtures/sync_state_model.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

/// La clave de 32 bytes con la que se cifra el box de credenciales de la prueba.
final List<int> claveDePrueba = List<int>.generate(32, (i) => i * 7 % 256);

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Uso: dart run bin/generar.dart <carpeta de salida>');
    exit(64);
  }
  final out = Directory(args.single);
  if (out.existsSync()) out.deleteSync(recursive: true);
  out.createSync(recursive: true);

  Hive
    ..init(out.path)
    ..registerAdapter(ReportDraftModelAdapter())
    ..registerAdapter(DraftPropiedadItemAdapter())
    ..registerAdapter(DraftTareaItemAdapter())
    ..registerAdapter(DraftProductoItemAdapter())
    ..registerAdapter(DraftMedicionItemAdapter())
    ..registerAdapter(DraftStatusAdapter())
    ..registerAdapter(SyncStateModelAdapter())
    ..registerAdapter(SyncStatusAdapter());

  await _borradores();
  await _estadoDeCatalogos();
  await _colaDelMotor();
  await _marcas();
  await _cifrado();

  await Hive.close();
  // El candado y el archivo de compactación no se versionan.
  for (final f in out.listSync().whereType<File>()) {
    if (f.path.endsWith('.lock')) f.deleteSync();
  }
  stdout.writeln('Listo: ${out.path}');
}

Future<void> _borradores() async {
  final box = await Hive.openBox<ReportDraftModel>('report_drafts_box');
  await box.put(
    'borrador-completo',
    ReportDraftModel(
      localId: 'borrador-completo',
      piscinaId: 'p-1',
      cuentaId: 'c-1',
      fechaVisita: DateTime.utc(2026, 12, 20, 14, 30),
      propiedades: [
        DraftPropiedadItem(
          propiedadId: 'prop-1',
          valor: 7.4,
          observacion: 'ph alto',
          medidoAt: DateTime.utc(2026, 12, 20, 14, 31),
        ),
      ],
      tareas: [
        DraftTareaItem(
          tareaId: 't-1',
          completada: true,
          valor: 2,
          realizadaAt: DateTime.utc(2026, 12, 20, 14, 40),
        ),
        DraftTareaItem(tareaId: 't-2'),
      ],
      productos: [
        DraftProductoItem(
          productoId: 'prod-1',
          cantidad: 1.5,
          unidadMedidaId: 'u-1',
          observacion: 'media dosis',
        ),
      ],
      observacionGeneral: 'Agua turbia, ñandú áéíóú 🙂',
      fotosPaths: ['fotos/a.jpg', 'fotos/b.jpg'],
      status: DraftStatus.complete,
      createdAt: DateTime.utc(2026, 12, 20, 14, 0),
      updatedAt: DateTime.utc(2026, 12, 20, 15, 0),
      mediciones: [
        DraftMedicionItem(
          medicionTipoId: 3,
          valorNumerico: 7.2,
          observacion: 'ok',
          medidoAt: DateTime.utc(2026, 12, 20, 14, 35),
        ),
        DraftMedicionItem(medicionTipoId: 4, valorEnum: 'bueno'),
      ],
      estadoPiscina: 2,
      marcaId: 9,
      ownerId: 'usuario-1',
    ),
  );
  await box.put(
    'borrador-vacio',
    ReportDraftModel(
      localId: 'borrador-vacio',
      piscinaId: 'p-2',
      cuentaId: 'c-2',
      fechaVisita: DateTime.utc(2026, 12, 21),
      createdAt: DateTime.utc(2026, 12, 21, 9),
      updatedAt: DateTime.utc(2026, 12, 21, 9),
    ),
  );
  await box.close();
}

Future<void> _estadoDeCatalogos() async {
  final box = await Hive.openBox<SyncStateModel>('sync_state');
  await box.put(
    'piscinas',
    SyncStateModel(
      catalogName: 'piscinas',
      lastSyncAt: DateTime.utc(2026, 12, 21, 8),
      lastUpdatedAt: DateTime.utc(2026, 12, 21, 7),
      status: SyncStatus.success,
      syncCount: 4,
      itemCount: 120,
      // `lastSyncDuration` queda en null: Hive 2 no sabe guardar un Duration (la app
      // nunca pudo escribir uno).
      updatedAt: DateTime.utc(2026, 12, 21, 8),
      localVersion: 17,
      serverCursor: 'cursor-xyz',
      ownerId: 'usuario-1',
    ),
  );
  await box.close();
}

/// La cola del motor: texto JSON por trabajo y los metadatos, igual que el
/// almacén de la app.
Future<void> _colaDelMotor() async {
  final almacen = InMemoryJobStore();
  final reporte = await almacen.enqueue(
    NewJob(
      id: 'borrador-completo',
      type: JobType.report,
      ownerId: 'usuario-1',
      createdAt: DateTime.utc(2026, 12, 20, 15),
      group: 'borrador-completo',
      payload: {
        'p_piscina_id': 'p-1',
        'p_observacion': 'Agua turbia, ñandú áéíóú 🙂',
        'p_mediciones': [
          {'tipo': 3, 'valor': 7.2},
        ],
      },
    ),
  );
  final foto = await almacen.enqueue(
    NewJob(
      id: 'foto-a',
      type: JobType.photo,
      ownerId: 'usuario-1',
      createdAt: DateTime.utc(2026, 12, 20, 15, 1),
      group: 'borrador-completo',
      dependsOn: const ['borrador-completo'],
      payload: {'path': 'fotos/a.jpg', 'bytes': 4200000},
    ),
  );
  final otroUsuario = await almacen.enqueue(
    NewJob(
      id: 'producto-1',
      type: JobType.product,
      ownerId: 'usuario-2',
      createdAt: DateTime.utc(2026, 12, 20, 16),
      payload: {'p_producto_id': 'prod-1'},
    ),
  );
  final box = await Hive.openBox<String>('sync_jobs_box');
  await box.putAll({
    for (final job in [reporte, foto, otroUsuario])
      job.id: jsonEncode(job.toJson()),
    '__meta__': jsonEncode({'lastSequence': otroUsuario.sequence}),
  });
  await box.close();
}

/// Un box sin tipo (`mappings`, `settings_box`): valores sueltos de todo tipo.
Future<void> _marcas() async {
  final mappings = await Hive.openBox<dynamic>('mappings');
  await mappings.putAll({
    'report_enqueued_borrador-completo': true,
    'report_borrador-completo': 'enviado',
    'report_discarded_x': DateTime.utc(2026, 12, 19).toIso8601String(),
    'contador': 41,
    'mapa': {
      'a': 1,
      'b': [1, 2, 3],
    },
  });
  await mappings.close();

  final ajustes = await Hive.openBox<dynamic>('settings_box');
  await ajustes.putAll({
    'photos_wifi_only': true,
    'ultima_vez': DateTime.utc(2026, 12, 21, 10),
    'umbral': 0.75,
    'bytes': <int>[0, 1, 2, 250, 255],
  });
  await ajustes.close();
}

Future<void> _cifrado() async {
  final box = await Hive.openBox<dynamic>(
    'encrypted_credentials',
    encryptionCipher: HiveAesCipher(claveDePrueba),
  );
  await box.putAll({'usuario': 'piletero@example.com', 'intentos': 3});
  await box.close();
}
