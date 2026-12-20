// test/data/services/report_submission_qa_test.dart
//
// QA #23 (SYNC-05, D-12): casos límite del paso de borrador a cola.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/report_datasource.dart';
import 'package:gpg/data/services/report_submission.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:mocktail/mocktail.dart';

class MockLocalDataSource extends Mock implements ReportLocalDataSource {}

class MockQueueRepository extends Mock implements QueueRepository {}

void main() {
  late MockLocalDataSource local;
  late MockQueueRepository queue;

  setUpAll(() {
    registerFallbackValue(DraftStatus.complete);
  });

  setUp(() {
    local = MockLocalDataSource();
    queue = MockQueueRepository();
  });

  QueueItem queued() => QueueItem(
        id: 'q1',
        reporteId: 'r1',
        status: QueueItemStatus.pending,
        createdAt: DateTime(2026, 12, 18),
      );

  Future<Result<void, Failure>> submit() => enqueueThenMarkComplete(
        queueRepository: queue,
        localDataSource: local,
        id: 'r1',
      );

  test('el aviso dice qué pasó y qué hacer, sin texto técnico', () async {
    when(() => queue.enqueue(any())).thenAnswer(
      (_) async => const Result.failure(
        UnexpectedFailure(message: 'HiveError: Box has already been closed'),
      ),
    );

    final result = await submit();

    expect(result.isFailure, isTrue);
    final msg = result.error.message;
    expect(msg, contains('borrador sigue guardado'));
    expect(msg, contains('intentá enviarlo de nuevo'));
    expect(msg, isNot(contains('HiveError')));
  });

  test('si encolar lanza, el texto de la excepción no llega al usuario',
      () async {
    when(() => queue.enqueue(any())).thenThrow(
      StateError('/data/user/0/ar.gustagua/documents/report_queue.hive'),
    );

    final result = await submit();

    expect(result.isFailure, isTrue);
    expect(result.error.message, isNot(contains('/data/user')));
    verifyNever(() => local.updateDraftStatus(any(), any()));
  });

  test(
      'dos envíos superpuestos no pisan el estado: ambos terminan bien y el '
      'borrador queda complete', () async {
    when(() => queue.enqueue(any())).thenAnswer((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return Result.success(queued());
    });
    when(() => local.updateDraftStatus(any(), any())).thenAnswer((_) async {});

    final results = await Future.wait([submit(), submit()]);

    expect(results.every((r) => r.isSuccess), isTrue);
    verify(() => local.updateDraftStatus('r1', DraftStatus.complete)).called(2);
  });

  test(
      'si falla el marcado DESPUÉS de encolar, igual se devuelve un fallo '
      'con aviso (no una excepción cruda) y el reporte queda encolado',
      () async {
    when(() => queue.enqueue(any())).thenAnswer(
      (_) async => Result.success(queued()),
    );
    when(() => local.updateDraftStatus(any(), any())).thenThrow(
      StateError('HiveError: disk full /data/user/0/ar.gustagua'),
    );

    // QA #23: enqueueThenMarkComplete deja escapar la excepción de
    // updateDraftStatus; submitReporte la convierte en un fallo con
    // e.toString() y el formulario muestra el texto técnico.
    Result<void, Failure>? result;
    Object? thrown;
    try {
      result = await submit();
    } catch (e) {
      thrown = e;
    }

    expect(thrown, isNull, reason: 'no debe escapar la excepción cruda');
    expect(result!.isFailure, isTrue);
    expect(result.error.message, isNot(contains('HiveError')));
    verify(() => queue.enqueue('r1')).called(1);
  },
      skip: 'QA #23: si updateDraftStatus lanza tras encolar con éxito, '
          'la excepción cruda llega al formulario (sin «qué hacer»)');
}
