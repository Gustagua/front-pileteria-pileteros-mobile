// lib/infra/sync/measurement/sync_measurement_task.dart
//
// Lo que la medición hace al cerrar cada ciclo del motor (SYNC-34): saca las
// muestras juntadas y, como mucho una vez por hora, informa cuánto espera lo
// más viejo de la cola. Corre como [SyncCycleTask], después de subir.

import 'package:sync_engine/sync_engine.dart';

import 'sync_measurement_recorder.dart';

final class SyncMeasurementTask implements SyncCycleTask {
  SyncMeasurementTask(this._recorder);

  final SyncMeasurementRecorder _recorder;

  @override
  Future<void> run(SyncCycleContext context) async {
    await _recorder.flush();
    await _recorder.queueSnapshot();
  }
}
