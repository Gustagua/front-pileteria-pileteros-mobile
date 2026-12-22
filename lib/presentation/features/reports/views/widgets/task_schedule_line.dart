import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

/// Línea de estado y frecuencia programada de una tarea del reporte.
///
/// Junta lo que dice cuándo toca ("Atrasada 3 días", "Hoy", "✓ Realizada hoy")
/// con cómo se repite ("Semanal (Lun-Mié)", "Cada 3 días"). Si la tarea no
/// tiene programación, no dibuja nada. Recibe los textos ya armados: no lee
/// servicios.
class TaskScheduleLine extends StatelessWidget {
  const TaskScheduleLine({
    super.key,
    this.schedulingInfo,
    this.frequencyInfo,
    this.isOverdue = false,
    this.isCompletedToday = false,
  });

  /// Cuándo toca la tarea (ver `TaskSchedulingService.getProximaFechaDisplay`).
  final String? schedulingInfo;

  /// Cómo se repite (ver `TaskSchedulingService.describeFrequency`).
  final String? frequencyInfo;

  final bool isOverdue;
  final bool isCompletedToday;

  /// El texto que se muestra, o null si no hay nada que decir.
  String? get text {
    final parts = <String>[
      if (schedulingInfo != null && schedulingInfo!.isNotEmpty) schedulingInfo!,
      if (frequencyInfo != null && frequencyInfo!.isNotEmpty) frequencyInfo!,
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final line = text;
    if (line == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    return Text(
      line,
      style: theme.textTheme.bodySmall?.copyWith(
        color: isOverdue
            ? GustaguaColors.error
            : isCompletedToday
            ? GustaguaColors.success
            : theme.colorScheme.onSurfaceVariant,
        fontWeight: (isOverdue || isCompletedToday) ? FontWeight.w600 : null,
      ),
    );
  }
}
