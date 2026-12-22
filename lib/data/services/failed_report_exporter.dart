// lib/data/services/failed_report_exporter.dart
//
// Servicio para exportar reportes fallidos a un archivo ZIP.
// Incluye datos del reporte, imágenes locales y log de errores.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:gustagua_core/gustagua_core.dart' show ConsoleLogger;
import 'package:hive_ce/hive.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../../domain/repositories/queue_repository.dart';
import '../../infra/logging/models/log_entry.dart';
import '../../infra/storage/adapters/report_draft_model.dart';
import '../datasources/report_datasource.dart';
import 'diagnostics_collector.dart';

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
/// - diagnostics.json - (opcional) Snapshot del device/auth/queue
/// - worker_logs.json/.txt - (opcional) Ultimos logs del worker
class FailedReportExporter {
  FailedReportExporter({
    required QueueRepository queueRepository,
    required ReportLocalDataSource reportLocalDataSource,
    required Box<ReportDraftModel> draftsBox,
    required String exportDirectory,
    DiagnosticsCollector? diagnosticsCollector,
    Box<LogEntry>? workerLogsBox,
  })  : _queueRepository = queueRepository,
        _reportLocalDataSource = reportLocalDataSource,
        _draftsBox = draftsBox,
        _exportDirectory = exportDirectory,
        _diagnosticsCollector = diagnosticsCollector,
        _workerLogsBox = workerLogsBox;

  /// Cola viva: los reportes del motor nuevo (SYNC-26, mobile#42), la misma
  /// que muestra la pantalla de debug. No se lee ninguna cola vieja.
  final QueueRepository _queueRepository;
  final ReportLocalDataSource _reportLocalDataSource;
  final Box<ReportDraftModel> _draftsBox;
  final String _exportDirectory;
  final DiagnosticsCollector? _diagnosticsCollector;
  final Box<LogEntry>? _workerLogsBox;
  final _logger = ConsoleLogger(tag: 'FailedReportExporter');

  /// Estados que NO se consideran completados (incluye pendientes y fallidos).
  static const Set<QueueItemStatus> nonCompletedStatuses = {
    QueueItemStatus.pending,
    QueueItemStatus.uploading,
    QueueItemStatus.failed,
  };

  /// Obtiene los reportes con estados dados.
  Future<List<QueueItem>> getReportsByStatus(
    Set<QueueItemStatus> statuses,
  ) async {
    final result = await _queueRepository.getQueueItems();
    final items = result.when(
      success: (items) => items,
      failure: (error) => throw StateError(
        'No se pudo leer la cola de subida: ${error.message}',
      ),
    );
    return items.where((item) => statuses.contains(item.status)).toList();
  }

  /// Obtiene los reportes fallidos (con error permanente).
  Future<List<QueueItem>> getFailedReports() =>
      getReportsByStatus({QueueItemStatus.failed});

  /// Obtiene reportes que NO esten completados (pending/uploading/failed).
  /// Usado para recuperar reportes "stuck" cuando el worker no procesa.
  Future<List<QueueItem>> getNonCompletedReports() =>
      getReportsByStatus(nonCompletedStatuses);

  /// Exporta todos los reportes fallidos a un ZIP.
  Future<ExportResult> exportAllFailed() async {
    final failedItems = await getFailedReports();

    if (failedItems.isEmpty) {
      throw StateError('No hay reportes fallidos para exportar');
    }

    return exportReports(
      failedItems.map((i) => i.reporteId).toList(),
      filenamePrefix: 'reportes_fallidos',
    );
  }

  /// Exporta todos los reportes NO completados (pendientes + fallidos) a un ZIP.
  /// Incluye diagnostics + worker logs si estan configurados.
  Future<ExportResult> exportAllNonCompleted() async {
    final items = await getNonCompletedReports();

    if (items.isEmpty) {
      throw StateError('No hay reportes pendientes para exportar');
    }

    return exportReports(
      items.map((i) => i.reporteId).toList(),
      filenamePrefix: 'reportes_pendientes',
    );
  }

  /// Exporta reportes específicos a un ZIP.
  Future<ExportResult> exportReports(
    List<String> reporteIds, {
    String filenamePrefix = 'reportes_fallidos',
  }) async {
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

    // Diagnostics (device, auth, queue stats) — opcional pero MUY util
    // para diagnosticar el porque un piletero remoto no esta sincronizando.
    final diagnosticsCollector = _diagnosticsCollector;
    if (diagnosticsCollector != null) {
      try {
        final diagnostics = await diagnosticsCollector.collect();
        final diagnosticsJson =
            const JsonEncoder.withIndent('  ').convert(diagnostics);
        archive.addFile(ArchiveFile(
          'diagnostics.json',
          diagnosticsJson.length,
          utf8.encode(diagnosticsJson),
        ));
      } catch (e) {
        final fallback = jsonEncode({'error': e.toString()});
        archive.addFile(ArchiveFile(
          'diagnostics.json',
          fallback.length,
          utf8.encode(fallback),
        ));
      }
    }

    // Worker logs — los logs persistidos del isolate del worker.
    final logsBox = _workerLogsBox;
    if (logsBox != null && logsBox.isOpen) {
      try {
        final entries = logsBox.values
            .map((e) => e.toJson())
            .toList(growable: false);
        final logsJson =
            const JsonEncoder.withIndent('  ').convert(entries);
        archive.addFile(ArchiveFile(
          'worker_logs.json',
          logsJson.length,
          utf8.encode(logsJson),
        ));

        final logsTxt = _formatLogsAsText(logsBox.values.toList());
        archive.addFile(ArchiveFile(
          'worker_logs.txt',
          logsTxt.length,
          utf8.encode(logsTxt),
        ));
      } catch (e) {
        // No bloquear el export si los logs fallan
        _logger.warn('Could not include worker logs in export', ctx: {
          'error': e.toString(),
        });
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
    final zipFileName = '${filenamePrefix}_$timestamp.zip';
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
    final queueResult = await _queueRepository.getQueueItemByReporte(reporteId);
    final queueItem = queueResult.when(
      success: (item) => item,
      failure: (error) => throw StateError(
        'No se pudo leer la cola de subida: ${error.message}',
      ),
    );
    if (queueItem == null) return null;

    // Buscar draft directamente en el box de Hive
    final draft = _draftsBox.get(reporteId);

    // Obtener paths de imágenes
    // Las fotos salen del borrador y, además, del payload encolado: el borrador
    // puede haberse limpiado y el payload conserva las rutas de lo que falló.
    final imagenes = await _reportLocalDataSource.getReporteImagenes(reporteId);
    final imagePaths = <String>{
      ...imagenes.map((i) => i.url),
      ..._photoPathsFromPayload(queueItem.payload),
    }.toList();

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

  /// Rutas de fotos del payload encolado (vacío si falta o no se puede leer).
  List<String> _photoPathsFromPayload(String? payload) {
    if (payload == null || payload.isEmpty) return const [];
    try {
      return ReportUploadPayload.deserialize(payload).fotosPaths;
    } catch (e) {
      // Payload ilegible: se exporta el reporte sin fotos y se deja constancia.
      _logger.warn('Could not read photo paths from payload', ctx: {
        'error': e.toString(),
      });
      return const [];
    }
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

  /// Formatea una lista de LogEntry como texto plano legible (timestamp,
  /// nivel, source, tag, mensaje, contexto). Es lo que se comparte por
  /// WhatsApp/email cuando se quiere lectura rapida sin parsear JSON.
  String _formatLogsAsText(List<LogEntry> entries) {
    final buffer = StringBuffer();
    buffer.writeln('═══════════════════════════════════════════════════════════');
    buffer.writeln('WORKER LOGS - ${entries.length} entradas');
    buffer.writeln(
        'Exportado: ${DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now())}');
    buffer.writeln('═══════════════════════════════════════════════════════════');
    buffer.writeln();

    for (final e in entries) {
      final ts = DateFormat('yyyy-MM-dd HH:mm:ss.SSS').format(e.timestamp);
      buffer.writeln(
          '[$ts] [${e.level}] [${e.source}/${e.tag}] [${e.runId}] ${e.message}');
      if (e.contextJson != null && e.contextJson!.isNotEmpty) {
        buffer.writeln('    ctx: ${e.contextJson}');
      }
    }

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
