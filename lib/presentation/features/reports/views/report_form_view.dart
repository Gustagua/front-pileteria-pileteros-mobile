import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/report_form_viewmodel.dart';

/// Vista de formulario de reporte.
///
/// Diseño basado en la app legacy con secciones de:
/// - Información de ubicación (hotel/pileta/piletero)
/// - Mediciones (pH, cloro, sal, producción)
/// - Checklist de tareas
/// - Estado de piscina
/// - Productos usados
/// - Fotos
/// - Observaciones
class ReportFormView extends StatelessWidget {
  const ReportFormView({
    super.key,
    this.onSaved,
    this.onSubmitted,
  });

  final VoidCallback? onSaved;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<ReportFormViewModel>();

    return Scaffold(
      appBar: AppBar(
        title: Text(viewModel.isNew ? 'Nuevo Reporte' : 'Editar Reporte'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () async {
            // Guardar antes de salir si hay cambios
            if (viewModel.hasChanges) {
              await viewModel.saveDraft();
            }
            if (context.mounted) {
              Navigator.of(context).pop(viewModel.hasChanges);
            }
          },
        ),
        actions: [
          // Guardar borrador
          if (viewModel.hasChanges && !viewModel.isSaving)
            IconButton(
              icon: const Icon(Icons.save_outlined),
              onPressed: () => _saveDraft(context, viewModel),
              tooltip: 'Guardar borrador',
            ),
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () {
              // TODO: Navegar a settings
            },
          ),
        ],
      ),
      body: _buildBody(context, theme, viewModel),
      bottomNavigationBar: _buildBottomBar(context, theme, viewModel),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
  ) {
    if (viewModel.isLoading) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: GustaguaSpacing.md),
            Text('Cargando datos...'),
          ],
        ),
      );
    }

    if (viewModel.state == ReportFormState.error && viewModel.piscina == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(GustaguaSpacing.lg),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.error_outline,
                size: 64,
                color: theme.colorScheme.error,
              ),
              const SizedBox(height: GustaguaSpacing.md),
              Text(viewModel.errorMessage ?? 'Error'),
              const SizedBox(height: GustaguaSpacing.lg),
              AdaptiveButton(
                text: 'Volver',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
      );
    }

    if (viewModel.state == ReportFormState.submitted) {
      return _buildSubmittedState(context, theme);
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(GustaguaSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Error message
          if (viewModel.errorMessage != null)
            _buildErrorBanner(context, theme, viewModel),

          // Fecha y hora
          _buildDateTimeCard(context, theme),
          const SizedBox(height: GustaguaSpacing.md),

          // Info de ubicación
          _buildLocationCard(context, theme, viewModel),
          const SizedBox(height: GustaguaSpacing.md),

          // Mediciones
          _buildMedicionesCard(context, theme, viewModel),
          const SizedBox(height: GustaguaSpacing.md),

          // Checklist de tareas
          if (viewModel.tareas.isNotEmpty) ...[
            _buildTareasCard(context, theme, viewModel),
            const SizedBox(height: GustaguaSpacing.md),
          ],

          // Estado de piscina
          _buildEstadoPiscinaCard(context, theme, viewModel),
          const SizedBox(height: GustaguaSpacing.md),

          // Fotos
          _buildFotosCard(context, theme, viewModel),
          const SizedBox(height: GustaguaSpacing.md),

          // Observaciones
          _buildObservacionesCard(context, theme, viewModel),

          // Espacio para el bottom bar
          const SizedBox(height: 100),
        ],
      ),
    );
  }

  Widget _buildSubmittedState(BuildContext context, ThemeData theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.lg),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.check_circle,
              size: 80,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: GustaguaSpacing.lg),
            Text(
              '¡Reporte enviado!',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: GustaguaSpacing.sm),
            Text(
              'Se enviará cuando haya conexión',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: GustaguaSpacing.xl),
            AdaptiveButton(
              text: 'Volver',
              onPressed: () {
                onSubmitted?.call();
                Navigator.of(context).pop(true);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDateTimeCard(BuildContext context, ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Row(
          children: [
            Icon(
              Icons.schedule,
              color: GustaguaColors.primaryCyan,
              size: 24,
            ),
            const SizedBox(width: GustaguaSpacing.sm),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Fecha y Hora',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  _formatDateTime(DateTime.now()),
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationCard(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
  ) {
    final piscina = viewModel.piscina;
    if (piscina == null) return const SizedBox.shrink();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Ubicación',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: GustaguaSpacing.md),

            // Piscina
            _buildInfoField(
              context,
              theme,
              label: 'Piscina',
              value: piscina.nombre,
              icon: Icons.pool,
            ),

            if (piscina.ubicacion != null) ...[
              const SizedBox(height: GustaguaSpacing.sm),
              _buildInfoField(
                context,
                theme,
                label: 'Ubicación',
                value: piscina.ubicacion!,
                icon: Icons.location_on_outlined,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildInfoField(
    BuildContext context,
    ThemeData theme, {
    required String label,
    required String value,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.all(GustaguaSpacing.sm),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(GustaguaRadius.sm),
        border: Border.all(
          color: theme.colorScheme.outline.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: GustaguaSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMedicionesCard(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.science, color: GustaguaColors.primaryCyan),
                const SizedBox(width: GustaguaSpacing.sm),
                Text(
                  'Mediciones',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.md),

            // Si hay propiedades configuradas, mostrarlas
            if (viewModel.propiedades.isNotEmpty)
              ...viewModel.propiedades.map(
                (p) => Padding(
                  padding: const EdgeInsets.only(bottom: GustaguaSpacing.md),
                  child: _buildMedicionField(context, theme, viewModel, p),
                ),
              )
            else
              // Mediciones genéricas si no hay propiedades
              Column(
                children: [
                  _buildGenericMedicionField(
                    context,
                    theme,
                    label: 'pH',
                    hint: 'Valor ideal: 7.2 - 7.6',
                    icon: Icons.science,
                  ),
                  const SizedBox(height: GustaguaSpacing.md),
                  _buildGenericMedicionField(
                    context,
                    theme,
                    label: 'Cloro libre (ppm)',
                    hint: 'Valor ideal: 1.0 - 3.0',
                    icon: Icons.water_drop,
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMedicionField(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
    dynamic propiedad,
  ) {
    final currentValue = viewModel.getPropiedadValue(propiedad.id);

    return TextFormField(
      initialValue: currentValue?.toString(),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
      ],
      decoration: InputDecoration(
        labelText: propiedad.propiedad?.nombre ?? 'Medición',
        prefixIcon: Icon(Icons.straighten),
        suffixText: propiedad.propiedad?.unidad,
        border: const OutlineInputBorder(),
      ),
      onChanged: (text) {
        final parsed = double.tryParse(text);
        viewModel.setPropiedadValue(propiedad.id, parsed);
      },
    );
  }

  Widget _buildGenericMedicionField(
    BuildContext context,
    ThemeData theme, {
    required String label,
    required String hint,
    required IconData icon,
  }) {
    return TextFormField(
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
      ],
      decoration: InputDecoration(
        labelText: label,
        helperText: hint,
        prefixIcon: Icon(icon),
        border: const OutlineInputBorder(),
      ),
    );
  }

  Widget _buildTareasCard(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.checklist, color: GustaguaColors.primaryCyan),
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
            ...viewModel.tareas.map((tp) {
              final tarea = viewModel.getTareaById(tp.tareaId);
              return CheckboxListTile(
                value: viewModel.isTareaCompletada(tp.tareaId),
                onChanged: (_) => viewModel.toggleTarea(tp.tareaId.toString()),
                title: Text(tarea?.nombre ?? 'Tarea ${tp.tareaId}'),
                subtitle: tarea?.descripcion != null
                    ? Text(
                        tarea!.descripcion!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      )
                    : null,
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildEstadoPiscinaCard(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.water, color: GustaguaColors.primaryCyan),
                const SizedBox(width: GustaguaSpacing.sm),
                Text(
                  'Estado de la piscina',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.md),
            Wrap(
              spacing: GustaguaSpacing.sm,
              runSpacing: GustaguaSpacing.sm,
              children: [
                _buildEstadoChip(context, theme, 'Excelente', Colors.green),
                _buildEstadoChip(context, theme, 'Bueno', Colors.lightGreen),
                _buildEstadoChip(context, theme, 'Regular', Colors.orange),
                _buildEstadoChip(context, theme, 'Malo', Colors.red),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEstadoChip(
    BuildContext context,
    ThemeData theme,
    String label,
    Color color,
  ) {
    return FilterChip(
      label: Text(label),
      selected: false, // TODO: Manejar estado seleccionado
      onSelected: (selected) {
        // TODO: Actualizar estado en viewModel
      },
      selectedColor: color.withValues(alpha: 0.3),
      checkmarkColor: color,
    );
  }

  Widget _buildFotosCard(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.camera_alt, color: GustaguaColors.primaryCyan),
                const SizedBox(width: GustaguaSpacing.sm),
                Text(
                  'Fotos',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.md),

            // Botones de cámara y galería
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: viewModel.takePhoto,
                    icon: const Icon(Icons.camera_alt),
                    label: const Text('Cámara'),
                  ),
                ),
                const SizedBox(width: GustaguaSpacing.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: viewModel.pickPhoto,
                    icon: const Icon(Icons.photo_library),
                    label: const Text('Galería'),
                  ),
                ),
              ],
            ),

            // Vista previa de fotos
            if (viewModel.fotos.isNotEmpty) ...[
              const SizedBox(height: GustaguaSpacing.md),
              Text(
                'Fotos seleccionadas: ${viewModel.fotos.length}',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: GustaguaSpacing.sm),
              SizedBox(
                height: 100,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: viewModel.fotos.length,
                  itemBuilder: (context, index) {
                    final foto = viewModel.fotos[index];
                    return Padding(
                      padding: const EdgeInsets.only(right: GustaguaSpacing.sm),
                      child: Stack(
                        children: [
                          ClipRRect(
                            borderRadius:
                                BorderRadius.circular(GustaguaRadius.sm),
                            child: Image.file(
                              foto.file,
                              width: 100,
                              height: 100,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                width: 100,
                                height: 100,
                                color: theme.colorScheme.surfaceContainerHighest,
                                child: const Icon(Icons.broken_image),
                              ),
                            ),
                          ),
                          Positioned(
                            top: 4,
                            right: 4,
                            child: GestureDetector(
                              onTap: () => viewModel.removePhoto(index),
                              child: Container(
                                decoration: const BoxDecoration(
                                  color: Colors.red,
                                  shape: BoxShape.circle,
                                ),
                                padding: const EdgeInsets.all(4),
                                child: const Icon(
                                  Icons.close,
                                  color: Colors.white,
                                  size: 16,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildObservacionesCard(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.note, color: GustaguaColors.primaryCyan),
                const SizedBox(width: GustaguaSpacing.sm),
                Text(
                  'Observaciones',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.md),
            TextField(
              maxLines: 4,
              decoration: const InputDecoration(
                hintText: 'Observaciones generales del servicio...',
                border: OutlineInputBorder(),
              ),
              onChanged: viewModel.setObservacionGeneral,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorBanner(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.md),
      padding: const EdgeInsets.all(GustaguaSpacing.sm),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(GustaguaRadius.sm),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: theme.colorScheme.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              viewModel.errorMessage!,
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: viewModel.clearError,
            iconSize: 18,
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
  ) {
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
          Expanded(
            child: OutlinedButton(
              onPressed: viewModel.isSaving || viewModel.isSubmitting
                  ? null
                  : () => _saveDraft(context, viewModel),
              child: viewModel.isSaving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Guardar'),
            ),
          ),
          const SizedBox(width: GustaguaSpacing.md),
          Expanded(
            flex: 2,
            child: AdaptiveButton(
              text: 'Enviar',
              onPressed: viewModel.canSubmit && !viewModel.isSubmitting
                  ? () => _submit(context, viewModel)
                  : null,
              isLoading: viewModel.isSubmitting,
            ),
          ),
        ],
      ),
    );
  }

  String _formatDateTime(DateTime dateTime) {
    return '${dateTime.day.toString().padLeft(2, '0')}/'
        '${dateTime.month.toString().padLeft(2, '0')}/'
        '${dateTime.year} '
        '${dateTime.hour.toString().padLeft(2, '0')}:'
        '${dateTime.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _saveDraft(
    BuildContext context,
    ReportFormViewModel viewModel,
  ) async {
    final success = await viewModel.saveDraft();
    if (success && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Borrador guardado'),
          duration: Duration(seconds: 2),
        ),
      );
      onSaved?.call();
    }
  }

  Future<void> _submit(
    BuildContext context,
    ReportFormViewModel viewModel,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enviar reporte'),
        content: const Text(
          '¿Estás seguro de enviar este reporte? '
          'Una vez enviado no podrás modificarlo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Enviar'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await viewModel.submit();
    }
  }
}
