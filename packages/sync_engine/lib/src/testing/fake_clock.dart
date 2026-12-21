import '../ports/clock.dart';

/// Reloj de tests: la hora solo avanza cuando el test lo dice.
final class FakeClock implements SyncClock {
  FakeClock([DateTime? start])
      : _now = (start ?? DateTime.utc(2026, 12, 20, 12)).toUtc();

  DateTime _now;
  final List<_FakeTask> _tasks = [];

  @override
  DateTime now() => _now;

  @override
  ScheduledTask schedule(Duration after, void Function() action) {
    final task = _FakeTask(_now.add(after.isNegative ? Duration.zero : after), action);
    _tasks.add(task);
    return task;
  }

  /// Cuántas esperas siguen activas.
  int get pendingTasks => _tasks.where((t) => t.isActive).length;

  /// Cuándo corre la próxima espera activa, o `null` si no hay.
  DateTime? get nextTaskAt {
    final active = _tasks.where((t) => t.isActive).toList()
      ..sort((a, b) => a.at.compareTo(b.at));
    return active.isEmpty ? null : active.first.at;
  }

  /// Atrasa la hora [by], como cuando el teléfono vuelve a la hora automática.
  /// No corre ninguna espera. Las ya armadas siguen faltando lo mismo (un
  /// temporizador real cuenta tiempo transcurrido, no mira la hora del
  /// teléfono): su hora de vencimiento retrocede igual que el reloj. Lo que sí
  /// queda desfasado son las horas absolutas que se guardaron, como la
  /// próxima espera de un trabajo.
  void rewind(Duration by) {
    _now = _now.subtract(by);
    for (final task in _tasks) {
      if (task.isActive) task.at = task.at.subtract(by);
    }
  }

  /// Avanza la hora [by] y corre, en orden y a la hora que les toca, las
  /// esperas que vencen. Una espera que programa otra dentro del plazo también
  /// corre.
  void advance(Duration by) {
    final target = _now.add(by);
    while (true) {
      final due = _tasks.where((t) => t.isActive && !t.at.isAfter(target)).toList()
        ..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) break;
      final task = due.first;
      if (task.at.isAfter(_now)) _now = task.at;
      task.run();
    }
    _now = target;
    _tasks.removeWhere((t) => !t.isActive);
  }
}

final class _FakeTask implements ScheduledTask {
  _FakeTask(this.at, this._action);

  DateTime at;
  final void Function() _action;
  bool _active = true;

  @override
  bool get isActive => _active;

  @override
  void cancel() => _active = false;

  void run() {
    _active = false;
    _action();
  }
}
