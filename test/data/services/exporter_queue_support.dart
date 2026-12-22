// test/data/services/exporter_queue_support.dart
//
// Apoyo de los tests del exportador de reportes fallidos: un repositorio de la
// cola en memoria (el de la app lee el almacén del motor, que no hace falta
// para probar el ZIP) y un armador de ítems de dominio.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';

/// La cola, en memoria, con el mismo contrato de lectura que usa el exportador.
class InMemoryQueueRepository extends Fake implements QueueRepository {
  final List<QueueItem> items = [];

  /// Si no es null, toda lectura falla con este mensaje.
  String? failWith;

  @override
  Future<Result<List<QueueItem>, Failure>> getQueueItems() async {
    if (failWith != null) {
      return Result.failure(CacheFailure(message: failWith!));
    }
    return Result.success(List.of(items));
  }

  @override
  Future<Result<QueueItem?, Failure>> getQueueItemByReporte(
    String reporteId,
  ) async {
    if (failWith != null) {
      return Result.failure(CacheFailure(message: failWith!));
    }
    for (final item in items) {
      if (item.reporteId == reporteId) return Result.success(item);
    }
    return const Result.success(null);
  }
}

/// Un reporte de la cola, con el payload que armaría el encolado.
QueueItem queueItemOf(
  String reporteId, {
  QueueItemStatus status = QueueItemStatus.pending,
  List<String> fotos = const [],
  String? lastError,
  int attemptCount = 0,
  String? payloadOverride,
  String? observacion,
}) {
  final payload =
      payloadOverride ??
      ReportUploadPayload(
        localId: reporteId,
        piscinaId: 'p1',
        cuentaId: 'c1',
        fechaVisita: DateTime(2026, 12, 18),
        mediciones: const [],
        tareas: const [],
        productos: const [],
        fotosPaths: fotos,
        observacionGeneral: observacion,
      ).serialize();
  return QueueItem(
    id: 'q_$reporteId',
    reporteId: reporteId,
    payload: payload,
    status: status,
    createdAt: DateTime(2026, 12, 18),
    attemptCount: attemptCount,
    errorMessage: lastError,
  );
}
