// lib/data/services/sync_job_exporter.dart
//
// «Exportar» de la pantalla «Sincronización» (SYNC-32, mobile#73): arma el
// archivo que el piletero le manda a soporte con lo de un trabajo que el
// servidor rechazó y lo comparte.
//
// - Si el trabajo es de un reporte (el reporte, una de sus fotos o un producto
//   que cuelga de él): el ZIP del exportador de reportes (datos, fotos y log).
// - Si no (una visita, un producto agregado a un reporte que ya llegó): un ZIP
//   con todos los trabajos de ese grupo (tipo, estado, intentos, código del
//   error y datos que viajan). Nunca lleva claves ni la sesión.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:sync_engine/sync_engine.dart';

import 'failed_report_exporter.dart';

/// Exporta lo de un trabajo de la cola. Todo lo que toca el mundo (disco,
/// hoja de compartir, reloj) entra por el constructor.
class SyncJobExporter {
  SyncJobExporter({
    required JobStore? Function() store,
    required Future<ExportResult> Function(String reportId) exportReport,
    required Future<String> Function() exportDirectory,
    required Future<void> Function(String zipPath, String subject) share,
    DateTime Function()? now,
  }) : _store = store,
       _exportReport = exportReport,
       _exportDirectory = exportDirectory,
       _share = share,
       _now = now ?? DateTime.now;

  final JobStore? Function() _store;
  final Future<ExportResult> Function(String reportId) _exportReport;
  final Future<String> Function() _exportDirectory;
  final Future<void> Function(String zipPath, String subject) _share;
  final DateTime Function() _now;

  /// Arma el archivo del trabajo [jobId] y abre la hoja de compartir. Lanza si
  /// no se pudo armar (la pantalla lo avisa sin mostrar el error crudo).
  Future<void> export(String jobId) async {
    final store = _store();
    if (store == null) {
      throw StateError('el almacén de envíos no está disponible');
    }
    final job = await store.get(jobId);
    if (job == null) throw StateError('el trabajo ya no está en la cola');

    final groupKey = job.group ?? job.id;
    final inGroup = job.group == null
        ? <SyncJob>[job]
        : await store.list(group: groupKey);
    final report = inGroup.where((j) => j.type == JobType.report).firstOrNull;

    final String zipPath;
    String subject;
    if (report != null) {
      final result = await _exportReport(report.id);
      if (result.exportedCount == 0) {
        throw StateError('no se pudo armar el archivo del reporte');
      }
      zipPath = result.zipPath;
      subject = 'Reporte con problemas GPG';
    } else {
      zipPath = await _writeGroupZip(groupKey, inGroup.isEmpty ? [job] : inGroup);
      subject = 'Envío con problemas GPG';
    }
    await _share(zipPath, subject);
  }

  Future<String> _writeGroupZip(String groupKey, List<SyncJob> jobs) async {
    final data = <String, Object?>{
      'grupo': groupKey,
      'trabajos': [
        for (final job in jobs)
          {
            'id': job.id,
            'tipo': job.type.wireName,
            'estado': job.state.wireName,
            'intentos': job.attempts,
            'creado': job.createdAt.toIso8601String(),
            if (job.lastError != null)
              'error': {
                'codigo': job.lastError!.code,
                'mensaje': job.lastError!.message,
              },
            'datos': job.payload,
          },
      ],
    };
    final json = const JsonEncoder.withIndent('  ').convert(data);
    final bytes = utf8.encode(json);
    final archive = Archive()..addFile(ArchiveFile('envio/trabajos.json', bytes.length, bytes));
    final zip = ZipEncoder().encode(archive);
    if (zip == null) throw StateError('no se pudo crear el ZIP');

    final stamp = _now()
        .toIso8601String()
        .replaceAll(RegExp(r'[^0-9]'), '')
        .padRight(14, '0')
        .substring(0, 14);
    final file = File(p.join(await _exportDirectory(), 'envio_pendiente_$stamp.zip'));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(zip);
    return file.path;
  }
}
