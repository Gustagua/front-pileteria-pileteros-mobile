// test/presentation/features/sync/sync_qa_test.dart
//
// QA de la pantalla «Sincronización» y del indicador global (issue #72, PR #86).
// Complementa a `sync_view_test.dart`: recorre cada estado en varios tamaños y
// temas (desbordes y guías de accesibilidad), prueba los textos literales de
// §5.10 y la privacidad, y deja anotados con `skip` los hallazgos de QA.
//
// Capturas: si existe la variable de entorno `QA_SHOTS_DIR`, cada estado deja un
// PNG ahí (fuera del repo). Sin la variable no se escribe nada.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';

import 'fake_sync_engine.dart';

void main() {
  final shotsDir = Platform.environment['QA_SHOTS_DIR'];

  late SyncRig rig;
  late SyncStatusController controller;
  Completer<void>? openGate;

  setUpAll(() async {
    if (shotsDir == null) return;
    // Fuentes reales para que las capturas se puedan leer (en test todo sale en
    // bloques «Ahem» si no se cargan).
    final root = Platform.environment['FLUTTER_ROOT'] ?? '/sdks/flutter';
    final fonts = '$root/bin/cache/artifacts/material_fonts';
    Future<ByteData> bytes(String name) async =>
        ByteData.sublistView(await File('$fonts/$name').readAsBytes());
    final roboto = FontLoader('Roboto')
      ..addFont(bytes('Roboto-Regular.ttf'))
      ..addFont(bytes('Roboto-Medium.ttf'))
      ..addFont(bytes('Roboto-Bold.ttf'));
    await roboto.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(bytes('MaterialIcons-Regular.otf'));
    await icons.load();
  });

  setUp(() {
    rig = SyncRig();
  });

  tearDown(() {
    openGate?.complete();
    openGate = null;
    controller.dispose();
  });

  void size(WidgetTester tester, double w, double h) {
    tester.view.physicalSize = Size(w * 3, h * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  final boundaryKey = GlobalKey();

  Widget app(Widget home, {ThemeData? theme, double textScale = 1}) =>
      RepaintBoundary(
        key: boundaryKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme ?? GustaguaTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: home,
        ),
      );

  Future<void> shot(WidgetTester tester, String name) async {
    if (shotsDir == null) return;
    debugDisableShadows = false;
    for (final object in tester.allRenderObjects) {
      object.markNeedsPaint();
    }
    await tester.pump();
    await tester.runAsync(() async {
      final boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$shotsDir/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
    });
    debugDisableShadows = true;
  }

  Future<void> openView(
    WidgetTester tester, {
    JobStore? store,
    ThemeData? theme,
    double textScale = 1,
    double w = 360,
    double h = 800,
    String? Function(SyncGroupKind, List<SyncJob>)? groupTitle,
  }) async {
    size(tester, w, h);
    controller = rig.controller(store: store, groupTitle: groupTitle);
    await tester.pumpWidget(
      app(
        SyncView(controller: controller),
        theme: theme,
        textScale: textScale,
      ),
    );
    await settle(tester);
  }

  Future<void> tapVisible(
    WidgetTester tester,
    Finder finder, {
    bool last = false,
  }) async {
    for (var i = 0; i < 30 && !tester.any(finder); i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
      await tester.pump();
    }
    final target = last ? finder.last : finder.first;
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
  }

  // -------------------------------------------------------------------------
  // Escenarios (los mismos para el recorrido de tamaños y temas)
  // -------------------------------------------------------------------------

  final scenarios =
      <
        String,
        Future<void> Function(WidgetTester, ThemeData, double, double, double)
      >{
        '01-sin-pendientes': (tester, theme, scale, w, h) async {
          await openView(tester, theme: theme, textScale: scale, w: w, h: h);
        },
        '02-cargando': (tester, theme, scale, w, h) async {
          final gate = openGate = Completer<void>();
          final flaky = FlakyJobStore(rig.store)..listGate = gate;
          await openView(
            tester,
            store: flaky,
            theme: theme,
            textScale: scale,
            w: w,
            h: h,
          );
        },
        '03-error-de-lectura': (tester, theme, scale, w, h) async {
          final flaky = FlakyJobStore(rig.store)..failList = true;
          await openView(
            tester,
            store: flaky,
            theme: theme,
            textScale: scale,
            w: w,
            h: h,
          );
        },
        '04-subiendo': (tester, theme, scale, w, h) async {
          await rig.enqueueReport('r1', photos: 8);
          await rig.markDone(['r1', 'r1-f1', 'r1-f2']);
          await rig.enqueueReport(
            'r2',
            photos: 1,
            at: SyncRig.now.add(const Duration(hours: 1)),
          );
          rig.publish(
            const SyncProgress(
              phase: SyncPhase.syncing,
              pendingJobs: 7,
              pendingBytes: 26 * 1024 * 1024,
              active: ActiveTransfer(
                jobId: 'r1-f3',
                type: JobType.photo,
                group: 'r1',
                sentBytes: 1300000,
                totalBytes: 4718592,
              ),
            ),
          );
          await openView(tester, theme: theme, textScale: scale, w: w, h: h);
        },
        '05-invalido-foto': (tester, theme, scale, w, h) async {
          await rig.enqueueReport('r1', photos: 3);
          await rig.makeInvalid(
            'r1-f2',
            'archivo_no_encontrado',
            message: 'PathNotFoundException: /var/mobile/Containers/x.jpg',
          );
          await rig.makeInvalid('r1-f3', 'archivo_vacio');
          rig.publish(const SyncProgress(pendingJobs: 2, invalidJobs: 2));
          await openView(tester, theme: theme, textScale: scale, w: w, h: h);
        },
        '06-invalido-reporte': (tester, theme, scale, w, h) async {
          await rig.enqueueReport('r1', photos: 2, products: 1);
          await rig.makeInvalid('r1', 'pileta_no_asignada');
          await rig.enqueueReport(
            'r2',
            photos: 1,
            at: SyncRig.now.add(const Duration(hours: 1)),
          );
          rig.publish(const SyncProgress(pendingJobs: 5, invalidJobs: 1));
          await openView(tester, theme: theme, textScale: scale, w: w, h: h);
        },
        '07-sin-red': (tester, theme, scale, w, h) async {
          await rig.enqueueReport('r1', photos: 2);
          await rig.enqueueReport(
            'r2',
            at: SyncRig.now.add(const Duration(hours: 1)),
          );
          await rig.failOnce('r1', 'sin_red');
          rig.publish(
            const SyncProgress(
              phase: SyncPhase.offline,
              pendingJobs: 4,
              pendingBytes: 8 * 1024 * 1024,
            ),
          );
          await openView(tester, theme: theme, textScale: scale, w: w, h: h);
        },
        '08-sin-sesion': (tester, theme, scale, w, h) async {
          await rig.enqueueReport('r1', photos: 2);
          rig.publish(
            const SyncProgress(phase: SyncPhase.needsSession, pendingJobs: 3),
          );
          await openView(tester, theme: theme, textScale: scale, w: w, h: h);
        },
        '09-servidor-pide-esperar': (tester, theme, scale, w, h) async {
          await rig.enqueueReport('r1', photos: 2);
          rig.publish(
            const SyncProgress(phase: SyncPhase.waiting, pendingJobs: 3),
          );
          await openView(tester, theme: theme, textScale: scale, w: w, h: h);
        },
        '10-lista-vieja': (tester, theme, scale, w, h) async {
          await rig.enqueueReport('r1', photos: 2);
          rig.publish(
            const SyncProgress(phase: SyncPhase.offline, pendingJobs: 3),
          );
          final flaky = FlakyJobStore(rig.store);
          await openView(
            tester,
            store: flaky,
            theme: theme,
            textScale: scale,
            w: w,
            h: h,
          );
          flaky.failList = true;
          await controller.refresh();
          await settle(tester);
        },
        '11-dialogo-descartar-foto': (tester, theme, scale, w, h) async {
          await rig.enqueueReport('r1', photos: 2);
          await rig.makeInvalid('r1-f1', 'archivo_vacio');
          await rig.makeInvalid('r1-f2', 'archivo_no_encontrado');
          rig.publish(const SyncProgress(pendingJobs: 1, invalidJobs: 2));
          await openView(tester, theme: theme, textScale: scale, w: w, h: h);
          await tapVisible(tester, find.text('Descartar'), last: true);
          await settle(tester);
        },
        '12-dialogo-descartar-reporte': (tester, theme, scale, w, h) async {
          await rig.enqueueReport('r1', photos: 2, products: 1);
          await rig.makeInvalid('r1', 'pileta_no_asignada');
          rig.publish(const SyncProgress(pendingJobs: 3, invalidJobs: 1));
          await openView(tester, theme: theme, textScale: scale, w: w, h: h);
          await tapVisible(tester, find.text('Descartar'));
          await settle(tester);
        },
      };

  // (tamaño, texto, tema) del recorrido
  final configs = <String, (double, double, double, bool)>{
    'tel360': (360, 800, 1, false),
    'tel360-oscuro': (360, 800, 1, true),
    'tel320-x2': (320, 568, 2, false),
    'apaisado': (800, 360, 1, false),
    'tablet': (820, 1180, 1, false),
  };

  group('recorrido de estados × tamaños × temas', () {
    for (final cfg in configs.entries) {
      for (final sc in scenarios.entries) {
        testWidgets('${sc.key} · ${cfg.key}: sin desbordes ni errores', (
          tester,
        ) async {
          final (w, h, scale, dark) = cfg.value;
          await sc.value(
            tester,
            dark ? GustaguaTheme.dark : GustaguaTheme.light,
            scale,
            w,
            h,
          );
          expect(tester.takeException(), isNull);
          await shot(tester, '${sc.key}__${cfg.key}');
        });
      }
    }

    for (final dark in [false, true]) {
      for (final sc in scenarios.entries) {
        // Con hallazgo propio más abajo (contraste de EmptyState y del diálogo).
        if (!dark &&
            (sc.key == '03-error-de-lectura' ||
                sc.key.startsWith('11-') ||
                sc.key.startsWith('12-'))) {
          continue;
        }
        testWidgets(
          '${sc.key} · ${dark ? 'oscuro' : 'claro'}: toque 48, etiquetas y contraste',
          (tester) async {
            final handle = tester.ensureSemantics();
            await sc.value(
              tester,
              dark ? GustaguaTheme.dark : GustaguaTheme.light,
              1,
              360,
              800,
            );
            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
            );
            await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            await expectLater(tester, meetsGuideline(textContrastGuideline));
            handle.dispose();
          },
        );
      }
    }
  });

  // -------------------------------------------------------------------------
  // Criterios de aceptación: textos literales de §5.10
  // -------------------------------------------------------------------------

  group('textos literales de §5.10', () {
    testWidgets('indicador: «Todo enviado» y «Necesita atención»', (
      tester,
    ) async {
      await scenarios['01-sin-pendientes']!(
        tester,
        GustaguaTheme.light,
        1,
        360,
        800,
      );
      expect(find.text('Todo enviado'), findsOneWidget);
      await rig.enqueueReport('r1', photos: 1);
      await rig.makeInvalid('r1-f1', 'archivo_vacio');
      rig.publish(const SyncProgress(pendingJobs: 1, invalidJobs: 1));
      await settle(tester);
      expect(find.text('Necesita atención'), findsWidgets);
    });

    testWidgets(
      'indicador: «Enviando 3 de 8 fotos» (las dos primeras listas)',
      (tester) async {
        await scenarios['04-subiendo']!(
          tester,
          GustaguaTheme.light,
          1,
          360,
          800,
        );
        // r1 tiene 8 fotos, 2 hechas; r2 tiene 1: 9 fotos en total, 2 hechas.
        expect(find.text('Enviando 3 de 9 fotos'), findsWidgets);
      },
    );

    testWidgets('indicador: «Sin conexión: 2 reportes esperan»', (
      tester,
    ) async {
      await scenarios['07-sin-red']!(tester, GustaguaTheme.light, 1, 360, 800);
      expect(find.text('Sin conexión: 2 reportes esperan'), findsWidgets);
    });

    testWidgets(
      'estados por reporte: «En el teléfono», «Enviando», «Enviado, faltan 2 fotos»',
      (tester) async {
        await rig.enqueueReport('r1', photos: 3);
        await rig.markDone(['r1', 'r1-f1']);
        await rig.enqueueReport(
          'r2',
          photos: 1,
          at: SyncRig.now.add(const Duration(hours: 1)),
        );
        await rig.enqueueReport(
          'r3',
          at: SyncRig.now.add(const Duration(hours: 2)),
        );
        rig.publish(
          const SyncProgress(
            phase: SyncPhase.syncing,
            pendingJobs: 5,
            active: ActiveTransfer(
              jobId: 'r2',
              type: JobType.report,
              group: 'r2',
            ),
          ),
        );
        await openView(tester);
        expect(find.text('Enviado, faltan 2 fotos'), findsOneWidget);
        expect(find.text('Enviando'), findsOneWidget);
        expect(find.text('En el teléfono'), findsOneWidget);
      },
    );

    testWidgets(
      'pantalla: MB por subir, última sincronización y «Sincronizar ahora»',
      (tester) async {
        await rig.enqueueReport('r1', photos: 2);
        rig.publish(
          SyncProgress(
            pendingJobs: 3,
            pendingBytes: 1536 * 1024,
            lastFullSyncAt: DateTime(2026, 12, 19, 9, 5),
          ),
        );
        await openView(tester);
        expect(find.text('Por subir: 1,5 MB'), findsOneWidget);
        expect(
          find.text('Última sincronización completa: 19/12, 09:05'),
          findsOneWidget,
        );
        expect(find.text('Sincronizar ahora'), findsOneWidget);
      },
    );
  });

  // -------------------------------------------------------------------------
  // Privacidad: ningún mensaje crudo, ni en pantalla ni en consola
  // -------------------------------------------------------------------------

  group('privacidad', () {
    testWidgets(
      'ni el mensaje crudo ni datos personales aparecen en pantalla ni en consola',
      (tester) async {
        final printed = <String>[];
        final oldPrint = debugPrint;
        debugPrint = (String? m, {int? wrapWidth}) => printed.add(m ?? '');

        const pii =
            'juan.perez@hotel.com 11-5555-1234 /data/user/0/ar.gustagua/files/foto.jpg';
        await rig.enqueueReport('r1', photos: 2);
        await rig.markDone(['r1']);
        await rig.makeInvalid('r1-f1', 'archivo_vacio', message: pii);
        await rig.makeInvalid('r1-f2', 'CODIGO_RARO', message: pii);
        await rig.enqueueReport(
          'r0',
          at: SyncRig.now.add(const Duration(hours: 1)),
        );
        await rig.store.claimReady(
          ownerId: rig.ownerId,
          now: SyncRig.now.add(const Duration(days: 1)),
          limit: 1,
        );
        await rig.store.markPending(
          'r0',
          error: const JobError(code: 'error_inesperado', message: pii),
        );
        rig.publish(const SyncProgress(pendingJobs: 1, invalidJobs: 2));
        await openView(tester);
        rig.actions.failNext = StateError(pii);
        await tapVisible(tester, find.text('Reintentar'));
        await settle(tester);
        debugPrint = oldPrint;

        expect(find.textContaining('juan.perez'), findsNothing);
        expect(find.textContaining('5555'), findsNothing);
        expect(find.textContaining('/data/user'), findsNothing);
        expect(
          printed.where(
            (l) => l.contains('juan.perez') || l.contains('/data/user'),
          ),
          isEmpty,
        );
      },
    );
  });

  // -------------------------------------------------------------------------
  // Hallazgos de QA (documentados con skip: quien los arregla saca la marca)
  // -------------------------------------------------------------------------

  group('hallazgos', () {
    testWidgets(
      'con «Exportar antes» en curso no se puede confirmar ni cancelar el descarte, y después se descarta',
      (tester) async {
        await rig.enqueueReport('r1', photos: 1);
        await rig.makeInvalid('r1', 'pileta_no_asignada');
        rig.publish(const SyncProgress(pendingJobs: 1, invalidJobs: 1));
        await openView(tester);
        await tapVisible(tester, find.text('Descartar'));
        await settle(tester);

        // El piletero toca «Exportar antes» (tarda: arma el archivo y abre
        // «Compartir») y, sin esperar, intenta confirmar «Descartar».
        final gate = openGate = Completer<void>();
        rig.actions.gate = gate;
        await tester.tap(find.text('Exportar antes'));
        await tester.pump();

        final confirm = find.widgetWithText(FilledButton, 'Descartar');
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, 'Cancelar'))
              .onPressed,
          isNull,
        );
        await tester.tap(confirm, warnIfMissed: false);
        await settle(tester);
        expect(find.text('¿Descartar?'), findsOneWidget);
        expect(rig.actions.calls, ['export:r1']);

        gate.complete();
        openGate = null;
        await settle(tester);

        // Terminó la exportación: ya se puede descartar, y se descarta.
        expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
        await tester.tap(confirm);
        await settle(tester);
        expect(rig.actions.calls, ['export:r1', 'discard:r1']);
        expect(await rig.store.get('r1'), isNull);
      },
    );

    testWidgets(
      'al descartar una foto, el diálogo y el aviso final nombran cuál foto (con 2 fotos inválidas se distinguen)',
      (tester) async {
        await rig.enqueueReport('r1', photos: 2);
        await rig.makeInvalid('r1-f1', 'archivo_vacio');
        await rig.makeInvalid('r1-f2', 'archivo_no_encontrado');
        rig.publish(const SyncProgress(pendingJobs: 1, invalidJobs: 2));
        await openView(tester);
        await tapVisible(tester, find.text('Descartar'), last: true);
        await settle(tester);

        expect(find.textContaining('Foto 2 de 2'), findsWidgets);
        await tester.tap(find.widgetWithText(FilledButton, 'Descartar'));
        await settle(tester);
        expect(find.textContaining('Se descartó Foto 2 de 2'), findsOneWidget);
      },
    );

    testWidgets(
      'el diálogo de descarte cumple contraste AA (mínimo 4,5:1) en tema claro',
      (tester) async {
        final handle = tester.ensureSemantics();
        await scenarios['11-dialogo-descartar-foto']!(
          tester,
          GustaguaTheme.light,
          1,
          360,
          800,
        );
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      },
    );

    testWidgets(
      'los estados de error de lectura y vacío cumplen contraste AA (mínimo 4,5:1) en tema claro',
      (tester) async {
        final handle = tester.ensureSemantics();
        await scenarios['03-error-de-lectura']!(
          tester,
          GustaguaTheme.light,
          1,
          360,
          800,
        );
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      },
    );

    testWidgets(
      'si no se pudo leer la cola y el motor no avisó nada, el indicador no dice «Todo enviado»',
      (tester) async {
        final flaky = FlakyJobStore(rig.store)..failList = true;
        await openView(tester, store: flaky);
        expect(find.text(kSyncLoadErrorTitle), findsOneWidget);
        expect(find.text('Todo enviado'), findsNothing);
      },
    );

    testWidgets(
      'QA #72: el aviso «No se pudo actualizar la lista…» (y el de «Iniciá sesión…») no es región viva: el lector de pantalla no lo anuncia',
      (tester) async {
        final handle = tester.ensureSemantics();
        await scenarios['10-lista-vieja']!(
          tester,
          GustaguaTheme.light,
          1,
          360,
          800,
        );
        bool live(String text) {
          var node = tester.getSemantics(find.text(text));
          SemanticsNode? n = node;
          while (n != null) {
            if (n.getSemanticsData().flagsCollection.isLiveRegion) {
              return true;
            }
            n = n.parent;
          }
          return false;
        }

        expect(live(kSyncStaleBanner), isTrue);
        handle.dispose();
      },
      skip: true,
    );
  });
}
