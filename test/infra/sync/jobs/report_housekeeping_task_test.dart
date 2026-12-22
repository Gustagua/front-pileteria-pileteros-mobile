// test/infra/sync/jobs/report_housekeeping_task_test.dart
//
// SYNC-26 (mobile#42): lo que el ciclo hace después de subir con los reportes y
// sus fotos: constancia de lo confirmado, barrido de fotos, purga y limpieza de
// borradores, en ese orden y cada paso aislado de los demás.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/jobs/report_housekeeping_task.dart';
import 'package:gpg/infra/sync/jobs/report_job_enqueuer.dart';
import 'package:gpg/infra/sync/jobs/report_markers.dart';
import 'package:gpg/infra/sync/jobs/report_reconciler.dart';
import 'package:gpg/infra/sync/photo_cleanup/photo_file_sweeper.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const _user = 'piletero-1';

class _Logger extends NullLogger {
  final List<String> errors = [];

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => errors.add('${ctx?['step']}');
}

void main() {
  late Directory dir;
  late Box<dynamic> mappings;
  late ReportMarkers markers;
  late InMemoryJobStore store;
  late FakeClock clock;
  late _Logger logger;
  late ReportHousekeepingTask task;
  late List<String> steps;
  late Directory documents;

  ReportHousekeepingTask makeTask({Future<int> Function()? cleanup}) {
    final paths = PhotoPaths(documentsDirectory: () async => documents.path);
    return ReportHousekeepingTask(
      reconciler: ReportReconciler(
        drafts: () => const [],
        markDraftComplete: (_) async {},
        store: store,
        enqueuer: ReportJobEnqueuer(jobStore: () => store, paths: paths),
        markers: markers,
      ),
      sweeper: PhotoFileSweeper(
        store: store,
        paths: paths,
        clock: clock,
        logger: logger,
      ),
      store: store,
      cleanupDrafts: cleanup ??
          () async {
            steps.add('drafts');
            return 0;
          },
      clock: clock,
      logger: logger,
    );
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('report_housekeeping_test_');
    documents = Directory('${dir.path}/docs')..createSync();
    Hive.init('${dir.path}/hive');
    mappings = await Hive.openBox<dynamic>('mappings');
    markers = ReportMarkers(mappings);
    store = InMemoryJobStore();
    clock = FakeClock();
    logger = _Logger();
    steps = [];
    task = makeTask();
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  /// Un reporte con una foto, los dos hechos, y el archivo de la foto en disco.
  Future<File> doneReport(String id, {required DateTime finishedAt}) async {
    final photoDir = Directory('${documents.path}/report_photos')
      ..createSync(recursive: true);
    final file = File('${photoDir.path}/$id.jpg')..writeAsBytesSync([1, 2, 3]);
    final photoId = photoJobId(id, 'report_photos/$id.jpg');
    await store.enqueueAll([
      NewJob(
        id: id,
        type: JobType.report,
        ownerId: _user,
        createdAt: finishedAt,
        group: id,
      ),
      NewJob(
        id: photoId,
        type: JobType.photo,
        ownerId: _user,
        createdAt: finishedAt,
        dependsOn: [id],
        group: id,
        payload: PhotoJobPayload.forCapturedFile(
          photoId: photoId,
          reportLocalId: id,
          relativePath: 'report_photos/$id.jpg',
          bytes: 3,
        ).toJson(),
      ),
    ]);
    for (final job in await store.claimReady(ownerId: _user, now: finishedAt)) {
      await store.markDone(job.id, at: finishedAt, result: {'reporte_id': 9});
    }
    for (final job in await store.claimReady(ownerId: _user, now: finishedAt)) {
      await store.markDone(
        job.id,
        at: finishedAt,
        result: {'estado': 'vinculada'},
      );
    }
    return file;
  }

  const ctx = SyncCycleContext(
    ownerId: _user,
    reason: SyncTriggerReason.appStarted,
  );

  test('deja constancia de lo confirmado ANTES de purgar y limpia los borradores',
      () async {
    final old = clock.now().subtract(const Duration(days: 8));
    await doneReport('r1', finishedAt: old);

    await task.run(ctx);

    expect(markers.isConfirmed('r1'), isTrue);
    expect(await store.list(), isEmpty); // purgado (8 días > 7)
    expect(steps, ['drafts']);
  });

  test('un trabajo hecho hace menos de 7 días no se purga (el barrido necesita '
      'saber qué archivo es)', () async {
    final recent = clock.now().subtract(const Duration(days: 4));
    await doneReport('r1', finishedAt: recent);

    await task.run(ctx);

    expect(await store.list(), hasLength(2));
    expect(markers.isConfirmed('r1'), isTrue);
  });

  test('el barrido borra la foto vinculada hace más de 72 h y no la de ayer',
      () async {
    final old = await doneReport(
      'viejo',
      finishedAt: clock.now().subtract(const Duration(hours: 80)),
    );
    final recent = await doneReport(
      'nuevo',
      finishedAt: clock.now().subtract(const Duration(hours: 5)),
    );

    await task.run(ctx);

    expect(old.existsSync(), isFalse);
    expect(recent.existsSync(), isTrue);
  });

  test('no corre más de una vez cada 15 minutos, salvo un pedido urgente',
      () async {
    await task.run(ctx);
    await task.run(ctx);
    expect(steps, ['drafts']);

    clock.advance(const Duration(minutes: 16));
    await task.run(ctx);
    expect(steps, ['drafts', 'drafts']);

    await task.run(
      const SyncCycleContext(ownerId: _user, reason: SyncTriggerReason.manual),
    );
    expect(steps, ['drafts', 'drafts', 'drafts']);
  });

  test('un paso que falla no impide los demás ni corta el ciclo', () async {
    final old = clock.now().subtract(const Duration(days: 8));
    await doneReport('r1', finishedAt: old);
    task = makeTask(cleanup: () async => throw StateError('box cerrado'));

    await task.run(ctx);

    expect(markers.isConfirmed('r1'), isTrue);
    expect(await store.list(), isEmpty);
    expect(logger.errors, ['drafts']);
  });

  test('purgar antes del plazo del barrido no se puede configurar', () {
    expect(
      () => ReportHousekeepingTask(
        reconciler: ReportReconciler(
          drafts: () => const [],
          markDraftComplete: (_) async {},
          store: store,
          enqueuer: ReportJobEnqueuer(
            jobStore: () => store,
            paths: PhotoPaths(documentsDirectory: () async => documents.path),
          ),
          markers: markers,
        ),
        sweeper: PhotoFileSweeper(
          store: store,
          paths: PhotoPaths(documentsDirectory: () async => documents.path),
          clock: clock,
        ),
        store: store,
        retention: const Duration(hours: 24),
      ),
      throwsAssertionError,
    );
  });
}
