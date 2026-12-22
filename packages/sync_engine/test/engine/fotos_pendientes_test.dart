// Fotos pendientes en los avisos de avance (front-pileteria-pileteros-mobile#106):
// la notificación dice «Foto 2 de 3» contando solo fotos, así que el aviso trae
// cuántas fotos faltan, aparte de cuántos trabajos faltan.

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  test('cuenta solo las fotos, no los datos ni las visitas', () async {
    await rig.enqueue('rep');
    await rig.enqueue('p1', type: JobType.product);
    await rig.enqueue('v1', type: JobType.visitEntry);
    await rig.enqueue('f1', type: JobType.photo);
    await rig.enqueue('f2', type: JobType.photo);

    final snapshot = await rig.engine.progressNow();

    expect(snapshot.pendingJobs, 5);
    expect(snapshot.pendingPhotos, 2);
  });

  test('sin fotos pendientes vale 0', () async {
    await rig.enqueue('rep');

    final snapshot = await rig.engine.progressNow();

    expect(snapshot.pendingJobs, 1);
    expect(snapshot.pendingPhotos, 0);
  });

  test('baja de a una a medida que salen las fotos y llega a 0', () async {
    await rig.enqueue('rep');
    await rig.enqueue('f1', type: JobType.photo);
    await rig.enqueue('f2', type: JobType.photo);
    await rig.enqueue('f3', type: JobType.photo);

    await rig.engine.syncNow();

    final photos = [for (final p in rig.progress.published) p.pendingPhotos];
    expect(photos.first, 3);
    expect(photos.last, 0);
    expect(
      photos,
      orderedEquals([...photos]..sort((a, b) => b.compareTo(a))),
      reason: 'las fotos que faltan nunca suben durante un ciclo sin encolar',
    );
    expect(photos, containsAll([3, 2, 1, 0]));
  });

  test('el aviso de la foto en curso trae las fotos que faltan, la suya '
      'incluida', () async {
    await rig.enqueue('f1', type: JobType.photo);
    await rig.enqueue('f2', type: JobType.photo);
    rig.transport.hold('f1');

    final cycle = rig.engine.syncNow();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    final active = rig.progress.published.lastWhere((p) => p.active != null);
    expect(active.active!.jobId, 'f1');
    expect(active.pendingPhotos, 2);

    rig.transport.release('f1');
    await cycle;
  });

  test('una foto con trabajo inválido deja de contar como pendiente', () async {
    await rig.enqueue('f1', type: JobType.photo);
    await rig.enqueue('f2', type: JobType.photo);
    rig.transport.script('f1', [
      const JobInvalid(error: JobError(code: 'x', message: 'no')),
    ]);

    await rig.engine.syncNow();

    final last = rig.progress.published.last;
    expect(last.pendingPhotos, 0);
    expect(last.invalidJobs, 1);
  });
}
