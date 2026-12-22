// lib/data/services/report_submission.dart
//
// Paso de borrador a cola (D-12). Vive aparte del repositorio para poder
// probarse sin arrastrar el ServiceLocator.

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;

import '../../domain/core/missing_photos_failure.dart';
import '../../domain/core/result.dart';
import '../../domain/repositories/queue_repository.dart';
import '../../infra/storage/adapters/report_draft_model.dart';
import '../datasources/report_datasource.dart';

/// Mensaje que ve el usuario cuando no se pudo encolar el reporte.
const String kEnqueueFailedMessage =
    'No se pudo preparar el envío del reporte. Tu borrador sigue guardado: '
    'intentá enviarlo de nuevo.';

/// Encola el reporte [id] y recién después marca su borrador como `complete`.
///
/// Si encolar falla (o lanza), el borrador queda como estaba y se devuelve un
/// fallo para que el formulario lo informe. Si la app muere entre los dos
/// pasos, el reporte ya está en la cola y reintentar es idempotente (`enqueue`
/// devuelve el ítem existente).
Future<Result<void, Failure>> enqueueThenMarkComplete({
  required QueueRepository queueRepository,
  required ReportLocalDataSource localDataSource,
  required String id,
  Set<String> withoutPhotos = const {},
  LoggerPort logger = const NullLogger(),
}) async {
  try {
    final enqueueResult = withoutPhotos.isEmpty
        ? await queueRepository.enqueue(id)
        : await queueRepository.enqueue(id, withoutPhotos: withoutPhotos);
    // Fotos sin archivo: no es una falla del envío, es una pregunta al piletero.
    if (enqueueResult.isFailure && enqueueResult.error is MissingPhotosFailure) {
      return Result.failure(enqueueResult.error);
    }
    if (enqueueResult.isFailure) {
      logger.error(
        'Error enqueuing report on submit',
        ctx: {'id': id, 'error': enqueueResult.error.message},
      );
      return const Result.failure(
        UnexpectedFailure(message: kEnqueueFailedMessage),
      );
    }
  } catch (e) {
    logger.error(
      'Error enqueuing report on submit',
      ctx: {'id': id, 'error': e.toString()},
    );
    return const Result.failure(
      UnexpectedFailure(message: kEnqueueFailedMessage),
    );
  }

  // IMPORTANTE: Solo actualizar el STATUS del draft, no recrearlo
  // saveReporte() crea un draft nuevo que pierde mediciones, tareas, etc.
  // Usamos updateDraftStatus() para preservar todos los datos
  await localDataSource.updateDraftStatus(id, DraftStatus.complete);
  return const Result.success(null);
}
