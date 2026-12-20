import 'dart:convert';

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

void main() {
  SyncJob sample() => SyncJob(
    id: 'photo-1',
    type: JobType.photo,
    lane: JobLane.photos,
    ownerId: 'u1',
    sequence: 7,
    createdAt: DateTime.utc(2026, 12, 20, 9),
    dependsOn: const ['report-1'],
    group: 'report-1',
    payload: const {
      'path': 'fotos/1.jpg',
      'bytes': 2048,
      'nested': {
        'list': [1, 2, 3],
      },
    },
    state: JobState.pending,
    attempts: 2,
    nextAttemptAt: DateTime.utc(2026, 12, 20, 9, 5),
    lastError: const JobError(code: 'net', message: 'Sin red'),
    result: const {'id': 'srv'},
    inFlightSince: DateTime.utc(2026, 12, 20, 9, 1),
    finishedAt: DateTime.utc(2026, 12, 20, 9, 2),
  );

  group('SyncJob', () {
    test('toJson y fromJson son inversos, pasando por texto', () {
      final job = sample();

      final text = jsonEncode(job.toJson());
      final back = SyncJob.fromJson(
        (jsonDecode(text) as Map).cast<String, Object?>(),
      );

      expect(back, equals(job));
      expect(back.hashCode, job.hashCode);
    });

    test('un trabajo mínimo también hace el viaje de ida y vuelta', () {
      final job = SyncJob(
        id: 'a',
        type: JobType.report,
        lane: JobLane.data,
        ownerId: 'u1',
        sequence: 1,
        createdAt: DateTime.utc(2026),
      );

      final back = SyncJob.fromJson(
        (jsonDecode(jsonEncode(job.toJson())) as Map).cast<String, Object?>(),
      );

      expect(back, equals(job));
      expect(back.state, JobState.pending);
      expect(back.attempts, 0);
      expect(back.dependsOn, isEmpty);
      expect(back.lastError, isNull);
    });

    test('las fechas se guardan y comparan en UTC', () {
      final local = DateTime(2026, 12, 20, 9);
      final job = SyncJob(
        id: 'a',
        type: JobType.report,
        lane: JobLane.data,
        ownerId: 'u1',
        sequence: 1,
        createdAt: local,
        nextAttemptAt: local,
      );

      expect(job.createdAt.isUtc, isTrue);
      expect(job.nextAttemptAt!.isUtc, isTrue);
      expect(job.createdAt, local.toUtc());
    });

    test('la lista de dependencias no se puede mutar', () {
      final job = sample();

      expect(() => job.dependsOn.add('x'), throwsUnsupportedError);
    });

    test('copyWith cambia lo pedido y puede limpiar los opcionales', () {
      final job = sample();

      final cleared = job.copyWith(
        state: JobState.invalid,
        clearNextAttemptAt: true,
        clearLastError: true,
        clearResult: true,
        clearInFlightSince: true,
        clearFinishedAt: true,
      );

      expect(cleared.state, JobState.invalid);
      expect(cleared.nextAttemptAt, isNull);
      expect(cleared.lastError, isNull);
      expect(cleared.result, isNull);
      expect(cleared.inFlightSince, isNull);
      expect(cleared.finishedAt, isNull);
      expect(cleared.id, job.id);
      expect(cleared.sequence, job.sequence);
      expect(cleared.attempts, 2);
      expect(job.copyWith(attempts: 3).attempts, 3);
    });

    test('dos trabajos con distinto contenido no son iguales', () {
      expect(sample(), isNot(equals(sample().copyWith(attempts: 3))));
      expect(
        sample(),
        isNot(equals(sample().copyWith(lastError: const JobError(code: 'z')))),
      );
    });

    test('fromJson rechaza valores que el modelo no conoce', () {
      final json = sample().toJson();

      expect(
        () => SyncJob.fromJson({...json, 'type': 'otro'}),
        throwsFormatException,
      );
      expect(
        () => SyncJob.fromJson({...json, 'state': 'otro'}),
        throwsFormatException,
      );
      expect(
        () => SyncJob.fromJson({...json, 'lane': 'otro'}),
        throwsFormatException,
      );
    });
  });

  group('NewJob', () {
    test('el carril por defecto sale del tipo', () {
      expect(
        NewJob(
          id: 'a',
          type: JobType.photo,
          ownerId: 'u',
          createdAt: DateTime.utc(2026),
        ).lane,
        JobLane.photos,
      );
      for (final type in [
        JobType.report,
        JobType.product,
        JobType.visitEntry,
        JobType.visitExit,
      ]) {
        expect(type.defaultLane, JobLane.data, reason: type.name);
      }
    });
  });

  group('nombres persistidos', () {
    test('no cambian nunca (un almacén viejo tiene que seguir leyéndose)', () {
      expect(JobType.values.map((e) => e.wireName), [
        'report',
        'photo',
        'product',
        'visit_entry',
        'visit_exit',
      ]);
      expect(JobState.values.map((e) => e.wireName), [
        'pending',
        'in_flight',
        'done',
        'invalid',
      ]);
      expect(JobLane.values.map((e) => e.wireName), ['data', 'photos']);
    });

    test('cada nombre vuelve a su valor', () {
      for (final e in JobType.values) {
        expect(JobType.fromWireName(e.wireName), e);
      }
      for (final e in JobState.values) {
        expect(JobState.fromWireName(e.wireName), e);
      }
      for (final e in JobLane.values) {
        expect(JobLane.fromWireName(e.wireName), e);
      }
    });
  });
}
