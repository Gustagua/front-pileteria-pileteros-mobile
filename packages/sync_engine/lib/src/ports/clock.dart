import 'dart:async';

/// Una espera programada que se puede cancelar.
abstract interface class ScheduledTask {
  /// `true` mientras no corrió ni se canceló.
  bool get isActive;

  void cancel();
}

/// La hora y las esperas. Con un doble, los tests no esperan de verdad.
abstract interface class SyncClock {
  /// La hora actual, en UTC.
  DateTime now();

  /// Corre [action] una vez, después de [after]. Con una espera no positiva,
  /// corre en la próxima vuelta del bucle de eventos.
  ScheduledTask schedule(Duration after, void Function() action);
}

/// El reloj real.
final class SystemClock implements SyncClock {
  const SystemClock();

  @override
  DateTime now() => DateTime.now().toUtc();

  @override
  ScheduledTask schedule(Duration after, void Function() action) {
    final task = _TimerTask();
    task._timer = Timer(after, () {
      task._done = true;
      action();
    });
    return task;
  }
}

final class _TimerTask implements ScheduledTask {
  Timer? _timer;
  bool _done = false;

  @override
  bool get isActive => !_done && (_timer?.isActive ?? false);

  @override
  void cancel() {
    _timer?.cancel();
    _done = true;
  }
}
