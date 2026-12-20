// test/presentation/features/sync/sync_view_test.dart
//
// SYNC-32: pantalla «Sincronización» e indicador global, con el motor falso.
// Estados: sin pendientes, subiendo, inválido y sin red (más sin sesión,
// cargando y error de lectura). Casos límite de cada acción: doble toque, falla
// a mitad, dos acciones seguidas, volver y reentrar, y datos límite (vacío,
// listas largas, textos largos y texto al 200 %).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';

import 'fake_sync_engine.dart';

void main() {
  late SyncRig rig;
  late SyncStatusController controller;

  setUp(() {
    rig = SyncRig();
  });

  tearDown(() {
    controller.dispose();
  });

  Widget app(Widget home, {double textScale = 1}) => MaterialApp(
    theme: GustaguaTheme.light,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: home,
  );

  /// Tamaño de un teléfono.
  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  /// Deja correr lo asíncrono sin esperar a animaciones infinitas.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    double textScale = 1,
    String? Function(SyncGroupKind, List<SyncJob>)? groupTitle,
  }) async {
    phone(tester);
    controller = rig.controller(groupTitle: groupTitle);
    await tester.pumpWidget(
      app(SyncView(controller: controller), textScale: textScale),
    );
    await settle(tester);
  }

  /// Toca [finder] llevándolo a la vista primero (la lista puede ser más alta
  /// que la pantalla).
  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder.first);
    await tester.pump();
    await tester.tap(finder.first);
  }

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );

  bool enabled(WidgetTester tester, Finder f) =>
      tester.widget<ButtonStyleButton>(f.first).onPressed != null;

  group('sin pendientes', () {
    testWidgets('dice que no hay nada pendiente y no muestra acciones', (
      tester,
    ) async {
      await open(tester);

      expect(find.text('Sincronización'), findsOneWidget);
      expect(find.text('Todo enviado'), findsOneWidget);
      expect(find.text('No hay nada pendiente'), findsOneWidget);
      expect(
        find.text('Última sincronización completa: todavía ninguna'),
        findsOneWidget,
      );
      expect(find.text('Por subir: 0 B'), findsOneWidget);
      expect(find.text('Reintentar'), findsNothing);
      expect(find.text('Sincronizar ahora'), findsOneWidget);
    });

    testWidgets('muestra la última sincronización completa', (tester) async {
      rig.publish(SyncProgress(lastFullSyncAt: DateTime(2026, 12, 20, 14, 35)));
      await open(tester);
      expect(
        find.text('Última sincronización completa: 20/12, 14:35'),
        findsOneWidget,
      );
    });
  });

  group('subiendo', () {
    testWidgets('avance por foto y por bytes y MB por subir', (tester) async {
      await rig.enqueueReport('r1', photos: 8);
      await rig.markDone(['r1', 'r1-f1', 'r1-f2']);
      rig.publish(
        const SyncProgress(
          phase: SyncPhase.syncing,
          pendingJobs: 6,
          pendingBytes: 6 * 4 * 1024 * 1024,
          active: ActiveTransfer(
            jobId: 'r1-f3',
            type: JobType.photo,
            group: 'r1',
            sentBytes: 1024 * 1024,
            totalBytes: 4 * 1024 * 1024,
          ),
        ),
      );
      await open(tester);

      // Indicador del encabezado: lo mismo que el del informe §5.10.
      expect(find.text('Enviando 3 de 8 fotos'), findsOneWidget);
      expect(find.text('Por subir: 24,0 MB'), findsOneWidget);
      expect(find.text('Pendiente de enviar'), findsOneWidget);
      expect(find.textContaining('Reporte del'), findsOneWidget);
      expect(find.text('Enviando'), findsOneWidget);
      expect(find.text('2 de 8 fotos enviadas'), findsOneWidget);
      expect(
        find.text('Subiendo foto 3 de 8 · 1,0 MB de 4,0 MB'),
        findsOneWidget,
      );
      expect(find.text('Necesita atención'), findsNothing);
    });

    testWidgets('el avance se actualiza con cada aviso del motor', (
      tester,
    ) async {
      await rig.enqueueReport('r1', photos: 2);
      rig.publish(const SyncProgress(pendingJobs: 3));
      await open(tester);
      expect(find.text('En el teléfono'), findsOneWidget);

      await rig.markDone(['r1']);
      rig.publish(
        const SyncProgress(
          phase: SyncPhase.syncing,
          pendingJobs: 2,
          active: ActiveTransfer(
            jobId: 'r1-f1',
            type: JobType.photo,
            group: 'r1',
          ),
        ),
      );
      await settle(tester);

      expect(find.text('Enviando 1 de 2 fotos'), findsOneWidget);
      expect(find.text('Subiendo foto 1 de 2'), findsOneWidget);
    });

    testWidgets('un reintento automático muestra su motivo y su código', (
      tester,
    ) async {
      await rig.enqueueReport('r1');
      await rig.failOnce('r1', 'tiempo_agotado');
      rig.publish(const SyncProgress(pendingJobs: 1));
      await open(tester);
      expect(
        find.text(
          'El servidor tardó demasiado en responder. Se reintenta solo.',
        ),
        findsOneWidget,
      );
      expect(find.text('Código para soporte: tiempo_agotado'), findsOneWidget);
    });
  });

  group('sin red y sin sesión', () {
    testWidgets('sin red: «Sin conexión: 2 reportes esperan»', (tester) async {
      await rig.enqueueReport('r1');
      await rig.enqueueReport('r2');
      rig.publish(const SyncProgress(phase: SyncPhase.offline, pendingJobs: 2));
      await open(tester);

      expect(find.text('Sin conexión: 2 reportes esperan'), findsOneWidget);
      expect(find.text('En el teléfono'), findsNWidgets(2));
      // Nada se marca como error: no hay botones de atención.
      expect(find.text('Reintentar'), findsNothing);
    });

    testWidgets('sin sesión: pide iniciar sesión, no habla de error', (
      tester,
    ) async {
      await rig.enqueueReport('r1');
      rig.publish(
        const SyncProgress(phase: SyncPhase.needsSession, pendingJobs: 1),
      );
      await open(tester);

      // Una vez en el indicador y otra en el aviso de la pantalla.
      expect(
        find.text('Iniciá sesión para terminar de enviar'),
        findsNWidgets(2),
      );
      expect(find.text('Necesita atención'), findsNothing);
    });
  });

  group('trabajo inválido', () {
    testWidgets('muestra el motivo en lenguaje llano, el código y las acciones', (
      tester,
    ) async {
      await rig.enqueueReport('r1', photos: 3);
      await rig.makeInvalid(
        'r1-f2',
        'archivo_no_encontrado',
        message: 'PathNotFoundException: /var/mobile/x.jpg (errno = 2)',
      );
      rig.publish(const SyncProgress(pendingJobs: 2, invalidJobs: 1));
      await open(tester);

      expect(find.text('Necesita atención'), findsWidgets);
      expect(find.text('Foto 2 de 3'), findsOneWidget);
      expect(
        find.text(
          'El archivo de esta foto ya no está en el teléfono. Sacala de nuevo o descartala.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Código para soporte: archivo_no_encontrado'),
        findsOneWidget,
      );
      expect(find.textContaining('PathNotFoundException'), findsNothing);
      expect(find.textContaining('errno'), findsNothing);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(find.text('Exportar'), findsOneWidget);
      expect(find.text('Descartar'), findsOneWidget);
      expect(find.text('Sacar de nuevo'), findsOneWidget);
    });

    testWidgets('un código que no conocemos no muestra el error crudo', (
      tester,
    ) async {
      await rig.enqueueReport('r1');
      await rig.makeInvalid(
        'r1',
        'PT418',
        message: 'ERROR: duplicate key value violates unique constraint',
      );
      rig.publish(const SyncProgress(invalidJobs: 1));
      await open(tester);

      expect(find.text(kSyncGenericInvalidReason), findsOneWidget);
      expect(find.text('Código para soporte: PT418'), findsOneWidget);
      expect(find.textContaining('duplicate key'), findsNothing);
      // Un reporte no tiene «Sacar de nuevo».
      expect(find.text('Sacar de nuevo'), findsNothing);
    });

    testWidgets('«Reintentar» lo devuelve a pendiente y avisa', (tester) async {
      await rig.enqueueReport('r1', photos: 1);
      await rig.makeInvalid('r1-f1', 'archivo_vacio');
      rig.publish(const SyncProgress(invalidJobs: 1));
      await open(tester);

      await tapVisible(tester, find.text('Reintentar'));
      await settle(tester);

      expect(rig.actions.calls, ['retry:r1-f1']);
      expect((await rig.store.get('r1-f1'))!.state, JobState.pending);
      expect(find.text(kSyncRetryDone), findsOneWidget);
      expect(find.text('Reintentar'), findsNothing);
    });

    testWidgets(
      '«Sacar de nuevo» le pide la foto al motor; si cancela no avisa',
      (tester) async {
        await rig.enqueueReport('r1', photos: 1);
        await rig.makeInvalid('r1-f1', 'archivo_vacio');
        rig.publish(const SyncProgress(invalidJobs: 1));
        await open(tester);

        rig.actions.retakeResult = false;
        await tapVisible(tester, find.text('Sacar de nuevo'));
        await settle(tester);
        expect(rig.actions.calls, ['retake:r1-f1']);
        expect(find.byType(SnackBar), findsNothing);

        rig.actions.retakeResult = true;
        await tapVisible(tester, find.text('Sacar de nuevo'));
        await settle(tester);
        expect(find.text(kSyncRetakeDone), findsOneWidget);
      },
    );
  });

  group('descartar', () {
    Future<void> invalidReport(WidgetTester tester) async {
      await rig.enqueueReport('r1', photos: 2, products: 1);
      await rig.makeInvalid('r1', 'pileta_no_asignada');
      rig.publish(const SyncProgress(pendingJobs: 3, invalidJobs: 1));
      await open(tester);
    }

    testWidgets('pide confirmación y avisa qué otros trabajos se descartan', (
      tester,
    ) async {
      await invalidReport(tester);

      await tapVisible(tester, find.text('Descartar'));
      await settle(tester);

      expect(find.text('¿Descartar?'), findsOneWidget);
      expect(
        find.textContaining('Vas a descartar: Reporte del'),
        findsOneWidget,
      );
      expect(
        find.text(
          'También se descarta lo que depende de eso: 2 fotos y 1 producto.',
        ),
        findsOneWidget,
      );
      expect(find.text(kSyncDiscardIrreversible), findsOneWidget);
      expect(find.text('Exportar antes'), findsOneWidget);
      // Todavía no se descartó nada.
      expect(rig.actions.calls, isEmpty);
      expect(await rig.store.get('r1'), isNotNull);
    });

    testWidgets('«Cancelar» no descarta nada', (tester) async {
      await invalidReport(tester);
      await tapVisible(tester, find.text('Descartar'));
      await settle(tester);

      await tapVisible(tester, find.text('Cancelar'));
      await tester.pumpAndSettle();

      expect(rig.actions.calls, isEmpty);
      expect(await rig.store.list(), hasLength(4));
      expect(find.text('¿Descartar?'), findsNothing);
    });

    testWidgets('«Descartar» borra el trabajo y lo que depende de él', (
      tester,
    ) async {
      await invalidReport(tester);
      await tapVisible(tester, find.text('Descartar'));
      await settle(tester);

      await tapVisible(tester, find.widgetWithText(FilledButton, 'Descartar'));
      await settle(tester);

      expect(rig.actions.calls, ['discard:r1']);
      expect(await rig.store.list(), isEmpty);
      expect(find.textContaining('Se descartó Reporte del'), findsOneWidget);
      expect(find.text('No hay nada pendiente'), findsOneWidget);
    });

    testWidgets('ofrece exportar antes y sigue pudiendo descartar', (
      tester,
    ) async {
      await invalidReport(tester);
      await tapVisible(tester, find.text('Descartar'));
      await settle(tester);

      await tapVisible(tester, find.text('Exportar antes'));
      await settle(tester);

      expect(rig.actions.calls, ['export:r1']);
      expect(
        find.textContaining('Listo: se exportó Reporte del'),
        findsOneWidget,
      );
      expect(find.text('¿Descartar?'), findsOneWidget);
      expect(find.text('Exportar antes'), findsOneWidget);
    });

    testWidgets('si exportar falla, lo dice y el botón vuelve a habilitarse', (
      tester,
    ) async {
      await invalidReport(tester);
      await tapVisible(tester, find.text('Descartar'));
      await settle(tester);

      rig.actions.failNext = const FormatException('zip roto: /data/x');
      await tapVisible(tester, find.text('Exportar antes'));
      await settle(tester);

      expect(find.text(kSyncExportFailed), findsOneWidget);
      expect(find.textContaining('zip roto'), findsNothing);
      expect(enabled(tester, button('Exportar antes')), isTrue);

      await tapVisible(tester, find.text('Exportar antes'));
      await settle(tester);
      expect(rig.actions.calls, ['export:r1', 'export:r1']);
      expect(find.textContaining('Listo: se exportó'), findsOneWidget);
    });

    testWidgets('una foto se descarta con constancia en el reporte', (
      tester,
    ) async {
      await rig.enqueueReport('r1', photos: 2);
      await rig.makeInvalid('r1-f2', 'archivo_no_encontrado');
      rig.publish(const SyncProgress(pendingJobs: 1, invalidJobs: 1));
      await open(tester);

      await tapVisible(tester, find.text('Descartar'));
      await settle(tester);

      expect(find.text(kSyncDiscardPhotoNote), findsOneWidget);
      // Una foto no arrastra a nadie.
      expect(find.textContaining('También se descarta'), findsNothing);

      await tapVisible(tester, find.widgetWithText(FilledButton, 'Descartar'));
      await settle(tester);
      expect(rig.actions.calls, ['discard:r1-f2']);
      expect(await rig.store.get('r1-f2'), isNull);
      expect(await rig.store.get('r1'), isNotNull);
    });

    testWidgets('si descartar falla avisa y deja todo como estaba', (
      tester,
    ) async {
      await invalidReport(tester);
      await tapVisible(tester, find.text('Descartar'));
      await settle(tester);

      rig.actions.failNext = StateError('SyncStoreError(invalidTransition)');
      await tapVisible(tester, find.widgetWithText(FilledButton, 'Descartar'));
      await settle(tester);

      expect(find.text(kSyncDiscardFailed), findsOneWidget);
      expect(find.textContaining('invalidTransition'), findsNothing);
      expect(await rig.store.list(), hasLength(4));
      expect(enabled(tester, button('Descartar')), isTrue);
    });
  });

  group('casos límite de las acciones', () {
    Future<void> twoInvalidPhotos(WidgetTester tester) async {
      await rig.enqueueReport('r1', photos: 2);
      await rig.makeInvalid('r1-f1', 'archivo_vacio');
      await rig.makeInvalid('r1-f2', 'archivo_vacio');
      rig.publish(const SyncProgress(invalidJobs: 2));
      await open(tester);
    }

    testWidgets('doble toque en «Reintentar»: una sola vez', (tester) async {
      await rig.enqueueReport('r1', photos: 1);
      await rig.makeInvalid('r1-f1', 'archivo_vacio');
      rig.publish(const SyncProgress(invalidJobs: 1));
      await open(tester);

      final gate = Completer<void>();
      rig.actions.gate = gate;
      await tapVisible(tester, find.text('Reintentar'));
      await tester.pump();
      await tester.tap(find.text('Reintentar'), warnIfMissed: false);
      await tester.pump();

      expect(rig.actions.calls, ['retry:r1-f1']);
      expect(enabled(tester, button('Reintentar')), isFalse);

      gate.complete();
      await settle(tester);
      expect(rig.actions.calls, ['retry:r1-f1']);
    });

    testWidgets('a nivel del controlador, el segundo pedido igual se ignora', (
      tester,
    ) async {
      await rig.enqueueReport('r1', photos: 1);
      await rig.makeInvalid('r1-f1', 'archivo_vacio');
      await open(tester);

      final gate = Completer<void>();
      rig.actions.gate = gate;
      final first = controller.retry('r1-f1');
      final second = await controller.retry('r1-f1');
      expect(second, SyncActionOutcome.ignored);
      gate.complete();
      expect(await first, SyncActionOutcome.done);
      expect(rig.actions.calls, ['retry:r1-f1']);
    });

    testWidgets(
      'si falla a mitad, avisa sin error crudo y se puede volver a intentar',
      (tester) async {
        await rig.enqueueReport('r1', photos: 1);
        await rig.makeInvalid('r1-f1', 'archivo_vacio');
        rig.publish(const SyncProgress(invalidJobs: 1));
        await open(tester);

        rig.actions.failNext = StateError(
          'Bad state: socket closed (errno 104)',
        );
        await tapVisible(tester, find.text('Reintentar'));
        await settle(tester);

        expect(find.text(kSyncRetryFailed), findsOneWidget);
        expect(find.textContaining('errno'), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(enabled(tester, button('Reintentar')), isTrue);
        expect(enabled(tester, button('Descartar')), isTrue);

        await tapVisible(tester, find.text('Reintentar'));
        await settle(tester);
        expect(rig.actions.calls, ['retry:r1-f1', 'retry:r1-f1']);
        expect((await rig.store.get('r1-f1'))!.state, JobState.pending);
      },
    );

    testWidgets(
      'dos acciones seguidas se hacen en orden y no se pierde ninguna',
      (tester) async {
        await twoInvalidPhotos(tester);

        final gate = Completer<void>();
        rig.actions.gate = gate;
        final first = controller.retry('r1-f1');
        final second = controller.export('r1-f2');
        await tester.pump();

        // La segunda espera a que termine la primera.
        expect(rig.actions.calls, ['retry:r1-f1']);

        gate.complete();
        expect(await first, SyncActionOutcome.done);
        expect(await second, SyncActionOutcome.done);
        expect(rig.actions.calls, ['retry:r1-f1', 'export:r1-f2']);
      },
    );

    testWidgets('si la primera falla, la segunda igual se hace', (
      tester,
    ) async {
      await twoInvalidPhotos(tester);

      final gate = Completer<void>();
      rig.actions.gate = gate;
      rig.actions.failNext = StateError('boom');
      final first = controller.retry('r1-f1');
      final second = controller.retry('r1-f2');
      gate.complete();

      expect(await first, SyncActionOutcome.failed);
      expect(await second, SyncActionOutcome.done);
      expect((await rig.store.get('r1-f2'))!.state, JobState.pending);
      expect((await rig.store.get('r1-f1'))!.state, JobState.invalid);
    });

    testWidgets('«Sincronizar ahora»: se deshabilita mientras corre y vuelve', (
      tester,
    ) async {
      await open(tester);

      final gate = Completer<void>();
      rig.actions.gate = gate;
      await tapVisible(tester, find.text('Sincronizar ahora'));
      await tester.pump();
      expect(find.text('Sincronizando…'), findsOneWidget);
      expect(enabled(tester, button('Sincronizando…')), isFalse);

      gate.complete();
      await settle(tester);
      expect(find.text('Sincronizar ahora'), findsOneWidget);
      expect(rig.actions.calls, ['syncNow']);
      expect(enabled(tester, button('Sincronizar ahora')), isTrue);
    });

    testWidgets('«Sincronizar ahora» que falla avisa y se puede repetir', (
      tester,
    ) async {
      await open(tester);

      rig.actions.failNext = TimeoutException('motor colgado');
      await tapVisible(tester, find.text('Sincronizar ahora'));
      await settle(tester);

      expect(find.text(kSyncNowFailed), findsOneWidget);
      expect(find.textContaining('colgado'), findsNothing);
      expect(enabled(tester, button('Sincronizar ahora')), isTrue);
    });
  });

  group('cargando y error de lectura', () {
    testWidgets('mientras lee la cola dice «Revisando lo pendiente»', (
      tester,
    ) async {
      phone(tester);
      final store = FlakyJobStore(rig.store)..listGate = Completer<void>();
      controller = rig.controller(store: store);
      await tester.pumpWidget(app(SyncView(controller: controller)));
      await tester.pump();

      expect(controller.indicator.kind, SyncIndicatorKind.loading);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      store.listGate!.complete();
      await settle(tester);
      expect(find.text('No hay nada pendiente'), findsOneWidget);
    });

    testWidgets('si no se puede leer, lo dice y «Reintentar» vuelve a leer', (
      tester,
    ) async {
      await rig.enqueueReport('r1');
      phone(tester);
      final store = FlakyJobStore(rig.store)..failList = true;
      controller = rig.controller(store: store);
      await tester.pumpWidget(app(SyncView(controller: controller)));
      await settle(tester);

      expect(find.text(kSyncLoadErrorTitle), findsOneWidget);
      expect(find.text(kSyncLoadErrorBody), findsOneWidget);
      expect(find.textContaining('no se pudo leer'), findsNothing);

      store.failList = false;
      await tapVisible(tester, find.text('Reintentar'));
      await settle(tester);

      expect(find.text(kSyncLoadErrorTitle), findsNothing);
      expect(find.textContaining('Reporte del'), findsOneWidget);
    });

    testWidgets('si no se puede leer y el motor no avisó, no dice «Todo enviado»', (
      tester,
    ) async {
      await rig.enqueueReport('r1', photos: 2);
      phone(tester);
      final store = FlakyJobStore(rig.store)..failList = true;
      controller = rig.controller(store: store);
      await tester.pumpWidget(
        app(Scaffold(body: SyncIndicator(controller: controller))),
      );
      unawaited(controller.start());
      await settle(tester);

      expect(controller.status, SyncLoadStatus.failed);
      expect(controller.indicator.kind, SyncIndicatorKind.unknown);
      expect(find.text('Todo enviado'), findsNothing);
      expect(find.text(kSyncLoadErrorTitle), findsOneWidget);

      // Con un aviso del motor que dice que no hay nada, sí se sabe.
      rig.publish(const SyncProgress());
      await settle(tester);
      expect(find.text('Todo enviado'), findsOneWidget);
    });

    testWidgets('si una lectura posterior falla, sigue mostrando lo último', (
      tester,
    ) async {
      await rig.enqueueReport('r1');
      phone(tester);
      final store = FlakyJobStore(rig.store);
      controller = rig.controller(store: store);
      await tester.pumpWidget(app(SyncView(controller: controller)));
      await settle(tester);
      expect(find.textContaining('Reporte del'), findsOneWidget);

      store.failList = true;
      rig.publish(const SyncProgress(pendingJobs: 1));
      await settle(tester);

      expect(find.text(kSyncStaleBanner), findsOneWidget);
      expect(find.textContaining('Reporte del'), findsOneWidget);
    });
  });

  group('volver atrás y reentrar', () {
    testWidgets(
      'la pantalla nueva muestra lo mismo y la vieja deja de escuchar',
      (tester) async {
        await rig.enqueueReport('r1', photos: 2);
        rig.publish(
          const SyncProgress(phase: SyncPhase.offline, pendingJobs: 3),
        );
        phone(tester);
        controller = rig.controller();
        await tester.pumpWidget(
          app(
            Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => SyncView.open(context, controller),
                  child: const Text('abrir'),
                ),
              ),
            ),
          ),
        );

        await tapVisible(tester, find.text('abrir'));
        await tester.pumpAndSettle();
        expect(find.text('Sin conexión: 1 reporte espera'), findsWidgets);

        // Volver atrás y reentrar con el mismo controlador.
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tapVisible(tester, find.text('abrir'));
        await tester.pumpAndSettle();
        expect(find.text('Sin conexión: 1 reporte espera'), findsWidgets);

        // Y con uno nuevo, como si la app se hubiera vuelto a abrir.
        await tester.pageBack();
        await tester.pumpAndSettle();
        final old = controller;
        controller = rig.controller();
        await tapVisible(tester, find.text('abrir'));
        await tester.pumpAndSettle();
        expect(find.text('Sin conexión: 1 reporte espera'), findsWidgets);
        old.dispose();
      },
    );

    testWidgets('un controlador cerrado ignora los avisos que llegan después', (
      tester,
    ) async {
      await open(tester);
      controller.dispose();
      rig.publish(const SyncProgress(pendingJobs: 4));
      await tester.pump();
      expect(tester.takeException(), isNull);

      // El de abajo (tearDown) lo vuelve a cerrar: tiene que ser inocuo.
      controller = rig.controller();
    });

    testWidgets(
      'una acción que termina con la pantalla cerrada no rompe nada',
      (tester) async {
        await rig.enqueueReport('r1', photos: 1);
        await rig.makeInvalid('r1-f1', 'archivo_vacio');
        rig.publish(const SyncProgress(invalidJobs: 1));
        phone(tester);
        controller = rig.controller();
        await tester.pumpWidget(
          app(
            Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => SyncView.open(context, controller),
                  child: const Text('abrir'),
                ),
              ),
            ),
          ),
        );
        await tapVisible(tester, find.text('abrir'));
        await tester.pumpAndSettle();

        final gate = Completer<void>();
        rig.actions.gate = gate;
        await tapVisible(tester, find.text('Reintentar'));
        await tester.pump();
        await tester.pageBack();
        await tester.pumpAndSettle();

        gate.complete();
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect((await rig.store.get('r1-f1'))!.state, JobState.pending);
      },
    );
  });

  group('datos límite', () {
    testWidgets('una lista larga se arma de a poco y se llega al final', (
      tester,
    ) async {
      for (var i = 0; i < 80; i++) {
        await rig.enqueueReport('r$i', photos: 1);
      }
      rig.publish(const SyncProgress(pendingJobs: 160));
      await open(tester);

      expect(
        find.text('En el teléfono: 80 reportes por enviar'),
        findsOneWidget,
      );
      // No se construyeron las 80 tarjetas.
      expect(
        tester.widgetList(find.textContaining('Reporte del')).length,
        lessThan(20),
      );

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('pending-r79')),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const ValueKey('pending-r79')), findsOneWidget);
    });

    testWidgets('un nombre de pileta larguísimo se ve entero, sin desbordar', (
      tester,
    ) async {
      final long = 'Reporte de la pileta del salón de eventos del hotel ' * 6;
      await rig.enqueueReport('r1', photos: 2);
      await rig.makeInvalid('r1-f1', 'archivo_vacio');
      rig.publish(const SyncProgress(pendingJobs: 1, invalidJobs: 1));
      await open(tester, groupTitle: (kind, jobs) => long.trim());

      expect(tester.takeException(), isNull);
      expect(find.text(long.trim()), findsOneWidget);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'texto al ${(scale * 100).round()} %: sin desbordes en ninguna pantalla',
        (tester) async {
          await rig.enqueueReport('r1', photos: 3, products: 1);
          await rig.makeInvalid('r1-f2', 'archivo_no_encontrado');
          await rig.enqueueReport('r2', photos: 2);
          rig.publish(
            const SyncProgress(
              phase: SyncPhase.syncing,
              pendingJobs: 5,
              invalidJobs: 1,
              pendingBytes: 20 * 1024 * 1024,
              active: ActiveTransfer(
                jobId: 'r2-f1',
                type: JobType.photo,
                group: 'r2',
                sentBytes: 1024,
                totalBytes: 4 * 1024 * 1024,
              ),
            ),
          );
          await open(tester, textScale: scale);
          expect(tester.takeException(), isNull);

          // Recorre toda la lista: ninguna tarjeta desborda.
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -1500),
          );
          await settle(tester);
          expect(tester.takeException(), isNull);

          // Y el diálogo de «Descartar».
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, 1500),
          );
          await settle(tester);
          await tapVisible(tester, find.text('Descartar').first);
          await settle(tester);
          expect(find.text('¿Descartar?'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final entry in {
      'claro': GustaguaTheme.light,
      'oscuro': GustaguaTheme.dark,
    }.entries) {
      testWidgets(
        'accesibilidad (${entry.key}): toques de 48, etiquetas y contraste',
        (tester) async {
          final handle = tester.ensureSemantics();
          await rig.enqueueReport('r1', photos: 2);
          await rig.makeInvalid('r1-f1', 'archivo_vacio');
          await rig.enqueueReport('r2', photos: 2);
          rig.publish(const SyncProgress(pendingJobs: 3, invalidJobs: 1));
          phone(tester);
          controller = rig.controller();
          await tester.pumpWidget(
            MaterialApp(
              theme: entry.value,
              home: SyncView(controller: controller),
            ),
          );
          await settle(tester);

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          handle.dispose();
        },
      );
    }
  });

  group('indicador global', () {
    Future<void> showIndicator(
      WidgetTester tester, {
      VoidCallback? onTap,
      double textScale = 1,
    }) async {
      phone(tester);
      controller = rig.controller();
      unawaited(controller.start());
      await tester.pumpWidget(
        app(
          Scaffold(
            body: SyncIndicator(controller: controller, onTap: onTap),
          ),
          textScale: textScale,
        ),
      );
      await settle(tester);
    }

    testWidgets('«Todo enviado» sin contador', (tester) async {
      await showIndicator(tester);
      expect(find.text('Todo enviado'), findsOneWidget);
      expect(find.byIcon(Icons.cloud_done_outlined), findsOneWidget);
    });

    testWidgets('sigue al motor: sin red, subiendo, necesita atención', (
      tester,
    ) async {
      await rig.enqueueReport('r1', photos: 2);
      await rig.enqueueReport('r2');
      await showIndicator(tester);

      rig.publish(const SyncProgress(phase: SyncPhase.offline, pendingJobs: 3));
      await settle(tester);
      expect(find.text('Sin conexión: 2 reportes esperan'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);

      await rig.markDone(['r1']);
      rig.publish(
        const SyncProgress(
          phase: SyncPhase.syncing,
          pendingJobs: 2,
          active: ActiveTransfer(
            jobId: 'r1-f1',
            type: JobType.photo,
            group: 'r1',
          ),
        ),
      );
      await settle(tester);
      expect(find.text('Enviando 1 de 2 fotos'), findsOneWidget);

      await rig.makeInvalid('r1-f1', 'archivo_vacio');
      rig.publish(const SyncProgress(pendingJobs: 1, invalidJobs: 1));
      await settle(tester);
      expect(find.text('Necesita atención'), findsOneWidget);
    });

    testWidgets('al tocarlo avisa; con texto al 200 % no desborda', (
      tester,
    ) async {
      await rig.enqueueReport('r1');
      await rig.enqueueReport('r2');
      var taps = 0;
      await showIndicator(tester, onTap: () => taps++, textScale: 2);
      rig.publish(const SyncProgress(phase: SyncPhase.offline, pendingJobs: 2));
      await settle(tester);

      await tapVisible(tester, find.byType(SyncIndicatorBar));
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('el lector de pantalla lee el estado y el contador', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await rig.enqueueReport('r1');
      await showIndicator(tester, onTap: () {});
      rig.publish(const SyncProgress(phase: SyncPhase.offline, pendingJobs: 1));
      await settle(tester);

      expect(
        find.bySemanticsLabel('Sin conexión: 1 reporte espera. 1'),
        findsOneWidget,
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      handle.dispose();
    });
  });
}
