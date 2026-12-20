// test/infra/sync/queue/session_classification_test.dart
//
// SYNC-06 (D-09, tests T-06 y T-07): «sesión vencida» se clasifica bien.
// Los códigos 401, PGRST301 y PGRST303 y el 401 de `sign-upload` dejan el
// ítem en `pending`, sin gastar intentos y sin pasar a `failed`, tenga o no
// fallas de red previas.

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
import 'package:gpg/infra/sync/queue/queue_retry_policy.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MockSupabaseClient extends Mock implements SupabaseClient {}

class MockSchema extends Mock implements SupabaseQuerySchema {}

class MockImageUploadRepository extends Mock implements ImageUploadRepository {}

class FakeRpc extends Fake implements PostgrestFilterBuilder<dynamic> {
  FakeRpc({this.value, this.error});
  final dynamic value;
  final Object? error;

  @override
  Future<R> then<R>(
    FutureOr<R> Function(dynamic value) onValue, {
    Function? onError,
  }) {
    final future = error != null
        ? Future<dynamic>.error(error!)
        : Future<dynamic>.value(value);
    return future.then(onValue, onError: onError);
  }
}

void main() {
  group('T-06: la política clasifica la sesión vencida', () {
    const policy = QueueRetryPolicy.standard;

    test('401, PGRST301 y PGRST303 piden sesión nueva (no transitorio)', () {
      for (final code in ['401', 'PGRST301', 'PGRST303']) {
        final decision = policy.decideFromException(
          PostgrestException(message: 'JWT expired', code: code),
          3,
        );
        expect(decision, isA<QueueRefreshSession>(), reason: code);
      }
    });

    test('«JWT expired» sin código también es sesión vencida', () {
      final decision = policy.decideFromException(
        const PostgrestException(message: 'JWT expired'),
        0,
      );
      expect(decision, isA<QueueRefreshSession>());
    });

    test('SessionExpiredException (401 de sign-upload) pide sesión nueva', () {
      expect(
        policy.decideFromException(const SessionExpiredException('x'), 4),
        isA<QueueRefreshSession>(),
      );
    });

    test('los 5xx y la red siguen siendo reintentos, no sesión vencida', () {
      expect(
        policy.decideFromException(
          const PostgrestException(message: 'caído', code: '503'),
          0,
        ),
        isA<QueueRetryAfter>(),
      );
      expect(
        policy.decideFromException(const SocketException('sin red'), 0),
        isA<QueueRetryAfter>(),
      );
    });
  });

  group('T-07: un trabajo con fallas de red previas no se da por perdido', () {
    late Directory tmp;
    late MockSupabaseClient supabase;
    late MockSchema schema;
    late MockImageUploadRepository images;
    late ReportProcessor processor;
    late Box<ReportQueueItem> box;

    setUpAll(() async {
      tmp = await Directory.systemTemp.createTemp('session_class_test_');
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
      supabase = MockSupabaseClient();
      schema = MockSchema();
      images = MockImageUploadRepository();
      when(() => supabase.schema(any())).thenReturn(schema);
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

    File photo(String name) =>
        File('${tmp.path}/$name')..writeAsBytesSync([1, 2, 3]);

    /// Un reporte que ya falló [failedAttempts] veces por red.
    Future<ReportQueueItem> enqueue(
      List<String> paths, {
      int failedAttempts = 4,
    }) async {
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
      final item =
          ReportQueueItem.fromDraft(
            reporteLocalId: 'rep-1',
            piscinaId: '1',
            cuentaId: '1',
            fechaVisita: DateTime(2026, 12, 18),
            payload: payload.serialize(),
            imagePaths: paths,
          ).copyWith(
            status: QueueStatus.retrying,
            attemptCount: failedAttempts,
            nextRetryAt: DateTime.now().subtract(const Duration(minutes: 1)),
            lastError: 'Error subiendo imagen: Sin conexión',
          );
      await box.put(item.clientLocalId, item);
      return item;
    }

    void expectPendingUntouched(ReportQueueItem item, {int attempts = 4}) {
      final stored = box.get(item.clientLocalId)!;
      expect(stored.status, QueueStatus.pending);
      expect(stored.attemptCount, attempts);
      expect(stored.status, isNot(QueueStatus.failed));
    }

    for (final code in ['401', 'PGRST301', 'PGRST303']) {
      test(
        'el RPC responde $code: vuelve a pending con sus intentos',
        () async {
          when(
            () => schema.rpc(any(), params: any(named: 'params')),
          ).thenAnswer(
            (_) => FakeRpc(
              error: PostgrestException(message: 'JWT expired', code: code),
            ),
          );
          final item = await enqueue(const []);

          final result = await processor.processItem(item);

          expect(result, isA<ProcessRetry>());
          expectPendingUntouched(item);
          expect(box.get(item.clientLocalId)!.lastError, contains('Sesión'));
        },
      );
    }

    test('el 401 de sign-upload: pending sin gastar intentos, sin red de por '
        'medio, y las fotos ya subidas se conservan', () async {
      final a = photo('a.jpg');
      final b = photo('b.jpg');
      when(
        () => images.uploadImage(
          localPath: any(named: 'localPath'),
          reportId: any(named: 'reportId'),
          index: any(named: 'index'),
        ),
      ).thenAnswer((inv) async {
        final path = inv.namedArguments[#localPath] as String;
        if (path == b.path) {
          throw const FunctionException(status: 401, details: 'JWT expired');
        }
        return Result.success(
          ImageUploadResult(
            localPath: path,
            remoteUrl: 'https://r2/a.jpg',
            size: 3,
          ),
        );
      });
      final item = await enqueue([a.path, b.path]);

      final result = await processor.processItem(item);

      expect(result, isA<ProcessRetry>());
      expectPendingUntouched(item);
      final stored = box.get(item.clientLocalId)!;
      expect(stored.imageUrls, ['https://r2/a.jpg']);
      expect(a.existsSync() && b.existsSync(), isTrue);
      verifyNever(() => schema.rpc(any(), params: any(named: 'params')));
    });

    test('processAll corta en el 401 de sign-upload', () async {
      final a = photo('a.jpg');
      when(
        () => images.uploadImage(
          localPath: any(named: 'localPath'),
          reportId: any(named: 'reportId'),
          index: any(named: 'index'),
        ),
      ).thenThrow(const FunctionException(status: 401));
      final item = await enqueue([a.path], failedAttempts: 2);

      final summary = await processor.processAll().timeout(
        const Duration(seconds: 5),
      );

      expect(summary.successCount, 0);
      expect(summary.failureCount, 0);
      expectPendingUntouched(item, attempts: 2);
    });

    test(
      'control: un fallo de red sí gasta un intento y queda en retrying',
      () async {
        final a = photo('a.jpg');
        when(
          () => images.uploadImage(
            localPath: any(named: 'localPath'),
            reportId: any(named: 'reportId'),
            index: any(named: 'index'),
          ),
        ).thenThrow(const SocketException('sin red'));
        final item = await enqueue([a.path], failedAttempts: 1);

        await processor.processItem(item);

        final stored = box.get(item.clientLocalId)!;
        expect(stored.status, QueueStatus.retrying);
        expect(stored.attemptCount, 2);
      },
    );
  });
}
