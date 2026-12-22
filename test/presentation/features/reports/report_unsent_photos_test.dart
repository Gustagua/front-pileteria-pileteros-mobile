// Aviso de fotos que todavía no se enviaron en el detalle de un reporte
// (mobile#140).

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/entities/report_photo.dart';
import 'package:gpg/presentation/features/reports/widgets/report_card.dart';
import 'package:gpg/presentation/features/reports/widgets/report_image_gallery.dart';
import 'package:gpg/presentation/features/reports/widgets/report_unsent_photos_notice.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_core/gustagua_core.dart' show ReporteImagen;
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';

import '../sync/fake_sync_engine.dart';
import 'photo_loader_fakes.dart';

ArchivableReportPhoto _pending(int n) => ArchivableReportPhoto(
  id: n,
  url: '',
  uploadState: PhotoUploadState.pendiente,
  fotoId: 'r1-f$n',
);

ArchivableReportPhoto _discarded(int n) => ArchivableReportPhoto(
  id: n,
  url: '',
  uploadState: PhotoUploadState.descartada,
  fotoId: 'r1-f$n',
);

double _luminance(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

const _one = '1 foto todavía no se envió';
const _two = '2 fotos todavía no se enviaron';

void main() {
  late SyncRig rig;
  late SyncStatusController controller;
  late FakeLocalPhotos local;
  var opened = 0;
  var removed = 0;

  setUp(() {
    rig = SyncRig();
    controller = rig.controller();
    local = FakeLocalPhotos();
    opened = 0;
    removed = 0;
  });

  tearDown(() => controller.dispose());

  /// Las fotos [numbers] siguen en el teléfono.
  void onPhone(List<int> numbers) {
    for (final n in numbers) {
      local.files['r1-f$n'] = File('/telefono/$n.jpg');
    }
  }

  /// Encola el reporte `r1` con sus fotos y lo da por enviado (el detalle es de
  /// un reporte que ya está en el servidor).
  Future<void> enqueue(int photos) async {
    await rig.enqueueReport('r1', photos: photos);
    await rig.markDone(['r1']);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Un aviso del motor: la cola cambió.
  Future<void> engineNotice(WidgetTester tester, int pending) async {
    await tester.runAsync(() async {
      rig.publish(SyncProgress(pendingJobs: pending));
      await Future<void>.delayed(Duration.zero);
    });
    await settle(tester);
  }

  Future<void> pump(
    WidgetTester tester,
    List<ReporteImagen> photos, {
    double textScale = 1,
    ThemeData? theme,
    SyncStatusController? sync,
    VoidCallback? onOpenSync,
  }) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final queue = sync ?? controller;
    await tester.runAsync(queue.start);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              ReportImageGallery(
                imagenes: photos,
                loader: fakePhotoLoader(local: local),
                sync: queue,
                onOpenSync: onOpenSync ?? () => opened++,
                onPhotoRemoved: () => removed++,
              ),
            ],
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('una foto sin enviar: la línea en singular, con «Ver envío»', (
    tester,
  ) async {
    await enqueue(1);
    onPhone([1]);
    await pump(tester, [_pending(1)]);

    expect(find.text(_one), findsOneWidget);
    expect(find.text(kReportCardViewSyncLabel), findsOneWidget);
    expect(find.text(kSyncStatusNeedsAttention), findsNothing);
    expect(find.textContaining('Falta'), findsNothing);
    expect(
      tester.getTopLeft(find.byType(UnsentPhotosNotice)).dy,
      greaterThan(tester.getBottomLeft(find.byType(AspectRatio)).dy),
      reason: 'debajo de la galería',
    );
  });

  testWidgets('varias: el plural, y tocar la línea abre «Sincronización»', (
    tester,
  ) async {
    await enqueue(2);
    onPhone([1, 2]);
    await pump(tester, [_pending(1), _pending(2)]);

    expect(find.text(_two), findsOneWidget);
    await tester.tap(find.text(_two));
    await tester.tap(find.text(kReportCardViewSyncLabel));
    expect(opened, 2);
  });

  testWidgets('doble toque: abre una sola vez', (tester) async {
    await enqueue(1);
    onPhone([1]);
    var pushes = 0;
    await pump(
      tester,
      [_pending(1)],
      onOpenSync: () {
        pushes++;
        Navigator.of(tester.element(find.byType(ReportImageGallery))).push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Sincronización')),
          ),
        );
      },
    );

    await tester.tap(find.byType(UnsentPhotosNotice));
    await tester.tap(find.byType(UnsentPhotosNotice), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(pushes, 1);

    // Volver y tocar de nuevo abre otra vez.
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.text(_one), findsOneWidget);
    await tester.tap(find.byType(UnsentPhotosNotice));
    await tester.pumpAndSettle();
    expect(pushes, 2);
  });

  testWidgets('el envío quedó en «Necesita atención»: mismo estado, ícono y '
      'color', (tester) async {
    await enqueue(2);
    await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
    onPhone([1, 2]);
    await pump(tester, [_pending(1), _pending(2)]);

    final error = Theme.of(
      tester.element(find.byType(UnsentPhotosNotice)),
    ).colorScheme.error;
    final status = tester.widget<Text>(find.text(kSyncStatusNeedsAttention));
    expect(status.style!.color, error);
    expect(status.style!.fontWeight, FontWeight.bold);
    expect(tester.widget<Icon>(find.byIcon(Icons.error_outline)).color, error);
    expect(find.text(_two), findsOneWidget);
    expect(find.text(kReportCardViewSyncLabel), findsOneWidget);
    await tester.tap(find.text(kSyncStatusNeedsAttention));
    expect(opened, 1);
  });

  testWidgets('desaparece cuando el servidor confirma cada foto, sin salir', (
    tester,
  ) async {
    await enqueue(2);
    onPhone([1, 2]);
    await pump(tester, [_pending(1), _pending(2)]);
    expect(find.text(_two), findsOneWidget);

    await rig.markDone(['r1-f1']);
    await engineNotice(tester, 1);
    expect(find.text(_one), findsOneWidget);

    await rig.markDone(['r1-f2']);
    await engineNotice(tester, 0);
    expect(find.byType(UnsentPhotosNotice), findsNothing);
    expect(find.text('1 / 2'), findsOneWidget, reason: 'las fotos siguen');
    expect(find.textContaining('Falta'), findsNothing);
    expect(removed, 0);

    // La purga de un trabajo hecho no la vuelve a dar por pendiente.
    await rig.store.purgeDone(before: SyncRig.now.add(const Duration(days: 8)));
    await engineNotice(tester, 9);
    expect(find.byType(UnsentPhotosNotice), findsNothing);
    expect(removed, 0);
  });

  testWidgets('ya confirmada antes de abrir: no hay línea aunque el reporte '
      'leído diga «pendiente»', (tester) async {
    await enqueue(1);
    await rig.markDone(['r1-f1']);
    onPhone([1]);
    await pump(tester, [_pending(1)]);

    expect(find.byType(UnsentPhotosNotice), findsNothing);
    expect(find.text('Sin imágenes'), findsNothing);
  });

  testWidgets('con «Faltan N de M»: se ven los dos y ninguna se cuenta dos '
      'veces', (tester) async {
    await enqueue(1);
    onPhone([1]);
    await pump(tester, [_pending(1), _pending(2), _pending(3), _discarded(4)]);

    expect(find.text(_one), findsOneWidget);
    expect(find.text('Faltan 2 de 3 fotos'), findsOneWidget);
    expect(find.text('1 foto no se pudo enviar'), findsOneWidget);
  });

  testWidgets('solo fotos que no están en este teléfono: no hay línea', (
    tester,
  ) async {
    await pump(tester, [_pending(1), _pending(2)]);

    expect(find.text('Faltan 2 de 2 fotos'), findsOneWidget);
    expect(find.byType(UnsentPhotosNotice), findsNothing);
  });

  testWidgets('foto ya enviada que se ve del teléfono: no hay línea', (
    tester,
  ) async {
    await enqueue(1);
    onPhone([1]);
    await pump(tester, [
      ArchivableReportPhoto(id: 1, url: 'https://x.test/1', fotoId: 'r1-f1'),
    ]);

    expect(find.byType(UnsentPhotosNotice), findsNothing);
  });

  testWidgets('descartada desde «Sincronización»: la línea se va, la foto no '
      'queda como enviada y se vuelve a pedir el reporte', (tester) async {
    await enqueue(1);
    await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
    onPhone([1]);
    await pump(tester, [_pending(1)]);
    expect(find.text(kSyncStatusNeedsAttention), findsOneWidget);

    local.files.clear();
    await tester.runAsync(() => controller.discard('r1-f1'));
    await settle(tester);

    expect(find.byType(UnsentPhotosNotice), findsNothing);
    expect(find.text('Falta 1 de 1 foto'), findsOneWidget);
    expect(removed, 1);
  });

  testWidgets('«Reintentar»: deja de necesitar atención y sigue sin enviar', (
    tester,
  ) async {
    await enqueue(1);
    await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
    onPhone([1]);
    await pump(tester, [_pending(1)]);

    await tester.runAsync(() => controller.retry('r1-f1'));
    await settle(tester);

    expect(find.text(kSyncStatusNeedsAttention), findsNothing);
    expect(find.text(_one), findsOneWidget);
    expect(removed, 0);
  });

  testWidgets('volver a entrar al reporte muestra el estado de ahora', (
    tester,
  ) async {
    await enqueue(1);
    onPhone([1]);
    await pump(tester, [_pending(1)]);
    expect(find.text(_one), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await rig.markDone(['r1-f1']);
    await pump(tester, [_pending(1)]);

    expect(find.byType(UnsentPhotosNotice), findsNothing);
  });

  testWidgets('la cola no se puede leer: igual avisa que no se envió', (
    tester,
  ) async {
    await enqueue(1);
    onPhone([1]);
    final flaky = rig.controller(
      store: FlakyJobStore(rig.store)..failList = true,
    );
    addTearDown(flaky.dispose);
    await pump(tester, [_pending(1)], sync: flaky);

    expect(find.text(_one), findsOneWidget);
    expect(removed, 0);
  });

  testWidgets('nombre accesible: dice el estado y qué abre', (tester) async {
    final handle = tester.ensureSemantics();
    await enqueue(1);
    await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
    onPhone([1]);
    await pump(tester, [_pending(1)]);

    final node = find.bySemanticsLabel(
      'Necesita atención. $_one. Ver envío: abre Sincronización',
    );
    expect(node, findsOneWidget);
    final data = tester.getSemantics(node).getSemanticsData();
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(data.flagsCollection.isButton, isTrue);
    handle.dispose();
  });

  final themes = {
    'claro': GustaguaTheme.light,
    'oscuro': GustaguaTheme.dark,
    'claro de alto contraste': GustaguaTheme.highContrastLight,
    'oscuro de alto contraste': GustaguaTheme.highContrastDark,
  };
  for (final MapEntry(key: name, value: theme) in themes.entries) {
    for (final attention in [false, true]) {
      testWidgets('contraste AA, tema $name'
          '${attention ? ', con «Necesita atención»' : ''}', (tester) async {
        await enqueue(1);
        if (attention) await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
        onPhone([1]);
        await pump(tester, [_pending(1)], theme: theme);

        final context = tester.element(find.byType(UnsentPhotosNotice));
        final material = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(UnsentPhotosNotice),
                matching: find.byType(Material),
              )
              .first,
        );
        final background = (material.color ?? Theme.of(context).cardColor)
            .withValues(alpha: 1);
        final texts = tester.widgetList<Text>(
          find.descendant(
            of: find.byType(UnsentPhotosNotice),
            matching: find.byType(Text),
          ),
        );
        expect(texts.length, attention ? 3 : 2);
        for (final text in texts) {
          expect(
            _contrast(text.style!.color!, background),
            greaterThanOrEqualTo(4.5),
            reason: text.data,
          );
        }
      });
    }
  }

  testWidgets('texto al 200 %: no desborda', (tester) async {
    await enqueue(12);
    onPhone([for (var i = 1; i <= 12; i++) i]);
    await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
    await pump(tester, [
      for (var i = 1; i <= 12; i++) _pending(i),
    ], textScale: 2);
    await tester.scrollUntilVisible(
      find.text(kReportCardViewSyncLabel),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('12 fotos todavía no se enviaron'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // La vista de detalle arma sus servicios con `sl` y no se puede construir en
  // test: se comprueba por texto fuente que la galería queda conectada.
  test('el detalle conecta la cola, «Sincronización» y la recarga', () {
    final view = File(
      'lib/presentation/features/reports/views/report_detail_view.dart',
    ).readAsStringSync();
    expect(view, contains('sync: safeSyncStatus()'));
    expect(view, contains('onOpenSync: () => openSyncScreen(context)'));
    expect(view, contains('onPhotoRemoved: _refreshPhotos'));
  });
}
