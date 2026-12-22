// «Subir fotos solo con Wi-Fi» (SYNC-33, mobile#40, decisión de Cristian
// 18/12/2026): con la preferencia activa y datos móviles salen los datos del
// reporte y las visitas, pero no las fotos; y el aviso de avance lo dice, con
// los bytes que quedan.

import 'dart:async';

import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

import 'rig.dart';

List<String> _ids(EngineRig rig) => [
  for (final job in rig.transport.sent) job.id,
];

void main() {
  late FakePhotoUploadPolicy policy;
  late EngineRig rig;

  setUp(() {
    policy = FakePhotoUploadPolicy(PhotoUploadVerdict.waitForWifi);
    rig = EngineRig(photoPolicy: policy);
  });
  tearDown(() => rig.dispose());

  Future<void> enqueueReportWithPhotos() async {
    await rig.enqueue('reporte');
    await rig.enqueue(
      'foto1',
      type: JobType.photo,
      dependsOn: ['reporte'],
      bytes: 3 * 1024 * 1024,
    );
    await rig.enqueue(
      'foto2',
      type: JobType.photo,
      dependsOn: ['reporte'],
      bytes: 2 * 1024 * 1024,
    );
  }

  test('sin Wi-Fi salen los datos y las visitas, pero no las fotos', () async {
    await enqueueReportWithPhotos();
    await rig.enqueue('entrada', type: JobType.visitEntry);
    await rig.enqueue('producto', type: JobType.product);

    await rig.engine.syncNow();

    expect(_ids(rig), ['reporte', 'entrada', 'producto']);
    expect(await rig.stateOf('foto1'), JobState.pending);
    expect(await rig.stateOf('foto2'), JobState.pending);
  });

  test(
    'las fotos que esperan no gastan intentos ni guardan un error',
    () async {
      await enqueueReportWithPhotos();

      await rig.engine.syncNow();
      await rig.engine.syncNow();
      await rig.engine.syncNow();

      final photo = (await rig.store.get('foto1'))!;
      expect(photo.attempts, 0);
      expect(photo.lastError, isNull);
      expect(photo.nextAttemptAt, isNull);
    },
  );

  test(
    'el aviso dice que las fotos esperan el Wi-Fi y cuántos bytes quedan',
    () async {
      await enqueueReportWithPhotos();

      await rig.engine.syncNow();

      final progress = rig.progress.latest!;
      expect(progress.photosWaitForWifi, isTrue);
      expect(progress.pendingBytes, 5 * 1024 * 1024);
      expect(progress.pendingJobs, 2, reason: 'el reporte ya salió');
      expect(progress.isAllSent, isFalse);
      // No se marca como sincronización completa mientras haya fotos esperando.
      expect(progress.lastFullSyncAt, isNull);
    },
  );

  test('al llegar el Wi-Fi las fotos salen solas, en su orden', () async {
    await enqueueReportWithPhotos();
    await rig.engine.syncNow();
    expect(_ids(rig), ['reporte']);

    policy.verdict = PhotoUploadVerdict.allowed;
    await rig.fire(SyncTriggerReason.networkRestored);
    await rig.settle();

    expect(_ids(rig), ['reporte', 'foto1', 'foto2']);
    expect(rig.progress.latest!.photosWaitForWifi, isFalse);
    expect(rig.progress.latest!.isAllSent, isTrue);
  });

  test(
    'apagar la preferencia despierta al motor sin esperar otra red',
    () async {
      await enqueueReportWithPhotos();
      await rig.engine.syncNow();

      policy.verdict = PhotoUploadVerdict.allowed;
      await rig.fire(SyncTriggerReason.preferenceChanged);
      await rig.settle();

      expect(_ids(rig), ['reporte', 'foto1', 'foto2']);
    },
  );

  test(
    '«Sincronizar ahora» tampoco saca las fotos con datos móviles',
    () async {
      await enqueueReportWithPhotos();

      await rig.engine.syncNow();
      await rig.engine.syncNow();

      expect(rig.transport.sendsOf('foto1'), 0);
      expect(rig.transport.sendsOf('foto2'), 0);
    },
  );

  test(
    'sin fotos pendientes no se avisa nada ni se pregunta a la política',
    () async {
      await rig.enqueue('reporte');

      await rig.engine.syncNow();

      expect(rig.progress.latest!.photosWaitForWifi, isFalse);
      expect(rig.progress.latest!.isAllSent, isTrue);
    },
  );

  test('una foto que ya viaja termina; la siguiente espera', () async {
    policy.verdict = PhotoUploadVerdict.allowed;
    await rig.enqueue('foto1', type: JobType.photo, bytes: 1024);
    await rig.enqueue('foto2', type: JobType.photo, bytes: 1024);
    rig.transport.hold('foto1');

    final cycle = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);
    expect(_ids(rig), ['foto1']);

    // El teléfono pasa a datos móviles mientras sube la foto 1.
    policy.verdict = PhotoUploadVerdict.waitForWifi;
    rig.transport.release('foto1');
    await cycle;

    expect(_ids(rig), ['foto1'], reason: 'la foto 2 espera el Wi-Fi');
    expect(await rig.stateOf('foto1'), JobState.done);
    expect(await rig.stateOf('foto2'), JobState.pending);
    expect(rig.progress.latest!.photosWaitForWifi, isTrue);
  });

  test('un dato que depende de una foto sigue esperando la foto', () async {
    await rig.enqueue('foto', type: JobType.photo, bytes: 1024);
    await rig.enqueue('cierre', dependsOn: ['foto']);

    await rig.engine.syncNow();

    expect(_ids(rig), isEmpty);
    expect(await rig.stateOf('cierre'), JobState.pending);
  });

  test('un dato que llega mientras las fotos esperan sale igual', () async {
    await enqueueReportWithPhotos();
    await rig.engine.syncNow();

    await rig.enqueue('salida', type: JobType.visitExit);
    await rig.engine.syncNow();

    expect(_ids(rig), ['reporte', 'salida']);
  });

  group('si la política falla', () {
    late List<Object> errors;

    setUp(() async {
      await rig.dispose();
      errors = [];
      policy = FakePhotoUploadPolicy()..failWith = StateError('sin lectura');
      rig = EngineRig(
        photoPolicy: policy,
        onError: (error, _) => errors.add(error),
      );
    });

    test('las fotos esperan, los datos salen y el error se informa', () async {
      await enqueueReportWithPhotos();

      await rig.engine.syncNow();

      expect(_ids(rig), ['reporte']);
      expect(await rig.stateOf('foto1'), JobState.pending);
      expect(rig.progress.latest!.photosWaitForWifi, isTrue);
      expect(errors, isNotEmpty, reason: 'el error se informa por onError');
    });

    test('al arreglarse, las fotos salen', () async {
      await enqueueReportWithPhotos();
      await rig.engine.syncNow();

      policy.failWith = null;
      policy.verdict = PhotoUploadVerdict.allowed;
      await rig.engine.syncNow();

      expect(_ids(rig), ['reporte', 'foto1', 'foto2']);
    });
  });

  group('sin política (por defecto)', () {
    test('las fotos salen con cualquier red, como siempre', () async {
      final plain = EngineRig();
      addTearDown(plain.dispose);
      await plain.enqueue('foto', type: JobType.photo, bytes: 1024);

      await plain.engine.syncNow();

      expect(_ids(plain), ['foto']);
      expect(plain.progress.latest!.photosWaitForWifi, isFalse);
    });
  });
}
