import 'package:gustagua_core/gustagua_core.dart';

import '../../../domain/core/result.dart';
import '../../../domain/repositories/report_repository.dart';

/// Use case para crear un nuevo reporte.
class CreateReportUseCase {
  CreateReportUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Crea un nuevo reporte borrador.
  Future<Result<Reporte, Failure>> call(ReporteCreate data) {
    if (data.piscinaId.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'ID de piscina requerido'),
        ),
      );
    }
    return _reportRepository.createReporte(data);
  }
}

/// Use case para actualizar un reporte.
class UpdateReportUseCase {
  UpdateReportUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Actualiza un reporte borrador existente.
  Future<Result<Reporte, Failure>> call(ReporteUpdate data) {
    if (data.id.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'ID de reporte requerido'),
        ),
      );
    }
    return _reportRepository.updateReporte(data);
  }
}

/// Use case para obtener reportes del piletero.
class GetReportsUseCase {
  GetReportsUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Obtiene reportes con filtros opcionales.
  Future<Result<List<Reporte>, Failure>> call({
    DateTime? desde,
    DateTime? hasta,
    EstadoReporte? estado,
  }) {
    return _reportRepository.getReportes(
      desde: desde,
      hasta: hasta,
      estado: estado,
    );
  }
}

/// Use case para obtener un reporte por ID.
class GetReportByIdUseCase {
  GetReportByIdUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Obtiene un reporte por ID (local o remoto).
  Future<Result<Reporte, Failure>> call(String reporteId) {
    if (reporteId.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'ID de reporte requerido'),
        ),
      );
    }
    return _reportRepository.getReporteById(reporteId);
  }
}

/// Use case para obtener reportes de una piscina.
class GetReportsByPiscinaUseCase {
  GetReportsByPiscinaUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Obtiene reportes de una piscina específica.
  Future<Result<List<Reporte>, Failure>> call(String piscinaId) {
    if (piscinaId.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'ID de piscina requerido'),
        ),
      );
    }
    return _reportRepository.getReportesByPiscina(piscinaId);
  }
}

/// Use case para eliminar un reporte borrador.
class DeleteReportUseCase {
  DeleteReportUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Elimina un reporte borrador.
  Future<Result<void, Failure>> call(String reporteId) {
    if (reporteId.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'ID de reporte requerido'),
        ),
      );
    }
    return _reportRepository.deleteReporte(reporteId);
  }
}

/// Use case para enviar un reporte a la cola de upload.
class SubmitReportUseCase {
  SubmitReportUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Envía un reporte a la cola de upload.
  ///
  /// 1. Valida que el reporte puede ser enviado
  /// 2. Lo marca como enviado y agrega a la cola
  Future<Result<void, Failure>> call(String reporteId) async {
    if (reporteId.isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'ID de reporte requerido'),
      );
    }

    // Validar que puede ser enviado
    final canSubmitResult = await _reportRepository.canSubmit(reporteId);
    if (canSubmitResult.isFailure) {
      return Result.failure(canSubmitResult.error);
    }

    if (!canSubmitResult.value) {
      return const Result.failure(
        ValidationFailure(
          message: 'El reporte no cumple los requisitos para ser enviado',
        ),
      );
    }

    // Enviar (el repo maneja el cambio de estado y cola)
    return _reportRepository.submitReporte(reporteId);
  }
}

/// Use case para agregar un item de medición a un reporte.
class AddReportItemUseCase {
  AddReportItemUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Agrega o actualiza un item de medición.
  Future<Result<ReporteItem, Failure>> call({
    required String reporteId,
    required String propiedadId,
    required double valor,
    String? itemId,
  }) {
    if (reporteId.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'ID de reporte requerido'),
        ),
      );
    }
    if (propiedadId.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'ID de propiedad requerido'),
        ),
      );
    }
    return _reportRepository.saveReporteItem(
      reporteId,
      ReporteItemData(
        id: itemId,
        propiedadId: propiedadId,
        valor: valor,
      ),
    );
  }
}

/// Use case para agregar una tarea realizada a un reporte.
class AddReportTareaUseCase {
  AddReportTareaUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Agrega o actualiza una tarea realizada.
  Future<Result<ReporteTarea, Failure>> call({
    required String reporteId,
    required String tareaId,
    required bool completada,
    String? notas,
    String? existingId,
  }) {
    if (reporteId.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'ID de reporte requerido'),
        ),
      );
    }
    if (tareaId.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'ID de tarea requerido'),
        ),
      );
    }
    return _reportRepository.saveReporteTarea(
      reporteId,
      ReporteTareaData(
        id: existingId,
        tareaId: tareaId,
        completada: completada,
        notas: notas,
      ),
    );
  }
}

/// Use case para agregar una imagen a un reporte.
class AddReportImageUseCase {
  AddReportImageUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Agrega una imagen desde una ruta local.
  Future<Result<ReporteImagen, Failure>> call({
    required String reporteId,
    required String imagePath,
  }) {
    if (reporteId.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'ID de reporte requerido'),
        ),
      );
    }
    if (imagePath.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'Ruta de imagen requerida'),
        ),
      );
    }
    return _reportRepository.addImage(reporteId, imagePath);
  }
}

/// Use case para eliminar un item de un reporte.
class DeleteReportItemUseCase {
  DeleteReportItemUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Elimina un item del reporte.
  Future<Result<void, Failure>> call({
    required String reporteId,
    required String itemId,
  }) {
    if (reporteId.isEmpty || itemId.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'IDs requeridos'),
        ),
      );
    }
    return _reportRepository.deleteReporteItem(reporteId, itemId);
  }
}

/// Use case para eliminar una tarea de un reporte.
class DeleteReportTareaUseCase {
  DeleteReportTareaUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Elimina una tarea del reporte.
  Future<Result<void, Failure>> call({
    required String reporteId,
    required String tareaId,
  }) {
    if (reporteId.isEmpty || tareaId.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'IDs requeridos'),
        ),
      );
    }
    return _reportRepository.deleteReporteTarea(reporteId, tareaId);
  }
}

/// Use case para eliminar una imagen de un reporte.
class DeleteReportImageUseCase {
  DeleteReportImageUseCase(this._reportRepository);

  final ReportRepository _reportRepository;

  /// Elimina una imagen del reporte.
  Future<Result<void, Failure>> call({
    required String reporteId,
    required String imageId,
  }) {
    if (reporteId.isEmpty || imageId.isEmpty) {
      return Future.value(
        const Result.failure(
          ValidationFailure(message: 'IDs requeridos'),
        ),
      );
    }
    return _reportRepository.deleteImage(reporteId, imageId);
  }
}
