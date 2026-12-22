// QA de mobile#140: el aviso «sin enviar» del detalle contra la cadena real
// (motor, acciones de «Sincronización» y archivos resueltos desde la cola).

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/job_store_local_photos.dart';
import 'package:gpg/data/services/report_photo_loader.dart';
import 'package:gpg/data/services/sync_job_exporter.dart';
import 'package:gpg/domain/entities/report_photo.dart';
import 'package:gpg/domain/services/photo_capture_service.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/adapters/sign_upload_client.dart';
import 'package:gpg/infra/sync/runtime/broadcast_sync_progress.dart';
import 'package:gpg/infra/sync/runtime/engine_sync_actions.dart';
import 'package:gpg/presentation/features/reports/widgets/report_image_gallery.dart';
import 'package:gpg/presentation/features/reports/widgets/report_unsent_photos_notice.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_core/gustagua_core.dart' show ReporteImagen;
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

import 'photo_loader_fakes.dart';

const _one = '1 foto todavía no se envió';
const _two = '2 fotos todavía no se enviaron';

/// El envío: el reporte sale en seguida; cada foto espera su compuerta.
class _GatedTransport implements JobTransport {
  final Map<String, Completer<void>> gates = {};

  Completer<void> gate(String id) => gates.putIfAbsent(id, Completer.new);

  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) async {
    if (job.type == JobType.photo) await gate(job.id).future;
    return const JobDone(result: {'estado': 'vinculada'});
  }
}

class _SignUpload implements SignUploadApi {
  Object? failDiscard;
  final List<String> discarded = [];

  @override
  Future<void> discard({required String photoId}) async {
    final error = failDiscard;
    if (error != null) throw error;
    discarded.add(photoId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoExporter implements SyncJobExporter {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// La cadena de la app sobre un almacén en memoria y archivos de verdad.
class _Phone {
  _Phone(this.dir) {
    paths = PhotoPaths(documentsDirectory: () async => dir.path);
    engine = SyncEngine(
      store: store,
      transport: transport,
      session: FakeSession('u1'),
      progress: progress,
    );
    controller = SyncStatusController(
      store: store,
      progress: progress,
      ownerId: 'u1',
      actions: EngineSyncActions(
        engine: () => engine,
        store: () => store,
        signUpload: () => signUpload,
        exporter: _NoExporter(),
        capturePhoto: ({required reportId}) async =>
            const PhotoCaptureCancelled(),
        paths: paths,
      ),
    );
    loader = ReportPhotoLoader(
      signer: FakeSigner(),
      cache: FakeImageCache(),
      localFiles: JobStoreLocalPhotos(jobStore: () => store, paths: paths),
    );
  }

  final Directory dir;
  final InMemoryJobStore store = InMemoryJobStore();
  final BroadcastSyncProgress progress = BroadcastSyncProgress();
  final _GatedTransport transport = _GatedTransport();
  final _SignUpload signUpload = _SignUpload();
  late final PhotoPaths paths;
  late final SyncEngine engine;
  late final SyncStatusController controller;
  late final ReportPhotoLoader loader;

  File _file(String name) {
    final file = File('${dir.path}/fotos/$name.jpg')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    return file;
  }

  /// El reporte `r1` con [photos] fotos en la cola y sus archivos.
  Future<void> enqueue(int photos) async {
    final now = DateTime.now().toUtc();
    for (var i = 1; i <= photos; i++) {
      _file('$i');
    }
    await store.enqueueAll([
      NewJob(
        id: 'r1',
        type: JobType.report,
        ownerId: 'u1',
        createdAt: now,
        group: 'r1',
      ),
      for (var i = 1; i <= photos; i++)
        NewJob(
          id: 'r1-f$i',
          type: JobType.photo,
          ownerId: 'u1',
          createdAt: now,
          group: 'r1',
          dependsOn: ['r1'],
          payload: PhotoJobPayload.forCapturedFile(
            photoId: 'r1-f$i',
            reportLocalId: 'r1',
            relativePath: 'fotos/$i.jpg',
            bytes: 3,
          ).toJson(),
        ),
    ]);
  }

  /// Deja el reporte enviado y la foto `r1-f1` en «Necesita atención».
  Future<void> rejectFirstPhoto() async {
    for (var i = 0; i < 2; i++) {
      final claimed = await store.claimReady(
        ownerId: 'u1',
        now: DateTime.now().toUtc(),
        limit: 1,
      );
      final id = claimed.single.id;
      if (id == 'r1') {
        await store.markDone(id, at: DateTime.now().toUtc());
      } else {
        await store.markInvalid(
          id,
          error: const JobError(code: 'tipo_no_permitido', message: ''),
        );
      }
    }
  }

  Future<void> dispose() async {
    controller.dispose();
    await engine.dispose();
    progress.dispose();
    dir.deleteSync(recursive: true);
  }
}

ArchivableReportPhoto _pending(int n) => ArchivableReportPhoto(
  id: n,
  url: '',
  uploadState: PhotoUploadState.pendiente,
  fotoId: 'r1-f$n',
);

void main() {
  late _Phone phone;
  var removed = 0;

  setUp(() => removed = 0);

  /// Deja correr el disco y el motor (reales) y después dibuja.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pump(
    WidgetTester tester,
    List<ReporteImagen> photos, {
    Future<void> Function()? prepare,
  }) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      phone = _Phone(Directory.systemTemp.createTempSync('qa140'));
      await prepare?.call();
      await phone.controller.start();
    });
    addTearDown(() => tester.runAsync(phone.dispose));
    await tester.pumpWidget(
      MaterialApp(
        theme: GustaguaTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => ListView(
              padding: const EdgeInsets.all(16),
              children: [
                ReportImageGallery(
                  imagenes: photos,
                  loader: phone.loader,
                  sync: phone.controller,
                  onOpenSync: () =>
                      unawaited(SyncView.open(context, phone.controller)),
                  onPhotoRemoved: () => removed++,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('con el motor real: baja a 1 y desaparece al confirmarse cada '
      'foto, sin salir del reporte', (tester) async {
    await pump(tester, [
      _pending(1),
      _pending(2),
    ], prepare: () => phone.enqueue(2));
    expect(find.text(_two), findsOneWidget);

    await tester.runAsync(() async => unawaited(phone.engine.syncNow()));
    await settle(tester);
    expect(find.text(_two), findsOneWidget, reason: 'todavía subiendo');

    await tester.runAsync(() async => phone.transport.gate('r1-f1').complete());
    await settle(tester);
    expect(find.text(_one), findsOneWidget);

    await tester.runAsync(() async => phone.transport.gate('r1-f2').complete());
    await settle(tester);
    expect(find.byType(UnsentPhotosNotice), findsNothing);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.textContaining('Falta'), findsNothing);
    expect(removed, 0);
  });

  testWidgets('«Descartar» real con el archivo todavía en el teléfono: la '
      'línea se va, la foto no queda como enviada y se vuelve a pedir el '
      'reporte', (tester) async {
    await pump(
      tester,
      [_pending(1)],
      prepare: () async {
        await phone.enqueue(1);
        await phone.rejectFirstPhoto();
      },
    );
    expect(find.text(kSyncStatusNeedsAttention), findsOneWidget);

    await tester.runAsync(() => phone.controller.discard('r1-f1'));
    await settle(tester);

    expect(phone.signUpload.discarded, ['r1-f1']);
    expect(find.byType(UnsentPhotosNotice), findsNothing);
    expect(find.text('Falta 1 de 1 foto'), findsOneWidget);
    expect(removed, 1);
  });

  testWidgets('«Descartar» sin red: falla, la foto queda y la línea sigue', (
    tester,
  ) async {
    await pump(
      tester,
      [_pending(1)],
      prepare: () async {
        await phone.enqueue(1);
        await phone.rejectFirstPhoto();
      },
    );
    phone.signUpload.failDiscard = const SocketException('sin red');

    final outcome = await tester.runAsync(
      () => phone.controller.discard('r1-f1'),
    );
    await settle(tester);

    expect(outcome, SyncActionOutcome.failed);
    expect(find.text(kSyncStatusNeedsAttention), findsOneWidget);
    expect(find.text(_one), findsOneWidget);
    expect(removed, 0);
  });

  testWidgets('«Ver envío» abre «Sincronización» con la foto del reporte ya '
      'enviado; al volver la línea sigue', (tester) async {
    await pump(
      tester,
      [_pending(1)],
      prepare: () async {
        await phone.enqueue(1);
        await phone.rejectFirstPhoto();
      },
    );

    await tester.tap(find.byType(UnsentPhotosNotice));
    await settle(tester);
    expect(find.byType(SyncView), findsOneWidget);
    expect(find.text(kSyncScreenTitle), findsOneWidget);
    expect(find.text(kSyncStatusNeedsAttention), findsWidgets);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await settle(tester);
    expect(find.text(_one), findsOneWidget);
  });

  testWidgets('enviadas y sin enviar mezcladas: cuenta solo las que se ven del '
      'teléfono sin enviar', (tester) async {
    await pump(tester, [
      _pending(1),
      ArchivableReportPhoto(id: 8, url: '', fotoId: 'r1-f8'),
      ArchivableReportPhoto(id: 9, url: '', fotoId: 'r1-f9'),
      _pending(2),
    ], prepare: () => phone.enqueue(1));

    expect(find.text(_one), findsOneWidget);
    expect(find.text('Falta 1 de 4 fotos'), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
  });

  final themes = {'claro': GustaguaTheme.light, 'oscuro': GustaguaTheme.dark};
  for (final MapEntry(key: name, value: theme) in themes.entries) {
    for (final attention in [false, true]) {
      testWidgets('guías de accesibilidad, tema $name'
          '${attention ? ', con «Necesita atención»' : ''}', (tester) async {
        final handle = tester.ensureSemantics();
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: UnsentPhotosNotice(
                  count: 2,
                  needsAttention: attention,
                  onOpenSync: () {},
                ),
              ),
            ),
          ),
        );

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });
    }
  }
}
