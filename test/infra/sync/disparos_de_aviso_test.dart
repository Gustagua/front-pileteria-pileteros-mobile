// El aviso de «se encoló algo» no es «Sincronizar ahora» (ADR-005, punto 2;
// mobile#94): registrar la entrada o la salida de una visita pide un ciclo que
// respeta la espera de lo que falló hace poco. Los botones del piletero
// («Sincronizar ahora», Ajustes, «Reintentar») siguen siendo manuales.
//
// El cableado del ServiceLocator no se arma en tests: se guarda leyendo el
// código fuente. El puente (`SyncRequester`) se prueba en su propio test.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _source(String path) => File(path).readAsStringSync();

void main() {
  final visita = _source(
    'lib/presentation/features/pools/viewmodels/visita_viewmodel.dart',
  );
  final locator = _source('lib/core/service_locator.dart');
  final service = _source('lib/infra/sync/sync_requester.dart');

  test('entrada y salida de una visita avisan que se encoló algo', () {
    expect('notifyJobEnqueued()'.allMatches(visita).length, 2);
    expect(visita, isNot(contains('scheduleImmediateSync')));
  });

  test('el aviso pide un disparo «se encoló algo» al motor', () {
    final start = locator.indexOf('requestEnqueuedSync:');
    expect(start, isNonNegative);
    final block = locator.substring(start, start + 500);
    expect(block, contains('trigger(SyncTriggerReason.jobEnqueued)'));
    expect(block, isNot(contains('syncNow')));
  });

  test('el pedido del piletero sigue siendo el ciclo manual', () {
    final start = locator.indexOf('requestSync: () async');
    expect(start, isNonNegative);
    final block = locator.substring(start, locator.indexOf('requestEnqueuedSync:'));
    expect(block, contains('engine.syncNow()'));
    expect(service, contains('scheduleImmediateSync() => _ask(_requestSync)'));
    expect(service, contains('notifyJobEnqueued() => _ask(_requestEnqueuedSync)'));
  });
}
