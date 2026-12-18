// test/infra/sync/queue/report_processor_test.dart
//
// T-04 (SYNC-01): una foto con error definitivo pero archivo presente no deja
// salir el reporte ni borra archivos; un archivo ausente no frena el reporte.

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
    supabase = MockSupabaseClient();
    postgrest = MockPostgrestClient();
    images = MockImageUploadRepository();
    when(() => supabase.schema(any())).thenReturn(postgrest);
    when(() => postgrest.rpc(any(), params: any(named: 'params')))
        .thenAnswer((_) {
      rpcCalls++;
      return FakeRpc({'success': true, 'reporte_id': 7});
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
        )).thenAnswer((inv) => fn(inv.namedArguments[#localPath] as String));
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
}
