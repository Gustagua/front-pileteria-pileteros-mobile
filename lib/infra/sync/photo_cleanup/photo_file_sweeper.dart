// lib/infra/sync/photo_cleanup/photo_file_sweeper.dart
//
// Limpieza de las fotos del teléfono (SYNC-23, mobile#68, D-27, T-25 y T-26).
//
// El trabajo de subida NO borra el archivo (`PhotoUploadTransport`). Lo borra
// este barrido, y solo cuando se cumple todo esto:
//
// 1. el servidor informó la foto **vinculada a su reporte** (`estado:
//    "vinculada"` al confirmar; `subida` o `ya_subida` no alcanzan);
// 2. pasaron **más de 72 horas** desde que el trabajo quedó hecho (P-07,
//    decisión de Cristian del 18/12/2026: «72 h al principio»);
// 3. ningún borrador sin enviar ni trabajo del motor nombra el archivo (T-25).
//    El borrador de un reporte **ya enviado** sigue nombrando sus fotos, pero
//    no retiene las que el servidor confirmó (mobile#152): desde ese momento la
//    foto se ve desde el servidor;
// 4. se pudo leer todo lo anterior y nadie pidió frenar el barrido (ningún
//    almacén quedó ilegible).
//
// El trabajo de una foto no se purga mientras su archivo siga en el teléfono
// ([PhotoFileSweeper.jobsHoldingFiles]): sin él no se sabe qué es el archivo.
// Los que ya habían quedado sin trabajo los resuelve `StuckPhotoSweeper`,
// preguntándole al servidor.
//
// Con «Sacar de nuevo» (mobile#147) hay dos casos más:
//
// - la foto **reemplazada** sale cuando la nueva quedó hecha, o sea después de
//   que el servidor confirmó el reemplazo: nunca va a llegar, así que no
//   espera las 72 h (antes de esa confirmación el trabajo nuevo la nombra);
// - si la original ya había llegado (`original_ya_llegada`), la nueva no se
//   envió y sale, con la original, a las 72 h como las confirmadas.
//
// Ante la duda, no borra. Un archivo de más en el teléfono cuesta espacio; uno
// de menos puede ser una foto del piletero que el servidor todavía necesita.

import 'dart:convert';
import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';

import '../adapters/photo_job_payload.dart';
import '../adapters/photo_replacement.dart';
import '../adapters/sign_upload_client.dart';
import '../store/hive_job_store.dart';
import 'photo_reference_source.dart';

/// Cuánto queda una foto en el teléfono después de que el servidor la informó
/// vinculada. Primeras versiones del motor nuevo; después se puede bajar a
/// cero (P-07).
const Duration kPhotoGracePeriod = Duration(hours: 72);

/// Lo que hizo un barrido.
final class PhotoSweepReport {
  const PhotoSweepReport({
    this.deleted = 0,
    this.alreadyGone = 0,
    this.keptByReference = 0,
    this.waitingGrace = 0,
    this.failed = 0,
    this.blockedReason,
  });

  /// El barrido no corrió y no tocó nada: [blockedReason] dice por qué.
  const PhotoSweepReport.blocked(String reason) : this(blockedReason: reason);

  /// Archivos borrados.
  final int deleted;

  /// Fotos que ya no tenían archivo (alguien lo había borrado). No es un error.
  final int alreadyGone;

  /// Fotos vencidas que se dejaron porque algo todavía nombra su archivo.
  final int keptByReference;

  /// Fotos vinculadas que todavía no cumplieron el plazo.
  final int waitingGrace;

  /// Archivos que no se pudieron borrar (se reintenta en el próximo barrido).
  final int failed;

  /// Por qué el barrido no corrió, o `null` si corrió.
  final String? blockedReason;

  bool get wasBlocked => blockedReason != null;

  @override
  String toString() => wasBlocked
      ? 'PhotoSweepReport(bloqueado: $blockedReason)'
      : 'PhotoSweepReport(borradas=$deleted, ya no estaban=$alreadyGone, '
            'nombradas=$keptByReference, en plazo=$waitingGrace, '
            'fallaron=$failed)';
}

/// Dice si el barrido puede correr. Devuelve `null` si puede, o el motivo en
/// una frase si no (por ejemplo, «la migración de las colas viejas no
/// terminó»). Si lanza, el barrido tampoco corre.
typedef PhotoSweepGate = Future<String?> Function();

/// Un almacén del motor que se abrió dañado o con entradas ilegibles: lo que
/// no se pudo leer podría nombrar archivos. Para pasar como [PhotoSweepGate].
PhotoSweepGate hiveJobStoreSweepGate(HiveJobStoreOpening opening) =>
    () async => opening.needsNotice
    ? 'el almacén de trabajos tiene entradas ilegibles o se abrió dañado'
    : null;

/// El barrido de fotos. Las fotos del teléfono se borran solo acá y en
/// `StuckPhotoSweeper` (las que ya no tienen un resultado que mirar).
///
/// No sabe cuándo correr: lo llama quien arma el motor (después de un ciclo,
/// al abrir la app). Se puede llamar las veces que haga falta: es idempotente
/// y dos llamadas a la vez no se pisan (la segunda no hace nada).
final class PhotoFileSweeper {
  PhotoFileSweeper({
    required JobStore store,
    required PhotoPaths paths,
    required SyncClock clock,
    List<PhotoReferenceSource> references = const [],
    List<PhotoReferenceSource> sentReferences = const [],
    List<PhotoSweepGate> gates = const [],
    LoggerPort logger = const NullLogger(),
    Duration gracePeriod = kPhotoGracePeriod,
  }) : assert(gracePeriod >= Duration.zero, 'el plazo no puede ser negativo'),
       _store = store,
       _paths = paths,
       _clock = clock,
       _references = List.unmodifiable(references),
       _sentReferences = List.unmodifiable(sentReferences),
       _gates = List.unmodifiable(gates),
       _logger = logger,
       _gracePeriod = gracePeriod;

  /// El barrido como lo usa la app: los borradores sin enviar retienen todas
  /// sus fotos; los enviados, solo las que el servidor no confirmó.
  factory PhotoFileSweeper.forDrafts({
    required JobStore store,
    required PhotoPaths paths,
    required SyncClock clock,
    required Box<dynamic>? Function() drafts,
    List<PhotoSweepGate> gates = const [],
    LoggerPort logger = const NullLogger(),
  }) => PhotoFileSweeper(
    store: store,
    paths: paths,
    clock: clock,
    references: [BoxPhotoReferences.unsentDrafts(drafts)],
    sentReferences: [BoxPhotoReferences.sentDrafts(drafts)],
    gates: gates,
    logger: logger,
  );

  final JobStore _store;
  final PhotoPaths _paths;
  final SyncClock _clock;
  final List<PhotoReferenceSource> _references;
  final List<PhotoReferenceSource> _sentReferences;
  final List<PhotoSweepGate> _gates;
  final LoggerPort _logger;
  final Duration _gracePeriod;

  bool _running = false;

  /// Barre las fotos de [ownerId] (el usuario de la sesión). Los trabajos de
  /// otro usuario no se tocan, pero sí protegen sus archivos.
  Future<PhotoSweepReport> sweep({required String ownerId}) async {
    if (_running) {
      return const PhotoSweepReport.blocked('ya hay un barrido en curso');
    }
    _running = true;
    try {
      final report = await _sweep(ownerId);
      if (report.wasBlocked) {
        _logger.warn(
          'Photo sweep did not run',
          ctx: {'event': 'photo_sweep_blocked', 'reason': report.blockedReason},
        );
      } else {
        _logger.info(
          'Photo sweep finished',
          ctx: {
            'event': 'photo_sweep_done',
            'deleted': report.deleted,
            'already_gone': report.alreadyGone,
            'kept_by_reference': report.keptByReference,
            'waiting_grace': report.waitingGrace,
            'failed': report.failed,
          },
        );
      }
      return report;
    } finally {
      _running = false;
    }
  }

  /// Los trabajos de fotos hechos, de cualquier usuario, que todavía tienen en
  /// el teléfono un archivo que este barrido va a borrar. No se pueden purgar:
  /// sin el trabajo no se sabe que el servidor confirmó esa foto (mobile#152).
  Future<Set<String>> jobsHoldingFiles() async {
    final holding = <String>{};
    final jobs = await _store.list(state: JobState.done, lane: JobLane.photos);
    for (final job in jobs) {
      final PhotoJobPayload payload;
      try {
        payload = PhotoJobPayload.fromJson(job.payload);
      } on FormatException {
        continue;
      }
      final status = job.result?['estado'];
      final releasable = [
        if (status == ConfirmedState.linked.wireName ||
            status == originalArrivedState)
          payload.relativePath,
        for (final replaced in payload.replaces) ?replaced.relativePath,
      ];
      for (final relative in releasable) {
        try {
          if (!await File(await _paths.resolve(relative)).exists()) continue;
        } on Object {
          // No se sabe si está: ante la duda, el trabajo se conserva.
        }
        holding.add(job.id);
        break;
      }
    }
    return holding;
  }

  Future<PhotoSweepReport> _sweep(String ownerId) async {
    // 1. Quién puede frenar el barrido.
    for (final gate in _gates) {
      try {
        final reason = await gate();
        if (reason != null) return PhotoSweepReport.blocked(reason);
      } on Object catch (e) {
        return PhotoSweepReport.blocked('no se pudo comprobar el permiso ($e)');
      }
    }

    // 2. Todos los trabajos del motor (de cualquier usuario).
    final List<SyncJob> jobs;
    try {
      jobs = await _store.list();
    } on Object catch (e) {
      return PhotoSweepReport.blocked(
        'no se pudo leer el almacén de trabajos ($e)',
      );
    }

    // 3. Candidatas: los archivos de las fotos hechas que ya pueden salir.
    final now = _clock.now();
    // Los trabajos cuyo archivo propio puede salir y los que sueltan las fotos
    // que reemplazaron, con sus datos.
    final own = <SyncJob, PhotoJobPayload>{};
    final releasing = <SyncJob, PhotoJobPayload>{};
    // Los archivos cuya foto el servidor confirmó: a esos no los retiene el
    // borrador de un reporte enviado.
    final confirmed = <String>{};
    var waitingGrace = 0;
    for (final job in jobs) {
      if (job.type != JobType.photo ||
          job.ownerId != ownerId ||
          job.state != JobState.done) {
        continue;
      }
      final PhotoJobPayload payload;
      try {
        payload = PhotoJobPayload.fromJson(job.payload);
      } on FormatException {
        continue; // Datos dañados: no se sabe qué archivo es. No se toca.
      }
      final status = job.result?['estado'];
      final originalArrived = status == originalArrivedState;
      final finishedAt = job.finishedAt;
      // Más de 72 h, no «72 h o más»: justo en el límite todavía no.
      final graceOver =
          finishedAt != null && now.difference(finishedAt) > _gracePeriod;
      if (status == ConfirmedState.linked.wireName || originalArrived) {
        if (graceOver) {
          own[job] = payload;
          if (!originalArrived) confirmed.add(payload.relativePath);
        } else {
          waitingGrace++;
        }
      }
      if (payload.replaces.isNotEmpty && (!originalArrived || graceOver)) {
        releasing[job] = payload;
        // La original que ya había llegado es la que está en el servidor.
        if (originalArrived) {
          final originalId = job.result?[originalPhotoIdKey];
          confirmed.addAll([
            for (final replaced in payload.replaces)
              if (replaced.photoId == originalId) ?replaced.relativePath,
          ]);
        }
      }
    }
    final candidates = <String>{
      for (final payload in own.values) payload.relativePath,
      for (final payload in releasing.values)
        for (final replaced in payload.replaces) ?replaced.relativePath,
    };
    if (candidates.isEmpty) return PhotoSweepReport(waitingGrace: waitingGrace);

    // 4. Todo lo que nombra archivos. Lo que un trabajo suelta no cuenta (su
    //    propio payload lo nombra); todo lo demás sí, esté en el estado que
    //    esté.
    final named = <String>[];
    for (final job in jobs) {
      final payload = Map<String, Object?>.of(job.payload);
      if (own.containsKey(job)) payload.remove(PhotoJobPayload.pathKey);
      if (releasing.containsKey(job)) {
        payload.remove(PhotoJobPayload.replacesKey);
      }
      named.add(jsonEncode(payload));
    }
    // Lo que nombran los borradores ya enviados: retiene solo lo que el
    // servidor no confirmó.
    final namedBySent = <String>[];
    for (final (sources, texts) in [
      (_references, named),
      (_sentReferences, namedBySent),
    ]) {
      for (final source in sources) {
        try {
          texts.addAll(await source.namedTexts());
        } on PhotoReferenceUnavailable catch (e) {
          return PhotoSweepReport.blocked(e.message);
        } on Object catch (e) {
          return PhotoSweepReport.blocked(
            '${source.name}: no se pudo leer ($e)',
          );
        }
      }
    }

    // 5. Borrar.
    var deleted = 0;
    var alreadyGone = 0;
    var keptByReference = 0;
    var failed = 0;
    for (final relative in candidates) {
      bool names(String text) => text.contains(relative);
      if (named.any(names) ||
          (!confirmed.contains(relative) && namedBySent.any(names))) {
        keptByReference++;
        continue;
      }
      try {
        final file = File(await _paths.resolve(relative));
        if (await file.exists()) {
          await file.delete();
          deleted++;
        } else {
          alreadyGone++;
        }
      } on Object catch (e) {
        failed++;
        _logger.warn(
          'Photo sweep could not delete a file',
          ctx: {'event': 'photo_sweep_delete_failed', 'error': '$e'},
        );
      }
    }
    return PhotoSweepReport(
      deleted: deleted,
      alreadyGone: alreadyGone,
      keptByReference: keptByReference,
      waitingGrace: waitingGrace,
      failed: failed,
    );
  }
}
