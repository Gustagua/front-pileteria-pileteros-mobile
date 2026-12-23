// lib/infra/sync/photo_cleanup/stuck_photo_sweeper.dart
//
// Las fotos que quedaron en el teléfono sin que se sepa si llegaron (mobile#152).
// `PhotoFileSweeper` decide con el resultado del trabajo; acá no lo hay:
//
// - el trabajo ya se purgó (el borrador enviado retenía el archivo y el trabajo
//   se fue primero), así que nadie nombra la foto;
// - el trabajo terminó sin que el servidor la informara vinculada (`subida`,
//   `ya_subida`) y pasaron más de 72 h.
//
// Solo se borra si el servidor contesta que la tiene **vinculada a su reporte**
// (`sign-upload`, «confirmar», que verifica el objeto y no anota nada de una
// foto que no conoce). Cualquier otra respuesta, o ninguna, deja el archivo.
// Nunca se toca lo que nombre un trabajo sin terminar o un borrador sin enviar.

import 'dart:convert';
import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:hive_ce/hive.dart';
import 'package:path/path.dart' as p;
import 'package:sync_engine/sync_engine.dart';

import '../../storage/adapters/report_draft_model.dart';
import '../adapters/photo_job_payload.dart';
import '../adapters/sign_upload_client.dart';
import '../jobs/report_housekeeping_task.dart' show reportJobRetention;
import '../jobs/report_job_enqueuer.dart';
import 'photo_file_sweeper.dart';
import 'photo_reference_source.dart';

/// Cuánto tiene que tener de sacada una foto **sin ningún trabajo** para
/// preguntar por ella: lo que se conserva un trabajo hecho. Más nueva no puede
/// haber quedado así por la purga.
const Duration kOrphanPhotoAge = reportJobRetention;

/// Cuántas fotos se le preguntan al servidor como mucho en cada corrida.
const int kStuckChecksPerRun = 20;

/// Cuánto se aparta como mucho la hora de una foto de la de su borrador (que
/// se crea el mismo día en que se sacan las fotos).
const Duration _draftToPhotoWindow = Duration(hours: 48);

/// Respuestas que dicen que el servidor no la tiene vinculada: no hace falta
/// volver a preguntar en esta ejecución de la app.
const Set<String> _notThereCodes = {
  'no_encontrada',
  'foto_descartada',
  'tamano_no_coincide',
};

/// Lo que hizo una corrida.
final class StuckSweepReport {
  const StuckSweepReport({
    this.deleted = 0,
    this.checked = 0,
    this.failed = 0,
    this.stopped = false,
    this.blockedReason,
  });

  const StuckSweepReport.blocked(String reason) : this(blockedReason: reason);

  /// Archivos borrados.
  final int deleted;

  /// Preguntas hechas al servidor.
  final int checked;

  /// Archivos confirmados que no se pudieron borrar.
  final int failed;

  /// El servidor no pudo contestar (sin red, sin sesión, error): se cortó y se
  /// sigue en la próxima corrida.
  final bool stopped;

  /// Por qué no corrió, o `null` si corrió.
  final String? blockedReason;
}

/// Una foto del teléfono y los `foto_id` con los que puede estar en el
/// servidor.
typedef _Candidate = ({String relativePath, List<String> photoIds});

final class StuckPhotoSweeper {
  StuckPhotoSweeper({
    required JobStore store,
    required PhotoPaths paths,
    required SyncClock clock,
    required Box<dynamic>? Function() drafts,
    required Iterable<String> Function(String ownerId) sentReportIds,
    required Future<ConfirmedState> Function(String photoId) confirm,
    List<PhotoSweepGate> gates = const [],
    LoggerPort logger = const NullLogger(),
    this.checksPerRun = kStuckChecksPerRun,
  }) : _store = store,
       _paths = paths,
       _clock = clock,
       _drafts = drafts,
       _sentReportIds = sentReportIds,
       _confirm = confirm,
       _gates = List.unmodifiable(gates),
       _logger = logger;

  final JobStore _store;
  final PhotoPaths _paths;
  final SyncClock _clock;
  final Box<dynamic>? Function() _drafts;
  final Iterable<String> Function(String ownerId) _sentReportIds;
  final Future<ConfirmedState> Function(String photoId) _confirm;
  final List<PhotoSweepGate> _gates;
  final LoggerPort _logger;
  final int checksPerRun;

  /// Por usuario y foto: lo que el servidor ya dijo que no tiene vinculado.
  final Set<String> _notThere = {};
  bool _running = false;

  /// Pregunta por las fotos trabadas de [ownerId] y borra las que el servidor
  /// tiene. Las de otro usuario contestan «no encontrada» y se quedan.
  Future<StuckSweepReport> sweep({required String ownerId}) async {
    if (_running) {
      return const StuckSweepReport.blocked('ya hay un barrido en curso');
    }
    _running = true;
    try {
      final report = await _sweep(ownerId);
      if (report.blockedReason != null) {
        _logger.warn(
          'Stuck photo sweep did not run',
          ctx: {
            'event': 'stuck_photo_sweep_blocked',
            'reason': report.blockedReason,
          },
        );
      } else if (report.checked > 0) {
        _logger.info(
          'Stuck photo sweep finished',
          ctx: {
            'event': 'stuck_photo_sweep_done',
            'deleted': report.deleted,
            'checked': report.checked,
            'failed': report.failed,
            'stopped': report.stopped,
          },
        );
      }
      return report;
    } finally {
      _running = false;
    }
  }

  Future<StuckSweepReport> _sweep(String ownerId) async {
    final List<_Candidate> candidates;
    try {
      for (final gate in _gates) {
        final reason = await gate();
        if (reason != null) return StuckSweepReport.blocked(reason);
      }
      candidates = await _candidates(ownerId);
    } on PhotoReferenceUnavailable catch (e) {
      return StuckSweepReport.blocked(e.message);
    } on Object catch (e) {
      return StuckSweepReport.blocked('no se pudo leer lo del teléfono ($e)');
    }

    var deleted = 0;
    var checked = 0;
    var failed = 0;
    for (final candidate in candidates) {
      for (final photoId in candidate.photoIds) {
        final key = '$ownerId/$photoId';
        if (_notThere.contains(key)) continue;
        if (checked >= checksPerRun) {
          return StuckSweepReport(
            deleted: deleted,
            checked: checked,
            failed: failed,
          );
        }
        checked++;
        final ConfirmedState state;
        try {
          state = await _confirm(photoId);
        } on Object catch (e) {
          if (e is SignUploadException && _notThereCodes.contains(e.code)) {
            _notThere.add(key);
            continue;
          }
          return StuckSweepReport(
            deleted: deleted,
            checked: checked,
            failed: failed,
            stopped: true,
          );
        }
        if (state != ConfirmedState.linked) {
          _notThere.add(key);
          continue;
        }
        try {
          await File(await _paths.resolve(candidate.relativePath)).delete();
          deleted++;
        } on Object catch (e) {
          failed++;
          _logger.warn(
            'Stuck photo sweep could not delete a file',
            ctx: {'event': 'stuck_photo_delete_failed', 'error': '$e'},
          );
        }
        break;
      }
    }
    return StuckSweepReport(deleted: deleted, checked: checked, failed: failed);
  }

  /// Las fotos por las que hay que preguntar. Lanza si algo no se pudo leer:
  /// sin saber qué se nombra no se sabe qué es seguro borrar.
  Future<List<_Candidate>> _candidates(String ownerId) async {
    final now = _clock.now();
    final directory = Directory(await _paths.resolve(_photosFolder));
    if (!await directory.exists()) return const [];
    final files = [
      await for (final entry in directory.list())
        if (entry is File) '$_photosFolder/${p.basename(entry.path)}',
    ]..sort();
    if (files.isEmpty) return const [];

    // Lo que nombran los trabajos. Los hechos sin confirmación vinculada y
    // viejos no retienen su propio archivo: es por el que se pregunta.
    final named = <String>[];
    final unverified = <String, String>{};
    for (final job in await _store.list()) {
      final payload = Map<String, Object?>.of(job.payload);
      final own = _unverifiedPhoto(job, ownerId, now);
      if (own != null) {
        unverified[own.relativePath] = own.photoId;
        payload.remove(PhotoJobPayload.pathKey);
      }
      named.add(jsonEncode(payload));
    }
    named.addAll(await BoxPhotoReferences.unsentDrafts(_drafts).namedTexts());

    // Los borradores enviados dicen de qué reporte es cada foto.
    final sentDrafts = [
      for (final value in _drafts()!.values)
        if (value is ReportDraftModel && value.status == DraftStatus.complete)
          value,
    ];

    final candidates = <_Candidate>[];
    for (final relative in files) {
      if (named.any((text) => text.contains(relative))) continue;
      final ownId = unverified[relative];
      final photoIds = ownId != null
          ? [ownId]
          : [
              for (final reportId in _reportsOf(
                relative,
                ownerId,
                now,
                sentDrafts,
              ))
                photoJobId(reportId, relative),
            ];
      if (photoIds.isNotEmpty) {
        candidates.add((relativePath: relative, photoIds: photoIds));
      }
    }
    return candidates;
  }

  static const String _photosFolder = 'report_photos';

  PhotoJobPayload? _unverifiedPhoto(SyncJob job, String ownerId, DateTime now) {
    if (job.type != JobType.photo ||
        job.ownerId != ownerId ||
        job.state != JobState.done) {
      return null;
    }
    final status = job.result?['estado'];
    final finishedAt = job.finishedAt;
    if ((status != ConfirmedState.uploaded.wireName && status != 'ya_subida') ||
        finishedAt == null ||
        now.difference(finishedAt) <= kPhotoGracePeriod) {
      return null;
    }
    try {
      return PhotoJobPayload.fromJson(job.payload);
    } on FormatException {
      return null;
    }
  }

  /// Los reportes de los que puede ser una foto sin trabajo: el borrador
  /// enviado que la nombra, o los que salen del nombre del archivo
  /// (`<prefijo>_<microsegundos>_<n>.<ext>`). El prefijo es el id del reporte
  /// en las sacadas de nuevo y `draft_<pileta>` en las del formulario: ahí
  /// valen los reportes de esa pileta enviados desde este teléfono alrededor
  /// de la hora de la foto. Un id que no es del reporte no coincide con nada
  /// en el servidor.
  Set<String> _reportsOf(
    String relative,
    String ownerId,
    DateTime now,
    List<ReportDraftModel> sentDrafts,
  ) {
    final capturedAt = photoCapturedAtFromPath(relative, now: now);
    if (capturedAt == null || now.difference(capturedAt) <= kOrphanPhotoAge) {
      return const {};
    }
    final reports = <String>{
      for (final draft in sentDrafts)
        if (draft.fotosPaths.any((path) => path.endsWith(relative)))
          draft.localId,
    };
    final name = p.posix.basename(relative);
    final prefix = RegExp(r'^(.+)_\d{15,17}_\d+\.').firstMatch(name)?.group(1);
    if (prefix == null) return reports;
    if (!prefix.startsWith(_formPrefix)) return reports..add(prefix);

    final pool = '${prefix.substring(_formPrefix.length)}_';
    for (final id in _sentReportIds(ownerId)) {
      if (!id.startsWith(pool)) continue;
      final millis = int.tryParse(id.substring(pool.length));
      if (millis == null) continue;
      final draftedAt = DateTime.fromMillisecondsSinceEpoch(
        millis,
        isUtc: true,
      );
      if (draftedAt.difference(capturedAt).abs() <= _draftToPhotoWindow) {
        reports.add(id);
      }
    }
    return reports;
  }

  static const String _formPrefix = 'draft_';
}
