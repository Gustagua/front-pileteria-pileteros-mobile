// lib/data/services/failed_report_exporter.dart
//
// Servicio para exportar reportes fallidos a un archivo ZIP.
// Incluye datos del reporte, imágenes locales y log de errores.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:hive/hive.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../../domain/repositories/queue_repository.dart';
import '../../infra/storage/adapters/report_draft_model.dart';
import '../datasources/queue_datasource.dart';
import '../datasources/report_datasource.dart';

/// Resultado de la exportación de un reporte.
class ExportedReportResult {
  const ExportedReportResult({
    required this.reporteId,
    required this.success,
    this.errorMessage,
  });

  final String reporteId;
  final bool success;
  final String? errorMessage;
}

/// Resultado completo de la exportación.
class ExportResult {
  const ExportResult({
    required this.zipPath,
    required this.exportedCount,
    required this.failedCount,
    required this.results,
  });

  final String zipPath;
  final int exportedCount;
  final int failedCount;
  final List<ExportedReportResult> results;
}

/// Entrada de log de error para un reporte.
class ErrorLogEntry {
  const ErrorLogEntry({
    required this.timestamp,
    required this.attemptCount,
    required this.errorMessage,
    required this.status,
  });

  final DateTime timestamp;
  final int attemptCount;
  final String errorMessage;
  final String status;

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toIso8601String(),
        'attempt_count': attemptCount,
        'error_message': errorMessage,
        'status': status,
      };

  String toLogLine() {
    final dateStr = DateFormat('yyyy-MM-dd HH:mm:ss').format(timestamp);
    return '[$dateStr] Intento #$attemptCount - $status: $errorMessage';
  }
}

/// Datos exportados de un reporte fallido.
class ExportedReportData {
  const ExportedReportData({
    required this.reporteId,
    required this.draft,
    required this.queueItem,
    required this.imagePaths,
    required this.errorLog,
  });

  final String reporteId;
  final ReportDraftModel? draft;
  final QueueItem queueItem;
  final List<String> imagePaths;
  final List<ErrorLogEntry> errorLog;

  Map<String, dynamic> toJson() {
    final draftJson = draft != null
        ? {
            'local_id': draft!.localId,
            'piscina_id': draft!.piscinaId,
            'cuenta_id': draft!.cuentaId,
            'fecha_visita': draft!.fechaVisita.toIso8601String(),
            'observacion_general': draft!.observacionGeneral,
            'estado_piscina': draft!.estadoPiscina,
            'marca_id': draft!.marcaId,
            'status': draft!.status.name,
            'created_at': draft!.createdAt.toIso8601String(),
            'updated_at': draft!.updatedAt.toIso8601String(),
            'mediciones': draft!.mediciones
                .map((m) => {
                      'medicion_tipo_id': m.medicionTipoId,
                      'valor_numerico': m.valorNumerico,
                      'valor_enum': m.valorEnum,
                      'observacion': m.observacion,
                      'medido_at': m.medidoAt?.toIso8601String(),
                    })
                .toList(),
            'tareas': draft!.tareas
                .map((t) => {
                      'tarea_id': t.tareaId,
                      'completada': t.completada,
                      'valor': t.valor,
                      'observacion': t.observacion,
                      'realizada_at': t.realizadaAt?.toIso8601String(),
                    })
                .toList(),
            'productos': draft!.productos
                .map((p) => {
                      'producto_id': p.productoId,
                      'cantidad': p.cantidad,
                      'unidad_medida_id': p.unidadMedidaId,
                      'observacion': p.observacion,
                    })
                .toList(),
            'fotos_paths': draft!.fotosPaths,
          }
        : null;

    return {
      'reporte_id': reporteId,
      'queue_item': {
        'id': queueItem.id,
        'status': queueItem.status.name,
        'created_at': queueItem.createdAt.toIso8601String(),
        'last_attempt_at': queueItem.lastAttemptAt?.toIso8601String(),
        'attempt_count': queueItem.attemptCount,
        'error_message': queueItem.errorMessage,
      },
      'draft': draftJson,
      'image_paths': imagePaths,
      'error_log': errorLog.map((e) => e.toJson()).toList(),
      'exported_at': DateTime.now().toIso8601String(),
    };
  }
}

/// Servicio para exportar reportes fallidos.
///
/// Genera un archivo ZIP con:
/// - report_data.json - Datos del draft
/// - images/ - Carpeta con las fotos locales
/// - error_log.txt - Log con errores y timestamps
class FailedReportExporter {
  FailedReportExporter({
    required QueueLocalDataSource queueDataSource,
    required ReportLocalDataSource reportLocalDataSource,
    required Box<ReportDraftModel> draftsBox,
    required String exportDirectory,
  })  : _queueDataSource = queueDataSource,
        _reportLocalDataSource = reportLocalDataSource,
        _draftsBox = draftsBox,
        _exportDirectory = exportDirectory;

  final QueueLocalDataSource _queueDataSource;
  final ReportLocalDataSource _reportLocalDataSource;
  final Box<ReportDraftModel> _draftsBox;
  final String _exportDirectory;

  /// Obtiene los reportes fallidos (con error permanente).
  Future<List<QueueItem>> getFailedReports() async {
    final items = await _queueDataSource.getAllItems();
    return items
        .where((item) => item.status == QueueItemStatus.failed)
        .toList();
  }

  /// Exporta todos los reportes fallidos a un ZIP.
  Future<ExportResult> exportAllFailed() async {
    final failedItems = await getFailedReports();

    if (failedItems.isEmpty) {
      throw StateError('No hay reportes fallidos para exportar');
    }

    return exportReports(failedItems.map((i) => i.reporteId).toList());
  }

  /// Exporta reportes específicos a un ZIP.
  Future<ExportResult> exportReports(List<String> reporteIds) async {
    final archive = Archive();
    final results = <ExportedReportResult>[];
    var exportedCount = 0;
    var failedCount = 0;

    for (final reporteId in reporteIds) {
      try {
        final data = await _gatherReportData(reporteId);
        if (data == null) {
          results.add(ExportedReportResult(
            reporteId: reporteId,
            success: false,
            errorMessage: 'No se encontró el item en cola',
          ));
          failedCount++;
          continue;
        }

        // Crear carpeta para este reporte
        final folderName = 'reporte_${_sanitizeFileName(reporteId)}';

        // Agregar report_data.json
        final jsonContent =
            const JsonEncoder.withIndent('  ').convert(data.toJson());
        archive.addFile(ArchiveFile(
          '$folderName/report_data.json',
          jsonContent.length,
          utf8.encode(jsonContent),
        ));

        // Agregar error_log.txt
        final logContent = _generateErrorLog(data);
        archive.addFile(ArchiveFile(
          '$folderName/error_log.txt',
          logContent.length,
          utf8.encode(logContent),
        ));

        // Agregar imágenes
        for (var i = 0; i < data.imagePaths.length; i++) {
          final imagePath = data.imagePaths[i];
          final file = File(imagePath);
          if (await file.exists()) {
            final bytes = await file.readAsBytes();
            final ext = p.extension(imagePath).isNotEmpty
                ? p.extension(imagePath)
                : '.jpg';
            archive.addFile(ArchiveFile(
              '$folderName/images/image_$i$ext',
              bytes.length,
              bytes,
            ));
          }
        }

        results.add(ExportedReportResult(
          reporteId: reporteId,
          success: true,
        ));
        exportedCount++;
      } catch (e) {
        results.add(ExportedReportResult(
          reporteId: reporteId,
          success: false,
          errorMessage: e.toString(),
        ));
        failedCount++;
      }
    }

    // Generar archivo ZIP
    final zipEncoder = ZipEncoder();
    final zipBytes = zipEncoder.encode(archive);
    if (zipBytes == null) {
      throw StateError('Error al crear archivo ZIP');
    }

    // Guardar ZIP
    final timestamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final zipFileName = 'reportes_fallidos_$timestamp.zip';
    final zipPath = p.join(_exportDirectory, zipFileName);

    final zipFile = File(zipPath);
    await zipFile.parent.create(recursive: true);
    await zipFile.writeAsBytes(zipBytes);

    return ExportResult(
      zipPath: zipPath,
      exportedCount: exportedCount,
      failedCount: failedCount,
      results: results,
    );
  }

  /// Recopila los datos de un reporte para exportar.
  Future<ExportedReportData?> _gatherReportData(String reporteId) async {
    // Buscar en cola
    final queueItem = await _queueDataSource.getQueueItemByReporte(reporteId);
    if (queueItem == null) return null;

    // Buscar draft directamente en el box de Hive
    final draft = _draftsBox.get(reporteId);

    // Obtener paths de imágenes
    final imagenes = await _reportLocalDataSource.getReporteImagenes(reporteId);
    final imagePaths = imagenes.map((i) => i.url).toList();

    // Construir log de errores
    final errorLog = <ErrorLogEntry>[];
    if (queueItem.errorMessage != null) {
      errorLog.add(ErrorLogEntry(
        timestamp: queueItem.lastAttemptAt ?? queueItem.createdAt,
        attemptCount: queueItem.attemptCount,
        errorMessage: queueItem.errorMessage!,
        status: queueItem.status.name,
      ));
    }

    return ExportedReportData(
      reporteId: reporteId,
      draft: draft,
      queueItem: queueItem,
      imagePaths: imagePaths,
      errorLog: errorLog,
    );
  }

  /// Genera el contenido del archivo error_log.txt
  String _generateErrorLog(ExportedReportData data) {
    final buffer = StringBuffer();
    buffer.writeln('═══════════════════════════════════════════════════════════');
    buffer.writeln('LOG DE ERRORES - Reporte ${data.reporteId}');
    buffer.writeln('═══════════════════════════════════════════════════════════');
    buffer.writeln();
    buffer.writeln('Información general:');
    buffer.writeln('  - Creado en cola: ${DateFormat('yyyy-MM-dd HH:mm:ss').format(data.queueItem.createdAt)}');
    if (data.queueItem.lastAttemptAt != null) {
      buffer.writeln('  - Último intento: ${DateFormat('yyyy-MM-dd HH:mm:ss').format(data.queueItem.lastAttemptAt!)}');
    }
    buffer.writeln('  - Total intentos: ${data.queueItem.attemptCount}');
    buffer.writeln('  - Estado actual: ${data.queueItem.status.name}');
    buffer.writeln();
    buffer.writeln('───────────────────────────────────────────────────────────');
    buffer.writeln('Historial de errores:');
    buffer.writeln('───────────────────────────────────────────────────────────');
    buffer.writeln();

    if (data.errorLog.isEmpty) {
      buffer.writeln('Sin errores registrados.');
    } else {
      for (final entry in data.errorLog) {
        buffer.writeln(entry.toLogLine());
        buffer.writeln();
      }
    }

    if (data.queueItem.errorMessage != null) {
      buffer.writeln('───────────────────────────────────────────────────────────');
      buffer.writeln('Último mensaje de error:');
      buffer.writeln('───────────────────────────────────────────────────────────');
      buffer.writeln();
      buffer.writeln(data.queueItem.errorMessage);
    }

    buffer.writeln();
    buffer.writeln('═══════════════════════════════════════════════════════════');
    buffer.writeln('Exportado: ${DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now())}');
    buffer.writeln('═══════════════════════════════════════════════════════════');

    return buffer.toString();
  }

  /// Sanitiza un nombre de archivo.
  String _sanitizeFileName(String name) {
    return name
        .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .substring(0, name.length > 50 ? 50 : name.length);
  }
}
