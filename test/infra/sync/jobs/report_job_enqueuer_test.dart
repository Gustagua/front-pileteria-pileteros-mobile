// test/infra/sync/jobs/report_job_enqueuer_test.dart
//
// SYNC-26 (mobile#42): los reportes y sus fotos se encolan en el motor nuevo,
// en una sola escritura y con ids que salen del borrador. Cubre D-01 (ya no
// depende de una tarea de fondo), D-12 (el borrador no se toca), D-19 (la hora
// viaja en UTC) y D-27 (rutas relativas), y el orden «primero el reporte,
// después las fotos» (decisión de Cristian, 18/12/2026, «Rep. y fotos»).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/missing_photos_failure.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/adapters/routing_job_transport.dart';
import 'package:gpg/infra/sync/adapters/supabase_job_transport.dart';
import 'package:gpg/infra/sync/jobs/report_job_enqueuer.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

import 'report_test_support.dart';

const _user = 'piletero-1';

/// Un almacén cuyo disco falla al guardar. `InMemoryJobStore` es `final`.
final class _ThrowingStore implements JobStore {
  @override
  Future<List<SyncJob>> enqueueAll(List<NewJob> jobs) =>
      throw StateError('disco lleno');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingLogger extends NullLogger {
  final List<String> errors = [];

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => errors.add('${ctx?['event']}');
}

void main() {
  late InMemoryJobStore store;
  late _RecordingLogger logger;
  late Map<String, int> lengths;
  final now = DateTime.utc(2026, 12, 21, 14);

  ReportJobEnqueuer build({JobStore? Function()? jobStore}) => ReportJobEnqueuer(
    jobStore: jobStore ?? () => store,
    paths: PhotoPaths(documentsDirectory: () async => testDocuments),
    fileLength: (path) async => lengths[path],
    now: () => now,
    logger: logger,
  );

  setUp(() {
    store = InMemoryJobStore();
    logger = _RecordingLogger();
    lengths = {};
  });

  group('el reporte', () {
    test('es un trabajo de datos con los parámetros de submit_reporte_v2', () async {
      final draft = testDraft();

      final result = await build().enqueue(draft, ownerId: _user);

      expect(result.isSuccess, isTrue);
      final job = (await store.list()).single;
      expect(job.id, draft.localId);
      expect(job.type, JobType.report);
      expect(job.lane, JobLane.data);
      expect(job.ownerId, _user);
      expect(job.group, draft.localId);
      expect(job.dependsOn, isEmpty);
      expect(job.state, JobState.pending);
      expect(job.payload, {
        'p_piscina_id': 7,
        'p_estado': 'bueno',
        'p_observaciones': 'Agua verde',
        'p_realizado_en': '2026-12-21T13:30:00.000Z',
        'p_mediciones': [
          {
            'medicion_tipo_id': 1,
            'valor_decimal': 7.4,
            'valor_entero': null,
            'valor_enum': null,
          },
          {
            'medicion_tipo_id': 2,
            'valor_decimal': null,
            'valor_entero': null,
            'valor_enum': 'bueno',
          },
        ],
        'p_tareas': [
          {'tarea_id': 11},
        ],
        'p_items': [
          {'item_id': 5, 'cantidad': 2.5, 'marca_snapshot': null},
        ],
        'p_fotos': <String>[],
      });
    });

    test('D-19: la hora viaja en UTC con zona aunque el borrador esté en hora '
        'local', () async {
      final local = DateTime(2026, 12, 21, 10, 30); // hora local del test
      await build().enqueue(testDraft(visit: local), ownerId: _user);

      final value = (await store.list()).single.payload['p_realizado_en']!;
      expect(value, endsWith('Z'));
      expect(DateTime.parse(value as String).isAtSameMomentAs(local), isTrue);
    });

    test('el transporte no recibe claves de más: solo los p_* de la RPC', () async {
      await build().enqueue(testDraft(), ownerId: _user);

      final keys = (await store.list()).single.payload.keys.toSet();
      expect(keys, everyElement(startsWith('p_')));
      expect(keys, isNot(contains('p_client_local_id')));
    });
  });

  group('las fotos', () {
    test('cada una es un trabajo del carril de fotos que espera a su reporte', () async {
      lengths[photoPath('a.jpg')] = 4000;
      lengths[photoPath('b.png')] = 9000;
      final draft = testDraft(photos: [photoPath('a.jpg'), photoPath('b.png')]);

      await build().enqueue(draft, ownerId: _user);

      final jobs = await store.list();
      expect(jobs, hasLength(3));
      final photos = jobs.where((j) => j.type == JobType.photo).toList();
      expect(photos.map((j) => j.lane), everyElement(JobLane.photos));
      expect(photos.map((j) => j.dependsOn), everyElement([draft.localId]));
      expect(photos.map((j) => j.group), everyElement(draft.localId));
      expect(photos.map((j) => j.ownerId), everyElement(_user));

      final payloads = [
        for (final p in photos) PhotoJobPayload.fromJson(p.payload),
      ];
      expect(payloads.map((p) => p.relativePath), [
        'report_photos/a.jpg',
        'report_photos/b.png',
      ]);
      expect(payloads.map((p) => p.bytes), [4000, 9000]);
      expect(payloads.map((p) => p.mimeType), ['image/jpeg', 'image/png']);
      expect(payloads.map((p) => p.reportLocalId), everyElement(draft.localId));
    });

    test('guarda cuándo se sacó cada foto, si el nombre lo dice (SYNC-34)', () async {
      final shot = DateTime.utc(2026, 12, 21, 13, 40);
      final named = 'r_${shot.microsecondsSinceEpoch}_0.jpg';
      lengths[photoPath(named)] = 1;
      lengths[photoPath('sin-hora.jpg')] = 1;
      final draft = testDraft(
        photos: [photoPath(named), photoPath('sin-hora.jpg')],
      );

      await build().enqueue(draft, ownerId: _user);

      final payloads = [
        for (final j in await store.list(lane: JobLane.photos))
          PhotoJobPayload.fromJson(j.payload),
      ];
      expect(payloads.map((p) => p.capturedAt), [shot, null]);
    });

    test('el reporte declara los ids de sus fotos y cada trabajo usa ese id', () async {
      lengths[photoPath('a.jpg')] = 1;
      final draft = testDraft(photos: [photoPath('a.jpg')]);

      await build().enqueue(draft, ownerId: _user);

      final jobs = await store.list();
      final report = jobs.firstWhere((j) => j.type == JobType.report);
      final photo = jobs.firstWhere((j) => j.type == JobType.photo);
      expect(report.payload['p_fotos'], [photo.id]);
      expect(photo.id, photoJobId(draft.localId, 'report_photos/a.jpg'));
      expect(PhotoJobPayload.fromJson(photo.payload).photoId, photo.id);
      // UUID, como pide `sign-upload` v3.
      expect(
        photo.id,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
            r'[0-9a-f]{12}$',
          ),
        ),
      );
    });

    test('el id de una foto es el mismo siempre y distinto por foto y por '
        'reporte', () {
      expect(photoJobId('r1', 'report_photos/a.jpg'),
          photoJobId('r1', 'report_photos/a.jpg'));
      expect(photoJobId('r1', 'report_photos/a.jpg'),
          isNot(photoJobId('r1', 'report_photos/b.jpg')));
      expect(photoJobId('r1', 'report_photos/a.jpg'),
          isNot(photoJobId('r2', 'report_photos/a.jpg')));
    });

    test('una foto repetida en el borrador es un solo trabajo', () async {
      lengths[photoPath('a.jpg')] = 1;
      final draft = testDraft(
        photos: [photoPath('a.jpg'), photoPath('a.jpg')],
      );

      await build().enqueue(draft, ownerId: _user);

      expect((await store.list(lane: JobLane.photos)), hasLength(1));
    });

    test('D-27: si el contenedor de iOS cambió de lugar, la ruta sigue siendo '
        'report_photos/<archivo>', () async {
      const old = '/var/mobile/Containers/Data/OLD-UUID/Documents/report_photos/x.jpg';
      // El archivo existe HOY en la carpeta de documentos actual (no en la ruta
      // vieja del borrador).
      lengths[photoPath('x.jpg')] = 5;
      final draft = testDraft(photos: [old]);

      final result = await build().enqueue(draft, ownerId: _user);

      expect(result.isSuccess, isTrue);
      final photo = (await store.list(lane: JobLane.photos)).single;
      expect(PhotoJobPayload.fromJson(photo.payload).relativePath,
          'report_photos/x.jpg');
    });

    test('una foto sin archivo frena el envío con un aviso que dice qué hacer: '
        'nunca se omite en silencio', () async {
      final draft = testDraft(photos: [photoPath('a.jpg'), photoPath('perdida.jpg')]);
      lengths[photoPath('a.jpg')] = 10;

      final result = await build().enqueue(draft, ownerId: _user);

      expect(result.isFailure, isTrue);
      expect(result.error, isA<MissingPhotosFailure>());
      expect((result.error as MissingPhotosFailure).paths, [
        photoPath('perdida.jpg'),
      ]);
      expect(result.error.message, reportPhotoMissingMessage);
      expect(result.error.message, contains('Volvé a sacarla'));
      expect(result.error.message, contains('enviá el reporte sin esa foto'));
      expect(result.error.message, contains('Tu borrador sigue guardado'));
      expect(await store.list(), isEmpty);
    });

    test('con varias fotos sin archivo las informa todas', () async {
      final draft = testDraft(
        photos: [photoPath('a.jpg'), photoPath('b.jpg'), photoPath('c.jpg')],
      );
      lengths[photoPath('b.jpg')] = 3;

      final result = await build().enqueue(draft, ownerId: _user);

      expect((result.error as MissingPhotosFailure).paths, [
        photoPath('a.jpg'),
        photoPath('c.jpg'),
      ]);
    });

    test('«Enviar sin esa foto»: el reporte la declara y un trabajo la '
        'descarta con constancia; las demás suben normal', () async {
      final draft = testDraft(
        photos: [photoPath('ok.jpg'), photoPath('perdida.jpg')],
      );
      lengths[photoPath('ok.jpg')] = 10;

      final result = await build().enqueue(
        draft,
        ownerId: _user,
        withoutPhotos: {photoPath('perdida.jpg')},
      );

      expect(result.isSuccess, isTrue);
      final jobs = await store.list();
      final report = jobs.firstWhere((j) => j.type == JobType.report);
      final photos = {
        for (final j in jobs.where((j) => j.type == JobType.photo))
          PhotoJobPayload.fromJson(j.payload).relativePath:
              PhotoJobPayload.fromJson(j.payload),
      };
      // Las dos fotos están declaradas en el reporte: el servidor las cuenta.
      expect(report.payload['p_fotos'], hasLength(2));
      expect(photos['report_photos/ok.jpg']!.discard, isFalse);
      expect(photos['report_photos/ok.jpg']!.bytes, 10);
      final lost = photos['report_photos/perdida.jpg']!;
      expect(lost.discard, isTrue);
      expect(lost.bytes, 0);
      expect(report.payload['p_fotos'], contains(lost.photoId));
    });

    test('«Enviar sin esa foto» solo vale para las fotos que se eligieron: otra '
        'foto sin archivo sigue frenando', () async {
      final draft = testDraft(
        photos: [photoPath('a.jpg'), photoPath('b.jpg')],
      );

      final result = await build().enqueue(
        draft,
        ownerId: _user,
        withoutPhotos: {photoPath('a.jpg')},
      );

      expect((result.error as MissingPhotosFailure).paths, [
        photoPath('b.jpg'),
      ]);
      expect(await store.list(), isEmpty);
    });

    test('un archivo vacío cuenta como faltante', () async {
      lengths[photoPath('a.jpg')] = 0;

      final result = await build().enqueue(
        testDraft(photos: [photoPath('a.jpg')]),
        ownerId: _user,
      );

      expect(result.isFailure, isTrue);
      expect(result.error, isA<MissingPhotosFailure>());
    });

    test('al reparar un envío perdido la foto sin archivo se encola igual (0 '
        'bytes) y queda inválida y visible; el reporte sale', () async {
      final draft = testDraft(photos: [photoPath('perdida.jpg')]);

      final result = await build().enqueue(
        draft,
        ownerId: _user,
        requireFiles: false,
      );

      expect(result.isSuccess, isTrue);
      final photo = (await store.list(lane: JobLane.photos)).single;
      expect(PhotoJobPayload.fromJson(photo.payload).bytes, 0);
    });

    test('una ruta que no se puede nombrar de forma relativa hace fallar el '
        'encolado entero: no queda un reporte sin su foto', () async {
      lengths[photoPath('ok.jpg')] = 1;
      final draft = testDraft(photos: [photoPath('ok.jpg'), '/tmp/otra/ruta.jpg']);

      final result = await build().enqueue(draft, ownerId: _user);

      expect(result.isFailure, isTrue);
      expect(result.error.message, reportNotQueuedMessage);
      expect(await store.list(), isEmpty);
      expect(logger.errors, ['report_enqueue_failed']);
    });
  });

  group('atómico e idempotente', () {
    test('doble toque en «Enviar»: los mismos trabajos, ninguno repetido', () async {
      lengths[photoPath('a.jpg')] = 1;
      final draft = testDraft(photos: [photoPath('a.jpg')]);
      final enqueuer = build();

      final first = await enqueuer.enqueue(draft, ownerId: _user);
      final second = await enqueuer.enqueue(draft, ownerId: _user);

      expect(first.isSuccess && second.isSuccess, isTrue);
      expect(await store.list(), hasLength(2));
    });

    test('dos envíos a la vez no duplican nada', () async {
      lengths[photoPath('a.jpg')] = 1;
      final draft = testDraft(photos: [photoPath('a.jpg')]);
      final enqueuer = build();

      await Future.wait([
        enqueuer.enqueue(draft, ownerId: _user),
        enqueuer.enqueue(draft, ownerId: _user),
      ]);

      expect(await store.list(), hasLength(2));
    });

    test('sin almacén (el motor no arrancó): falla con un aviso claro y el '
        'borrador no se toca', () async {
      final draft = testDraft();

      final result = await build(jobStore: () => null).enqueue(
        draft,
        ownerId: _user,
      );

      expect(result.isFailure, isTrue);
      expect(result.error.message, reportNotQueuedMessage);
      expect(result.error.message, contains('Tu borrador sigue guardado'));
      expect(draft.status, DraftStatus.inProgress);
      expect(logger.errors, ['report_enqueue_no_store']);
    });

    test('el almacén falla al guardar: devuelve la falla y no lanza', () async {
      lengths[photoPath('a.jpg')] = 1;
      final result = await build(jobStore: _ThrowingStore.new).enqueue(
        testDraft(photos: [photoPath('a.jpg')]),
        ownerId: _user,
      );

      expect(result.isFailure, isTrue);
      expect(result.error.message, reportNotQueuedMessage);
      expect(logger.errors, ['report_enqueue_failed']);
    });
  });

  group('de punta a punta con el motor y el transporte reales', () {
    late FakeClock clock;
    late FakeSession session;
    late SyncEngine engine;
    late FakeJobTransport photos;
    late List<Map<String, Object?>> calls;
    late Future<Object?> Function() respond;

    setUp(() {
      clock = FakeClock();
      session = FakeSession(_user);
      photos = FakeJobTransport()
        ..defaultResult = const JobDone(result: {'estado': 'vinculada'});
      calls = [];
      respond = () async => {
        'estado': 'registrado',
        'ya_estaba': false,
        'reporte_id': 901,
      };
      engine = SyncEngine(
        store: store,
        transport: RoutingJobTransport(
          data: SupabaseJobTransport(
            invoke: (schema, function, params) {
              expect(schema, 'pileteria');
              expect(function, 'submit_reporte_v2');
              calls.add(params);
              return respond();
            },
            session: session,
            lookup: store.get,
          ),
          photos: photos,
        ),
        session: session,
        clock: clock,
      );
    });

    tearDown(() async {
      await engine.dispose();
      session.dispose();
    });

    Future<void> settle({Duration step = const Duration(minutes: 6)}) async {
      clock.advance(step);
      await Future<void>.delayed(Duration.zero);
      await engine.settled;
    }

    test('primero sale el reporte, con su id como clave, y después las fotos',
        () async {
      lengths[photoPath('a.jpg')] = 1;
      lengths[photoPath('b.jpg')] = 1;
      final draft = testDraft(photos: [photoPath('a.jpg'), photoPath('b.jpg')]);
      await build().enqueue(draft, ownerId: _user);

      await engine.syncNow();

      expect(calls, hasLength(1));
      expect(calls.single['p_client_local_id'], draft.localId);
      expect(calls.single['p_fotos'], hasLength(2));
      expect((await store.list()).map((j) => j.state), everyElement(JobState.done));
      expect(photos.sent, hasLength(2));
      final report = (await store.get(draft.localId))!;
      expect(report.result?['reporte_id'], 901);
      // El reporte se envió antes que cualquier foto.
      final all = await store.list();
      final reportSeq = all.firstWhere((j) => j.type == JobType.report).sequence;
      expect(all.where((j) => j.type == JobType.photo).map((j) => j.sequence),
          everyElement(greaterThan(reportSeq)));
    });

    test('con el reporte sin enviar (red caída), las fotos no salen', () async {
      lengths[photoPath('a.jpg')] = 1;
      respond = () async => throw const SocketException('sin señal');
      final draft = testDraft(photos: [photoPath('a.jpg')]);
      await build().enqueue(draft, ownerId: _user);

      await engine.syncNow();

      expect(photos.sent, isEmpty);
      expect((await store.get(draft.localId))!.state, JobState.pending);
    });

    test('D-07: un rechazo del servidor deja el reporte inválido y visible, sin '
        'reintentar, y sus fotos esperan', () async {
      lengths[photoPath('a.jpg')] = 1;
      respond = () async => throw const PostgrestException(
        message: 'pileta_no_asignada',
        code: 'PT422',
        hint: 'Esta pileta no está asignada a tu usuario.',
      );
      final draft = testDraft(photos: [photoPath('a.jpg')]);
      await build().enqueue(draft, ownerId: _user);

      await engine.syncNow();
      await settle(step: const Duration(minutes: 30));

      final report = (await store.get(draft.localId))!;
      expect(report.state, JobState.invalid);
      expect(report.lastError?.code, 'pileta_no_asignada');
      expect(calls, hasLength(1));
      expect(photos.sent, isEmpty);
      final photo = (await store.list(lane: JobLane.photos)).single;
      expect(photo.state, JobState.pending);
    });

    test('sin límite de intentos: tras 7 caídas de red el reporte sigue '
        'pendiente y sale con la misma clave', () async {
      var attempts = 0;
      respond = () async {
        attempts++;
        if (attempts <= 7) throw const SocketException('sin señal');
        return {'estado': 'registrado', 'reporte_id': 5};
      };
      final draft = testDraft();
      await build().enqueue(draft, ownerId: _user);

      await engine.syncNow();
      for (var i = 0; i < 12 && attempts <= 7; i++) {
        await settle();
      }

      expect(attempts, 8);
      expect((await store.get(draft.localId))!.state, JobState.done);
      expect(calls.map((c) => c['p_client_local_id']).toSet(), {draft.localId});
    });

    test('«ya estaba» del servidor cuenta como hecho', () async {
      respond = () async => {
        'estado': 'ya_estaba',
        'ya_estaba': true,
        'reporte_id': 33,
      };
      final draft = testDraft();
      await build().enqueue(draft, ownerId: _user);

      await engine.syncNow();

      final report = (await store.get(draft.localId))!;
      expect(report.state, JobState.done);
    });

    test('otro usuario no envía el reporte de este', () async {
      lengths[photoPath('a.jpg')] = 1;
      await build().enqueue(testDraft(photos: [photoPath('a.jpg')]), ownerId: _user);
      session.setUser('piletero-2');

      await engine.syncNow();

      expect(calls, isEmpty);
      expect(photos.sent, isEmpty);
    });

    test('una foto descartada con constancia sale después del reporte y deja el '
        'trabajo hecho', () async {
      final draft = testDraft(photos: [photoPath('perdida.jpg')]);
      await build().enqueue(
        draft,
        ownerId: _user,
        withoutPhotos: {photoPath('perdida.jpg')},
      );

      await engine.syncNow();

      expect(calls, hasLength(1));
      expect(calls.single['p_fotos'], hasLength(1));
      final sent = photos.sent.single;
      expect(PhotoJobPayload.fromJson(sent.payload).discard, isTrue);
      expect((await store.list()).map((j) => j.state),
          everyElement(JobState.done));
    });

    test('una foto rechazada no frena al reporte ni a las otras fotos', () async {
      lengths[photoPath('a.jpg')] = 1;
      lengths[photoPath('b.jpg')] = 1;
      final draft = testDraft(photos: [photoPath('a.jpg'), photoPath('b.jpg')]);
      await build().enqueue(draft, ownerId: _user);
      final badId = photoJobId(draft.localId, 'report_photos/a.jpg');
      photos.script(badId, [
        const JobInvalid(error: JobError(code: 'tipo_no_permitido')),
      ]);

      await engine.syncNow();

      final byId = {for (final j in await store.list()) j.id: j};
      expect(byId[draft.localId]!.state, JobState.done);
      expect(byId[badId]!.state, JobState.invalid);
      final goodId = photoJobId(draft.localId, 'report_photos/b.jpg');
      expect(byId[goodId]!.state, JobState.done);
    });
  });
}
