// test/presentation/features/sync/sync_overview_test.dart
//
// SYNC-32: lo que la pantalla y el indicador dicen de la cola, con los textos
// del informe §5.10, sin pantalla.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:sync_engine/sync_engine.dart';

import 'fake_sync_engine.dart';

Future<SyncOverview> _build(
  SyncRig rig, {
  SyncProgress progress = const SyncProgress(),
}) async => SyncOverview.build(
  jobs: await rig.store.list(ownerId: rig.ownerId),
  progress: progress,
);

void main() {
  group('estado de cada reporte (§5.10)', () {
    test('sin enviar nada: «En el teléfono»', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1', photos: 2);
      final overview = await _build(rig);
      expect(overview.groups.single.statusLabel, 'En el teléfono');
      expect(overview.groups.single.kind, SyncGroupKind.report);
    });

    test('con un trabajo en vuelo: «Enviando»', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1', photos: 2);
      final claimed = await rig.store.claimReady(
        ownerId: 'u1',
        now: SyncRig.now,
      );
      expect(claimed.single.id, 'r1');
      final overview = await _build(rig);
      expect(overview.groups.single.statusLabel, 'Enviando');
    });

    test(
      'reporte enviado y fotos que faltan: «Enviado, faltan 2 fotos»',
      () async {
        final rig = SyncRig();
        await rig.enqueueReport('r1', photos: 3);
        await rig.markDone(['r1', 'r1-f1']);
        final group = (await _build(rig)).groups.single;
        expect(group.statusLabel, 'Enviado, faltan 2 fotos');
        expect(group.photosDone, 1);
        expect(group.photosTotal, 3);
      },
    );

    test('singular: «Enviado, falta 1 foto»', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1', photos: 2);
      await rig.markDone(['r1', 'r1-f1']);
      expect(
        (await _build(rig)).groups.single.statusLabel,
        'Enviado, falta 1 foto',
      );
    });

    test('con un trabajo inválido: «Necesita atención»', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1', photos: 2);
      await rig.makeInvalid('r1-f1', 'archivo_vacio');
      final overview = await _build(rig);
      expect(overview.groups.single.statusLabel, 'Necesita atención');
      expect(overview.attention, hasLength(1));
      expect(overview.pending, isEmpty);
    });

    test('un grupo con todo hecho no se muestra', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1', photos: 1);
      await rig.markDone(['r1', 'r1-f1']);
      expect((await _build(rig)).isEmpty, isTrue);
    });

    test('visita y producto suelto tienen su nombre', () async {
      final rig = SyncRig();
      await rig.enqueueVisit('v1');
      await rig.store.enqueue(
        NewJob(
          id: 'p1',
          type: JobType.product,
          ownerId: 'u1',
          createdAt: SyncRig.now,
        ),
      );
      final titles = (await _build(rig)).groups.map((g) => g.kind).toList();
      expect(titles, [SyncGroupKind.visit, SyncGroupKind.product]);
    });

    test('el título por defecto lleva la fecha y la hora locales', () {
      final local = DateTime(2026, 12, 20, 9, 5);
      expect(
        defaultSyncGroupTitle(SyncGroupKind.report, local),
        'Reporte del 20/12, 09:05',
      );
    });

    test('quien conoce la pileta puede poner su nombre', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1');
      final overview = SyncOverview.build(
        jobs: await rig.store.list(ownerId: 'u1'),
        progress: const SyncProgress(),
        groupTitle: (kind, jobs) => 'Reporte de Pileta Norte',
      );
      expect(overview.groups.single.title, 'Reporte de Pileta Norte');
    });
  });

  group('indicador global (§5.10)', () {
    test('sin pendientes: «Todo enviado»', () async {
      final overview = await _build(SyncRig());
      expect(overview.indicator.label, 'Todo enviado');
      expect(overview.indicator.kind, SyncIndicatorKind.allSent);
    });

    test('subiendo fotos: «Enviando 3 de 8 fotos»', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1', photos: 8);
      await rig.markDone(['r1', 'r1-f1', 'r1-f2']);
      final overview = await _build(
        rig,
        progress: const SyncProgress(
          phase: SyncPhase.syncing,
          pendingJobs: 6,
          active: ActiveTransfer(
            jobId: 'r1-f3',
            type: JobType.photo,
            group: 'r1',
            sentBytes: 1,
            totalBytes: 4,
          ),
        ),
      );
      expect(overview.indicator.label, 'Enviando 3 de 8 fotos');
      expect(overview.indicator.kind, SyncIndicatorKind.sending);
    });

    test('enviando datos (no una foto)', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1');
      final overview = await _build(
        rig,
        progress: const SyncProgress(phase: SyncPhase.syncing, pendingJobs: 1),
      );
      expect(overview.indicator.label, 'Enviando lo pendiente');
    });

    test('sin red: «Sin conexión: 2 reportes esperan»', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1');
      await rig.enqueueReport('r2');
      final overview = await _build(
        rig,
        progress: const SyncProgress(phase: SyncPhase.offline, pendingJobs: 2),
      );
      expect(overview.indicator.label, 'Sin conexión: 2 reportes esperan');
      expect(overview.indicator.count, 2);
    });

    test(
      'sin red, un solo reporte: «Sin conexión: 1 reporte espera»',
      () async {
        final rig = SyncRig();
        await rig.enqueueReport('r1');
        final overview = await _build(
          rig,
          progress: const SyncProgress(
            phase: SyncPhase.offline,
            pendingJobs: 1,
          ),
        );
        expect(overview.indicator.label, 'Sin conexión: 1 reporte espera');
      },
    );

    test('sin red y sin nada pendiente: «Todo enviado»', () async {
      final overview = await _build(
        SyncRig(),
        progress: const SyncProgress(phase: SyncPhase.offline),
      );
      expect(overview.indicator.label, 'Todo enviado');
    });

    test('un trabajo inválido: «Necesita atención»', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1', photos: 1);
      await rig.makeInvalid('r1-f1', 'archivo_vacio');
      final overview = await _build(
        rig,
        progress: const SyncProgress(invalidJobs: 1),
      );
      expect(overview.indicator.label, 'Necesita atención');
      expect(overview.indicator.kind, SyncIndicatorKind.needsAttention);
    });

    test('sin sesión no es un error: pide iniciar sesión', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1');
      final overview = await _build(
        rig,
        progress: const SyncProgress(
          phase: SyncPhase.needsSession,
          pendingJobs: 1,
        ),
      );
      expect(overview.indicator.label, 'Iniciá sesión para terminar de enviar');
    });

    test('el servidor pidió esperar', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1');
      final overview = await _build(
        rig,
        progress: const SyncProgress(phase: SyncPhase.waiting, pendingJobs: 1),
      );
      expect(overview.indicator.kind, SyncIndicatorKind.waiting);
    });

    test(
      'pendiente y quieto: «En el teléfono: 1 reporte por enviar»',
      () async {
        final rig = SyncRig();
        await rig.enqueueReport('r1');
        final overview = await _build(
          rig,
          progress: const SyncProgress(pendingJobs: 1),
        );
        expect(
          overview.indicator.label,
          'En el teléfono: 1 reporte por enviar',
        );
      },
    );

    test('solo con el aviso (cola ilegible) no inventa reportes', () {
      final indicator = computeSyncIndicator(
        const SyncProgress(phase: SyncPhase.offline, pendingJobs: 3),
        const [],
      );
      expect(indicator.label, 'Sin conexión: 3 envíos esperan');
    });
  });

  group('descartar', () {
    test('avisa todo lo que depende, directa o indirectamente', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1', photos: 2, products: 1);
      final overview = await _build(rig);
      final report = overview.groups.single.jobs.first;
      expect(
        overview.dependentsOf(report).map((j) => j.id),
        unorderedEquals(['r1-f1', 'r1-f2', 'r1-p1']),
      );
      expect(
        syncDescribeJobs(overview.dependentsOf(report)),
        '2 fotos y 1 producto',
      );
      final photo = overview.groups.single.photos.first;
      expect(overview.dependentsOf(photo), isEmpty);
    });
  });

  group('textos', () {
    test(
      'un código desconocido da el motivo genérico, nunca el texto crudo',
      () {
        final text = syncErrorText(
          'PGRST999: relation "x" does not exist',
          isInvalid: true,
        );
        expect(text, kSyncGenericInvalidReason);
        expect(text, isNot(contains('relation')));
      },
    );

    test('sin código tampoco hay error crudo', () {
      expect(syncErrorText(null, isInvalid: true), kSyncGenericInvalidReason);
      expect(syncErrorText(null, isInvalid: false), kSyncGenericRetryReason);
    });

    test('los códigos conocidos tienen su motivo', () {
      for (final code in [
        'archivo_no_encontrado',
        'archivo_vacio',
        'tipo_no_permitido',
        'pileta_no_asignada',
        'producto_inexistente',
      ]) {
        expect(
          syncErrorText(code, isInvalid: true),
          isNot(kSyncGenericInvalidReason),
          reason: code,
        );
      }
    });

    test('el texto de descartar nombra la foto y el reporte', () {
      expect(
        syncDiscardBody(
          jobTitle: 'Foto 2 de 3',
          groupTitle: 'Reporte del 20/12, 15:00',
        ),
        'Vas a descartar: Foto 2 de 3 del Reporte del 20/12, 15:00.',
      );
      expect(
        syncDiscardDone(
          jobTitle: 'Foto 2 de 3',
          groupTitle: 'Reporte del 20/12, 15:00',
        ),
        'Se descartó Foto 2 de 3.',
      );
    });

    test('para el reporte entero queda el texto con el título del grupo', () {
      expect(
        syncDiscardBody(groupTitle: 'Reporte del 20/12, 15:00'),
        'Vas a descartar: Reporte del 20/12, 15:00.',
      );
      expect(
        syncDiscardDone(groupTitle: 'Reporte del 20/12, 15:00'),
        'Se descartó Reporte del 20/12, 15:00.',
      );
    });

    test('tamaños en lenguaje llano', () {
      expect(formatSyncBytes(0), '0 B');
      expect(formatSyncBytes(512), '512 B');
      expect(formatSyncBytes(40 * 1024), '40 KB');
      expect(formatSyncBytes((1.2 * 1024 * 1024).round()), '1,2 MB');
      expect(formatSyncBytes(4 * 1024 * 1024), '4,0 MB');
      expect(formatSyncBytes(2560 * 1024 * 1024), '2,5 GB');
    });
  });
}
