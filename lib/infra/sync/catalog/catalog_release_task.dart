// Borra del teléfono lo «dado de baja» que ya nada nombra (mobile#146). Corre
// en cada ciclo del motor, después de subir y de limpiar los borradores.

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

final class CatalogReleaseTask implements SyncCycleTask {
  CatalogReleaseTask({
    required Future<void> Function() release,
    LoggerPort logger = const NullLogger(),
  }) : _release = release,
       _logger = logger;

  final Future<void> Function() _release;
  final LoggerPort _logger;

  @override
  Future<void> run(SyncCycleContext context) async {
    try {
      await _release();
    } on Object catch (error, stackTrace) {
      _logger.error(
        'No se pudo borrar lo dado de baja',
        exception: error,
        stackTrace: stackTrace,
        ctx: {'event': 'catalog_release_failed'},
      );
    }
  }
}
