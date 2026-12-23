// lib/infra/sync/measurement/sync_measurement_recorder.dart
//
// Medición de la sincronización (SYNC-34, mobile#41). Anota, sin datos
// personales, tres cosas que sirven para decidir la fase 2 de iOS y si hace
// falta la subida por partes (informe de sincronización, §5.6 y §8.5):
//
// - cuánto pesa cada foto y cuánto tarda desde que se sacó hasta que el
//   servidor la confirmó;
// - los trabajos que el servidor dejó inválidos (tipo, código y antigüedad);
// - cuánto hace que espera lo más viejo de la cola.
//
// Las muestras se juntan en memoria y salen **agrupadas** en pocos eventos
// (uno por tipo cada vez que se vacía el ciclo, se sale de la app o se juntan
// [flushThreshold]), para no gastar el cupo de eventos de Sentry con uno por
// foto. Si la app se cierra antes de que salgan, las muestras pendientes se
// pierden: es una medición, no un registro de lo enviado.
//
// Qué NO sale nunca: rutas ni nombres de archivo, ids de reportes o de fotos,
// el mensaje del error (puede nombrar datos del cliente) ni nada del contenido
// del reporte. El ID de la cuenta lo agrega el reporter, igual que en los
// errores.

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

import '../../crash_reporting/crash_reporter.dart';
import '../adapters/photo_job_payload.dart';
import '../adapters/photo_replacement.dart';

/// Nombre del evento con las fotos que el servidor confirmó.
const String syncMeasurePhotosEvent = 'sync_fotos_subidas';

/// Nombre del evento con los trabajos que el servidor dejó inválidos.
const String syncMeasureInvalidEvent = 'sync_trabajos_invalidos';

/// Nombre del evento con el estado de la cola (antigüedad de lo pendiente).
const String syncMeasureQueueEvent = 'sync_estado_de_la_cola';

/// Cuánto puede esperar lo más viejo de la cola antes de marcarse como tal
/// (informe §5.4: «más de 24 horas de antigüedad»).
const Duration syncQueueStaleAfter = Duration(hours: 24);

final class SyncMeasurementRecorder {
  SyncMeasurementRecorder({
    required CrashReporter reporter,
    required JobStore store,
    required String? Function() currentUserId,
    SyncClock clock = const SystemClock(),
    LoggerPort logger = const NullLogger(),
    this.flushThreshold = 20,
    this.queueSnapshotMinInterval = const Duration(hours: 1),
  }) : _reporter = reporter,
       _store = store,
       _currentUserId = currentUserId,
       _clock = clock,
       _logger = logger;

  final CrashReporter _reporter;
  final JobStore _store;
  final String? Function() _currentUserId;
  final SyncClock _clock;
  final LoggerPort _logger;

  /// Cuántas muestras de un tipo juntan antes de salir sin esperar al cierre
  /// del ciclo.
  final int flushThreshold;

  /// Cada cuánto como mucho se informa el estado de la cola.
  final Duration queueSnapshotMinInterval;

  final List<Map<String, Object?>> _photos = [];
  final List<Map<String, Object?>> _invalid = [];
  DateTime? _lastQueueSnapshotAt;

  /// El servidor confirmó [job], que es una foto subida. Las fotos que solo se
  /// descartan (no hay nada que subir) no se miden.
  ///
  /// Nunca lanza.
  void photoConfirmed(SyncJob job) {
    if (!_reporter.isEnabled || job.type != JobType.photo) return;
    try {
      final payload = PhotoJobPayload.fromJson(job.payload);
      if (payload.discard || payload.bytes <= 0) return;
      // La original ya había llegado: esta no se subió (mobile#147).
      if (job.result?['estado'] == originalArrivedState) return;
      final confirmedAt = job.finishedAt ?? _clock.now();
      final capturedAt = payload.capturedAt;
      _photos.add({
        'bytes': payload.bytes,
        if (capturedAt != null)
          'captura_a_confirmacion_s': _seconds(confirmedAt, capturedAt),
        'encolado_a_confirmacion_s': _seconds(confirmedAt, job.createdAt),
        'intentos': job.attempts,
      });
      if (_photos.length >= flushThreshold) _emitPhotos();
    } on Object catch (error) {
      _logFailure('photo', error);
    }
  }

  /// El servidor dejó [job] inválido. Va el código del error, nunca su
  /// mensaje.
  ///
  /// Nunca lanza.
  void jobInvalid(SyncJob job) {
    if (!_reporter.isEnabled) return;
    try {
      _invalid.add({
        'tipo': job.type.wireName,
        'codigo': job.lastError?.code ?? 'sin_codigo',
        'intentos': job.attempts,
        'edad_s': _seconds(_clock.now(), job.createdAt),
        if (job.sizeBytes > 0) 'bytes': job.sizeBytes,
      });
      if (_invalid.length >= flushThreshold) _emitInvalid();
    } on Object catch (error) {
      _logFailure('invalid', error);
    }
  }

  /// Saca lo que se juntó. Se llama al cerrar el ciclo y al salir de la app.
  ///
  /// Nunca lanza.
  Future<void> flush() async {
    try {
      _emitPhotos();
      _emitInvalid();
    } on Object catch (error) {
      _logFailure('flush', error);
    }
  }

  /// Informa cuánto hace que espera lo más viejo de la cola del usuario actual
  /// y cuánto hay pendiente. No dice nada si no hay nada pendiente ni inválido,
  /// y no se repite antes de [queueSnapshotMinInterval] (salvo con [force]).
  ///
  /// Nunca lanza.
  Future<void> queueSnapshot({bool force = false}) async {
    if (!_reporter.isEnabled) return;
    try {
      final owner = _currentUserId();
      if (owner == null) return;
      final now = _clock.now();
      final last = _lastQueueSnapshotAt;
      if (!force &&
          last != null &&
          now.difference(last) < queueSnapshotMinInterval) {
        return;
      }

      var pending = 0;
      var invalid = 0;
      var pendingPhotos = 0;
      var pendingBytes = 0;
      SyncJob? oldest;
      DateTime? oldestInvalid;
      for (final job in await _store.list(ownerId: owner)) {
        switch (job.state) {
          case JobState.pending || JobState.inFlight:
            pending++;
            if (job.lane == JobLane.photos) pendingPhotos++;
            pendingBytes += job.sizeBytes;
            if (oldest == null || job.createdAt.isBefore(oldest.createdAt)) {
              oldest = job;
            }
          case JobState.invalid:
            invalid++;
            if (oldestInvalid == null ||
                job.createdAt.isBefore(oldestInvalid)) {
              oldestInvalid = job.createdAt;
            }
          case JobState.done:
            break;
        }
      }
      if (pending == 0 && invalid == 0) return;

      _lastQueueSnapshotAt = now;
      final oldestAge = oldest == null
          ? null
          : now.difference(oldest.createdAt);
      _send(syncMeasureQueueEvent, {
        'pendientes': pending,
        'invalidos': invalid,
        'fotos_pendientes': pendingPhotos,
        'bytes_pendientes': pendingBytes,
        if (oldest != null) ...{
          'mas_antiguo_s': oldestAge!.inSeconds < 0 ? 0 : oldestAge.inSeconds,
          'mas_antiguo_tipo': oldest.type.wireName,
          'mas_antiguo_intentos': oldest.attempts,
          'mas_antiguo_supera_24h': oldestAge >= syncQueueStaleAfter,
        },
        if (oldestInvalid != null)
          'invalido_mas_antiguo_s': _seconds(now, oldestInvalid),
      });
    } on Object catch (error) {
      _logFailure('queue', error);
    }
  }

  void _emitPhotos() {
    if (_photos.isEmpty) return;
    final samples = List<Map<String, Object?>>.of(_photos);
    _photos.clear();
    var maxBytes = 0;
    var maxSeconds = 0;
    for (final sample in samples) {
      final bytes = sample['bytes']! as int;
      final seconds =
          (sample['captura_a_confirmacion_s'] ??
                  sample['encolado_a_confirmacion_s'])!
              as int;
      if (bytes > maxBytes) maxBytes = bytes;
      if (seconds > maxSeconds) maxSeconds = seconds;
    }
    _send(syncMeasurePhotosEvent, {
      'cantidad': samples.length,
      'bytes_maximo': maxBytes,
      'segundos_maximo': maxSeconds,
      'fotos': samples,
    });
  }

  void _emitInvalid() {
    if (_invalid.isEmpty) return;
    final samples = List<Map<String, Object?>>.of(_invalid);
    _invalid.clear();
    _send(syncMeasureInvalidEvent, {
      'cantidad': samples.length,
      'trabajos': samples,
    });
  }

  void _send(String name, Map<String, Object?> data) {
    _logger.info('Medición de sincronización', ctx: {'event': name, ...data});
    _reporter.captureMeasurement(name, ctx: data);
  }

  void _logFailure(String what, Object error) {
    _logger.warn(
      'Medición de sincronización: no se pudo anotar',
      ctx: {
        'event': 'sync_measurement_failed',
        'what': what,
        'error': error.toString(),
      },
    );
  }

  /// Segundos entre [from] y [to], sin bajar de cero (el reloj del teléfono
  /// puede retroceder).
  static int _seconds(DateTime to, DateTime from) {
    final seconds = to.difference(from).inSeconds;
    return seconds < 0 ? 0 : seconds;
  }
}
