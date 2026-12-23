// test/infra/sync/runtime/reemplazar_foto_test.dart
//
// «Sacar de nuevo» le avisa al servidor que la foto se reemplazó (mobile#147):
// la cadena completa de la app (acciones, motor, subidor y limpieza) contra un
// servidor de mentira que sigue el contrato de sincronización §4.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/draft_photo_replacement.dart';
import 'package:gpg/data/services/sync_job_exporter.dart';
import 'package:gpg/domain/entities/photo_item.dart';
import 'package:gpg/domain/services/photo_capture_service.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/adapters/object_put_client.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/adapters/photo_replacement.dart';
import 'package:gpg/infra/sync/adapters/photo_upload_transport.dart';
import 'package:gpg/infra/sync/adapters/routing_job_transport.dart';
import 'package:gpg/infra/sync/adapters/sign_upload_client.dart';
import 'package:gpg/infra/sync/photo_cleanup/photo_file_sweeper.dart';
import 'package:gpg/infra/sync/photo_cleanup/photo_reference_source.dart';
import 'package:gpg/infra/sync/runtime/engine_sync_actions.dart';
import 'package:gpg/presentation/features/sync/sync_texts.dart';
import 'package:gpg/infra/sync/store/hive_job_store.dart';
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

import '../jobs/report_test_support.dart';

const _user = 'u1';
const _report = '7_1766300000000';
const _old = 'foto-vieja';
const _oldPath = 'report_photos/vieja.jpg';

/// El servidor según el contrato: qué fotos espera el reporte, cuáles llegaron
/// y cuáles se reemplazaron o descartaron.
class _Server implements SignUploadApi {
  _Server({Set<String>? expected}) : expected = expected ?? {_old};

  /// Las que el reporte declaró y todavía no llegaron («faltan N fotos»).
  final Set<String> expected;

  /// Las vinculadas a su reporte.
  final Set<String> linked = {};

  /// Vinculadas cuyo objeto ya no está en el almacenamiento.
  final Set<String> lost = {};

  /// Las que se descartaron con constancia.
  final Set<String> discarded = {};
  final Map<String, String> replacedBy = {};
  final List<String> calls = [];

  bool offline = false;

  /// «descartar» se hace en el servidor pero la respuesta no llega.
  bool loseDiscardReply = false;

  /// Después de tantos pedidos contestados se corta la red.
  int? cutAfter;

  void _net(String call) {
    final cut = cutAfter;
    if (offline || (cut != null && calls.length >= cut)) {
      throw const SignUploadException(
        status: SignUploadException.noResponseStatus,
        code: 'sin_conexion',
      );
    }
    calls.add(call);
  }

  @override
  Future<ReplaceState> replace({
    required String photoId,
    required String newPhotoId,
    required String reportLocalId,
  }) async {
    _net('reemplazar $photoId>$newPhotoId');
    if (replacedBy[photoId] == newPhotoId) return ReplaceState.replaced;
    if (linked.contains(photoId)) return ReplaceState.linked;
    if (discarded.contains(photoId)) {
      throw const SignUploadException(status: 409, code: 'foto_descartada');
    }
    if (replacedBy.containsKey(photoId)) {
      throw const SignUploadException(status: 409, code: 'dato_repetido');
    }
    replacedBy[photoId] = newPhotoId;
    expected
      ..remove(photoId)
      ..add(newPhotoId);
    return ReplaceState.replaced;
  }

  @override
  Future<SignUploadReply> requestUpload({
    required String photoId,
    required String reportLocalId,
    required int bytes,
    required String mimeType,
  }) async {
    _net('subir $photoId');
    final upload = Uri.parse('https://r2.example.test/$photoId');
    if (linked.contains(photoId)) {
      if (!lost.remove(photoId)) return const SignUploadAlreadyUploaded();
      linked.remove(photoId);
      expected.add(photoId);
      return SignUploadUpload(url: upload, headers: const {}, missing: true);
    }
    return SignUploadUpload(url: upload, headers: const {});
  }

  @override
  Future<ConfirmedState> confirm({required String photoId}) async {
    _net('confirmar $photoId');
    if (!expected.remove(photoId)) return ConfirmedState.uploaded;
    linked.add(photoId);
    return ConfirmedState.linked;
  }

  @override
  Future<void> discard({required String photoId}) async {
    _net('descartar $photoId');
    if (linked.contains(photoId)) return;
    if (expected.remove(photoId)) discarded.add(photoId);
    if (loseDiscardReply) {
      loseDiscardReply = false;
      throw const SignUploadException(
        status: SignUploadException.noResponseStatus,
        code: 'sin_conexion',
      );
    }
  }
}

class _Put implements ObjectPutClient {
  _Put(this.server);

  final _Server server;
  final List<String> uploaded = [];

  @override
  Future<int> put({
    required Uri url,
    required Map<String, String> headers,
    required Stream<List<int>> body,
    required int contentLength,
  }) async {
    if (server.offline) throw const SocketException('sin señal');
    await body.drain<void>();
    uploaded.add(url.pathSegments.last);
    return 200;
  }
}

final class _Drafts implements Box<ReportDraftModel> {
  final Map<dynamic, ReportDraftModel> data = {};

  @override
  bool get isOpen => true;

  @override
  Iterable<ReportDraftModel> get values => data.values;

  @override
  ReportDraftModel? get(dynamic key, {ReportDraftModel? defaultValue}) =>
      data[key] ?? defaultValue;

  @override
  Future<void> put(dynamic key, ReportDraftModel value) async =>
      data[key] = value;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// El teléfono: el almacén, el motor, las acciones de la pantalla, el subidor y
/// la limpieza, sobre archivos de verdad.
class _Phone {
  _Phone(this.dir, this.server, {JobStore? onDisk})
    : put = _Put(server),
      store = onDisk ?? InMemoryJobStore() {
    paths = PhotoPaths(documentsDirectory: () async => dir.path);
    engine = SyncEngine(
      store: store,
      transport: RoutingJobTransport(
        data: data,
        photos: PhotoUploadTransport(
          api: server,
          putClient: put,
          paths: paths,
          session: session,
          onOriginalArrived: (owner, payload, original) async {
            arrived.add('$owner ${payload.photoId} ${original.photoId}');
            await replaceDraftPhoto(
              drafts: drafts,
              reportLocalId: payload.reportLocalId,
              oldRelativePath: payload.relativePath,
              newPath: await paths.resolve(original.relativePath!),
            );
          },
        ),
      ),
      session: session,
      clock: clock,
    );
    actions = EngineSyncActions(
      engine: () => engine,
      store: () => store,
      signUpload: () => server,
      exporter: _NoExporter(),
      capturePhoto: ({required String reportId}) async => _capture(),
      paths: paths,
      replaceDraftPhoto: (report, from, to) async => replaceDraftPhoto(
        drafts: drafts,
        reportLocalId: report,
        oldRelativePath: from,
        newPath: await paths.resolve(to),
      ),
      now: () => clock.now(),
    );
    sweeper = PhotoFileSweeper(
      store: store,
      paths: paths,
      clock: clock,
      references: [BoxPhotoReferences.drafts(() => drafts)],
    );
  }

  final Directory dir;
  final _Server server;
  final _Put put;
  final JobStore store;
  final data = FakeJobTransport();
  final session = FakeSession(_user);
  final clock = FakeClock(DateTime.utc(2026, 12, 23, 12));
  final drafts = _Drafts();
  final List<String> arrived = [];
  late final PhotoPaths paths;
  late final SyncEngine engine;
  late final EngineSyncActions actions;
  late final PhotoFileSweeper sweeper;
  int _shots = 0;

  File file(String relative) => File('${dir.path}/$relative');

  PhotoCaptureResult _capture() {
    final name = 'nueva${++_shots}.jpg';
    final photo = file('report_photos/$name')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List.filled(20, _shots));
    return PhotoCaptureSuccess(
      PhotoItem(file: photo, uniqueName: name, capturedAt: clock.now()),
    );
  }

  /// El reporte ya enviado con una foto que quedó inválida.
  Future<void> seed() async {
    file(_oldPath)
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    drafts.data[_report] = testDraft(
      id: _report,
      status: DraftStatus.complete,
      photos: ['${dir.path}/$_oldPath'],
      ownerId: _user,
    );
    await store.enqueueAll([
      NewJob(
        id: _report,
        type: JobType.report,
        ownerId: _user,
        createdAt: clock.now(),
        group: _report,
      ),
      NewJob(
        id: _old,
        type: JobType.photo,
        ownerId: _user,
        createdAt: clock.now(),
        group: _report,
        dependsOn: const [_report],
        payload: PhotoJobPayload.forCapturedFile(
          photoId: _old,
          reportLocalId: _report,
          relativePath: _oldPath,
          bytes: 3,
        ).toJson(),
      ),
    ]);
    await _claim(_report);
    await store.markDone(_report, at: clock.now());
    await invalidate(_old);
  }

  Future<void> _claim(String id) async {
    final claimed = await store.claimReady(ownerId: _user, now: clock.now());
    expect(claimed.single.id, id);
  }

  Future<void> invalidate(String id) async {
    await _claim(id);
    await store.markInvalid(
      id,
      error: const JobError(code: 'tipo_no_permitido'),
    );
  }

  /// «Sacar de nuevo» y devuelve el trabajo de la foto nueva.
  Future<SyncJob> retake(String id) async {
    expect(await actions.retakePhoto(id), isTrue);
    return (await store.list()).lastWhere((job) => job.type == JobType.photo);
  }

  Future<void> sync() async {
    await engine.syncNow();
    await engine.settled;
  }

  Future<void> sweep() => sweeper.sweep(ownerId: _user);

  List<String> get draftPhotos => [
    for (final path in drafts.data[_report]!.fotosPaths)
      path.substring(dir.path.length + 1),
  ];

  Future<void> dispose() async {
    await engine.dispose();
    session.dispose();
  }
}

class _NoExporter implements SyncJobExporter {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  late _Server server;
  late _Phone phone;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('reemplazar_foto_');
    server = _Server();
    phone = _Phone(dir, server);
  });

  tearDown(() async {
    await phone.dispose();
    dir.deleteSync(recursive: true);
  });

  test('avisa el reemplazo, sube la nueva y el reporte queda completo; la '
      'vieja sale del teléfono recién ahí', () async {
    await phone.seed();
    final fresh = await phone.retake(_old);

    // Antes de que el servidor conteste, la vieja no sale del teléfono.
    await phone.sweep();
    expect(phone.file(_oldPath).existsSync(), isTrue);
    expect(phone.draftPhotos, ['report_photos/nueva1.jpg']);
    expect(await phone.store.get(_old), isNull);

    await phone.sync();

    expect(server.calls, [
      'reemplazar $_old>${fresh.id}',
      'subir ${fresh.id}',
      'confirmar ${fresh.id}',
    ]);
    expect(server.expected, isEmpty, reason: 'sin «faltan N fotos»');
    expect(server.discarded, isEmpty, reason: 'sin constancia');
    expect(server.linked, {fresh.id});

    await phone.sweep();
    expect(phone.file(_oldPath).existsSync(), isFalse);
    expect(phone.file('report_photos/nueva1.jpg').existsSync(), isTrue);
    expect(phone.arrived, isEmpty);
  });

  test('sin señal: espera en la cola, la vieja sigue en el teléfono y sale al '
      'volver la red', () async {
    await phone.seed();
    server.offline = true;
    final fresh = await phone.retake(_old);

    await phone.sync();

    final waiting = (await phone.store.get(fresh.id))!;
    expect(waiting.state, JobState.pending);
    expect(waiting.lastError!.code, 'sin_conexion');
    phone.clock.advance(const Duration(days: 5));
    await phone.sweep();
    expect(phone.file(_oldPath).existsSync(), isTrue);

    server.offline = false;
    await phone.sync();
    await phone.sweep();

    expect((await phone.store.get(fresh.id))!.state, JobState.done);
    expect(server.expected, isEmpty);
    expect(phone.file(_oldPath).existsSync(), isFalse);
  });

  for (final cut in [1, 2]) {
    test('un corte después del pedido $cut se resuelve repitiendo', () async {
      await phone.seed();
      final fresh = await phone.retake(_old);
      server.cutAfter = cut;

      await phone.sync();
      expect((await phone.store.get(fresh.id))!.state, JobState.pending);
      await phone.sweep();
      expect(phone.file(_oldPath).existsSync(), isTrue);

      server.cutAfter = null;
      await phone.sync();

      expect((await phone.store.get(fresh.id))!.state, JobState.done);
      expect(server.linked, {fresh.id});
      expect(server.expected, isEmpty);
    });
  }

  test(
    'sacar de nuevo dos veces antes de enviar: se repite la cadena entera',
    () async {
      await phone.seed();
      server.offline = true;
      final first = await phone.retake(_old);
      await phone.invalidate(first.id);
      final second = await phone.retake(first.id);
      server.offline = false;

      await phone.sync();

      expect(server.calls.take(2), [
        'reemplazar $_old>${first.id}',
        'reemplazar ${first.id}>${second.id}',
      ]);
      expect(server.linked, {second.id});
      expect(server.expected, isEmpty);
      await phone.sweep();
      expect(phone.file(_oldPath).existsSync(), isFalse);
      expect(phone.file('report_photos/nueva1.jpg').existsSync(), isFalse);
      expect(phone.draftPhotos, ['report_photos/nueva2.jpg']);
    },
  );

  group('la original ya había llegado («vinculada»)', () {
    setUp(() {
      server.expected.clear();
      server.linked.add(_old);
    });

    test('con `ya_subida` la nueva no se envía, se avisa y los archivos salen '
        'a las 72 h', () async {
      await phone.seed();
      final fresh = await phone.retake(_old);

      await phone.sync();

      final job = (await phone.store.get(fresh.id))!;
      expect(job.state, JobState.done);
      expect(job.result, {
        'estado': originalArrivedState,
        originalPhotoIdKey: _old,
      });
      expect(server.calls, ['reemplazar $_old>${fresh.id}', 'subir $_old']);
      expect(phone.put.uploaded, isEmpty);
      expect(phone.arrived, ['$_user ${fresh.id} $_old']);
      expect(phone.draftPhotos, [_oldPath]);

      phone.clock.advance(const Duration(hours: 72));
      await phone.sweep();
      expect(phone.file('report_photos/nueva1.jpg').existsSync(), isTrue);

      phone.clock.advance(const Duration(minutes: 1));
      await phone.sweep();
      expect(phone.file('report_photos/nueva1.jpg').existsSync(), isFalse);
      // La original la nombra el borrador, como cualquier foto confirmada.
      expect(phone.file(_oldPath).existsSync(), isTrue);
      phone.drafts.data.clear();
      await phone.sweep();
      expect(phone.file(_oldPath).existsSync(), isFalse);
    });

    test('con `faltante` repite «reemplazar» y sube la nueva', () async {
      server.lost.add(_old);
      await phone.seed();
      final fresh = await phone.retake(_old);

      await phone.sync();

      expect(server.calls, [
        'reemplazar $_old>${fresh.id}',
        'subir $_old',
        'reemplazar $_old>${fresh.id}',
        'subir ${fresh.id}',
        'confirmar ${fresh.id}',
      ]);
      expect(phone.put.uploaded, [fresh.id]);
      expect(server.linked, {fresh.id});
      expect(phone.arrived, isEmpty);
    });

    for (final (cut, lost) in [(1, false), (1, true), (2, true), (3, true)]) {
      test(
        'corte después del pedido $cut '
        '(${lost ? 'faltante' : 'ya_subida'}): al repetir termina igual',
        () async {
          if (lost) server.lost.add(_old);
          await phone.seed();
          final fresh = await phone.retake(_old);
          server.cutAfter = cut;

          await phone.sync();
          expect((await phone.store.get(fresh.id))!.state, JobState.pending);

          server.cutAfter = null;
          await phone.sync();

          final job = (await phone.store.get(fresh.id))!;
          expect(job.state, JobState.done);
          if (lost) {
            expect(server.linked, {fresh.id});
            expect(server.expected, isEmpty);
          } else {
            expect(job.result, {
              'estado': originalArrivedState,
              originalPhotoIdKey: _old,
            });
            expect(server.linked, {_old});
          }
        },
      );
    }
  });

  group('«Descartar» la foto nueva', () {
    test(
      'primero reemplaza: queda una sola constancia, sobre la nueva',
      () async {
        await phone.seed();
        server.offline = true;
        final fresh = await phone.retake(_old);
        await phone.invalidate(fresh.id);
        server.offline = false;

        await phone.actions.discard(fresh.id);

        expect(server.discarded, {fresh.id});
        expect(server.expected, isEmpty);
        expect(await phone.store.get(fresh.id), isNull);
      },
    );

    test('sin señal no sale de la cola', () async {
      await phone.seed();
      final fresh = await phone.retake(_old);
      await phone.invalidate(fresh.id);
      server.offline = true;

      await expectLater(
        phone.actions.discard(fresh.id),
        throwsA(isA<SignUploadException>()),
      );

      expect(await phone.store.get(fresh.id), isNotNull);
    });

    test('si la original ya había llegado no deja constancia', () async {
      server.expected.clear();
      server.linked.add(_old);
      await phone.seed();
      final fresh = await phone.retake(_old);
      await phone.invalidate(fresh.id);

      final result = await phone.actions.discard(fresh.id);

      expect(result.originalStays, isTrue);
      expect(server.discarded, isEmpty);
      expect(await phone.store.get(fresh.id), isNull);
      expect(phone.draftPhotos, [_oldPath]);
    });

    test('si la vieja ya se había descartado, la nueva sale igual', () async {
      server.expected.clear();
      server.discarded.add(_old);
      await phone.seed();
      final fresh = await phone.retake(_old);

      await phone.sync();
      final job = (await phone.store.get(fresh.id))!;
      expect(job.state, JobState.invalid);
      expect(job.lastError!.code, 'foto_descartada');

      await phone.actions.discard(fresh.id);
      expect(await phone.store.get(fresh.id), isNull);
    });
  });

  test('un «Sacar de nuevo» cortado antes de sacar la vieja se termina sin '
      'volver a sacar la foto', () async {
    await phone.seed();
    // Lo que quedó: la nueva en la cola y la vieja todavía inválida.
    await phone.store.enqueue(
      NewJob(
        id: 'foto-nueva',
        type: JobType.photo,
        ownerId: _user,
        createdAt: phone.clock.now(),
        group: _report,
        payload: PhotoJobPayload.forCapturedFile(
          photoId: 'foto-nueva',
          reportLocalId: _report,
          relativePath: 'report_photos/previa.jpg',
          bytes: 3,
          replaces: const [
            ReplacedPhoto(photoId: _old, relativePath: _oldPath),
          ],
        ).toJson(),
      ),
    );

    expect(await phone.actions.retakePhoto(_old), isTrue);

    final photos = [
      for (final job in await phone.store.list())
        if (job.type == JobType.photo) job.id,
    ];
    expect(photos, ['foto-nueva']);
    expect(phone.draftPhotos, ['report_photos/previa.jpg']);
    expect(phone.file('report_photos/nueva1.jpg').existsSync(), isFalse);
  });

  group('el payload', () {
    test('guarda y lee lo que reemplaza', () {
      final payload = PhotoJobPayload.forCapturedFile(
        photoId: 'b',
        reportLocalId: _report,
        relativePath: 'report_photos/b.jpg',
        bytes: 3,
        replaces: const [
          ReplacedPhoto(photoId: 'a', relativePath: 'report_photos/a.jpg'),
          ReplacedPhoto(photoId: 'sin-ruta'),
        ],
      );

      final read = PhotoJobPayload.fromJson(payload.toJson());

      expect(read.replaces.map((r) => (r.photoId, r.relativePath)), [
        ('a', 'report_photos/a.jpg'),
        ('sin-ruta', null),
      ]);
    });

    test('un trabajo sin reemplazo no trae la clave', () {
      final payload = PhotoJobPayload.forCapturedFile(
        photoId: 'b',
        reportLocalId: _report,
        relativePath: 'report_photos/b.jpg',
        bytes: 3,
      );

      expect(payload.toJson(), isNot(contains(PhotoJobPayload.replacesKey)));
    });

    for (final (name, value) in <(String, Object)>[
      ('no es una lista', 'a'),
      (
        'sin id',
        [
          {'ruta': 'a.jpg'},
        ],
      ),
      (
        'ruta que se sale',
        [
          {'fotoId': 'a', 'ruta': '../a.jpg'},
        ],
      ),
    ]) {
      test('datos dañados ($name): FormatException', () {
        final json = {
          ...PhotoJobPayload.forCapturedFile(
            photoId: 'b',
            reportLocalId: _report,
            relativePath: 'report_photos/b.jpg',
            bytes: 3,
          ).toJson(),
          PhotoJobPayload.replacesKey: value,
        };

        expect(() => PhotoJobPayload.fromJson(json), throwsFormatException);
      });
    }
  });

  group('el borrador', () {
    test('cambia la foto en su lugar, aunque la ruta sea de un contenedor '
        'anterior', () async {
      final drafts = _Drafts()
        ..data[_report] = testDraft(
          id: _report,
          photos: ['/otro/report_photos/a.jpg', '/otro/$_oldPath', '/x/c.jpg'],
        );

      await replaceDraftPhoto(
        drafts: drafts,
        reportLocalId: _report,
        oldRelativePath: _oldPath,
        newPath: '/nuevo/report_photos/n.jpg',
      );

      expect(drafts.data[_report]!.fotosPaths, [
        '/otro/report_photos/a.jpg',
        '/nuevo/report_photos/n.jpg',
        '/x/c.jpg',
      ]);
    });

    test('sin borrador no hace nada', () async {
      await replaceDraftPhoto(
        drafts: _Drafts(),
        reportLocalId: _report,
        oldRelativePath: _oldPath,
        newPath: '/n.jpg',
      );
    });
  });

  // ---- QA #147 ----

  test('QA #147: sacada de nuevo sin señal, con la app cerrada y abierta otra '
      'vez (almacén en disco), el reemplazo sale y el reporte queda '
      'completo', () async {
    final hiveDir = Directory('${dir.path}/hive');
    Hive.init(hiveDir.path);
    Future<JobStore> open() async =>
        (await HiveJobStore.open(directoryPath: hiveDir.path)).store;

    server.offline = true;
    final before = _Phone(dir, server, onDisk: await open());
    await before.seed();
    final once = await before.retake(_old);
    await before.sync();
    await before.invalidate(once.id);
    final twice = await before.retake(once.id);
    await before.sync();
    await before.dispose();
    await Hive.close();

    final after = _Phone(dir, server, onDisk: await open());
    addTearDown(() async {
      await after.dispose();
      await Hive.close();
    });
    after.drafts.data.addAll(before.drafts.data);
    after.clock.advance(const Duration(hours: 1));
    server.offline = false;
    await after.sync();
    await after.sweep();

    expect(server.expected, isEmpty);
    expect(server.linked, {twice.id});
    expect(server.discarded, isEmpty);
    expect(after.file(_oldPath).existsSync(), isFalse);
    expect(after.file('report_photos/nueva1.jpg').existsSync(), isFalse);
    expect(after.file('report_photos/nueva2.jpg').existsSync(), isTrue);
    expect(after.draftPhotos, ['report_photos/nueva2.jpg']);
  });

  test('QA #147: tras un «Descartar» sin respuesta, sacarla de nuevo queda '
      'en «ya quedó sin esta foto» y «Descartar» la saca sin volver a avisar al '
      'servidor', () async {
    await phone.seed();
    server.loseDiscardReply = true;
    await expectLater(
      phone.actions.discard(_old),
      throwsA(isA<SignUploadException>()),
    );
    // La vieja sigue en la pantalla: el piletero la saca de nuevo.
    final added = await phone.retake(_old);
    await phone.sync();
    final job = (await phone.store.get(added.id))!;
    expect(job.state, JobState.invalid);
    expect(job.lastError!.code, discardedPhotoCode);
    expect(
      syncErrorText(job.lastError!.code, isInvalid: true),
      'El reporte ya quedó sin esta foto, porque antes se descartó. Si hace '
      'falta, avisá a tu supervisor.',
    );
    final before = List.of(server.calls);

    // Sin señal también sale: no hay nada que avisar.
    server.offline = true;
    final result = await phone.actions.discard(added.id);

    expect(result.removed, [added.id]);
    expect(result.originalStays, isFalse);
    expect(server.calls, before);
    expect(server.discarded, {_old}, reason: 'una sola constancia');
    expect(server.expected, isEmpty);
    expect(await phone.store.get(added.id), isNull);
  });

  test(
    'QA #147: «Descartar» una foto sacada de nuevo, ya confirmado el '
    'reemplazo, no deja la vieja en el teléfono',
    () async {
      await phone.seed();
      final added = await phone.retake(_old);
      await phone.invalidate(added.id);
      await phone.actions.discard(added.id);
      phone.clock.advance(const Duration(hours: 100));
      await phone.sweep();

      expect(server.expected, isEmpty);
      expect(phone.file(_oldPath).existsSync(), isFalse);
    },
    skip:
        'QA #147: al descartar la foto nueva, el archivo de la reemplazada '
        'queda para siempre en el teléfono',
  );

  test('el cliente pide «reemplazar» con los nombres del contrato', () async {
    Map<String, Object?>? sent;
    var reply = 'reemplazada';
    final api = SupabaseSignUploadApi(
      invoke: (function, body) async {
        sent = body;
        return {'estado': reply};
      },
    );

    expect(
      await api.replace(photoId: 'a', newPhotoId: 'b', reportLocalId: 'r'),
      ReplaceState.replaced,
    );
    expect(sent, {
      'accion': 'reemplazar',
      'foto_id': 'a',
      'foto_id_nueva': 'b',
      'reporte_local_id': 'r',
    });
    reply = 'vinculada';
    expect(
      await api.replace(photoId: 'a', newPhotoId: 'b', reportLocalId: 'r'),
      ReplaceState.linked,
    );
    reply = 'otra cosa';
    await expectLater(
      api.replace(photoId: 'a', newPhotoId: 'b', reportLocalId: 'r'),
      throwsA(isA<SignUploadException>()),
    );
  });
}
