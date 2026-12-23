// test/infra/sync/runtime/engine_sync_actions_test.dart
//
// Las acciones de la pantalla «Sincronización» contra el motor real (SYNC-32,
// M-39b, mobile#73): «Sincronizar ahora», «Reintentar», «Descartar» (con
// constancia para las fotos), «Exportar» y «Sacar de nuevo» (P3, decisión del
// orquestador del 20/12/2026).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/failed_report_exporter.dart';
import 'package:gpg/data/services/sync_job_exporter.dart';
import 'package:gpg/domain/entities/photo_item.dart';
import 'package:gpg/domain/services/photo_capture_service.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/adapters/sign_upload_client.dart';
import 'package:gpg/infra/sync/jobs/report_job_enqueuer.dart' show photoJobId;
import 'package:gpg/infra/sync/runtime/engine_sync_actions.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const _user = 'u1';
const _docs = '/docs';

class _FakeSignUpload implements SignUploadApi {
  final List<String> discarded = [];
  Object? failDiscard;

  /// Los pedidos, en orden: `reemplazar vieja>nueva`, `subir id`, `descartar id`.
  final List<String> calls = [];

  /// Lo que contesta cada «reemplazar», en orden; sin nada, `reemplazada`.
  final List<Object> replaceReplies = [];

  /// Lo que contesta «subir» (solo se pide cuando «reemplazar» dice
  /// `vinculada`).
  Object? uploadReply;

  @override
  Future<ReplaceState> replace({
    required String photoId,
    required String newPhotoId,
    required String reportLocalId,
  }) async {
    calls.add('reemplazar $photoId>$newPhotoId');
    if (replaceReplies.isEmpty) return ReplaceState.replaced;
    final reply = replaceReplies.removeAt(0);
    if (reply is ReplaceState) return reply;
    throw reply;
  }

  @override
  Future<void> discard({required String photoId}) async {
    final error = failDiscard;
    if (error != null) throw error;
    calls.add('descartar $photoId');
    discarded.add(photoId);
  }

  @override
  Future<SignUploadReply> requestUpload({
    required String photoId,
    required String reportLocalId,
    required int bytes,
    required String mimeType,
  }) async {
    calls.add('subir $photoId');
    final reply = uploadReply;
    if (reply is SignUploadReply) return reply;
    throw reply ?? UnimplementedError();
  }

  @override
  Future<ConfirmedState> confirm({required String photoId}) =>
      throw UnimplementedError();
}

class _Rig {
  _Rig() {
    engine = SyncEngine(
      store: store,
      transport: transport,
      session: session,
      clock: clock,
      progress: progress,
      triggers: triggers,
      enqueueDebounce: const Duration(seconds: 2),
    );
    exporter = SyncJobExporter(
      store: () => store,
      exportReport: (id) async {
        exported.add(id);
        return ExportResult(
          zipPath: '/tmp/$id.zip',
          exportedCount: 1,
          failedCount: 0,
          results: const [],
        );
      },
      exportDirectory: () async => Directory.systemTemp.path,
      share: (path, subject) async => shared.add(path),
    );
    actions = EngineSyncActions(
      engine: () => engine,
      store: () => store,
      signUpload: () => signUpload,
      exporter: exporter,
      capturePhoto: ({required String reportId}) async {
        captureCalls.add(reportId);
        return nextCapture;
      },
      paths: PhotoPaths(documentsDirectory: () async => _docs),
      fileLength: (path) async => nextLength,
      replaceDraftPhoto: (report, from, to) async {
        final error = failDraft;
        if (error != null) throw error;
        draftChanges.add('$report: $from>$to');
      },
      now: () => DateTime.utc(2026, 12, 21, 18),
    );
  }

  final store = InMemoryJobStore();
  final transport = FakeJobTransport();
  final session = FakeSession(_user);
  final clock = FakeClock();
  final progress = InMemorySyncProgress();
  final triggers = InMemorySyncTriggers();
  final signUpload = _FakeSignUpload();
  final List<String> exported = [];
  final List<String> draftChanges = [];
  Object? failDraft;
  final List<String> shared = [];
  final List<String> captureCalls = [];
  PhotoCaptureResult nextCapture = const PhotoCaptureCancelled();
  int nextLength = 1234;
  late final SyncEngine engine;
  late final SyncJobExporter exporter;
  late final EngineSyncActions actions;

  /// Un reporte `report-1` con una foto `photo-1` y un producto `prod-1`.
  Future<void> enqueueReport() async {
    await store.enqueueAll([
      NewJob(
        id: 'report-1',
        type: JobType.report,
        ownerId: _user,
        createdAt: clock.now(),
        group: 'report-1',
      ),
      NewJob(
        id: 'photo-1',
        type: JobType.photo,
        ownerId: _user,
        createdAt: clock.now(),
        group: 'report-1',
        dependsOn: const ['report-1'],
        payload: PhotoJobPayload.forCapturedFile(
          photoId: 'photo-1',
          reportLocalId: 'report-1',
          relativePath: 'report_photos/old.jpg',
          bytes: 10,
        ).toJson(),
      ),
      NewJob(
        id: 'prod-1',
        type: JobType.product,
        ownerId: _user,
        createdAt: clock.now(),
        group: 'report-1',
        dependsOn: const ['report-1'],
      ),
    ]);
  }

  /// Deja [id] inválido (los que van antes, hechos).
  Future<void> makeInvalid(String id, {String code = 'tipo_no_permitido'}) async {
    for (var i = 0; i < 20; i++) {
      final claimed = await store.claimReady(
        ownerId: _user,
        now: clock.now().add(const Duration(days: 1)),
      );
      if (claimed.isEmpty) fail('$id no se puede tomar');
      if (claimed.single.id == id) {
        await store.markInvalid(id, error: JobError(code: code));
        return;
      }
      await store.markDone(claimed.single.id, at: clock.now());
    }
    fail('$id no apareció');
  }

  Future<JobState> stateOf(String id) async => (await store.get(id))!.state;

  Future<void> dispose() => engine.dispose();
}

PhotoCaptureSuccess _captured(String name) => PhotoCaptureSuccess(
  PhotoItem(
    file: File('$_docs/report_photos/$name'),
    uniqueName: name,
    capturedAt: DateTime.utc(2026, 12, 21),
  ),
);

void main() {
  late _Rig rig;

  setUp(() => rig = _Rig());
  tearDown(() => rig.dispose());

  group('«Sincronizar ahora»', () {
    test('corre un ciclo y manda lo pendiente', () async {
      await rig.enqueueReport();

      await rig.actions.syncNow();

      expect(rig.transport.sendsOf('report-1'), 1);
      expect(await rig.stateOf('report-1'), JobState.done);
    });

    test('sin el motor armado falla con un error propio, no con un nulo', () {
      final actions = EngineSyncActions(
        engine: () => null,
        store: () => null,
        signUpload: () => rig.signUpload,
        exporter: rig.exporter,
        capturePhoto: ({required String reportId}) async =>
            const PhotoCaptureCancelled(),
        paths: PhotoPaths(documentsDirectory: () async => _docs),
      );

      expect(actions.syncNow(), throwsA(isA<SyncActionFailure>()));
      expect(actions.retry('x'), throwsA(isA<SyncActionFailure>()));
      expect(actions.discard('x'), throwsA(isA<SyncActionFailure>()));
      expect(actions.retakePhoto('x'), throwsA(isA<SyncActionFailure>()));
    });
  });

  group('«Reintentar»', () {
    test('un trabajo inválido vuelve a pendiente y el motor lo manda', () async {
      await rig.enqueueReport();
      await rig.makeInvalid('prod-1', code: 'EXPIRED');
      expect(await rig.stateOf('prod-1'), JobState.invalid);

      await rig.actions.retry('prod-1');
      await rig.engine.settled;

      expect(rig.transport.sendsOf('prod-1'), 1);
      expect(await rig.stateOf('prod-1'), JobState.done);
    });

    test('no espera el ciclo: el botón vuelve a habilitarse en seguida', () async {
      await rig.enqueueReport();
      await rig.makeInvalid('prod-1', code: 'EXPIRED');
      rig.transport.hold('prod-1');

      // Con el envío colgado, `retry` igual termina.
      await rig.actions.retry('prod-1').timeout(const Duration(seconds: 2));

      rig.transport.release('prod-1');
      await rig.engine.settled;
    });

    test('un trabajo que no es del usuario actual no se reintenta', () async {
      await rig.store.enqueue(
        NewJob(
          id: 'ajeno',
          type: JobType.product,
          ownerId: 'otro',
          createdAt: rig.clock.now(),
        ),
      );

      expect(rig.actions.retry('ajeno'), throwsA(isA<SyncStoreError>()));
    });
  });

  group('«Descartar»', () {
    test('una foto se descarta con constancia y después sale de la cola', () async {
      await rig.enqueueReport();
      await rig.makeInvalid('photo-1');

      final removed = await rig.actions.discard('photo-1');

      expect(removed.removed, ['photo-1']);
      expect(rig.signUpload.discarded, ['photo-1']);
      expect(await rig.store.get('photo-1'), isNull);
    });

    test('si el servidor no se entera, la foto sigue en la cola', () async {
      await rig.enqueueReport();
      await rig.makeInvalid('photo-1');
      rig.signUpload.failDiscard = const SignUploadException(
        status: SignUploadException.noResponseStatus,
        code: 'sin_conexion',
      );

      await expectLater(
        rig.actions.discard('photo-1'),
        throwsA(isA<SignUploadException>()),
      );

      expect(await rig.stateOf('photo-1'), JobState.invalid);
      expect(rig.signUpload.discarded, isEmpty);
    });

    test('una foto con datos dañados (payload_invalido) se descarta igual, sin constancia', () async {
      await rig.store.enqueueAll([
        NewJob(
          id: 'report-1',
          type: JobType.report,
          ownerId: _user,
          createdAt: rig.clock.now(),
          group: 'report-1',
        ),
        NewJob(
          id: 'bad',
          type: JobType.photo,
          ownerId: _user,
          createdAt: rig.clock.now(),
          group: 'report-1',
          dependsOn: const ['report-1'],
          payload: const {'x': 1},
        ),
      ]);
      await rig.makeInvalid('bad', code: 'payload_invalido');

      final removed = await rig.actions.discard('bad');

      expect(removed.removed, ['bad']);
      expect(rig.signUpload.discarded, isEmpty);
      expect(await rig.store.get('bad'), isNull);
    });

    test('un producto inválido se descarta sin avisarle al servidor', () async {
      await rig.enqueueReport();
      await rig.makeInvalid('prod-1', code: 'EXPIRED');

      final removed = await rig.actions.discard('prod-1');

      expect(removed.removed, ['prod-1']);
      expect(rig.signUpload.discarded, isEmpty);
    });

    test('un reporte inválido arrastra sus fotos y productos', () async {
      await rig.enqueueReport();
      await rig.makeInvalid('report-1', code: 'pileta_no_asignada');

      final removed = await rig.actions.discard('report-1');

      expect(removed.removed.toSet(), {'report-1', 'photo-1', 'prod-1'});
      expect(await rig.store.list(), isEmpty);
    });

    test('lo que ya no está en la cola no es un error', () async {
      expect((await rig.actions.discard('no-existe')).removed, isEmpty);
    });

    test('lo que no está inválido no se descarta y se avisa', () async {
      await rig.enqueueReport();

      await expectLater(
        rig.actions.discard('prod-1'),
        throwsA(isA<SyncActionFailure>()),
      );
      expect(await rig.store.get('prod-1'), isNotNull);
    });
  });

  group('«Exportar»', () {
    test('un trabajo de un reporte exporta el reporte y lo comparte', () async {
      await rig.enqueueReport();
      await rig.makeInvalid('photo-1');

      await rig.actions.export('photo-1');

      expect(rig.exported, ['report-1']);
      expect(rig.shared, ['/tmp/report-1.zip']);
    });
  });

  group('«Sacar de nuevo»', () {
    test('cerrar la cámara sin sacar nada no cambia la cola', () async {
      await rig.enqueueReport();
      await rig.makeInvalid('photo-1');

      final retaken = await rig.actions.retakePhoto('photo-1');

      expect(retaken, isFalse);
      expect(rig.captureCalls, ['report-1']);
      expect(await rig.stateOf('photo-1'), JobState.invalid);
      expect(await rig.store.list(), hasLength(3));
    });

    test(
      'la foto nueva es otro trabajo del mismo reporte y reemplaza a la vieja, '
      'sin constancia',
      () async {
        await rig.enqueueReport();
        await rig.makeInvalid('photo-1');
        rig.nextCapture = _captured('report-1_new.jpg');

        final retaken = await rig.actions.retakePhoto('photo-1');

        expect(retaken, isTrue);
        final newId = photoJobId('report-1', 'report_photos/report-1_new.jpg');
        final fresh = (await rig.store.get(newId))!;
        expect(fresh.type, JobType.photo);
        expect(fresh.group, 'report-1');
        expect(fresh.dependsOn, ['report-1']);
        expect(fresh.ownerId, _user);
        final payload = PhotoJobPayload.fromJson(fresh.payload);
        expect(payload.relativePath, 'report_photos/report-1_new.jpg');
        expect(payload.reportLocalId, 'report-1');
        expect(payload.bytes, 1234);
        expect(payload.discard, isFalse);
        // La vieja se fue sin avisarle al servidor: la foto sí se sacó.
        expect(await rig.store.get('photo-1'), isNull);
        expect(rig.signUpload.discarded, isEmpty);
      },
    );

    test('si el reporte ya se purgó, la foto nueva no lo espera', () async {
      await rig.store.enqueue(
        NewJob(
          id: 'photo-1',
          type: JobType.photo,
          ownerId: _user,
          createdAt: rig.clock.now(),
          group: 'report-gone',
          payload: PhotoJobPayload.forCapturedFile(
            photoId: 'photo-1',
            reportLocalId: 'report-gone',
            relativePath: 'report_photos/old.jpg',
            bytes: 10,
          ).toJson(),
        ),
      );
      await rig.makeInvalid('photo-1');
      rig.nextCapture = _captured('x.jpg');

      expect(await rig.actions.retakePhoto('photo-1'), isTrue);

      final fresh = (await rig.store.list()).single;
      expect(fresh.dependsOn, isEmpty);
    });

    test('una foto con datos dañados se reemplaza usando el reporte de su grupo', () async {
      await rig.store.enqueueAll([
        NewJob(
          id: 'report-1',
          type: JobType.report,
          ownerId: _user,
          createdAt: rig.clock.now(),
          group: 'report-1',
        ),
        NewJob(
          id: 'bad',
          type: JobType.photo,
          ownerId: _user,
          createdAt: rig.clock.now(),
          group: 'report-1',
          dependsOn: const ['report-1'],
          payload: const {'x': 1},
        ),
      ]);
      await rig.makeInvalid('bad', code: 'payload_invalido');
      rig.nextCapture = _captured('nueva.jpg');

      expect(await rig.actions.retakePhoto('bad'), isTrue);

      expect(rig.captureCalls, ['report-1']);
      final newId = photoJobId('report-1', 'report_photos/nueva.jpg');
      expect((await rig.store.get(newId))!.dependsOn, ['report-1']);
      expect(await rig.store.get('bad'), isNull);
    });

    test('un error de la cámara avisa y no toca la cola', () async {
      await rig.enqueueReport();
      await rig.makeInvalid('photo-1');
      rig.nextCapture = const PhotoCaptureError('Error al tomar foto: boom');

      await expectLater(
        rig.actions.retakePhoto('photo-1'),
        throwsA(isA<SyncActionFailure>()),
      );

      expect(await rig.stateOf('photo-1'), JobState.invalid);
      expect(await rig.store.list(), hasLength(3));
    });

    test('un archivo vacío no entra a la cola', () async {
      await rig.enqueueReport();
      await rig.makeInvalid('photo-1');
      rig.nextCapture = _captured('vacia.jpg');
      rig.nextLength = 0;

      await expectLater(
        rig.actions.retakePhoto('photo-1'),
        throwsA(isA<SyncActionFailure>()),
      );

      expect(await rig.store.list(), hasLength(3));
    });

    test('solo se puede sacar de nuevo una foto', () async {
      await rig.enqueueReport();
      await rig.makeInvalid('prod-1', code: 'EXPIRED');

      await expectLater(
        rig.actions.retakePhoto('prod-1'),
        throwsA(isA<SyncActionFailure>()),
      );
    });

    test('la foto nueva sale en el próximo ciclo', () async {
      await rig.enqueueReport();
      await rig.makeInvalid('photo-1');
      rig.nextCapture = _captured('otra.jpg');
      await rig.actions.retakePhoto('photo-1');

      await rig.actions.syncNow();

      final newId = photoJobId('report-1', 'report_photos/otra.jpg');
      expect(rig.transport.sendsOf(newId), 1);
      expect(await rig.stateOf(newId), JobState.done);
    });
  });
}
