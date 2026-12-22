// test/qa/salida_con_borradores_qa_test.dart
//
// QA de mobile#90 (PR #121): salida con borradores (HU-M-08) y ajuste «Subir
// en segundo plano». Lo que no cubren los tests del implementador:
// accesibilidad A/AA con el tema real claro y oscuro (toque, etiqueta,
// contraste, semántica), pantalla chica con texto al 200 %, y que el error de
// la hora de salida se vea.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/infra/sync/foreground/background_upload_preference.dart';
import 'package:gpg/presentation/features/pools/views/check_out_bottom_sheet.dart';
import 'package:gpg/presentation/features/pools/widgets/check_out_steps.dart';
import 'package:gpg/presentation/features/pools/widgets/pool_card.dart';

import 'salida_con_borradores_qa_support.dart';

void main() {
  final states = <String, ReportState>{
    '1': ReportState.completed,
    '2': ReportState.inProgress,
    '3': ReportState.inProgress,
    '4': ReportState.notStarted,
  };

  group('accesibilidad A/AA (toque, etiqueta, contraste)', () {
    for (final theme in qaThemes.entries) {
      testWidgets(
        '${theme.key}: aviso «Salida con pendientes» con borradores',
        (tester) async {
          final handle = tester.ensureSemantics();
          final rig = SheetRig();
          addTearDown(rig.dispose);
          await rig.open(tester, theme: theme.value);
          expect(await failedGuidelines(tester), isEmpty);
          handle.dispose();
        },
      );

      testWidgets(
        '${theme.key}: aviso «Salida con pendientes» sin borradores',
        (tester) async {
          final handle = tester.ensureSemantics();
          final rig = SheetRig();
          addTearDown(rig.dispose);
          await rig.open(tester, theme: theme.value, drafts: 0);
          expect(
            await failedGuidelines(tester, contrast: theme.key == 'oscuro'),
            isEmpty,
          );
          handle.dispose();
        },
      );

      testWidgets('${theme.key}: aviso de confirmación de borrado', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final rig = SheetRig();
        addTearDown(rig.dispose);
        await rig.open(tester, theme: theme.value);
        await qaTapText(tester, kCheckOutDeleteDrafts);
        expect(find.text(kCheckOutDeleteTitle), findsOneWidget);
        expect(
          await failedGuidelines(tester, contrast: theme.key == 'oscuro'),
          isEmpty,
        );
        handle.dispose();
      });

      testWidgets('${theme.key}: formulario de salida', (tester) async {
        final handle = tester.ensureSemantics();
        final rig = SheetRig();
        addTearDown(rig.dispose);
        await rig.open(tester, theme: theme.value, drafts: 0, pending: 0);
        expect(find.text('Confirmar Salida'), findsOneWidget);
        expect(
          await failedGuidelines(tester, contrast: theme.key == 'oscuro'),
          isEmpty,
        );
        handle.dispose();
      });

      testWidgets('${theme.key}: lista de piscinas con las marcadas y el aviso '
          '(toque; etiqueta y contraste de lo preexistente van aparte)', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final rig = PoolsRig(states: states);
        addTearDown(rig.dispose);
        await rig.open(tester, theme: theme.value);
        await qaTapText(tester, 'Registrar Salida');
        await qaTapText(tester, kCheckOutKeepWorking);
        expect(find.text(kPoolCardUnfinishedLabel), findsNWidgets(2));
        // La etiqueta del botón de ajustes y el contraste del botón «Registrar
        // Salida» en oscuro fallan desde antes del PR: tests más abajo.
        expect(
          await failedGuidelines(
            tester,
            label: false,
            contrast: theme.key == 'claro',
          ),
          isEmpty,
        );
        handle.dispose();
      });

      testWidgets('${theme.key}: ajuste «Subir en segundo plano» (encendido)', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await openTile(tester, theme: theme.value, preference: QaPreference());
        expect(await failedGuidelines(tester), isEmpty);
        handle.dispose();
      });

      testWidgets(
        '${theme.key}: ajuste «Subir en segundo plano» apagado por la app',
        (tester) async {
          final handle = tester.ensureSemantics();
          final fallbacks = await openTile(
            tester,
            theme: theme.value,
            preference: QaPreference(),
          );
          fallbacks.add(BackgroundUploadFailure.cutOff);
          await tester.pump();
          await tester.pump();
          expect(await failedGuidelines(tester), isEmpty);
          handle.dispose();
        },
      );

      testWidgets('${theme.key}: aviso «Dejamos de subir en segundo plano»', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await openNotice(
          tester,
          theme: theme.value,
          reason: BackgroundUploadFailure.startRefused,
        );
        expect(await failedGuidelines(tester), isEmpty);
        handle.dispose();
      });
    }
  });

  group('semántica para lectores de pantalla', () {
    testWidgets(
      'el interruptor se anuncia con su nombre, su estado y lo que hace',
      (tester) async {
        final handle = tester.ensureSemantics();
        await openTile(
          tester,
          theme: qaThemes['claro']!,
          preference: QaPreference(),
        );
        final node = tester
            .getSemantics(find.byType(SwitchListTile))
            .getSemanticsData();
        expect(node.label, contains('Subir en segundo plano'));
        expect(node.label, contains('siguen subiendo'));
        // Un interruptor: se anuncia como activado o desactivado.
        expect(
          node.flagsCollection.hasToggledState,
          isTrue,
          reason: 'el lector tiene que decir si está activado',
        );
        expect(node.flagsCollection.isToggled, isTrue);
        handle.dispose();
      },
    );

    testWidgets(
      '«Falta terminar este reporte» llega al lector junto a la piscina',
      (tester) async {
        final handle = tester.ensureSemantics();
        final rig = PoolsRig(states: states);
        addTearDown(rig.dispose);
        await rig.open(tester, theme: qaThemes['claro']!);
        await qaTapText(tester, 'Registrar Salida');
        await qaTapText(tester, kCheckOutKeepWorking);
        final label = tester
            .getSemantics(find.text(kPoolCardUnfinishedLabel).first)
            .label;
        expect(label, contains('Pileta 2'));
        expect(label, contains(kPoolCardUnfinishedLabel));
        handle.dispose();
      },
    );
  });

  group('pantalla chica (320 x 568) con texto al 200 %', () {
    for (final theme in qaThemes.entries) {
      for (final scenario in <String, Future<void> Function(WidgetTester)>{
        'aviso con borradores': (t) async {
          final rig = SheetRig();
          addTearDown(rig.dispose);
          await rig.open(
            t,
            theme: theme.value,
            size: const Size(320, 568),
            textScale: 2,
          );
        },
        'confirmación de borrado': (t) async {
          final rig = SheetRig();
          addTearDown(rig.dispose);
          await rig.open(
            t,
            theme: theme.value,
            size: const Size(320, 568),
            textScale: 2,
          );
          await qaTapText(t, kCheckOutDeleteDrafts);
        },
        'formulario': (t) async {
          final rig = SheetRig();
          addTearDown(rig.dispose);
          await rig.open(
            t,
            theme: theme.value,
            size: const Size(320, 568),
            textScale: 2,
            drafts: 0,
            pending: 0,
          );
        },
        'ajuste apagado por la app': (t) async {
          final f = await openTile(
            t,
            theme: theme.value,
            preference: QaPreference(),
            size: const Size(320, 568),
            textScale: 2,
          );
          f.add(BackgroundUploadFailure.startRefused);
          await t.pump();
          await t.pump();
        },
        'aviso de apagado': (t) async {
          await openNotice(
            t,
            theme: theme.value,
            reason: BackgroundUploadFailure.cutOff,
            size: const Size(320, 568),
            textScale: 2,
          );
        },
      }.entries) {
        testWidgets('${theme.key}: ${scenario.key}', (tester) async {
          await scenario.value(tester);
          expect(
            tester.takeException(),
            isNull,
            reason: 'nada desborda ni se corta',
          );
        });
      }
    }
  });

  group('hallazgos de QA #90', () {
    testWidgets(
      'QA #90: tema claro, «Sí, registrar salida» es blanco sobre ámbar (1,63:1) y «Volver a las piscinas» 4,11:1 (preexistentes)',
      (tester) async {
        final handle = tester.ensureSemantics();
        final rig = SheetRig();
        addTearDown(rig.dispose);
        await rig.open(tester, theme: qaThemes['claro']!, drafts: 0);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      },
    );

    testWidgets(
      'QA #90: tema claro, «No, volver» (nuevo) se lee a 4,11:1 (celeste oscuro sobre el fondo del aviso), debajo de 4,5:1',
      (tester) async {
        final handle = tester.ensureSemantics();
        final rig = SheetRig();
        addTearDown(rig.dispose);
        await rig.open(tester, theme: qaThemes['claro']!);
        await qaTapText(tester, kCheckOutDeleteDrafts);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      },
    );

    testWidgets(
      'QA #90: tema claro, «Cancelar» 4,11:1 y «Tiempo en el hotel» 2,27:1 (preexistentes)',
      (tester) async {
        final handle = tester.ensureSemantics();
        final rig = SheetRig();
        addTearDown(rig.dispose);
        await rig.open(
          tester,
          theme: qaThemes['claro']!,
          drafts: 0,
          pending: 0,
        );
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      },
    );

    testWidgets(
      'QA #90: el botón de ajustes de la lista de piscinas no tiene etiqueta (tooltip) para el lector de pantalla (preexistente)',
      (tester) async {
        final handle = tester.ensureSemantics();
        final rig = PoolsRig(states: states);
        addTearDown(rig.dispose);
        await rig.open(tester, theme: qaThemes['claro']!);
        final node = tester.getSemantics(find.byIcon(Icons.settings));
        expect(
          node.label.isNotEmpty || node.tooltip.isNotEmpty,
          isTrue,
          reason: 'el botón de la esquina no dice qué es',
        );
        handle.dispose();
      },
    );

    testWidgets(
      'QA #90: en tema oscuro «Registrar Salida» es texto celeste claro sobre celeste (2,1:1) (preexistente)',
      (tester) async {
        final rig = PoolsRig(states: states);
        addTearDown(rig.dispose);
        await rig.open(tester, theme: qaThemes['oscuro']!);
        final fab = tester.widget<FloatingActionButton>(
          find.byType(FloatingActionButton),
        );
        final textColor =
            DefaultTextStyle.of(
              tester.element(find.text('Registrar Salida')),
            ).style.color ??
            Colors.white;
        final bg = fab.backgroundColor!;
        final l1 = textColor.computeLuminance();
        final l2 = bg.computeLuminance();
        final ratio =
            (l1 > l2 ? l1 + 0.05 : l2 + 0.05) /
            (l1 > l2 ? l2 + 0.05 : l1 + 0.05);
        expect(ratio, greaterThanOrEqualTo(4.5));
      },
    );

    testWidgets(
      'QA #90: el error de hora inválida sale como SnackBar detrás del aviso de salida y no se ve (preexistente)',
      (tester) async {
        // Entrada dentro de media hora: la hora actual queda «anterior a la
        // entrada». El mensaje sale como SnackBar de la pantalla de atrás.
        final rig = SheetRig(entradaHace: const Duration(minutes: -30));
        addTearDown(rig.dispose);
        await rig.open(
          tester,
          theme: qaThemes['claro']!,
          drafts: 0,
          pending: 0,
        );
        await qaTapText(tester, 'Confirmar Salida');

        expect(
          rig.repository.exits,
          0,
          reason: 'no registra con hora inválida',
        );
        final error = find.textContaining('no puede ser anterior a la entrada');
        expect(error, findsOneWidget);
        expect(
          error.hitTestable(),
          findsOneWidget,
          reason:
              'el aviso de salida lo tapa: el piletero toca «Confirmar '
              'Salida» y no ve por qué no pasa nada',
        );
      },
    );

    testWidgets(
      'QA #90: el aviso de salida se puede cerrar mientras registra: la salida queda registrada pero la lista lo toma como cancelado',
      (tester) async {
        final rig = SheetRig();
        addTearDown(rig.dispose);
        final gate = Completer<void>();
        rig.repository.gate = gate;
        await rig.open(
          tester,
          theme: qaThemes['claro']!,
          drafts: 0,
          pending: 0,
        );
        await tester.tap(find.text('Confirmar Salida'));
        await tester.pump();
        expect(rig.repository.exits, 1);
        // Sigue «Registrando…»: el piletero toca afuera y el aviso se cierra.
        await tester.tapAt(const Offset(180, 40));
        // El aviso sigue con su indicador girando: no hay nada que «asentar».
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('Registrando...'), findsOneWidget);
        gate.complete();
        await tester.pumpAndSettle();
        expect(
          rig.result,
          isNot(CheckOutResult.cancelled),
          reason:
              'la salida quedó registrada pero la lista se entera de que '
              'fue «cancelada»: no vuelve al inicio ni avisa',
        );
      },
    );

    testWidgets(
      'QA #90 (menor): tras «Seguir con los reportes» la lista no se desplaza a la primera piscina marcada',
      (tester) async {
        final longStates = {
          for (var i = 1; i <= 12; i++)
            '$i': i >= 10 ? ReportState.inProgress : ReportState.notStarted,
        };
        final rig = PoolsRig(states: longStates);
        addTearDown(rig.dispose);
        await rig.open(
          tester,
          theme: qaThemes['claro']!,
          size: const Size(360, 640),
        );
        await qaTapText(tester, 'Registrar Salida');
        await qaTapText(tester, kCheckOutKeepWorking);
        expect(find.textContaining('Te faltan terminar 3 reportes'), findsOne);
        expect(
          find.text(kPoolCardUnfinishedLabel).hitTestable(),
          findsWidgets,
          reason:
              'el piletero ve el aviso de arriba pero ninguna piscina '
              'marcada: tiene que recorrer la lista para encontrarlas',
        );
      },
      skip: true,
    );
  });
}
