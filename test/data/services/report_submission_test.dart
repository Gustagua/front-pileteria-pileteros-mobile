// test/data/services/report_submission_test.dart
//
// T-09 (SYNC-05, D-12): pasar de borrador a cola. Si encolar falla, el
// borrador no pasa a `complete`; si funciona, se encola ANTES de marcarlo.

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
  final calls = <String>[];

  setUpAll(() {
    registerFallbackValue(DraftStatus.complete);
  });

  setUp(() {
    calls.clear();
    local = MockLocalDataSource();
    queue = MockQueueRepository();
    when(() => local.updateDraftStatus(any(), any())).thenAnswer((_) async {
      calls.add('markComplete');
    });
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

  test('T-09: si encolar falla, el borrador no pasa a complete', () async {
    when(() => queue.enqueue('r1')).thenAnswer(
      (_) async => const Result.failure(UnexpectedFailure(message: 'disco')),
    );

    final result = await submit();

    expect(result.isFailure, isTrue);
    expect(result.error.message, kEnqueueFailedMessage);
    verifyNever(() => local.updateDraftStatus(any(), any()));
  });

  test('T-09: si encolar lanza, el borrador no pasa a complete', () async {
    when(() => queue.enqueue('r1')).thenThrow(StateError('box cerrado'));

    final result = await submit();

    expect(result.isFailure, isTrue);
    expect(result.error.message, kEnqueueFailedMessage);
    verifyNever(() => local.updateDraftStatus(any(), any()));
  });

  test(
    'encola primero y recién después marca el borrador como complete',
    () async {
      when(() => queue.enqueue('r1')).thenAnswer((_) async {
        calls.add('enqueue');
        return Result.success(queued());
      });

      final result = await submit();

      expect(result.isSuccess, isTrue);
      expect(calls, ['enqueue', 'markComplete']);
    },
  );

  test('reintentar tras un fallo encola y marca una sola vez', () async {
    var attempt = 0;
    when(() => queue.enqueue('r1')).thenAnswer((_) async {
      attempt++;
      if (attempt == 1) {
        return const Result.failure(UnexpectedFailure(message: 'disco'));
      }
      calls.add('enqueue');
      return Result.success(queued());
    });

    expect((await submit()).isFailure, isTrue);
    expect((await submit()).isSuccess, isTrue);

    expect(calls, ['enqueue', 'markComplete']);
    verify(() => local.updateDraftStatus('r1', DraftStatus.complete)).called(1);
  });
}
