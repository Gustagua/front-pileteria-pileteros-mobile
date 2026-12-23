import 'package:gustagua_core/gustagua_core.dart'
    show TareaPiscina, TaskSchedule, TipoFrecuencia, argentinaDay;

/// Clasificación de una tarea según cuándo toca.
enum TaskClassification {
  /// Tarea atrasada - debió ejecutarse pero no se hizo.
  overdue,

  /// Tarea programada para hoy (aún no realizada).
  today,

  /// Tarea ya completada hoy - mostrar en opcionales como "✓ Realizada hoy".
  completedToday,

  /// Tarea programada para los próximos días.
  upcoming,

  /// Tarea sin programación o no aplica aún.
  optional,
}

/// Cómo se muestran las tareas programadas en el reporte: grupos, orden y
/// textos.
///
/// No calcula vencimientos ni atrasos: eso es de [TaskSchedule]
/// (`gustagua_core`), la única fuente en Dart. El día que se muestra es el
/// del vencimiento (`TaskSchedule.dueDate`).
///
/// «Hoy» y la última ejecución son **días de Argentina** ([argentinaDay],
/// decisión de Cristian del 22/12/2026), esté el teléfono en la zona que esté:
/// la app dice el mismo número que los avisos del servidor. Los métodos reciben
/// el instante de ahora (`DateTime.now()`) y lo pasan a ese día acá adentro.
class TaskSchedulePresenter {
  const TaskSchedulePresenter();

  /// Clasifica una tarea según cuándo toca en el instante [now].
  TaskClassification classify(TareaPiscina tarea, DateTime now) {
    // Sin programación o inactiva: opcional.
    if (!tarea.tieneProgramacion || !tarea.activo) {
      return TaskClassification.optional;
    }

    final today = argentinaDay(now);
    final lastExecution = tarea.ultimaEjecucion;
    if (lastExecution != null &&
        _daysBetween(argentinaDay(lastExecution), today) == 0) {
      return TaskClassification.completedToday;
    }

    final schedule = TaskSchedule.fromTareaPiscina(tarea);
    // Incluye la que nunca se hizo.
    if (schedule.isOverdueOn(today)) return TaskClassification.overdue;

    final dueDate = schedule.dueDate;
    if (dueDate == null) return TaskClassification.optional;

    final days = _daysBetween(today, dueDate);
    if (days <= 0) return TaskClassification.today;
    // Próximos 7 días = upcoming, después = optional
    return days <= 7
        ? TaskClassification.upcoming
        : TaskClassification.optional;
  }

  /// Texto de cuándo toca la tarea.
  ///
  /// - "Atrasada 3 días"
  /// - "Nunca realizada" (atrasada, sin número de días)
  /// - "Hoy"
  /// - "✓ Realizada hoy"
  /// - "Mañana"
  /// - "En 3 días"
  /// - null si no tiene programación
  String? describeDueDate(TareaPiscina tarea, DateTime now) {
    final schedule = TaskSchedule.fromTareaPiscina(tarea);
    final today = argentinaDay(now);

    switch (classify(tarea, now)) {
      case TaskClassification.overdue:
        if (schedule.overdueOn(today)!.isNeverDone) return 'Nunca realizada';
        final days = schedule.daysOverdueOn(today);
        return days == 1 ? 'Atrasada 1 día' : 'Atrasada $days días';

      case TaskClassification.today:
        return 'Hoy';

      case TaskClassification.completedToday:
        return '✓ Realizada hoy';

      case TaskClassification.upcoming:
        final days = _daysBetween(today, schedule.dueDate!);
        return days == 1 ? 'Mañana' : 'En $days días';

      case TaskClassification.optional:
        return null;
    }
  }

  /// Agrupa las tareas por clasificación y las ordena dentro de cada grupo:
  /// por prioridad y, entre las atrasadas, las nunca realizadas primero y
  /// después las de más días de atraso.
  Map<TaskClassification, List<TareaPiscina>> groupByClassification(
    List<TareaPiscina> tareas,
    DateTime now,
  ) {
    final today = argentinaDay(now);
    final groups = <TaskClassification, List<TareaPiscina>>{
      for (final classification in TaskClassification.values)
        classification: [],
    };

    for (final tarea in tareas) {
      groups[classify(tarea, now)]!.add(tarea);
    }

    for (final entry in groups.entries) {
      entry.value.sort((a, b) {
        // Primero por prioridad (null al final)
        final priorityA = a.prioridad ?? 999;
        final priorityB = b.prioridad ?? 999;
        if (priorityA != priorityB) return priorityA.compareTo(priorityB);

        if (entry.key != TaskClassification.overdue) return 0;

        final overdueA = TaskSchedule.fromTareaPiscina(a).overdueOn(today)!;
        final overdueB = TaskSchedule.fromTareaPiscina(b).overdueOn(today)!;
        if (overdueA.isNeverDone != overdueB.isNeverDone) {
          return overdueA.isNeverDone ? -1 : 1;
        }
        return (overdueB.days ?? 0).compareTo(overdueA.days ?? 0);
      });
    }

    return groups;
  }

  /// Describe la frecuencia de una tarea en texto legible.
  ///
  /// Ejemplos: "Diaria", "Semanal (Lun-Mié-Vie)", "Cada 3 días",
  /// "Cada semana (Lun)", "Mensual (día 15)". Devuelve null si la tarea no
  /// tiene frecuencia programada (es opcional).
  ///
  /// Un intervalo de 1 (o un dato inválido, menor a 1) se dice en singular:
  /// "Cada día", no "Cada 1 días".
  String? describeFrequency(TareaPiscina tarea) {
    if (tarea.tipoFrecuencia == null) return null;

    switch (tarea.tipoFrecuencia!) {
      case TipoFrecuencia.diaria:
        return 'Diaria';
      case TipoFrecuencia.semanal:
        final dias = _formatDiasSemana(tarea.diasSemana);
        return dias != null ? 'Semanal ($dias)' : 'Semanal';
      case TipoFrecuencia.bisemanal:
        final dias = _formatDiasSemana(tarea.diasSemana);
        return dias != null ? 'Bisemanal ($dias)' : 'Bisemanal';
      case TipoFrecuencia.mensual:
        final dia = tarea.diaDelMes;
        return dia != null ? 'Mensual (día $dia)' : 'Mensual';
      case TipoFrecuencia.cadaXDias:
        return _cadaN(tarea.intervalo, 'día', 'días');
      case TipoFrecuencia.cadaXSemanas:
        final dias = _formatDiasSemana(tarea.diasSemana);
        final base = _cadaN(tarea.intervalo, 'semana', 'semanas');
        return dias != null ? '$base ($dias)' : base;
      case TipoFrecuencia.cadaXMeses:
        final dia = tarea.diaDelMes;
        final base = _cadaN(tarea.intervalo, 'mes', 'meses');
        return dia != null ? '$base (día $dia)' : base;
    }
  }

  /// "Cada día" / "Cada 3 días": el intervalo 1 va en singular.
  String _cadaN(int intervalo, String singular, String plural) =>
      intervalo <= 1 ? 'Cada $singular' : 'Cada $intervalo $plural';

  /// Formatea los días de la semana como texto corto.
  /// [0=Dom, 1=Lun, 2=Mar, 3=Mié, 4=Jue, 5=Vie, 6=Sáb]
  String? _formatDiasSemana(List<int>? dias) {
    if (dias == null || dias.isEmpty) return null;

    const nombres = ['Dom', 'Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb'];
    // La semana se lee de lunes a domingo: el domingo (0) va al final.
    final sorted = [...dias]..sort((a, b) => (a % 7 + 6) % 7 - (b % 7 + 6) % 7);
    return sorted.map((d) => nombres[d % 7]).join('-');
  }

  /// Días de calendario de [from] a [to], sin hora y en UTC para que un cambio
  /// de hora no acorte ni alargue un día.
  int _daysBetween(DateTime from, DateTime to) => DateTime.utc(
    to.year,
    to.month,
    to.day,
  ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
}
