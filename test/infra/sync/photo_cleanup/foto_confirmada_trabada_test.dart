// test/infra/sync/photo_cleanup/foto_confirmada_trabada_test.dart
//
// mobile#152: una foto confirmada no puede quedar para siempre en el teléfono.
// El borrador de un reporte enviado dura más de 7 días y nombraba sus fotos, el
// trabajo se purgaba a los 7 y nadie volvía a saber que estaban confirmadas.
// Con la limpieza real (barridos, tarea del ciclo y limpieza de borradores),
// borradores en Hive y un reloj de mentira.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/job_store_local_photos.dart';
import 'package:gpg/domain/entities/report_photo.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/adapters/photo_replacement.dart';
import 'package:gpg/infra/sync/adapters/sign_upload_client.dart';
import 'package:gpg/infra/sync/draft_cleanup.dart';
import 'package:gpg/infra/sync/jobs/report_housekeeping_task.dart';
import 'package:gpg/infra/sync/jobs/report_job_enqueuer.dart';
import 'package:gpg/infra/sync/jobs/report_markers.dart';
import 'package:gpg/infra/sync/jobs/report_reconciler.dart';
import 'package:gpg/infra/sync/photo_cleanup/photo_file_sweeper.dart';
import 'package:gpg/infra/sync/photo_cleanup/stuck_photo_sweeper.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

import '../../../presentation/features/reports/photo_loader_fakes.dart';
import '../jobs/report_test_support.dart';

const _user = 'u1';

/// El servidor de «confirmar»: tiene vinculadas [linked]; de las demás contesta
/// lo que diga [others], o que no las conoce.
class _Server {
  final Set<String> linked = {};
  final Map<String, Object> others = {};
  final List<String> asked = [];
  bool offline = false;

  Future<ConfirmedState> confirm(String photoId) async {
    asked.add(photoId);
    if (offline) {
      throw const SignUploadException(
        status: SignUploadException.noResponseStatus,
        code: 'sin_conexion',
      );
    }
    if (linked.contains(photoId)) return ConfirmedState.linked;
    final other = others[photoId];
    if (other is ConfirmedState) return other;
    if (other != null) throw other;
    throw const SignUploadException(status: 404, code: 'no_encontrada');
  }
}

void main() {
  late Directory dir;
  late Box<ReportDraftModel> drafts;
  late Box<dynamic> mappings;
  late ReportMarkers markers;
  late InMemoryJobStore store;
  late FakeClock clock;
  late PhotoPaths paths;
  late _Server server;
  String? sweepGate;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('foto_trabada_');
    Hive.init('${dir.path}/hive');
    registerDraftAdapters();
    drafts = await Hive.openBox<ReportDraftModel>('drafts');
    mappings = await Hive.openBox<dynamic>('mappings');
    markers = ReportMarkers(mappings);
    store = InMemoryJobStore();
    clock = FakeClock(DateTime.utc(2026, 12, 1, 12));
    paths = PhotoPaths(documentsDirectory: () async => dir.path);
    server = _Server();
    sweepGate = null;
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  StuckPhotoSweeper stuckSweeper({int checksPerRun = kStuckChecksPerRun}) =>
      StuckPhotoSweeper(
        store: store,
        paths: paths,
        clock: clock,
        drafts: () => drafts,
        sentReportIds: markers.enqueuedIdsOf,
        confirm: server.confirm,
        gates: [() async => sweepGate],
        checksPerRun: checksPerRun,
      );

  ReportHousekeepingTask housekeeping() => ReportHousekeepingTask(
    reconciler: ReportReconciler(
      drafts: () => drafts.values,
      markDraftComplete: (_) async {},
      store: store,
      enqueuer: ReportJobEnqueuer(jobStore: () => store, paths: paths),
      markers: markers,
    ),
    sweeper: PhotoFileSweeper.forDrafts(
      store: store,
      paths: paths,
      clock: clock,
      drafts: () => drafts,
      gates: [() async => sweepGate],
    ),
    stuckSweeper: stuckSweeper(),
    store: store,
    cleanupDrafts: () => cleanupOldDrafts(
      draftsBox: drafts,
      mappingsBox: mappings,
      logger: const NullLogger(),
      now: clock.now(),
    ),
    clock: clock,
  );

  Future<void> run(ReportHousekeepingTask task, {String owner = _user}) => task
      .run(SyncCycleContext(ownerId: owner, reason: SyncTriggerReason.manual));

  File file(String relative) => File('${dir.path}/$relative')
    ..createSync(recursive: true)
    ..writeAsBytesSync([1, 2, 3]);

  String reportId(DateTime at, [String pool = '7']) =>
      '${pool}_${at.millisecondsSinceEpoch}';

  /// Una foto con el nombre que le pone la captura.
  String captured(String prefix, DateTime at, [int n = 0]) =>
      'report_photos/${prefix}_${at.microsecondsSinceEpoch}_$n.jpg';

  Future<void> putDraft(
    String id,
    List<File> photos, {
    DraftStatus status = DraftStatus.complete,
  }) => drafts.put(
    id,
    testDraft(
      id: id,
      status: status,
      photos: [for (final photo in photos) photo.path],
      visit: clock.now(),
      ownerId: _user,
    ),
  );

  /// Encola el reporte del borrador [id] como lo hace la app.
  Future<void> send(String id, {String owner = _user}) async {
    await ReportJobEnqueuer(
      jobStore: () => store,
      paths: paths,
      now: clock.now,
    ).enqueue(drafts.get(id)!, ownerId: owner);
    await markers.markEnqueued(id, owner);
  }

  /// El motor sube todo lo listo; [states] cambia lo que contesta el servidor
  /// para un archivo (`null` = esa foto queda inválida).
  Future<void> upload({
    String owner = _user,
    Map<String, String?> states = const {},
  }) async {
    while (true) {
      final jobs = await store.claimReady(
        ownerId: owner,
        now: clock.now(),
        limit: 50,
      );
      if (jobs.isEmpty) return;
      for (final job in jobs) {
        final path = job.payload[PhotoJobPayload.pathKey];
        if (states.containsKey(path) && states[path] == null) {
          await store.markInvalid(job.id, error: const JobError(code: 'x'));
          continue;
        }
        await store.markDone(
          job.id,
          at: clock.now(),
          result: job.type == JobType.photo
              ? {'estado': states[path] ?? 'vinculada'}
              : {'reporte_id': 9},
        );
      }
    }
  }

  test('la foto confirmada se borra a las 72 h aunque su borrador enviado '
      'siga, y no queda nada cuando se van el trabajo y el borrador', () async {
    final id = reportId(clock.now());
    final photo = file(captured('draft_7', clock.now()));
    await putDraft(id, [photo]);
    await send(id);
    await upload();
    final task = housekeeping();

    clock.advance(const Duration(hours: 72));
    await run(task);
    expect(photo.existsSync(), isTrue, reason: 'justo 72 h todavía no');

    clock.advance(const Duration(minutes: 1));
    await run(task);
    expect(photo.existsSync(), isFalse);
    expect(drafts.get(id)!.fotosPaths, [photo.path]);
    expect(server.asked, isEmpty);

    clock.advance(const Duration(days: 10));
    await run(task);
    expect(await store.list(), isEmpty);
    expect(drafts.isEmpty, isTrue);
  });

  test(
    'después de borrada, la foto del reporte se ve desde el servidor',
    () async {
      final id = reportId(clock.now());
      final photo = file(captured('draft_7', clock.now()));
      await putDraft(id, [photo]);
      await send(id);
      await upload();
      final signer = FakeSigner()..sign5minutes(clock.now);
      final cache = FakeImageCache();
      final loader = fakePhotoLoader(signer: signer, cache: cache);
      final local = JobStoreLocalPhotos(jobStore: () => store, paths: paths);
      final shown = ArchivableReportPhoto(
        id: 41,
        reporteId: 9,
        url: 'https://servidor.test/no-se-usa.jpg',
        createdAt: clock.now(),
        fotoId: photoJobId(id, _relative(photo)),
      );

      clock.advance(const Duration(hours: 73));
      await run(housekeeping());

      expect(await local.find(photoJobId(id, _relative(photo))), isNull);
      await loader.load(shown);
      expect(signer.asked, [41]);
      expect(cache.downloadedUrls, hasLength(1));
    },
  );

  test('en un reporte con una foto inválida se borra la confirmada y nunca la '
      'que no lo está', () async {
    final id = reportId(clock.now());
    final ok = file(captured('draft_7', clock.now()));
    final bad = file(captured('draft_7', clock.now(), 1));
    await putDraft(id, [ok, bad]);
    await send(id);
    await upload(states: {'report_photos/${bad.uri.pathSegments.last}': null});
    final task = housekeeping();

    for (var day = 0; day < 30; day++) {
      clock.advance(const Duration(days: 1));
      await run(task);
    }

    expect(ok.existsSync(), isFalse);
    expect(bad.existsSync(), isTrue);
    expect(drafts.get(id), isNotNull);
  });

  test('una foto sin enviar o subida sin vincular no se borra', () async {
    final id = reportId(clock.now());
    final waiting = file(captured('draft_7', clock.now()));
    await putDraft(id, [waiting]);
    await send(id);
    final task = housekeeping();

    clock.advance(const Duration(days: 30));
    await run(task);
    expect(waiting.existsSync(), isTrue);

    server.others[photoJobId(id, _relative(waiting))] = ConfirmedState.uploaded;
    await upload(states: {_relative(waiting): 'subida'});
    for (var day = 0; day < 30; day++) {
      clock.advance(const Duration(days: 1));
      await run(task);
    }

    expect(waiting.existsSync(), isTrue);
  });

  test('un borrador sin enviar sigue reteniendo su foto', () async {
    final id = reportId(clock.now());
    final photo = file(captured('draft_7', clock.now()));
    await putDraft(id, [photo]);
    await send(id);
    await upload();
    await putDraft(id, [photo], status: DraftStatus.inProgress);
    final task = housekeeping();

    clock.advance(const Duration(days: 30));
    await run(task);

    expect(photo.existsSync(), isTrue);
    expect(
      (await store.list(lane: JobLane.photos)),
      hasLength(1),
      reason: 'el trabajo no se purga antes que el archivo',
    );
  });

  test('si el barrido no puede correr, el trabajo no se purga antes que el '
      'archivo; cuando puede, se van los dos', () async {
    final id = reportId(clock.now());
    final photo = file(captured('draft_7', clock.now()));
    await putDraft(id, [photo]);
    await send(id);
    await upload();
    final task = housekeeping();

    sweepGate = 'almacén dañado';
    clock.advance(const Duration(days: 20));
    await run(task);
    expect(photo.existsSync(), isTrue);
    expect(await store.list(lane: JobLane.photos), hasLength(1));

    sweepGate = null;
    clock.advance(const Duration(days: 1));
    await run(task);
    expect(photo.existsSync(), isFalse);
    expect(await store.list(), isEmpty);
  });

  test('las fotos de otro usuario conservan su trabajo hasta que su dueño las '
      'barre', () async {
    final id = reportId(clock.now());
    final photo = file(captured('draft_7', clock.now()));
    await putDraft(id, [photo]);
    await send(id);
    await upload();
    final task = housekeeping();

    clock.advance(const Duration(days: 20));
    await run(task, owner: 'otro');
    expect(photo.existsSync(), isTrue);
    expect(await store.list(lane: JobLane.photos), hasLength(1));

    await run(task);
    expect(photo.existsSync(), isFalse);
    expect(await store.list(), isEmpty);
  });

  test('si la original ya había llegado, se borra a las 72 h aunque el '
      'borrador enviado la nombre', () async {
    final id = reportId(clock.now());
    final original = file('report_photos/original.jpg');
    final retaken = file('report_photos/nueva.jpg');
    await putDraft(id, [original]);
    await store.enqueue(
      NewJob(
        id: 'nueva',
        type: JobType.photo,
        ownerId: _user,
        createdAt: clock.now(),
        payload: PhotoJobPayload.forCapturedFile(
          photoId: 'nueva',
          reportLocalId: id,
          relativePath: 'report_photos/nueva.jpg',
          bytes: 3,
          replaces: const [
            ReplacedPhoto(
              photoId: 'original',
              relativePath: 'report_photos/original.jpg',
            ),
          ],
        ).toJson(),
      ),
    );
    await store.claimReady(ownerId: _user, now: clock.now());
    await store.markDone(
      'nueva',
      at: clock.now(),
      result: {'estado': originalArrivedState, originalPhotoIdKey: 'original'},
    );

    clock.advance(const Duration(hours: 73));
    await run(housekeeping());

    expect(original.existsSync(), isFalse);
    expect(retaken.existsSync(), isFalse);
  });

  group('las que ya habían quedado sin trabajo', () {
    test('se borra la que el servidor tiene vinculada, aunque el borrador ya '
        'no esté', () async {
      final sentAt = clock.now();
      final id = reportId(sentAt.add(const Duration(minutes: 1)));
      await markers.markEnqueued(id, _user);
      final form = file(captured('draft_7', sentAt));
      final retaken = file(captured(id, sentAt, 1));
      server.linked.addAll([
        photoJobId(id, _relative(form)),
        photoJobId(id, _relative(retaken)),
      ]);

      clock.advance(const Duration(days: 8));
      await run(housekeeping());

      expect(form.existsSync(), isFalse);
      expect(retaken.existsSync(), isFalse);
    });

    test('se pregunta por el borrador enviado que todavía la nombra', () async {
      final id = reportId(clock.now());
      final photo = file(captured('draft_7', clock.now()));
      await putDraft(id, [photo]);
      server.linked.add(photoJobId(id, _relative(photo)));

      clock.advance(const Duration(days: 8));
      await stuckSweeper().sweep(ownerId: _user);

      expect(photo.existsSync(), isFalse);
    });

    test('ante la duda no se borra: el servidor no la conoce, está sin '
        'vincular, descartada o contesta otra cosa', () async {
      final at = clock.now();
      final id = reportId(at);
      await markers.markEnqueued(id, _user);
      final unknown = file(captured('draft_7', at));
      final uploaded = file(captured('draft_7', at, 1));
      final discarded = file(captured('draft_7', at, 2));
      final odd = file(captured('draft_7', at, 3));
      server.others[photoJobId(id, _relative(uploaded))] =
          ConfirmedState.uploaded;
      server.others[photoJobId(id, _relative(discarded))] =
          const SignUploadException(status: 409, code: 'foto_descartada');
      server.others[photoJobId(id, _relative(odd))] = const SignUploadException(
        status: 500,
        code: 'error_interno',
      );

      clock.advance(const Duration(days: 8));
      final sweeper = stuckSweeper();
      final report = await sweeper.sweep(ownerId: _user);

      for (final photo in [unknown, uploaded, discarded, odd]) {
        expect(photo.existsSync(), isTrue);
      }
      expect(report.deleted, 0);
      expect(report.stopped, isTrue, reason: 'un error del servidor corta');

      // Lo que ya contestó que no, no se vuelve a preguntar.
      server.asked.clear();
      await sweeper.sweep(ownerId: _user);
      expect(server.asked, [photoJobId(id, _relative(odd))]);
    });

    test('sin red se corta en la primera y no se borra nada', () async {
      final at = clock.now();
      final id = reportId(at);
      await markers.markEnqueued(id, _user);
      final photos = [
        for (var i = 0; i < 3; i++) file(captured('draft_7', at, i)),
      ];
      server.offline = true;

      clock.advance(const Duration(days: 8));
      final report = await stuckSweeper().sweep(ownerId: _user);

      expect(report.stopped, isTrue);
      expect(server.asked, hasLength(1));
      expect(photos.every((photo) => photo.existsSync()), isTrue);
    });

    test(
      'no se pregunta por una foto nueva, sin enviar, de un trabajo sin '
      'terminar ni con los reportes de otra pileta o de otro usuario',
      () async {
        final at = clock.now();
        final mine = reportId(at);
        await markers.markEnqueued(mine, _user);
        await markers.markEnqueued(reportId(at, '70'), _user);
        await markers.markEnqueued(reportId(at, '8'), 'otro');
        await markers.markEnqueued(
          reportId(at.subtract(const Duration(days: 9))),
          _user,
        );

        final foreign = file(captured('draft_8', at));
        final unsent = file(captured('draft_7', at, 1));
        await putDraft('7_1', [unsent], status: DraftStatus.inProgress);
        final queued = file(captured('draft_7', at, 2));
        await store.enqueue(
          NewJob(
            id: 'q',
            type: JobType.photo,
            ownerId: _user,
            createdAt: at,
            payload: PhotoJobPayload.forCapturedFile(
              photoId: 'q',
              reportLocalId: mine,
              relativePath: _relative(queued),
              bytes: 3,
            ).toJson(),
          ),
        );
        final unnamed = file('report_photos/sin_hora.jpg');

        clock.advance(const Duration(days: 8));
        final fresh = file(captured('draft_7', clock.now()));
        await stuckSweeper().sweep(ownerId: _user);

        expect(server.asked, isEmpty);
        for (final photo in [foreign, unsent, queued, unnamed, fresh]) {
          expect(photo.existsSync(), isTrue);
        }
      },
    );

    test(
      'un trabajo hecho sin vínculo informado se pregunta pasadas 72 h',
      () async {
        final id = reportId(clock.now());
        final photo = file(captured('draft_7', clock.now()));
        await putDraft(id, [photo]);
        await send(id);
        await upload(states: {_relative(photo): 'ya_subida'});
        server.linked.add(photoJobId(id, _relative(photo)));

        clock.advance(const Duration(hours: 72));
        await run(housekeeping());
        expect(photo.existsSync(), isTrue);
        expect(server.asked, isEmpty);

        clock.advance(const Duration(minutes: 1));
        await run(housekeeping());
        expect(server.asked, [photoJobId(id, _relative(photo))]);
        expect(photo.existsSync(), isFalse);
      },
    );

    test('pregunta de a pocas y sigue en la corrida siguiente', () async {
      final at = clock.now();
      await markers.markEnqueued(reportId(at), _user);
      for (var i = 0; i < 5; i++) {
        file(captured('draft_7', at, i));
      }
      clock.advance(const Duration(days: 8));
      final sweeper = stuckSweeper(checksPerRun: 2);

      await sweeper.sweep(ownerId: _user);
      expect(server.asked, hasLength(2));
      await sweeper.sweep(ownerId: _user);
      await sweeper.sweep(ownerId: _user);

      expect(server.asked.toSet(), hasLength(5));
      expect(server.asked, hasLength(5));
    });

    test('con el barrido frenado no pregunta nada', () async {
      final at = clock.now();
      await markers.markEnqueued(reportId(at), _user);
      file(captured('draft_7', at));
      clock.advance(const Duration(days: 8));
      sweepGate = 'almacén dañado';

      final report = await stuckSweeper().sweep(ownerId: _user);

      expect(report.blockedReason, 'almacén dañado');
      expect(server.asked, isEmpty);
    });
  });
}

String _relative(File photo) => 'report_photos/${photo.uri.pathSegments.last}';
