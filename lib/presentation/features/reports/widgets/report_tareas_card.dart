import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../viewmodels/report_form_viewmodel.dart';

/// Card de tareas realizadas para el formulario de reporte.
///
/// Muestra tareas agrupadas en:
/// - Atrasadas (con estilo de error)
/// - Programadas para hoy (con estilo primario)
/// - Opcionales (incluye completadas hoy con estilo de éxito)
class ReportTareasCard extends StatelessWidget {
  const ReportTareasCard({
    super.key,
    required this.viewModel,
  });

  final ReportFormViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    
    if (viewModel.tareas.isEmpty) {
      return const SizedBox.shrink();
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.checklist, color: GustaguaColors.primaryCyan),
                const SizedBox(width: GustaguaSpacing.sm),
                Text(
                  'Tareas realizadas',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.sm),
            
            // Grupo 1: Tareas atrasadas (rojo)
            if (viewModel.tareasAtrasadas.isNotEmpty) ...[
              const _TareaGroupHeader(
                title: 'Atrasadas',
                icon: Icons.warning_amber_rounded,
                color: GustaguaColors.error,
              ),
              ...viewModel.tareasAtrasadas.map((tp) => 
                _TareaItem(
                  viewModel: viewModel,
                  tareaPiscina: tp,
                  isOverdue: true,
                ),
              ),
              const SizedBox(height: GustaguaSpacing.md),
            ],
            
            // Grupo 2: Tareas de hoy (azul)
            if (viewModel.tareasHoy.isNotEmpty) ...[
              const _TareaGroupHeader(
                title: 'Programadas para hoy',
                icon: Icons.today,
                color: GustaguaColors.primaryCyan,
              ),
              ...viewModel.tareasHoy.map((tp) => 
                _TareaItem(
                  viewModel: viewModel,
                  tareaPiscina: tp,
                  isToday: true,
                ),
              ),
              const SizedBox(height: GustaguaSpacing.md),
            ],
            
            // Grupo 3: Opcionales/Próximas (incluyendo completadas hoy)
            if (viewModel.tareasOpcionales.isNotEmpty) ...[
              _TareaGroupHeader(
                title: 'Opcionales',
                icon: Icons.list_alt,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              ...viewModel.tareasOpcionales.map((tp) {
                final isCompletedToday = viewModel.tareasCompletadasHoy.contains(tp);
                return _TareaItem(
                  viewModel: viewModel,
                  tareaPiscina: tp,
                  isCompletedToday: isCompletedToday,
                );
              }),
            ],
          ],
        ),
      ),
    );
  }
}

class _TareaGroupHeader extends StatelessWidget {
  const _TareaGroupHeader({
    required this.title,
    required this.icon,
    required this.color,
  });

  final String title;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    
    return Padding(
      padding: const EdgeInsets.only(bottom: GustaguaSpacing.xs),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: GustaguaSpacing.xs),
          Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _TareaItem extends StatelessWidget {
  const _TareaItem({
    required this.viewModel,
    required this.tareaPiscina,
    this.isOverdue = false,
    this.isToday = false,
    this.isCompletedToday = false,
  });

  final ReportFormViewModel viewModel;
  final TareaPiscina tareaPiscina;
  final bool isOverdue;
  final bool isToday;
  final bool isCompletedToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tarea = viewModel.getTareaById(tareaPiscina.tareaId);
    final schedulingInfo = viewModel.schedulingService.getProximaFechaDisplay(
      tareaPiscina,
      DateTime.now(),
    );
    
    return Container(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.xs),
      decoration: _buildDecoration(),
      child: CheckboxListTile(
        value: viewModel.isTareaCompletada(tareaPiscina.tareaId),
        onChanged: (_) => viewModel.toggleTarea(tareaPiscina.tareaId.toString()),
        title: Text(
          tarea?.nombre ?? 'Tarea ${tareaPiscina.tareaId}',
          style: _buildTitleStyle(theme),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (schedulingInfo != null)
              Text(
                schedulingInfo,
                style: _buildSubtitleStyle(theme),
              ),
            if (tarea?.descripcion != null)
              Text(
                tarea!.descripcion!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: const EdgeInsets.symmetric(horizontal: GustaguaSpacing.xs),
      ),
    );
  }

  BoxDecoration? _buildDecoration() {
    if (isOverdue) {
      return BoxDecoration(
        color: GustaguaColors.error.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(GustaguaRadius.sm),
        border: Border.all(
          color: GustaguaColors.error.withValues(alpha: 0.3),
        ),
      );
    }
    if (isToday) {
      return BoxDecoration(
        color: GustaguaColors.primaryCyan.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(GustaguaRadius.sm),
        border: Border.all(
          color: GustaguaColors.primaryCyan.withValues(alpha: 0.3),
        ),
      );
    }
    if (isCompletedToday) {
      return BoxDecoration(
        color: GustaguaColors.success.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(GustaguaRadius.sm),
        border: Border.all(
          color: GustaguaColors.success.withValues(alpha: 0.3),
        ),
      );
    }
    return null;
  }

  TextStyle? _buildTitleStyle(ThemeData theme) {
    if (isOverdue) {
      return theme.textTheme.bodyMedium?.copyWith(
        color: GustaguaColors.error,
        fontWeight: FontWeight.w600,
      );
    }
    if (isCompletedToday) {
      return theme.textTheme.bodyMedium?.copyWith(
        color: GustaguaColors.success,
        fontWeight: FontWeight.w500,
      );
    }
    return null;
  }

  TextStyle? _buildSubtitleStyle(ThemeData theme) {
    if (isOverdue) {
      return theme.textTheme.bodySmall?.copyWith(
        color: GustaguaColors.error,
        fontWeight: FontWeight.w600,
      );
    }
    if (isCompletedToday) {
      return theme.textTheme.bodySmall?.copyWith(
        color: GustaguaColors.success,
        fontWeight: FontWeight.w600,
      );
    }
    return theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
  }
}
