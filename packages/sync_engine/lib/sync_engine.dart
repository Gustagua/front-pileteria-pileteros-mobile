/// Motor de sincronización del mobile de pileteros: el motor (núcleo portado
/// de Colportores), el modelo de trabajo y los puertos.
///
/// Dart puro: no importa Flutter ni nada de la app. Todo lo que toca el mundo
/// exterior (disco, red, hora, sesión, pantalla) entra por un puerto; cada
/// puerto tiene una implementación real en la app y un doble en memoria en
/// `package:sync_engine/testing.dart`.
library;

export 'src/engine/retry_backoff.dart';
export 'src/engine/sync_engine.dart';
export 'src/engine/sync_outcome.dart';
export 'src/model/job.dart';
export 'src/model/job_result.dart';
export 'src/model/progress.dart';
export 'src/ports/clock.dart';
export 'src/ports/cycle_task.dart';
export 'src/ports/connectivity.dart';
export 'src/ports/job_store.dart';
export 'src/ports/job_transport.dart';
export 'src/ports/photo_upload_policy.dart';
export 'src/ports/progress_port.dart';
export 'src/ports/session.dart';
export 'src/ports/trigger_port.dart';
export 'src/triggers/network_trigger_bridge.dart';
export 'src/uuid_v7.dart';
