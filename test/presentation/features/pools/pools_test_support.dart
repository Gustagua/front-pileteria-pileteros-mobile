// Apoyo de los tests de la salida del hotel (mobile#90): un `VisitaViewModel`
// con visita activa y un repositorio de visitas que se puede frenar o hacer
// fallar, para ver los casos límite del botón «Confirmar Salida».

import 'dart:async';

import 'package:gpg/infra/cache/visita_state_cache.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/sync/sync_requester.dart';
import 'package:gpg/domain/repositories/visita_repository.dart';
import 'package:gpg/presentation/features/pools/viewmodels/visita_viewmodel.dart';
import 'package:gustagua_core/gustagua_core.dart'
    hide ConsoleLogger, LoggerPort, NullLogger;
import 'package:mocktail/mocktail.dart';

class MockVisitaStateCache extends Mock implements VisitaStateCache {}

/// Repositorio de visitas: cuenta las salidas y deja frenar o hacer fallar la
/// próxima.
class FakeVisitaRepository implements VisitaRepository {
  int exits = 0;

  /// Si no es `null`, la próxima salida espera a que se complete.
  Completer<void>? gate;

  /// Si no es `null`, la próxima salida falla con este error.
  Object? failNext;

  @override
  Future<Ingreso> registrarSalida({
    required String visitaId,
    required String pileteroId,
    required DateTime timestamp,
    double? latitud,
    double? longitud,
  }) async {
    exits++;
    final held = gate;
    if (held != null) {
      gate = null;
      await held.future;
    }
    final error = failNext;
    if (error != null) {
      failNext = null;
      throw error;
    }
    return Ingreso(
      id: 'salida-$visitaId',
      visitaId: visitaId,
      pileteroId: pileteroId,
      cuentaId: 'c1',
      tipo: IngresoTipo.salida,
      timestamp: timestamp,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Un `VisitaViewModel` con la visita de `c1` abierta desde hace una hora.
VisitaViewModel activeVisitaViewModel(FakeVisitaRepository repository) {
  final cache = MockVisitaStateCache();
  final visita = VisitaActiva(
    visitaId: 'v1',
    cuentaId: 'c1',
    cuentaNombre: 'Hotel Sol',
    pileteroId: 'p1',
    entradaTimestamp: DateTime.now().subtract(const Duration(hours: 1)),
  );
  when(() => cache.hasVisitaActiva).thenReturn(true);
  when(() => cache.visitaActiva).thenReturn(visita);
  when(() => cache.cuentaActivaId).thenReturn('c1');
  when(() => cache.cuentaActivaNombre).thenReturn('Hotel Sol');
  when(() => cache.visitaActivaId).thenReturn('v1');
  return VisitaViewModel(
    visitaRepository: repository,
    visitaStateCache: cache,
    syncRequester: SyncRequester(logger: const NullLogger()),
    logger: const NullLogger(),
    getPileteroId: () => 'p1',
    cuentaId: 'c1',
    cuentaNombre: 'Hotel Sol',
  );
}
