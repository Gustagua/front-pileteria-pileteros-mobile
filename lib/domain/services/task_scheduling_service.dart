import 'package:gustagua_core/gustagua_core.dart';

/// Clasificación de una tarea según su estado de scheduling.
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

/// Servicio para clasificar y gestionar tareas programadas.
///
/// Determina qué tareas están atrasadas, cuáles tocan hoy, y cuáles
/// están próximas según su configuración de frecuencia.
class TaskSchedulingService {
  /// Clasifica una tarea según su estado de scheduling.
  TaskClassification classify(TareaPiscina tarea, DateTime now) {
    // Si no tiene programación, es opcional
    if (!tarea.tieneProgramacion) {
      return TaskClassification.optional;
    }

    // Si no está activa, es opcional
    if (!tarea.activo) {
      return TaskClassification.optional;
    }

    final today = DateTime(now.year, now.month, now.day);
    
    // Verificar si fue completada hoy
    if (tarea.ultimaEjecucion != null) {
      final lastExecDay = DateTime(
        tarea.ultimaEjecucion!.year,
        tarea.ultimaEjecucion!.month,
        tarea.ultimaEjecucion!.day,
      );
      if (lastExecDay.isAtSameMomentAs(today)) {
        return TaskClassification.completedToday;
      }
    }

    // Nunca hecha = atrasada, sin número de días (mismo criterio que el
    // servidor y que el dashboard de supervisores: «Nunca realizada»).
    if (isNeverDone(tarea)) {
      return TaskClassification.overdue;
    }

    // Atrasada = ya pasó el día en que vencía (mismo criterio que el servidor).
    if (getDaysOverdue(tarea, now) >= 1) {
      return TaskClassification.overdue;
    }

    final nextDue = getNextDueDate(tarea, now);
    if (nextDue == null) {
      return TaskClassification.optional;
    }

    final dueDay = DateTime(nextDue.year, nextDue.month, nextDue.day);

    if (!dueDay.isAfter(today)) {
      return TaskClassification.today;
    } else {
      // Próximos 7 días = upcoming, después = optional
      final diff = dueDay.difference(today).inDays;
      return diff <= 7 ? TaskClassification.upcoming : TaskClassification.optional;
    }
  }

  /// Una tarea programada, activa y sin ninguna ejecución registrada.
  ///
  /// Está atrasada ([classify]) pero no tiene vencimiento: no se le cuentan
  /// días de atraso ([getDaysOverdue] devuelve 0) y se muestra como
  /// «Nunca realizada».
  bool isNeverDone(TareaPiscina tarea) =>
      tarea.tieneProgramacion && tarea.activo && tarea.ultimaEjecucion == null;

  /// Determina si la tarea está atrasada.
  bool isOverdue(TareaPiscina tarea, DateTime now) {
    return classify(tarea, now) == TaskClassification.overdue;
  }

  /// Determina si la tarea toca hoy.
  bool isDueToday(TareaPiscina tarea, DateTime now) {
    return classify(tarea, now) == TaskClassification.today;
  }

  /// Calcula la próxima fecha de ejecución.
  /// 
  /// Si nunca se ejecutó, retorna la fecha actual (debería haberse hecho; en
  /// [classify] esa tarea ya está atrasada y no llega a usar esta fecha).
  /// Si ya se ejecutó, es el día en que vence ([getDueDate]) y, si la tarea
  /// tiene días específicos de la semana, el primero de ellos desde ahí.
  DateTime? getNextDueDate(TareaPiscina tarea, DateTime from) {
    if (!tarea.tieneProgramacion || tarea.tipoFrecuencia == null) {
      return null;
    }

    // Si nunca se ejecutó, toca "hoy" (o desde el inicio)
    if (tarea.ultimaEjecucion == null) {
      return _findNextValidDay(tarea, from);
    }

    return _findNextValidDay(tarea, getDueDate(tarea)!);
  }

  /// Día (sin hora) en que vence la tarea: última ejecución + período.
  ///
  /// Es el mismo vencimiento que usa el servidor para avisar
  /// (`pileteria.get_tareas_atrasadas()`, backend-supabase#82):
  ///
  /// - `diaria`: +1 día; `semanal`: +7 días;
  /// - `cadaXDias`: +`intervalo` días; `cadaXSemanas`: +`intervalo` × 7;
  /// - `bisemanal` (deprecada): +`intervalo` × 14;
  /// - `mensual`: +1 mes; `cadaXMeses`: +`intervalo` meses (si el mes de
  ///   llegada no tiene ese día, vence el último, como Postgres).
  ///
  /// Los días de la semana y del mes de la tarea no cambian cuándo vence.
  /// Devuelve null si no tiene frecuencia o si nunca se ejecutó.
  DateTime? getDueDate(TareaPiscina tarea) {
    final tipo = tarea.tipoFrecuencia;
    final ultima = tarea.ultimaEjecucion;
    if (!tarea.tieneProgramacion || tipo == null || ultima == null) {
      return null;
    }

    final intervalo = tarea.intervalo;
    switch (tipo) {
      case TipoFrecuencia.diaria:
        return _addDays(ultima, 1);
      case TipoFrecuencia.semanal:
        return _addDays(ultima, 7);
      case TipoFrecuencia.bisemanal:
        return _addDays(ultima, 14 * intervalo);
      case TipoFrecuencia.cadaXDias:
        return _addDays(ultima, intervalo);
      case TipoFrecuencia.cadaXSemanas:
        return _addDays(ultima, 7 * intervalo);
      case TipoFrecuencia.mensual:
        return _addMonths(ultima, 1);
      case TipoFrecuencia.cadaXMeses:
        return _addMonths(ultima, intervalo);
    }
  }

  /// Suma días de calendario (sin hora, sin corrimientos por cambio de hora).
  DateTime _addDays(DateTime date, int days) =>
      DateTime(date.year, date.month, date.day + days);

  /// Suma meses de calendario; si el mes de llegada no tiene ese día, toma el
  /// último (31 de enero + 1 mes = 28 o 29 de febrero).
  DateTime _addMonths(DateTime date, int months) {
    final firstOfTarget = DateTime(date.year, date.month + months);
    final lastDay = DateTime(firstOfTarget.year, firstOfTarget.month + 1, 0).day;
    return DateTime(
      firstOfTarget.year,
      firstOfTarget.month,
      date.day < lastDay ? date.day : lastDay,
    );
  }

  /// Encuentra el próximo día válido según diasSemana.
  DateTime _findNextValidDay(TareaPiscina tarea, DateTime from) {
    final dias = tarea.diasSemana;
    
    // Si no tiene días específicos, cualquier día es válido
    if (dias == null || dias.isEmpty) {
      return from;
    }

    // Buscar el próximo día válido (máximo 7 días)
    for (var i = 0; i < 7; i++) {
      final candidate = from.add(Duration(days: i));
      final weekday = candidate.weekday % 7; // 0=domingo en nuestro formato
      if (dias.contains(weekday)) {
        return candidate;
      }
    }

    // Si no encontró, retornar from (no debería pasar)
    return from;
  }

  /// Calcula los días de atraso de una tarea: los días pasados desde que
  /// venció, es decir `hoy − (última ejecución + período)` ([getDueDate]).
  ///
  /// Es el mismo número que usa el servidor para avisar (`dias_atraso`):
  /// una semanal hecha hace 8 días tiene 1; una diaria hecha ayer, 0; hecha
  /// anteayer, 1. Retorna 0 si no está atrasada, si no tiene programación, si
  /// está inactiva o si nunca se ejecutó (sin vencimiento que contar: no se
  /// inventa un número, ni el 999 del servidor; ver [isNeverDone]).
  int getDaysOverdue(TareaPiscina tarea, DateTime now) {
    if (!tarea.tieneProgramacion || !tarea.activo) return 0;

    final dueDay = getDueDate(tarea);
    if (dueDay == null) return 0;

    // Diferencia entre días de calendario, en UTC para que un cambio de hora
    // no acorte ni alargue un día.
    final today = DateTime.utc(now.year, now.month, now.day);
    final due = DateTime.utc(dueDay.year, dueDay.month, dueDay.day);
    final days = today.difference(due).inDays;
    return days > 0 ? days : 0;
  }

  /// Obtiene texto descriptivo de próxima ejecución.
  /// 
  /// - "Atrasada 3 días"
  /// - "Nunca realizada" (atrasada, sin número de días)
  /// - "Hoy"
  /// - "✓ Realizada hoy"
  /// - "Mañana"
  /// - "En 3 días"
  /// - null si no tiene programación
  String? getProximaFechaDisplay(TareaPiscina tarea, DateTime now) {
    final classification = classify(tarea, now);

    switch (classification) {
      case TaskClassification.overdue:
        if (isNeverDone(tarea)) return 'Nunca realizada';
        final days = getDaysOverdue(tarea, now);
        if (days <= 0) return 'Atrasada'; // Fallback si el cálculo falla
        return days == 1 ? 'Atrasada 1 día' : 'Atrasada $days días';

      case TaskClassification.today:
        return 'Hoy';

      case TaskClassification.completedToday:
        return '✓ Realizada hoy';

      case TaskClassification.upcoming:
        final nextDue = getNextDueDate(tarea, now);
        if (nextDue == null) return null;
        
        final today = DateTime(now.year, now.month, now.day);
        final dueDay = DateTime(nextDue.year, nextDue.month, nextDue.day);
        final diff = dueDay.difference(today).inDays;
        
        if (diff == 1) return 'Mañana';
        return 'En $diff días';

      case TaskClassification.optional:
        return null;
    }
  }

  /// Agrupa y ordena tareas por clasificación.
  /// 
  /// Retorna un mapa con listas ordenadas por prioridad dentro de cada grupo.
  /// Las tareas completedToday se incluyen en optional.
  Map<TaskClassification, List<TareaPiscina>> groupByClassification(
    List<TareaPiscina> tareas,
    DateTime now,
  ) {
    final groups = <TaskClassification, List<TareaPiscina>>{
      TaskClassification.overdue: [],
      TaskClassification.today: [],
      TaskClassification.completedToday: [], // Nuevo grupo
      TaskClassification.upcoming: [],
      TaskClassification.optional: [],
    };

    for (final tarea in tareas) {
      final classification = classify(tarea, now);
      groups[classification]!.add(tarea);
    }

    // Ordenar cada grupo por prioridad (menor primero) y luego por días de atraso
    for (final classification in groups.keys) {
      groups[classification]!.sort((a, b) {
        // Primero por prioridad (null al final)
        final priorityA = a.prioridad ?? 999;
        final priorityB = b.prioridad ?? 999;
        if (priorityA != priorityB) return priorityA.compareTo(priorityB);

        // Para atrasadas, las nunca realizadas primero y después por días de
        // atraso (más atrasada primero)
        if (classification == TaskClassification.overdue) {
          final neverA = isNeverDone(a);
          final neverB = isNeverDone(b);
          if (neverA != neverB) return neverA ? -1 : 1;
          final daysA = getDaysOverdue(a, now);
          final daysB = getDaysOverdue(b, now);
          return daysB.compareTo(daysA);
        }

        return 0;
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
}
