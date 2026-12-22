import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../../settings/settings.dart';
import '../viewmodels/report_form_viewmodel.dart';
import 'widgets/missing_photos_dialog.dart';
import 'widgets/report_form_widgets.dart';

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
class ReportFormView extends StatefulWidget {
  const ReportFormView({
    super.key,
    this.onSaved,
    this.onSubmitted,
  });

  final VoidCallback? onSaved;
  final VoidCallback? onSubmitted;

  @override
  State<ReportFormView> createState() => _ReportFormViewState();
}

class _ReportFormViewState extends State<ReportFormView> {
  bool _hasNavigatedBack = false;
  late TextEditingController _observacionesController;
  bool _observacionesInitialized = false;
  bool _listenerAdded = false;

  @override
  void initState() {
    super.initState();
    _observacionesController = TextEditingController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final viewModel = context.read<ReportFormViewModel>();

    // Agregar listener solo una vez
    if (!_listenerAdded) {
      viewModel.addListener(_onViewModelChanged);
      _listenerAdded = true;
    }

    // Inicializar el controller cuando el ViewModel esté listo
    _tryInitializeObservaciones(viewModel);
  }

  /// Intenta inicializar el controller de observaciones desde el ViewModel.
  /// Solo se ejecuta una vez cuando hay un valor para mostrar.
  void _tryInitializeObservaciones(ReportFormViewModel viewModel) {
    if (!_observacionesInitialized &&
        viewModel.isReady &&
        viewModel.observacionGeneral != null &&
        viewModel.observacionGeneral!.isNotEmpty) {
      _observacionesController.text = viewModel.observacionGeneral!;
      _observacionesInitialized = true;
    }
  }

  @override
  void dispose() {
    _observacionesController.dispose();
    // Remover listener cuando se destruye el widget
    try {
      final viewModel = context.read<ReportFormViewModel>();
      viewModel.removeListener(_onViewModelChanged);
    } catch (_) {
      // ViewModel ya fue disposed
    }
    super.dispose();
  }

  void _onViewModelChanged() {
    final viewModel = context.read<ReportFormViewModel>();

    // Intentar inicializar observaciones cuando el ViewModel esté listo
    _tryInitializeObservaciones(viewModel);

    if (viewModel.state == ReportFormState.submitted && !_hasNavigatedBack) {
      _hasNavigatedBack = true;
      // Navegar de vuelta después de mostrar brevemente el estado de éxito
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) {
          widget.onSubmitted?.call();
          Navigator.of(context).pop(true);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<ReportFormViewModel>();

    return Scaffold(
      appBar: AppBar(
        title: Text(viewModel.isNew ? 'Nuevo Reporte' : 'Editar Reporte'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => _handleBack(viewModel),
        ),
        actions: [
          // Guardar borrador
          if (viewModel.hasChanges && !viewModel.isSaving)
            IconButton(
              icon: const Icon(Icons.save_outlined),
              onPressed: () => _saveDraft(viewModel),
              tooltip: 'Guardar borrador',
            ),
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () => SettingsView.navigateTo(context),
          ),
        ],
      ),
      body: _buildBody(theme, viewModel),
      bottomNavigationBar: _buildBottomBar(theme, viewModel),
    );
  }

  Future<void> _handleBack(ReportFormViewModel viewModel) async {
    // Guardar antes de salir si hay cambios (como legacy)
    final hadChanges = viewModel.hasChanges;

    if (hadChanges) {
      await viewModel.saveDraft();
    }

    if (mounted) {
      // Siempre notificar que hubo cambios si había datos o cambios
      // para actualizar la lista de piscinas
      Navigator.of(context).pop(hadChanges || viewModel.hasData);
    }
  }

  Widget _buildBody(ThemeData theme, ReportFormViewModel viewModel) {
    if (viewModel.isLoading) {
      return Center(
        child: LoadingIndicator.large(
          message: viewModel.loadingPhase ?? 'Preparando formulario...',
        ),
      );
    }

    if (viewModel.state == ReportFormState.error && viewModel.piscina == null) {
      return _buildErrorState(theme, viewModel);
    }

    if (viewModel.state == ReportFormState.submitted) {
      return _buildSubmittedState(theme);
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(GustaguaSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Error message
          if (viewModel.errorMessage != null)
            _buildErrorBanner(theme, viewModel),

          // Fecha y hora
          const DateTimeCard(),
          const SizedBox(height: GustaguaSpacing.md),

          // Info de ubicación
          LocationCard(viewModel: viewModel),
          const SizedBox(height: GustaguaSpacing.md),

          // Mediciones (solo si hay tipos configurados para esta piscina)
          if (viewModel.medicionTipos.isNotEmpty) ...[  
            MedicionesCard(viewModel: viewModel),
            const SizedBox(height: GustaguaSpacing.md),
          ],

          // Checklist de tareas
          if (viewModel.tareas.isNotEmpty) ...[
            TareasCard(viewModel: viewModel),
            const SizedBox(height: GustaguaSpacing.md),
          ],

          // Estado de piscina
          EstadoPiscinaCard(viewModel: viewModel),
          const SizedBox(height: GustaguaSpacing.md),

          // Productos usados
          ProductosCard(viewModel: viewModel),
          const SizedBox(height: GustaguaSpacing.md),

          // Fotos
          FotosCard(viewModel: viewModel),
          const SizedBox(height: GustaguaSpacing.md),

          // Observaciones
          ObservacionesCard(
            viewModel: viewModel,
            controller: _observacionesController,
          ),

          // Espacio para el bottom bar
          const SizedBox(height: 100),
        ],
      ),
    );
  }

  Widget _buildErrorState(ThemeData theme, ReportFormViewModel viewModel) {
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

  Widget _buildSubmittedState(ThemeData theme) {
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
              'Reporte guardado',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: GustaguaSpacing.sm),
            Text(
              'Se está enviando. Volviendo a la lista...',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: GustaguaSpacing.lg),
            const CircularProgressIndicator(),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorBanner(ThemeData theme, ReportFormViewModel viewModel) {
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

  Widget _buildBottomBar(ThemeData theme, ReportFormViewModel viewModel) {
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
          // Botón Descartar (como en legacy)
          Expanded(
            child: OutlinedButton(
              onPressed: viewModel.isSaving || viewModel.isSubmitting
                  ? null
                  : () => _confirmarDescartar(viewModel),
              child: const Text('Descartar'),
            ),
          ),
          const SizedBox(width: GustaguaSpacing.md),
          // Botón Guardar Reporte (enviar)
          Expanded(
            child: AdaptiveButton(
              text: 'Guardar Reporte',
              onPressed: viewModel.canSubmit && !viewModel.isSubmitting
                  ? () => _submit(viewModel)
                  : null,
              isLoading: viewModel.isSubmitting,
            ),
          ),
        ],
      ),
    );
  }

  /// Confirma y descarta el borrador (como en legacy).
  Future<void> _confirmarDescartar(ReportFormViewModel viewModel) async {
    // Verificar si hay datos ingresados
    if (viewModel.hasData) {
      final confirmado = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Confirmar Descarte'),
          content: const Text(
            '¿Estás seguro de que quieres descartar? '
            'Se perderán todos los datos ingresados.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('No'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Sí, descartar'),
            ),
          ],
        ),
      );

      if (confirmado == true && mounted) {
        // Eliminar el draft
        await viewModel.deleteDraft();
        if (mounted) {
          Navigator.of(context).pop(true); // Notificar que hubo cambios
        }
      }
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _saveDraft(ReportFormViewModel viewModel) async {
    final success = await viewModel.saveDraft();
    if (success && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Borrador guardado'),
          duration: Duration(seconds: 2),
        ),
      );
      widget.onSaved?.call();
    }
  }

  /// Envía el reporte directamente (como en legacy, sin confirmación).
  Future<void> _submit(
    ReportFormViewModel viewModel, {
    Set<String> withoutPhotos = const {},
  }) async {
    final success = await viewModel.submit(withoutPhotos: withoutPhotos);

    // Fotos sin archivo: no es una falla, se le pregunta al piletero.
    if (!success && mounted && viewModel.missingPhotos.isNotEmpty) {
      await _askAboutMissingPhotos(viewModel);
      return;
    }

    if (!success && mounted) {
      // Mostrar error si falló
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(viewModel.errorMessage ?? 'Error al enviar'),
          backgroundColor: Colors.red,
        ),
      );
    }
    // La navegación se maneja en _onViewModelChanged cuando state == submitted
  }

  /// «Volver a sacarla» o «Enviar sin esa foto». Cerrar el aviso sin elegir deja
  /// el reporte sin enviar y el borrador como está.
  Future<void> _askAboutMissingPhotos(ReportFormViewModel viewModel) async {
    final missing = viewModel.missingPhotos.toSet();
    final choice = await showMissingPhotosDialog(
      context,
      count: missing.length,
    );
    if (!mounted) return;
    switch (choice) {
      case MissingPhotosChoice.retake:
        viewModel.removeMissingPhotos();
      case MissingPhotosChoice.sendWithout:
        await _submit(viewModel, withoutPhotos: missing);
      case null:
        break;
    }
  }
}
