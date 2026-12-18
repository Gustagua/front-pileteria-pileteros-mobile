// test/infra/sync/queue/report_processor_test.dart
//
// T-04 (SYNC-01): una foto con error definitivo pero archivo presente no deja
// salir el reporte ni borra archivos; un archivo ausente no frena el reporte.
// T-02 y T-05 (SYNC-03): la reanudación por foto conserva las URLs ya subidas
// y un rechazo definitivo del servidor (success:false) no se reintenta.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/image_upload_repository.dart';
import 'package:gpg/domain/repositories/queue_repository.dart' as domain;
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/storage/hive_config.dart';
import 'package:gpg/infra/sync/queue/models/report_queue_item.dart';
import 'package:gpg/infra/sync/queue/process_result.dart';
import 'package:gpg/infra/sync/queue/processors/report_processor.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MockSupabaseClient extends Mock implements SupabaseClient {}

class MockPostgrestClient extends Mock implements SupabaseQuerySchema {}

class MockImageUploadRepository extends Mock
    implements ImageUploadRepository {}

/// Respuesta de `rpc(...)`: un thenable que resuelve a [value].
class FakeRpc extends Fake implements PostgrestFilterBuilder<dynamic> {
  FakeRpc(this.value);
  final dynamic value;

  @override
  Future<R> then<R>(
    FutureOr<R> Function(dynamic value) onValue, {
    Function? onError,
  }) =>
      Future<dynamic>.value(value).then(onValue, onError: onError);
}

void main() {
  late Directory tmp;
  late MockSupabaseClient supabase;
  late MockPostgrestClient postgrest;
  late MockImageUploadRepository images;
  late ReportProcessor processor;
  late Box<ReportQueueItem> box;
  var rpcCalls = 0;
  // Respuestas sucesivas del RPC (la última se repite).
  var rpcResponses = <Map<String, dynamic>>[];
  // Fotos que se pidió subir, en orden.
  var uploadLog = <String>[];

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('report_processor_test_');
    Hive.init('${tmp.path}/hive');
    if (!Hive.isAdapterRegistered(64)) {
      Hive.registerAdapter(QueueStatusAdapter());
    }
    if (!Hive.isAdapterRegistered(70)) {
      Hive.registerAdapter(ReportQueueItemAdapter());
    }
  });

  tearDownAll(() async {
    await Hive.close();
    await tmp.delete(recursive: true);
  });

  setUp(() async {
    rpcCalls = 0;
    rpcResponses = [
      {'success': true, 'reporte_id': 7},
    ];
    uploadLog = [];
    supabase = MockSupabaseClient();
    postgrest = MockPostgrestClient();
    images = MockImageUploadRepository();
    when(() => supabase.schema(any())).thenReturn(postgrest);
    when(() => postgrest.rpc(any(), params: any(named: 'params')))
        .thenAnswer((_) {
      rpcCalls++;
      final next = rpcResponses.length > 1
          ? rpcResponses.removeAt(0)
          : rpcResponses.first;
      return FakeRpc(next);
    });

    processor = ReportProcessor(
      supabase: supabase,
      imageUploadRepository: images,
      logger: const NullLogger(),
    );
    await processor.initialize();
    box = Hive.box<ReportQueueItem>(HiveBoxes.reportQueue);
    await box.clear();
  });

  tearDown(() async {
    await processor.dispose();
  });

  File photo(String name) {
    final f = File('${tmp.path}/$name')..writeAsBytesSync([1, 2, 3]);
    return f;
  }

  Future<ReportQueueItem> enqueue(List<String> paths) async {
    final payload = domain.ReportUploadPayload(
      localId: 'rep-1',
      piscinaId: '1',
      cuentaId: '1',
      fechaVisita: DateTime(2026, 12, 18),
      mediciones: const [],
      tareas: const [],
      productos: const [],
      fotosPaths: paths,
    );
    final item = ReportQueueItem.fromDraft(
      reporteLocalId: 'rep-1',
      piscinaId: '1',
      cuentaId: '1',
      fechaVisita: DateTime(2026, 12, 18),
      payload: payload.serialize(),
      imagePaths: paths,
    );
    await box.put(item.clientLocalId, item);
    return item;
  }

  void stubUploads(
    Future<Result<ImageUploadResult, Failure>> Function(String path) fn,
  ) {
    when(() => images.uploadImage(
          localPath: any(named: 'localPath'),
          reportId: any(named: 'reportId'),
          index: any(named: 'index'),
        )).thenAnswer((inv) {
      final path = inv.namedArguments[#localPath] as String;
      uploadLog.add(path);
      return fn(path);
    });
  }

  Result<ImageUploadResult, Failure> okFor(String p) => Result.success(
        ImageUploadResult(
          localPath: p,
          remoteUrl: 'https://r2/${p.split('/').last}',
          size: 3,
        ),
      );

  test('T-04: foto con error definitivo y archivo presente: no hay RPC, '
      'el ítem queda failed con motivo legible y los archivos siguen',
      () async {
    final a = photo('a.jpg');
    final b = photo('b.jpg');
    final c = photo('c.jpg');
    stubUploads((p) async {
      if (p == b.path) {
        return const Result.failure(ImageTooLargeFailure(
          message: 'Imagen demasiado grande',
          actualSize: 20,
          maxSize: 10,
        ));
      }
      return okFor(p);
    });
    final item = await enqueue([a.path, b.path, c.path]);

    final result = await processor.processItem(item);

    expect(result, isA<ProcessFailure>());
    expect(rpcCalls, 0);
    verifyNever(() => supabase.schema(any()));
    final stored = box.get(item.clientLocalId)!;
    expect(stored.status, QueueStatus.failed);
    expect(stored.lastError, contains('El reporte no se envió'));
    expect(stored.lastError, contains('siguen en el teléfono'));
    expect(a.existsSync() && b.existsSync() && c.existsSync(), isTrue);
  });

  test('403 persistente del almacenamiento: tampoco envía ni borra', () async {
    final a = photo('a.jpg');
    stubUploads((p) async => const Result.failure(SignedUploadFailure(
          message: 'Error upload r2: 403',
          statusCode: 403,
        )));
    final item = await enqueue([a.path]);

    final result = await processor.processItem(item);

    expect(result, isA<ProcessFailure>());
    expect(rpcCalls, 0);
    expect(a.existsSync(), isTrue);
    expect(box.get(item.clientLocalId)!.status, QueueStatus.failed);
  });

  test('archivo ausente: el reporte sale sin esa foto, queda registrado y '
      'solo se borran las subidas', () async {
    final a = photo('a.jpg');
    final gone = '${tmp.path}/gone.jpg';
    final c = photo('c.jpg');
    stubUploads((p) async => okFor(p));
    final item = await enqueue([a.path, gone, c.path]);

    final result = await processor.processItem(item);

    expect(result, isA<ProcessSuccess>());
    expect(rpcCalls, 1);
    final captured = verify(() => postgrest.rpc(
          'submit_reporte',
          params: captureAny(named: 'params'),
        )).captured.single as Map<String, dynamic>;
    expect(captured['p_imagenes'], [
      {'url': 'https://r2/a.jpg'},
      {'url': 'https://r2/c.jpg'},
    ]);
    expect(a.existsSync(), isFalse);
    expect(c.existsSync(), isFalse);
    // Completado: el ítem sale de la cola.
    expect(box.get(item.clientLocalId), isNull);
  });

  test('archivo ausente + fallo transitorio posterior: el registro de la foto '
      'faltante sobrevive al reintento', () async {
    final gone = '${tmp.path}/gone2.jpg';
    final b = photo('b2.jpg');
    stubUploads((p) async =>
        const Result.failure(ImageUploadFailure(message: 'sin red')));
    final item = await enqueue([gone, b.path]);

    final result = await processor.processItem(item);

    expect(result, isA<ProcessRetry>());
    expect(rpcCalls, 0);
    final stored = box.get(item.clientLocalId)!;
    expect(stored.status, QueueStatus.retrying);
    expect(stored.missingPhotoPaths, [gone]);
    expect(b.existsSync(), isTrue);

    // Persistido en disco (adapter con el campo nuevo), no solo en memoria.
    await box.close();
    final reopened =
        await Hive.openBox<ReportQueueItem>(HiveBoxes.reportQueue);
    expect(reopened.get(item.clientLocalId)!.missingPhotoPaths, [gone]);
  });

  // ── SYNC-03 · D-06 · reanudación por foto ─────────────────────────────────

  Future<ReportQueueItem> reload(ReportQueueItem item) async =>
      box.get(item.clientLocalId)!;

  test('T-02: falla de red en la foto 3 de 5: el siguiente intento empieza en '
      'la 3 y no vuelve a subir la 1 ni la 2', () async {
    final fotos = [for (var i = 1; i <= 5; i++) photo('t02_$i.jpg')];
    var fallar = true;
    stubUploads((p) async {
      if (fallar && p == fotos[2].path) {
        return const Result.failure(ImageUploadFailure(message: 'sin red'));
      }
      return okFor(p);
    });
    final item = await enqueue([for (final f in fotos) f.path]);

    final primero = await processor.processItem(item);

    expect(primero, isA<ProcessRetry>());
    expect(uploadLog, [fotos[0].path, fotos[1].path, fotos[2].path]);
    final guardado = await reload(item);
    expect(guardado.status, QueueStatus.retrying);
    expect(guardado.imageUrls, [
      'https://r2/t02_1.jpg',
      'https://r2/t02_2.jpg',
    ], reason: 'las URLs ya subidas sobreviven al reintento programado');

    // La cola toma lo que quedó en la box y reintenta.
    fallar = false;
    uploadLog.clear();
    final segundo = await processor.processItem(await reload(item));

    expect(segundo, isA<ProcessSuccess>());
    expect(uploadLog, [fotos[2].path, fotos[3].path, fotos[4].path]);
    final captured = verify(() => postgrest.rpc(
          'submit_reporte',
          params: captureAny(named: 'params'),
        )).captured.single as Map<String, dynamic>;
    expect((captured['p_imagenes'] as List).length, 5);
    expect(box.get(item.clientLocalId), isNull);
  });

  test('el RPC falla (transitorio) después de subir todas las fotos: las URLs '
      'quedan guardadas y el reintento no sube nada', () async {
    final a = photo('r_a.jpg');
    final b = photo('r_b.jpg');
    stubUploads((p) async => okFor(p));
    rpcResponses = [
      {'success': false, 'error': 'canceling statement', 'detail': '57014'},
      {'success': true, 'reporte_id': 7},
    ];
    final item = await enqueue([a.path, b.path]);

    final primero = await processor.processItem(item);

    expect(primero, isA<ProcessRetry>());
    expect(uploadLog, hasLength(2));
    final guardado = await reload(item);
    expect(guardado.status, QueueStatus.retrying);
    expect(guardado.imageUrls, ['https://r2/r_a.jpg', 'https://r2/r_b.jpg']);
    expect(a.existsSync() && b.existsSync(), isTrue);

    final segundo = await processor.processItem(await reload(item));

    expect(segundo, isA<ProcessSuccess>());
    expect(uploadLog, hasLength(2), reason: 'no se subió ninguna foto de nuevo');
    expect(rpcCalls, 2);
    expect(a.existsSync() || b.existsSync(), isFalse);
  });

  test('respuesta success:false sin SQLSTATE: se reintenta', () async {
    stubUploads((p) async => okFor(p));
    rpcResponses = [
      {'success': false, 'error': 'algo raro'},
    ];
    final item = await enqueue(const []);

    final r = await processor.processItem(item);

    expect(r, isA<ProcessRetry>());
    expect((await reload(item)).status, QueueStatus.retrying);
  });

  // ── SYNC-03 · D-07 · rechazos del servidor ────────────────────────────────

  Future<void> rechazoDefinitivo(String sqlState, String error) async {
    final a = photo('rd_${sqlState}_a.jpg');
    final b = photo('rd_${sqlState}_b.jpg');
    stubUploads((p) async => okFor(p));
    rpcResponses = [
      {'success': false, 'error': error, 'detail': sqlState},
    ];
    final item = await enqueue([a.path, b.path]);

    final r = await processor.processItem(item);

    expect(r, isA<ProcessFailure>(), reason: sqlState);
    expect((r as ProcessFailure).shouldNotify, isTrue);
    final guardado = await reload(item);
    expect(guardado.status, QueueStatus.failed, reason: sqlState);
    expect(guardado.lastError, contains('Avisale a tu supervisor'));
    expect(guardado.lastError, contains('guardado'));
    // Nada se borra del teléfono y las URLs ya subidas se conservan.
    expect(a.existsSync() && b.existsSync(), isTrue);
    expect(guardado.imageUrls, hasLength(2));

    // La cola ya no lo toma: ni RPC ni subidas de nuevo (T-05).
    final siguiente = await processor.processNext();
    expect(siguiente, isA<ProcessEmpty>());
    expect(rpcCalls, 1);
    expect(uploadLog, hasLength(2));
  }

  for (final caso in const {
    '42501': 'Piscina no autorizada',
    '22023': 'URL de imagen no permitida',
    '23503': 'insert or update violates foreign key constraint',
    '23514': 'new row violates check constraint',
    '22P02': 'invalid input syntax for type integer',
    '23505': 'duplicate key value violates unique constraint '
        '"reporte_items_pkey"',
  }.entries) {
    test('T-05: rechazo ${caso.key} (${caso.value}): failed, sin reintentos '
        'ni subidas nuevas', () => rechazoDefinitivo(caso.key, caso.value));
  }

  test('rechazo 42501: el aviso dice la causa y qué hacer', () async {
    stubUploads((p) async => okFor(p));
    rpcResponses = [
      {'success': false, 'error': 'Piscina no autorizada', 'detail': '42501'},
    ];
    final item = await enqueue(const []);

    await processor.processItem(item);

    expect(
      (await reload(item)).lastError,
      'El servidor rechazó este reporte: la pileta no está asignada a tu '
      'cuenta. Avisale a tu supervisor; el reporte queda guardado en el '
      'teléfono.',
    );
  });

  test('«Reintentar» tras un rechazo: vuelve a pending y reutiliza las URLs '
      'ya subidas', () async {
    final a = photo('re_a.jpg');
    stubUploads((p) async => okFor(p));
    rpcResponses = [
      {'success': false, 'error': 'Piscina no autorizada', 'detail': '42501'},
      {'success': true, 'reporte_id': 7},
    ];
    final item = await enqueue([a.path]);
    await processor.processItem(item);
    expect((await reload(item)).status, QueueStatus.failed);

    // Lo que hace QueueRepositoryImpl.retry (botón «Reintentar»).
    await box.put(
      item.clientLocalId,
      (await reload(item)).copyWith(
        status: QueueStatus.pending,
        attemptCount: 0,
      ),
    );
    final r = await processor.processNext();

    expect(r, isA<ProcessSuccess>());
    expect(uploadLog, hasLength(1), reason: 'la foto no se sube de nuevo');
    expect(box.get(item.clientLocalId), isNull);
  });

  test('23505 sobre la clave del reporte no es un rechazo: se llama una vez '
      'más y la respuesta es «ya estaba»', () async {
    stubUploads((p) async => okFor(p));
    rpcResponses = [
      {
        'success': false,
        'error': 'duplicate key value violates unique constraint '
            '"pileteria_reportes_piletero_local_id_idx"',
        'detail': '23505',
      },
      {'success': true, 'reporte_id': 9, 'already_exists': true},
    ];
    final item = await enqueue(const []);

    final r = await processor.processItem(item);

    expect(r, isA<ProcessSuccess>());
    expect((r as ProcessSuccess).alreadyExisted, isTrue);
    expect(r.remoteId, '9');
    expect(rpcCalls, 2);
    expect(box.get(item.clientLocalId), isNull);
  });

  test('23505 sobre la clave que persiste en la segunda llamada: se reintenta '
      'más tarde, no queda failed', () async {
    stubUploads((p) async => okFor(p));
    rpcResponses = [
      {
        'success': false,
        'error': 'duplicate key value violates unique constraint '
            '"pileteria_reportes_local_id_idx"',
        'detail': '23505',
      },
    ];
    final item = await enqueue(const []);

    final r = await processor.processItem(item);

    expect(r, isA<ProcessRetry>());
    expect(rpcCalls, 2);
    expect((await reload(item)).status, QueueStatus.retrying);
  });
}
