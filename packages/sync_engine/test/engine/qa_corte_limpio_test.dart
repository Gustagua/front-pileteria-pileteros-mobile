// QA de #76 (M-38b): casos límite del corte limpio del motor que no cubre
// `corte_limpio_test.dart`: el envío cortado que sigue avisando su avance, lo
// que publica el motor al cortar, esperas que sobreviven al corte, trabajos
// con dependencia y cortes a mitad de la cola.

import 'dart:async';

import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

import 'rig.dart';

/// Un transporte que deja colgado cada envío y guarda su `onProgress`, para
/// poder simular un envío cortado que sigue avisando.
final class _HangingTransport implements JobTransport {
  final List<String> sent = [];
  final Map<String, List<TransferProgress?>> progressOf = {};
  final Map<String, List<Completer<JobResult>>> pending = {};

  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) {
    sent.add(job.id);
    progressOf.putIfAbsent(job.id, () => []).add(onProgress);
    final completer = Completer<JobResult>();
    pending.putIfAbsent(job.id, () => []).add(completer);
    return completer.future;
  }
}

void main() {
  late InMemoryRig rig;

  setUp(() => rig = InMemoryRig());
  tearDown(() => rig.dispose());

  test('al cortar, lo último que se publica no dice «sincronizando» ni deja '
      'una transferencia activa', () async {
    await rig.enqueue('foto1', type: JobType.photo);
    await rig.enqueue('foto2', type: JobType.photo);
    rig.transport.hold('foto1');
    final cycle = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);

    rig.engine.interrupt();
    await cycle;

    final last = rig.progress.latest!;
    expect(last.phase, isNot(SyncPhase.syncing));
    expect(last.active, isNull);
    expect(last.pendingJobs, 2);
  });

  test('cortar no cuenta la sincronización como completa mientras queda '
      'trabajo pendiente', () async {
    await rig.enqueue('foto1', type: JobType.photo);
    rig.transport.hold('foto1');
    final cycle = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);

    rig.engine.interrupt();
    await cycle;

    expect(rig.progress.latest!.lastFullSyncAt, isNull);
  });

  test(
    'flush() vuelve apenas se corta, aunque el envío no conteste nunca',
    () async {
      await rig.enqueue('foto1', type: JobType.photo);
      rig.transport.hold('foto1');
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);

      final flushed = rig.engine.flush();
      rig.engine.interrupt();

      await flushed.timeout(const Duration(seconds: 2));
      await cycle;
      expect(await rig.stateOf('foto1'), JobState.pending);
    },
  );

  test('la espera de un trabajo que falló antes del corte sobrevive al corte '
      'y a resume()', () async {
    await rig.enqueue('foto1', type: JobType.photo);
    await rig.enqueue('foto2', type: JobType.photo);
    rig.transport.script('foto1', [const JobRetry(error: JobError(code: 'x'))]);
    rig.transport.hold('foto2');
    final cycle = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    final waitUntil = (await rig.store.get('foto1'))!.nextAttemptAt;
    expect(waitUntil, isNotNull, reason: 'preparación: foto1 quedó esperando');

    rig.engine.interrupt();
    await cycle;
    rig.transport.release('foto2');
    rig.engine.resume();
    await rig.engine.trigger(SyncTriggerReason.appResumed);

    expect(rig.transport.sendsOf('foto1'), 1, reason: 'sigue esperando');
    expect((await rig.store.get('foto1'))!.nextAttemptAt, waitUntil);
  });

  test('una visita cortada en el aire no deja salir su salida antes de que '
      'termine la entrada', () async {
    await rig.enqueue('entrada', type: JobType.visitEntry);
    await rig.enqueue(
      'salida',
      type: JobType.visitExit,
      dependsOn: const ['entrada'],
    );
    rig.transport.hold('entrada');
    final cycle = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);

    rig.engine.interrupt();
    await cycle;
    rig.engine.resume();
    rig.transport.release('entrada');
    await rig.engine.syncNow();

    final order = [for (final j in rig.transport.sent) j.id];
    expect(order.indexOf('salida'), greaterThan(order.lastIndexOf('entrada')));
    expect(await rig.stateOf('salida'), JobState.done);
  });

  test('cortar, volver y cortar de nuevo deja siempre todo pendiente y nada '
      'en vuelo', () async {
    for (var i = 1; i <= 3; i++) {
      await rig.enqueue('foto$i', type: JobType.photo);
    }
    for (var round = 0; round < 3; round++) {
      rig.transport.hold('foto1');
      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);
      rig.engine.interrupt();
      await cycle;
      rig.transport.release('foto1');
      rig.engine.resume();
      expect(await rig.withState(JobState.inFlight), isEmpty);
      expect((await rig.store.get('foto1'))!.attempts, 0);
    }
  });

  group('un envío cortado que sigue vivo', () {
    late _HangingTransport hanging;
    late SyncEngine engine;
    late InMemorySyncProgress progress;
    late InMemoryJobStore store;

    setUp(() {
      hanging = _HangingTransport();
      progress = InMemorySyncProgress();
      store = InMemoryJobStore();
      engine = SyncEngine(
        store: store,
        transport: hanging,
        session: FakeSession(kUser),
        clock: FakeClock(),
        progress: progress,
      );
    });
    tearDown(() async {
      await engine.dispose();
      progress.dispose();
    });

    Future<void> enqueuePhoto() => store.enqueue(
      NewJob(
        id: 'foto1',
        type: JobType.photo,
        ownerId: kUser,
        createdAt: DateTime.utc(2026, 12, 21),
        payload: const {'bytes': 1000},
      ),
    );

    test(
      'sus avisos de avance no pisan el avance del envío nuevo de la misma '
      'foto',
      () async {
        await enqueuePhoto();
        final first = engine.syncNow();
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        final staleProgress = hanging.progressOf['foto1']!.first!;

        engine.interrupt();
        await first;
        engine.resume();
        final second = engine.syncNow();
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(hanging.sent, ['foto1', 'foto1']);

        // El envío nuevo avisa 100 de 1000; el viejo, ya cortado, 900.
        hanging.progressOf['foto1']![1]!(100, 1000);
        staleProgress(900, 1000);

        expect(
          progress.latest!.active!.sentBytes,
          100,
          reason: 'el aviso de un envío cortado no cuenta',
        );
        hanging.pending['foto1']![1].complete(const JobDone());
        await second;
      },
      skip:
          'QA #76: el aviso de avance de un envío cortado se mezcla con el del '
          'envío nuevo de la misma foto (mismo jobId): la barra salta a un '
          'valor viejo',
    );

    test('lo que el envío cortado conteste más tarde no cambia el estado del '
        'trabajo que ya se reenvió', () async {
      await enqueuePhoto();
      final first = engine.syncNow();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      engine.interrupt();
      await first;
      engine.resume();
      final second = engine.syncNow();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      // El viejo falla, tarde, mientras el nuevo sigue en el aire.
      hanging.pending['foto1']![0].complete(
        const JobInvalid(error: JobError(code: 'viejo')),
      );
      await Future<void>.delayed(Duration.zero);
      expect((await store.get('foto1'))!.state, JobState.inFlight);

      hanging.pending['foto1']![1].complete(const JobDone());
      await second;
      expect((await store.get('foto1'))!.state, JobState.done);
    });
  });
}

/// El [EngineRig] del paquete con los nombres que usan estos tests.
typedef InMemoryRig = EngineRig;
