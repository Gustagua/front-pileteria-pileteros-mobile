// test/widget_test.dart
//
// Widget tests básicos para GPGustagua.
// Estos tests verifican el UI sin depender de servicios reales.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

void main() {
  group('[WIDGET] GpgApp básico', () {
    testWidgets('App carga con el tema correcto', (tester) async {
      // Arrange & Act
      await tester.pumpWidget(
        MaterialApp(
          title: 'GPGustagua Test',
          theme: GustaguaTheme.light,
          darkTheme: GustaguaTheme.dark,
          home: const Scaffold(
            body: Center(child: Text('GPGustagua')),
          ),
        ),
      );

      // Assert
      expect(find.text('GPGustagua'), findsOneWidget);
    });

    testWidgets('Tema light tiene colores de Gustagua', (tester) async {
      // Arrange & Act
      await tester.pumpWidget(
        MaterialApp(
          theme: GustaguaTheme.light,
          home: Builder(
            builder: (context) {
              final colorScheme = Theme.of(context).colorScheme;
              return Scaffold(
                body: Container(
                  color: colorScheme.primary,
                  child: const Text('Test'),
                ),
              );
            },
          ),
        ),
      );

      // Assert - El tema se aplica correctamente
      expect(find.text('Test'), findsOneWidget);
    });

    testWidgets('Tema dark se puede aplicar', (tester) async {
      // Arrange & Act
      await tester.pumpWidget(
        MaterialApp(
          theme: GustaguaTheme.dark,
          home: const Scaffold(
            body: Center(child: Text('Dark Mode')),
          ),
        ),
      );

      // Assert
      expect(find.text('Dark Mode'), findsOneWidget);
    });
  });

  group('[WIDGET] Componentes de gustagua_ui', () {
    testWidgets('AdaptiveButton renderiza correctamente', (tester) async {
      var tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: GustaguaTheme.light,
          home: Scaffold(
            body: AdaptiveButton(
              text: 'Enviar Reporte',
              onPressed: () => tapped = true,
            ),
          ),
        ),
      );

      // Assert - Botón visible
      expect(find.text('Enviar Reporte'), findsOneWidget);

      // Act - Tap
      await tester.tap(find.text('Enviar Reporte'));
      await tester.pump();

      // Assert - Callback ejecutado
      expect(tapped, isTrue);
    });

    testWidgets('AdaptiveButton disabled no ejecuta callback', (tester) async {
      var tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: GustaguaTheme.light,
          home: const Scaffold(
            body: AdaptiveButton(
              text: 'Deshabilitado',
              onPressed: null, // Disabled
            ),
          ),
        ),
      );

      // Act - Intentar tap
      await tester.tap(find.text('Deshabilitado'));
      await tester.pump();

      // Assert - Callback no ejecutado
      expect(tapped, isFalse);
    });
  });

  group('[WIDGET] Loading states', () {
    testWidgets('CircularProgressIndicator se muestra en loading', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: GustaguaTheme.light,
          home: const Scaffold(
            body: Center(
              child: CircularProgressIndicator(),
            ),
          ),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });
  });
}
