// lib/infra/sync/jobs/product_job_enqueuer.dart
//
// Cambio de vía de los productos agregados (SYNC-25, mobile#33): un producto
// que el piletero agrega a un reporte ya enviado se encola en el motor nuevo,
// no en la cola vieja (`add_product_queue_box`), que deja de escribirse.
//
// Decisión de Cristian (18/12/2026, «Usuarios hoy»): no hay nadie usando la
// app, así que no se migran los ítems de la cola vieja. Lo que haya quedado en
// `add_product_queue_box` no se envía ni se toca (lo retira #44).

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

import '../../../domain/core/result.dart';
import '../../../domain/repositories/report_repository.dart';

/// Aviso cuando el almacén del motor no arrancó. Dice qué pasó y qué hacer; el
/// producto no se guardó, así que no se muestra como «agregado».
const String productNotSavedMessage =
    'No pudimos guardar el producto en este momento. '
    'Cerrá y volvé a abrir la app, y probá de nuevo.';

/// Encola en el motor nuevo un producto agregado a un reporte.
///
/// Cada llamada es un trabajo nuevo con su propio id (UUID v7), que es la
/// clave de idempotencia que viaja al servidor como `p_client_local_id`: si el
/// envío se repite, el servidor responde «ya estaba» y no suma dos veces. El
/// reporte ya existe en el servidor (el producto solo se puede agregar a un
/// reporte enviado), así que el payload lleva su `p_reporte_id`.
final class ProductJobEnqueuer {
  ProductJobEnqueuer({
    required JobStore? Function() jobStore,
    String Function()? newJobId,
    DateTime Function()? now,
    LoggerPort logger = const NullLogger(),
  }) : _jobStore = jobStore,
       _newJobId = newJobId ?? UuidV7().next,
       _now = now ?? DateTime.now,
       _logger = logger;

  /// Se lee en cada llamada: el motor puede no haber arrancado todavía.
  final JobStore? Function() _jobStore;
  final String Function() _newJobId;
  final DateTime Function() _now;
  final LoggerPort _logger;

  /// Guarda el producto en el almacén del motor, a nombre de [ownerId]. El
  /// motor se despierta solo (el almacén que se pasa avisa al encolar).
  ///
  /// Nunca lanza. Si no se pudo guardar, devuelve la falla y no queda nada a
  /// medias: el aviso al piletero sale del resultado.
  Future<Result<void, Failure>> enqueue(
    AddProductData data, {
    required String ownerId,
  }) async {
    final store = _jobStore();
    if (store == null) {
      _logger.error(
        'Producto no encolado: el almacén del motor no arrancó',
        ctx: {'event': 'product_enqueue_no_store', 'reporteId': data.reporteId},
      );
      return const Result.failure(
        UnexpectedFailure(message: productNotSavedMessage),
      );
    }

    final now = _now();
    final id = _newJobId();
    try {
      await store.enqueue(
        NewJob(
          id: id,
          type: JobType.product,
          ownerId: ownerId,
          createdAt: now,
          payload: {
            'p_reporte_id': data.reporteId,
            'p_item_id': data.itemId,
            'p_cantidad_usada': data.cantidadUsada,
            'p_nombre_snapshot': data.nombreSnapshot,
            'p_marca_snapshot': data.marcaSnapshot,
            // `timestamptz` en el servidor: con zona, para no correr la hora.
            'p_added_at': now.toUtc().toIso8601String(),
          },
        ),
      );
    } on Object catch (error, stackTrace) {
      _logger.error(
        'Producto no encolado: falló el almacén del motor',
        exception: error,
        stackTrace: stackTrace,
        ctx: {'event': 'product_enqueue_failed', 'reporteId': data.reporteId},
      );
      return const Result.failure(
        UnexpectedFailure(message: productNotSavedMessage),
      );
    }

    _logger.info(
      'Producto encolado para agregar a reporte',
      ctx: {
        'event': 'product_enqueued',
        'jobId': id,
        'reporteId': data.reporteId,
        'itemId': data.itemId,
      },
    );
    return const Result.success(null);
  }
}
