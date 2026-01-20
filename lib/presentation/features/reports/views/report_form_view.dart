import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/report_form_viewmodel.dart';

/// Vista de formulario de reporte.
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
        actions: [
          // Guardar borrador
          if (viewModel.hasChanges && !viewModel.isSaving)
            IconButton(
              icon: const Icon(Icons.save_outlined),
              onPressed: () => _saveDraft(context, viewModel),
              tooltip: 'Guardar borrador',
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
      return const Center(child: CircularProgressIndicator());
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
                style: theme.textTheme.headlineSmall,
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
                  Navigator.of(context).pop();
                },
              ),
            ],
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(GustaguaSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Info de piscina
          _buildPiscinaHeader(context, theme, viewModel),
          const SizedBox(height: GustaguaSpacing.lg),

          // Error message
          if (viewModel.errorMessage != null)
            _buildErrorBanner(context, theme, viewModel),

          // Sección de propiedades
          if (viewModel.propiedades.isNotEmpty) ...[
            _buildSectionTitle(theme, 'Mediciones', Icons.straighten),
            const SizedBox(height: GustaguaSpacing.sm),
            ...viewModel.propiedades.map(
              (p) => _buildPropiedadItem(context, theme, viewModel, p),
            ),
            const SizedBox(height: GustaguaSpacing.lg),
          ],

          // Sección de tareas
          if (viewModel.tareas.isNotEmpty) ...[
            _buildSectionTitle(theme, 'Tareas', Icons.checklist),
            const SizedBox(height: GustaguaSpacing.sm),
            ...viewModel.tareas.map(
              (t) => _buildTareaItem(context, theme, viewModel, t),
            ),
            const SizedBox(height: GustaguaSpacing.lg),
          ],

          // Observación general
          _buildSectionTitle(theme, 'Observaciones', Icons.note),
          const SizedBox(height: GustaguaSpacing.sm),
          TextField(
            maxLines: 4,
            decoration: const InputDecoration(
              hintText: 'Observaciones generales del servicio...',
              border: OutlineInputBorder(),
            ),
            onChanged: viewModel.setObservacionGeneral,
          ),
          const SizedBox(height: GustaguaSpacing.lg),
          
          // Sección de fotos
          _buildSectionTitle(theme, 'Fotos', Icons.camera_alt),
          const SizedBox(height: GustaguaSpacing.sm),
          _buildPhotosSection(context, theme, viewModel),
          
          // Espacio para el bottom bar
          const SizedBox(height: 100),
        ],
      ),
    );
  }

  Widget _buildPiscinaHeader(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
  ) {
    final piscina = viewModel.piscina;
    if (piscina == null) return const SizedBox.shrink();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: GustaguaColors.primaryCyan.withValues(alpha: 0.2),
              child: Icon(
                Icons.pool,
                color: GustaguaColors.primaryCyan,
              ),
            ),
            const SizedBox(width: GustaguaSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    piscina.nombre,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (piscina.ubicacion != null)
                    Text(
                      piscina.ubicacion!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionTitle(ThemeData theme, String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 20, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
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

  Widget _buildPropiedadItem(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
    dynamic propiedad,
  ) {
    final currentValue = viewModel.getPropiedadValue(propiedad.id);

    return Card(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    propiedad.propiedad?.nombre ?? 'Propiedad',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (propiedad.propiedad?.unidad != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      propiedad.propiedad!.unidad!,
                      style: theme.textTheme.labelSmall,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.sm),
            TextFormField(
              initialValue: currentValue?.toString(),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
              ],
              decoration: InputDecoration(
                hintText: 'Valor',
                border: const OutlineInputBorder(),
                suffixText: propiedad.propiedad?.unidad,
              ),
              onChanged: (text) {
                final parsed = double.tryParse(text);
                viewModel.setPropiedadValue(propiedad.id, parsed);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTareaItem(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
    dynamic tarea,
  ) {
    final isCompleted = viewModel.isTareaCompletada(tarea.id);

    return Card(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.sm),
      child: CheckboxListTile(
        value: isCompleted,
        onChanged: (_) => viewModel.toggleTarea(tarea.id),
        title: Text(tarea.tarea?.nombre ?? 'Tarea'),
        subtitle: tarea.tarea?.descripcion != null
            ? Text(
                tarea.tarea!.descripcion!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              )
            : null,
        controlAffinity: ListTileControlAffinity.leading,
      ),
    );
  }

  Widget _buildPhotosSection(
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
                            borderRadius: BorderRadius.circular(GustaguaRadius.sm),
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
