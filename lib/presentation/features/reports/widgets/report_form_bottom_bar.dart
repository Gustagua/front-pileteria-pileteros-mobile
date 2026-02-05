import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../viewmodels/report_form_viewmodel.dart';

/// Barra inferior del formulario de reporte.
///
/// Incluye botones de Descartar y Guardar Reporte.
class ReportFormBottomBar extends StatelessWidget {
  const ReportFormBottomBar({
    super.key,
    required this.viewModel,
    required this.onDiscard,
    required this.onSubmit,
  });

  final ReportFormViewModel viewModel;
  final VoidCallback onDiscard;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (viewModel.state == ReportFormState.submitted) {
      return const SizedBox.shrink();
    }

    return Container(
      padding: EdgeInsets.only(
        left: GustaguaSpacing.md,
        right: GustaguaSpacing.md,
        bottom: MediaQuery.of(context).padding.bottom + GustaguaSpacing.md,
        top: GustaguaSpacing.md,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 8,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Row(
        children: [
          // Botón Descartar
          Expanded(
            child: OutlinedButton(
              onPressed: viewModel.isSaving || viewModel.isSubmitting
                  ? null
                  : onDiscard,
              child: const Text('Descartar'),
            ),
          ),
          const SizedBox(width: GustaguaSpacing.md),
          // Botón Guardar Reporte (enviar)
          Expanded(
            child: AdaptiveButton(
              text: 'Guardar Reporte',
              onPressed: viewModel.canSubmit && !viewModel.isSubmitting
                  ? onSubmit
                  : null,
              isLoading: viewModel.isSubmitting,
            ),
          ),
        ],
      ),
    );
  }
}
