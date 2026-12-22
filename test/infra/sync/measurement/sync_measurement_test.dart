// test/infra/sync/measurement/sync_measurement_test.dart
//
// SYNC-34 (mobile#41): se anota, sin datos personales, cuánto pesa cada foto y
// cuánto tarda desde la captura hasta la confirmación, los trabajos inválidos y
// la antigüedad de la cola. Todo sale agrupado y nada de lo medido puede romper
// la sincronización.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/crash_reporting/crash_reporter.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/measurement/measuring_job_store.dart';
import 'package:gpg/infra/sync/measurement/sync_measurement_recorder.dart';
import 'package:gpg/infra/sync/measurement/sync_measurement_task.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const _owner = 'user-1';

final class _FakeReporter implements CrashReporter {
  _FakeReporter({this.enabled = true, this.throws = false});

  final bool enabled;
  final bool throws;
  final List<({String name, Map<String, dynamic> ctx})> events = [];

  @override
  bool get isEnabled => enabled;

  @override
  void captureMeasurement(String name, {Map<String, dynamic>? ctx}) {
    if (throws) throw StateError('el reporter falló');
    events.add((name: name, ctx: ctx ?? const {}));
  }

  @override
  void captureError(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) {}

  @override
  void identifyUser(String userId) {}

  @override
  void clearUser() {}
}

void main() {
  late FakeClock clock;
  late InMemoryJobStore inner;
  late _FakeReporter reporter;
  late SyncMeasurementRecorder recorder;
  late MeasuringJobStore store;
  String? user;

  SyncMeasurementRecorder buildRecorder({
    _FakeReporter? withReporter,
    int flushThreshold = 20,
  }) => SyncMeasurementRecorder(
    reporter: withReporter ?? reporter,
    store: inner,
    currentUserId: () => user,
    clock: clock,
    flushThreshold: flushThreshold,
  );

  setUp(() {
    clock = FakeClock(DateTime.utc(2026, 12, 21, 12));
    inner = InMemoryJobStore();
    reporter = _FakeReporter();
    user = _owner;
    recorder = buildRecorder();
    store = MeasuringJobStore(inner: inner, recorder: recorder);
  });

  NewJob photoJob(
    String id, {
    int bytes = 4000000,
    DateTime? capturedAt,
    bool discard = false,
    DateTime? createdAt,
  }) => NewJob(
    id: id,
    type: JobType.photo,
    ownerId: _owner,
    createdAt: createdAt ?? clock.now(),
    group: 'borrador-secreto',
    payload:
        (discard
                ? PhotoJobPayload.discarded(
                    photoId: id,
                    reportLocalId: 'borrador-secreto',
                    relativePath: 'report_photos/ana-garcia_1.jpg',
                  )
                : PhotoJobPayload.forCapturedFile(
                    photoId: id,
                    reportLocalId: 'borrador-secreto',
                    relativePath: 'report_photos/ana-garcia_1.jpg',
                    bytes: bytes,
                    capturedAt: capturedAt,
                  ))
            .toJson(),
  );

  /// Lleva [id] por todo el camino hasta `done` a las [at].
  Future<void> confirm(String id, DateTime at) async {
    final claimed = await store.claimReady(
      ownerId: _owner,
      now: clock.now(),
      limit: 10,
    );
    for (final job in claimed) {
      if (job.id != id) {
        await store.markPending(job.id, countAttempt: false);
      }
    }
    await store.markDone(id, at: at);
  }

  group('fotos', () {
    test('una foto confirmada sale con su peso y los tiempos', () async {
      final captured = clock.now().subtract(const Duration(minutes: 30));
      await store.enqueue(photoJob('f1', capturedAt: captured));
      clock.advance(const Duration(minutes: 10));
      await confirm('f1', clock.now());

      await recorder.flush();

      expect(reporter.events, hasLength(1));
      final event = reporter.events.single;
      expect(event.name, syncMeasurePhotosEvent);
      expect(event.ctx['cantidad'], 1);
      expect(event.ctx['bytes_maximo'], 4000000);
      expect(event.ctx['segundos_maximo'], 40 * 60);
      expect(event.ctx['fotos'], [
        {
          'bytes': 4000000,
          'captura_a_confirmacion_s': 40 * 60,
          'encolado_a_confirmacion_s': 10 * 60,
          'intentos': 0,
        },
      ]);
    });

    test('sin hora de captura mide desde el encolado y lo dice', () async {
      await store.enqueue(photoJob('f1'));
      clock.advance(const Duration(seconds: 90));
      await confirm('f1', clock.now());

      await recorder.flush();

      final sample =
          (reporter.events.single.ctx['fotos'] as List).single as Map;
      expect(sample.containsKey('captura_a_confirmacion_s'), isFalse);
      expect(sample['encolado_a_confirmacion_s'], 90);
      expect(reporter.events.single.ctx['segundos_maximo'], 90);
    });

    test('cuenta los intentos fallidos de la foto', () async {
      await store.enqueue(photoJob('f1'));
      final claimed = await store.claimReady(ownerId: _owner, now: clock.now());
      await store.markPending(claimed.single.id);
      await confirm('f1', clock.now());

      await recorder.flush();

      final sample =
          (reporter.events.single.ctx['fotos'] as List).single as Map;
      expect(sample['intentos'], 1);
    });

    test('varias fotos salen juntas en un solo evento', () async {
      await store.enqueue(photoJob('f1', bytes: 1000000));
      await store.enqueue(photoJob('f2', bytes: 9000000));
      await confirm('f1', clock.now());
      await confirm('f2', clock.now());

      await recorder.flush();

      expect(reporter.events, hasLength(1));
      expect(reporter.events.single.ctx['cantidad'], 2);
      expect(reporter.events.single.ctx['bytes_maximo'], 9000000);
    });

    test('una foto que solo se descarta no se mide', () async {
      await store.enqueue(photoJob('f1', discard: true));
      await confirm('f1', clock.now());

      await recorder.flush();

      expect(reporter.events, isEmpty);
    });

    test('lo que no es una foto no se mide como foto', () async {
      await store.enqueue(
        NewJob(
          id: 'r1',
          type: JobType.report,
          ownerId: _owner,
          createdAt: clock.now(),
        ),
      );
      await confirm('r1', clock.now());

      await recorder.flush();

      expect(reporter.events, isEmpty);
    });

    test('un reloj que retrocedió no da tiempos negativos', () async {
      await store.enqueue(
        photoJob('f1', capturedAt: clock.now().add(const Duration(hours: 5))),
      );
      await confirm('f1', clock.now());

      await recorder.flush();

      final sample =
          (reporter.events.single.ctx['fotos'] as List).single as Map;
      expect(sample['captura_a_confirmacion_s'], 0);
    });

    test('al juntar el umbral salen sin esperar al cierre del ciclo', () async {
      recorder = buildRecorder(flushThreshold: 2);
      store = MeasuringJobStore(inner: inner, recorder: recorder);
      await store.enqueue(photoJob('f1'));
      await store.enqueue(photoJob('f2'));
      await store.enqueue(photoJob('f3'));
      await confirm('f1', clock.now());
      expect(reporter.events, isEmpty);
      await confirm('f2', clock.now());
      expect(reporter.events, hasLength(1));
      await confirm('f3', clock.now());
      await recorder.flush();
      expect(reporter.events, hasLength(2));
      expect(reporter.events.last.ctx['cantidad'], 1);
    });

    test(
      'flush sin muestras no manda nada y no repite lo ya enviado',
      () async {
        await recorder.flush();
        expect(reporter.events, isEmpty);

        await store.enqueue(photoJob('f1'));
        await confirm('f1', clock.now());
        await recorder.flush();
        await recorder.flush();
        expect(reporter.events, hasLength(1));
      },
    );
  });

  group('trabajos inválidos', () {
    test('sale el tipo, el código y la edad, nunca el mensaje', () async {
      await store.enqueue(photoJob('f1'));
      clock.advance(const Duration(hours: 2));
      final claimed = await store.claimReady(ownerId: _owner, now: clock.now());
      await store.markInvalid(
        claimed.single.id,
        error: const JobError(
          code: 'tipo_no_permitido',
          message: 'La foto de ana@gustagua.com no se puede enviar',
        ),
      );

      await recorder.flush();

      expect(reporter.events, hasLength(1));
      final event = reporter.events.single;
      expect(event.name, syncMeasureInvalidEvent);
      expect(event.ctx['cantidad'], 1);
      expect(event.ctx['trabajos'], [
        {
          'tipo': 'photo',
          'codigo': 'tipo_no_permitido',
          'intentos': 0,
          'edad_s': 2 * 3600,
          'bytes': 4000000,
        },
      ]);
      expect(jsonEncode(event.ctx), isNot(contains('ana@gustagua.com')));
    });

    test('un inválido sin código queda como sin_codigo', () async {
      await store.enqueue(
        NewJob(
          id: 'v1',
          type: JobType.visitEntry,
          ownerId: _owner,
          createdAt: clock.now(),
        ),
      );
      final claimed = await store.claimReady(ownerId: _owner, now: clock.now());
      await store.markInvalid(
        claimed.single.id,
        error: const JobError(code: ''),
      );

      await recorder.flush();

      final sample =
          (reporter.events.single.ctx['trabajos'] as List).single as Map;
      expect(sample['tipo'], 'visit_entry');
      expect(sample.containsKey('bytes'), isFalse);
    });
  });

  group('cola', () {
    test('informa lo más viejo, lo pendiente y lo inválido', () async {
      await store.enqueue(photoJob('f1', bytes: 3000000));
      clock.advance(const Duration(hours: 30));
      await store.enqueue(photoJob('f2', bytes: 5000000));
      await store.enqueue(
        NewJob(
          id: 'r9',
          type: JobType.report,
          ownerId: _owner,
          createdAt: clock.now(),
        ),
      );
      final claimed = await store.claimReady(
        ownerId: _owner,
        now: clock.now(),
        lane: JobLane.data,
      );
      await store.markInvalid(
        claimed.single.id,
        error: const JobError(code: 'x'),
      );

      await recorder.queueSnapshot();

      final event = reporter.events.single;
      expect(event.name, syncMeasureQueueEvent);
      expect(event.ctx['pendientes'], 2);
      expect(event.ctx['invalidos'], 1);
      expect(event.ctx['fotos_pendientes'], 2);
      expect(event.ctx['bytes_pendientes'], 8000000);
      expect(event.ctx['mas_antiguo_s'], 30 * 3600);
      expect(event.ctx['mas_antiguo_tipo'], 'photo');
      expect(event.ctx['mas_antiguo_supera_24h'], isTrue);
      expect(event.ctx['invalido_mas_antiguo_s'], 0);
    });

    test('una cola de menos de un día no se marca como vieja', () async {
      await store.enqueue(photoJob('f1'));
      clock.advance(const Duration(hours: 3));

      await recorder.queueSnapshot();

      expect(reporter.events.single.ctx['mas_antiguo_supera_24h'], isFalse);
    });

    test('una cola vacía no dice nada', () async {
      await recorder.queueSnapshot();
      expect(reporter.events, isEmpty);

      await store.enqueue(photoJob('f1'));
      await confirm('f1', clock.now());
      await recorder.queueSnapshot();
      expect(reporter.events, isEmpty);
    });

    test('no se repite antes de una hora salvo que se fuerce', () async {
      await store.enqueue(photoJob('f1'));

      await recorder.queueSnapshot();
      await recorder.queueSnapshot();
      expect(reporter.events, hasLength(1));

      clock.advance(const Duration(minutes: 59));
      await recorder.queueSnapshot();
      expect(reporter.events, hasLength(1));

      clock.advance(const Duration(minutes: 2));
      await recorder.queueSnapshot();
      expect(reporter.events, hasLength(2));

      await recorder.queueSnapshot(force: true);
      expect(reporter.events, hasLength(3));
    });

    test('sin sesión no mira la cola', () async {
      await store.enqueue(photoJob('f1'));
      user = null;

      await recorder.queueSnapshot();

      expect(reporter.events, isEmpty);
    });

    test('solo cuenta lo del usuario actual', () async {
      await store.enqueue(photoJob('f1'));
      user = 'otro-usuario';

      await recorder.queueSnapshot();

      expect(reporter.events, isEmpty);
    });
  });

  group('tarea del ciclo', () {
    test('saca lo juntado y mira la cola', () async {
      await store.enqueue(photoJob('f1'));
      await store.enqueue(photoJob('f2'));
      await confirm('f1', clock.now());

      await SyncMeasurementTask(recorder).run(
        const SyncCycleContext(
          ownerId: _owner,
          reason: SyncTriggerReason.manual,
        ),
      );

      expect(reporter.events.map((e) => e.name), [
        syncMeasurePhotosEvent,
        syncMeasureQueueEvent,
      ]);
    });
  });

  group('seguridad', () {
    test('sin DSN (reporter inactivo) no junta ni manda nada', () async {
      final off = _FakeReporter(enabled: false);
      recorder = buildRecorder(withReporter: off);
      store = MeasuringJobStore(inner: inner, recorder: recorder);

      await store.enqueue(photoJob('f1'));
      await confirm('f1', clock.now());
      await recorder.flush();
      await recorder.queueSnapshot();

      expect(off.events, isEmpty);
    });

    test('si el reporter falla, la sincronización sigue igual', () async {
      final broken = _FakeReporter(throws: true);
      recorder = buildRecorder(withReporter: broken);
      store = MeasuringJobStore(inner: inner, recorder: recorder);
      await store.enqueue(photoJob('f1'));

      await confirm('f1', clock.now());
      await recorder.flush();
      await recorder.queueSnapshot();

      expect((await inner.get('f1'))!.state, JobState.done);
    });

    test('una foto con payload roto no impide confirmarla', () async {
      await store.enqueue(
        NewJob(
          id: 'f1',
          type: JobType.photo,
          ownerId: _owner,
          createdAt: clock.now(),
          payload: const {'cualquier': 'cosa'},
        ),
      );

      await confirm('f1', clock.now());
      await recorder.flush();

      expect((await inner.get('f1'))!.state, JobState.done);
      expect(reporter.events, isEmpty);
    });

    test('lo medido no lleva rutas, ids ni nombres', () async {
      await store.enqueue(photoJob('foto-id-123'));
      await confirm('foto-id-123', clock.now());
      await recorder.flush();
      await recorder.queueSnapshot();

      final dump = jsonEncode([for (final e in reporter.events) e.ctx]);
      for (final secret in [
        'borrador-secreto',
        'ana-garcia',
        'report_photos',
        'foto-id-123',
        _owner,
      ]) {
        expect(dump, isNot(contains(secret)), reason: secret);
      }
    });

    test('el almacén que mide se porta igual que el de adentro', () async {
      final jobs = await store.enqueueAll([photoJob('f1'), photoJob('f2')]);
      expect(jobs.map((j) => j.id), ['f1', 'f2']);
      expect(await store.get('f1'), isNotNull);
      expect(await store.list(ownerId: _owner), hasLength(2));
      expect(await store.discard('f2'), ['f2']);
      expect(await store.list(ownerId: _owner), hasLength(1));
    });
  });
}
