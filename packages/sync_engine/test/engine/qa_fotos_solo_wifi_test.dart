// QA #40 (SYNC-33): casos límite del aviso «fotos esperando Wi-Fi» y de la
// política, probados con el motor real y los dobles del paquete.

import 'dart:async';

import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

import 'rig.dart';

/// Una política que nunca contesta (la lectura de la red o de la preferencia
/// quedó colgada).
final class _HungPolicy implements PhotoUploadPolicy {
  @override
  Future<PhotoUploadVerdict> check() => Completer<PhotoUploadVerdict>().future;
}

void main() {
  late FakePhotoUploadPolicy policy;
  late EngineRig rig;

  setUp(() {
    policy = FakePhotoUploadPolicy(PhotoUploadVerdict.waitForWifi);
    rig = EngineRig(photoPolicy: policy);
  });
  tearDown(() => rig.dispose());

  test(
    'las fotos de un reporte rechazado no se cuentan como «esperando Wi-Fi»: '
    'conectarse al Wi-Fi no las va a sacar',
    () async {
      await rig.enqueue('reporte');
      await rig.enqueue(
        'foto',
        type: JobType.photo,
        dependsOn: ['reporte'],
        bytes: 4 * 1024 * 1024,
      );
      rig.transport.script('reporte', [
        const JobInvalid(error: JobError(code: 'validacion')),
      ]);

      await rig.engine.syncNow();

      expect(await rig.stateOf('reporte'), JobState.invalid);
      expect(
        rig.progress.latest!.photosWaitForWifi,
        isFalse,
        reason:
            'la foto espera al reporte (que necesita atención), no al Wi-Fi: '
            'el aviso «Conectate a una red Wi-Fi» sería falso',
      );
    },
    skip:
        'QA #40: las fotos de un reporte rechazado cuentan como «esperando '
        'Wi-Fi» y el aviso manda a conectarse a Wi-Fi sin que sirva',
  );

  test('encender la preferencia con fotos pendientes avisa que esperan, sin '
      'esperar otra señal', () async {
    policy.verdict = PhotoUploadVerdict.allowed;
    await rig.enqueue('foto', type: JobType.photo, bytes: 1024);
    rig.transport.script('foto', [
      const JobRetry(error: JobError(code: 'red')),
    ]);
    await rig.engine.syncNow();
    expect(rig.progress.latest!.photosWaitForWifi, isFalse);

    // El piletero enciende «solo con Wi-Fi» estando con datos móviles.
    policy.verdict = PhotoUploadVerdict.waitForWifi;
    await rig.fire(SyncTriggerReason.preferenceChanged);
    await rig.settle();

    expect(rig.progress.latest!.photosWaitForWifi, isTrue);
    expect(rig.transport.sendsOf('foto'), 1, reason: 'no se reintenta');
  });

  test(
    'apagar y volver a encender rápido no manda ninguna foto de más',
    () async {
      await rig.enqueue('foto', type: JobType.photo, bytes: 1024);
      await rig.engine.syncNow();

      policy.verdict = PhotoUploadVerdict.allowed;
      await rig.fire(SyncTriggerReason.preferenceChanged);
      policy.verdict = PhotoUploadVerdict.waitForWifi;
      await rig.fire(SyncTriggerReason.preferenceChanged);
      await rig.settle();

      // Pase lo que pase con la carrera, nunca más de un envío y sin error.
      expect(rig.transport.sendsOf('foto'), lessThanOrEqualTo(1));
      final job = (await rig.store.get('foto'))!;
      expect(job.lastError, isNull);
      expect(job.attempts, lessThanOrEqualTo(1));
    },
  );

  test(
    'una política colgada no traba para siempre la salida de los datos',
    () async {
      await rig.dispose();
      rig = EngineRig(photoPolicy: _HungPolicy());
      await rig.enqueue('foto', type: JobType.photo, bytes: 1024);
      await rig.enqueue('reporte');

      // Los datos salen antes de preguntar por las fotos.
      unawaited(rig.engine.syncNow());
      await _turnos();
      expect(rig.transport.sendsOf('reporte'), 1);

      // Llega un dato nuevo y el piletero toca «Sincronizar ahora»: tiene que
      // salir, aunque la lectura de la red esté colgada.
      await rig.enqueue('visita', type: JobType.visitEntry);
      unawaited(rig.engine.syncNow());
      await _turnos();
      expect(rig.transport.sendsOf('visita'), 1);
    },
    skip:
        'QA #40: una política que nunca contesta deja el ciclo en '
        '«sincronizando» y ni siquiera salen los datos (sin tope de tiempo)',
  );
}

Future<void> _turnos() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
