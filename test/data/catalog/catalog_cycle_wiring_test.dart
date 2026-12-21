// Guarda de cableado (SYNC-28): la bajada de catálogos corre en el ciclo del
// motor y el arranque ya no ignora su resultado. El service locator no se
// puede armar en un test, así que se mira el texto fuente (mismo criterio que
// las guardas de los cambios de vía).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el motor nuevo recibe la bajada de catálogos como tarea del ciclo', () {
    final source = File('lib/core/service_locator.dart').readAsStringSync();

    expect(source, contains('cycleTasks: ['));
    expect(source, contains('CatalogDownloadTask('));
  });

  test('el arranque mira el resultado de la bajada y permite reintentar', () {
    final source = File(
      'lib/infra/bootstrap/app_initialization_service.dart',
    ).readAsStringSync();

    expect(source, contains('result.isFailure'));
    expect(source, contains('_allowCatalogSyncRetry()'));
    expect(
      RegExp(
        r'^\s*await sl\.catalogRepository\.syncAll\(\);',
        multiLine: true,
      ).hasMatch(source),
      isFalse,
      reason:
          'syncAll() sin mirar el resultado dejaba «listo» un catálogo '
          'que no bajó (D-25)',
    );
  });

  test('«Forzar resincronización» ya no borra antes de bajar', () {
    final source = File(
      'lib/presentation/features/settings/viewmodels/settings_viewmodel.dart',
    ).readAsStringSync();

    expect(source, isNot(contains('invalidateCatalog')));
    expect(source, contains('_syncEngine.forceResync()'));
  });
}
