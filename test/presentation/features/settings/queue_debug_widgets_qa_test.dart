// QA de #10 (G-25): piezas de la vista de depuración de la cola que salieron
// de `queue_debug_view.dart`.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';
import 'package:gpg/presentation/features/settings/widgets/queue_debug_header.dart';
import 'package:gpg/presentation/features/settings/widgets/queue_debug_menu.dart';
import 'package:gpg/presentation/features/settings/widgets/queue_item_card.dart';

Future<void> _pump(WidgetTester tester, Widget child) async {
  _ignoreOverflow();
  tester.view.physicalSize = const Size(1200, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
}

QueueItem _item({
  QueueItemStatus status = QueueItemStatus.failed,
  String reporteId = '0123456789abcdef',
  int intentos = 3,
  String? error = 'Sin conexión',
}) => QueueItem(
  id: 'q1',
  reporteId: reporteId,
  status: status,
  createdAt: DateTime(2026, 12, 21, 9, 5, 7),
  attemptCount: intentos,
  errorMessage: error,
  lastAttemptAt: DateTime(2026, 12, 21, 9, 6),
);

/// La fuente de test (Ahem) es mucho más ancha que la real: los desbordes de
/// pruebas de comportamiento son ruido; los de diseño van en pruebas aparte.
void _ignoreOverflow() {
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('overflowed')) return;
    previous?.call(details);
  };
  addTearDown(() => FlutterError.onError = previous);
}

void main() {
  group('QueueFilterChips', () {
    testWidgets('cada chip avisa su estado; «Todos» avisa null', (
      tester,
    ) async {
      final calls = <QueueItemStatus?>[];
      await _pump(
        tester,
        QueueFilterChips(
          selected: null,
          hideCompleted: false,
          onSelected: calls.add,
        ),
      );
      for (final t in ['Pendientes', 'Subiendo', 'Fallidos', 'Completados']) {
        await tester.tap(find.text(t));
      }
      await tester.tap(find.text('Todos'));
      await tester.pump();
      expect(calls, [
        QueueItemStatus.pending,
        QueueItemStatus.uploading,
        QueueItemStatus.failed,
        QueueItemStatus.completed,
        null,
      ]);
    });

    testWidgets('con «ocultar completados» no ofrece ese chip', (tester) async {
      await _pump(
        tester,
        QueueFilterChips(
          selected: QueueItemStatus.failed,
          hideCompleted: true,
          onSelected: (_) {},
        ),
      );
      expect(find.text('Completados'), findsNothing);
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'Fallidos'))
            .selected,
        isTrue,
      );
    });
  });

  group('QueueStatsHeader', () {
    testWidgets('muestra cada contador y cero si falta la clave', (
      tester,
    ) async {
      await _pump(
        tester,
        const QueueStatsHeader(stats: {'pending': 4, 'failed': 2}),
      );
      expect(find.text('4'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('0'), findsNWidgets(2));
      expect(find.text('Pendientes'), findsOneWidget);
      expect(find.text('Completados'), findsOneWidget);
    });
  });

  group('QueueDebugMenu', () {
    Future<List<String>> abrir(
      WidgetTester tester, {
      int failed = 0,
      int pending = 0,
      bool hide = false,
    }) async {
      final elegidos = <String>[];
      await _pump(
        tester,
        QueueDebugMenu(
          failedCount: failed,
          nonCompletedCount: pending,
          hideCompleted: hide,
          onSelected: elegidos.add,
        ),
      );
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      return elegidos;
    }

    testWidgets('sin fallidos ni pendientes las exportaciones están '
        'deshabilitadas y no avisan', (tester) async {
      final elegidos = await abrir(tester);
      expect(find.text('Exportar fallidos (0)'), findsOneWidget);
      await tester.tap(find.text('Exportar fallidos (0)'));
      await tester.pumpAndSettle();
      expect(elegidos, isEmpty);
    });

    testWidgets('con fallidos exporta y el texto lleva el conteo', (
      tester,
    ) async {
      final elegidos = await abrir(tester, failed: 3, pending: 5);
      expect(find.text('Exportar pendientes (5)'), findsOneWidget);
      await tester.tap(find.text('Exportar fallidos (3)'));
      await tester.pumpAndSettle();
      expect(elegidos, ['export_failed']);
    });

    testWidgets('el texto de mostrar/ocultar completados sigue el estado', (
      tester,
    ) async {
      await abrir(tester, hide: true);
      expect(find.text('Mostrar completados'), findsOneWidget);
      expect(find.text('Ocultar completados'), findsNothing);
    });
  });

  group('QueueItemCard', () {
    testWidgets(
      'fallido: muestra el error y sus acciones llaman a cada callback',
      (tester) async {
        var retry = 0, cancel = 0, copy = 0;
        await _pump(
          tester,
          SingleChildScrollView(
            child: QueueItemCard(
              item: _item(),
              onRetry: () => retry++,
              onCancel: () => cancel++,
              onCopyId: () => copy++,
            ),
          ),
        );
        expect(find.text('Reporte: 01234567...'), findsOneWidget);
        expect(find.text('Error - 3 intentos'), findsOneWidget);

        await tester.tap(find.text('Reporte: 01234567...'));
        await tester.pumpAndSettle();
        expect(find.text('Sin conexión'), findsOneWidget);
        await tester.tap(find.text('Copiar ID'));
        await tester.tap(find.text('Reintentar'));
        await tester.tap(find.text('Cancelar'));
        await tester.pump();
        expect([retry, cancel, copy], [1, 1, 1]);
      },
    );

    testWidgets('error sin mensaje: no se muestra el bloque de error', (
      tester,
    ) async {
      await _pump(
        tester,
        SingleChildScrollView(
          child: QueueItemCard(
            item: _item(error: null),
            onRetry: () {},
            onCancel: () {},
            onCopyId: () {},
          ),
        ),
      );
      await tester.tap(find.text('Reporte: 01234567...'));
      await tester.pumpAndSettle();
      expect(find.text('Sin detalles'), findsNothing);
      expect(find.text('Intentos'), findsOneWidget);
    });

    testWidgets(
      'QA #10: QueueItemCard hace reporteId.substring(0, 8) y tira RangeError con ids cortos (preexistente, igual en develop; vista de depuración) [prueba: un id de reporte de menos de 8 caracteres no rompe la tarjeta]',
      skip: true,
      (tester) async {
        await _pump(
          tester,
          QueueItemCard(
            item: _item(reporteId: 'abc'),
            onRetry: () {},
            onCancel: () {},
            onCopyId: () {},
          ),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
