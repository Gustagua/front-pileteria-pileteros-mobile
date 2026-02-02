import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../../../../domain/entities/medicion.dart';
import '../../settings/settings.dart';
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
          onPressed: () async {
            // Guardar antes de salir si hay cambios (como legacy)
            final hadChanges = viewModel.hasChanges;
            
            if (hadChanges) {
              await viewModel.saveDraft();
            }
            
            if (context.mounted) {
              // Siempre notificar que hubo cambios si había datos o cambios
              // para actualizar la lista de piscinas
              Navigator.of(context).pop(hadChanges || viewModel.hasData);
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
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsView()),
            ),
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

          // Productos usados
          _buildProductosCard(context, theme, viewModel),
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
              'Volviendo a la lista...',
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

  Widget _buildDateTimeCard(BuildContext context, ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Row(
          children: [
            const Icon(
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
                const Icon(Icons.science, color: GustaguaColors.primaryCyan),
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

            // Si hay tipos de medición configurados, mostrarlos
            if (viewModel.medicionTipos.isNotEmpty)
              ...viewModel.medicionTipos.map(
                (medicion) => Padding(
                  padding: const EdgeInsets.only(bottom: GustaguaSpacing.md),
                  child: _buildMedicionField(context, theme, viewModel, medicion),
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
    MedicionTipo medicion,
  ) {
    final currentValue = viewModel.getMedicionValue(medicion.id);

    return TextFormField(
      initialValue: currentValue?.toString(),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
      ],
      decoration: InputDecoration(
        labelText: medicion.nombre,
        helperText: medicion.helperText,
        suffixText: medicion.unidad,
        prefixIcon: const Icon(Icons.straighten),
        border: const OutlineInputBorder(),
      ),
      onChanged: (text) {
        final parsed = double.tryParse(text);
        viewModel.setMedicionValue(medicion.id, parsed);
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
              _buildTareaGroupHeader(
                theme,
                'Atrasadas',
                Icons.warning_amber_rounded,
                GustaguaColors.error,
              ),
              ...viewModel.tareasAtrasadas.map((tp) => 
                _buildTareaItem(context, theme, viewModel, tp, isOverdue: true),
              ),
              const SizedBox(height: GustaguaSpacing.md),
            ],
            
            // Grupo 2: Tareas de hoy (azul)
            if (viewModel.tareasHoy.isNotEmpty) ...[
              _buildTareaGroupHeader(
                theme,
                'Programadas para hoy',
                Icons.today,
                GustaguaColors.primaryCyan,
              ),
              ...viewModel.tareasHoy.map((tp) => 
                _buildTareaItem(context, theme, viewModel, tp, isToday: true),
              ),
              const SizedBox(height: GustaguaSpacing.md),
            ],
            
            // Grupo 3: Opcionales/Próximas (incluyendo completadas hoy)
            if (viewModel.tareasOpcionales.isNotEmpty) ...[
              _buildTareaGroupHeader(
                theme,
                'Opcionales',
                Icons.list_alt,
                theme.colorScheme.onSurfaceVariant,
              ),
              ...viewModel.tareasOpcionales.map((tp) {
                // Verificar si es una tarea completada hoy
                final isCompletedToday = viewModel.tareasCompletadasHoy.contains(tp);
                return _buildTareaItem(
                  context, theme, viewModel, tp,
                  isCompletedToday: isCompletedToday,
                );
              }),
            ],
          ],
        ),
      ),
    );
  }
  
  Widget _buildTareaGroupHeader(
    ThemeData theme,
    String title,
    IconData icon,
    Color color,
  ) {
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
  
  Widget _buildTareaItem(
    BuildContext context,
    ThemeData theme,
    ReportFormViewModel viewModel,
    TareaPiscina tp, {
    bool isOverdue = false,
    bool isToday = false,
    bool isCompletedToday = false,
  }) {
    final tarea = viewModel.getTareaById(tp.tareaId);
    final schedulingInfo = viewModel.schedulingService.getProximaFechaDisplay(
      tp,
      DateTime.now(),
    );
    
    return Container(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.xs),
      decoration: isOverdue
          ? BoxDecoration(
              color: GustaguaColors.error.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(GustaguaRadius.sm),
              border: Border.all(
                color: GustaguaColors.error.withValues(alpha: 0.3),
              ),
            )
          : isToday
              ? BoxDecoration(
                  color: GustaguaColors.primaryCyan.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(GustaguaRadius.sm),
                  border: Border.all(
                    color: GustaguaColors.primaryCyan.withValues(alpha: 0.3),
                  ),
                )
              : isCompletedToday
                  ? BoxDecoration(
                      color: GustaguaColors.success.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(GustaguaRadius.sm),
                      border: Border.all(
                        color: GustaguaColors.success.withValues(alpha: 0.3),
                      ),
                    )
                  : null,
      child: CheckboxListTile(
        value: viewModel.isTareaCompletada(tp.tareaId),
        onChanged: (_) => viewModel.toggleTarea(tp.tareaId.toString()),
        title: Text(
          tarea?.nombre ?? 'Tarea ${tp.tareaId}',
          style: isOverdue
              ? theme.textTheme.bodyMedium?.copyWith(
                  color: GustaguaColors.error,
                  fontWeight: FontWeight.w600,
                )
              : isCompletedToday
                  ? theme.textTheme.bodyMedium?.copyWith(
                      color: GustaguaColors.success,
                      fontWeight: FontWeight.w500,
                    )
                  : null,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (schedulingInfo != null)
              Text(
                schedulingInfo,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isOverdue 
                      ? GustaguaColors.error 
                      : isCompletedToday
                          ? GustaguaColors.success
                          : theme.colorScheme.onSurfaceVariant,
                  fontWeight: (isOverdue || isCompletedToday) ? FontWeight.w600 : null,
                ),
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
                const Icon(Icons.water, color: GustaguaColors.primaryCyan),
                const SizedBox(width: GustaguaSpacing.sm),
                Text(
                  'Estado de la piscina *',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.md),
            DropdownButtonFormField<int>(
              decoration: InputDecoration(
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(GustaguaRadius.sm),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: GustaguaSpacing.md,
                  vertical: GustaguaSpacing.sm,
                ),
              ),
              value: viewModel.estadoPiscina,
              hint: const Text('Seleccione el estado'),
              items: ReportFormViewModel.estadosPiscina
                  .asMap()
                  .entries
                  .map(
                    (entry) => DropdownMenuItem(
                      value: entry.key,
                      child: Row(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            margin: const EdgeInsets.only(right: GustaguaSpacing.sm),
                            decoration: BoxDecoration(
                              color: _getEstadoColor(entry.key),
                              shape: BoxShape.circle,
                            ),
                          ),
                          Text(entry.value),
                        ],
                      ),
                    ),
                  )
                  .toList(),
              onChanged: viewModel.setEstadoPiscina,
              validator: (value) {
                if (value == null) {
                  return 'Debe seleccionar un estado';
                }
                return null;
              },
            ),
          ],
        ),
      ),
    );
  }

  Color _getEstadoColor(int estado) {
    switch (estado) {
      case 0:
        return Colors.red;
      case 1:
        return Colors.deepOrange;
      case 2:
        return Colors.orange;
      case 3:
        return Colors.lightGreen;
      case 4:
        return Colors.green;
      default:
        return Colors.grey;
    }
  }

  Widget _buildProductosCard(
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
                const Icon(Icons.inventory_2, color: GustaguaColors.primaryCyan),
                const SizedBox(width: GustaguaSpacing.sm),
                Text(
                  'Productos Usados',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.md),

            // Botón para agregar producto
            OutlinedButton.icon(
              onPressed: () => _showAgregarProductoDialog(context, viewModel),
              icon: const Icon(Icons.add),
              label: const Text('Agregar Producto'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
              ),
            ),

            // Lista de productos agregados
            if (viewModel.productosUsados.isNotEmpty) ...[
              const SizedBox(height: GustaguaSpacing.md),
              Text(
                'Productos Agregados:',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: GustaguaSpacing.sm),
              ...viewModel.productosUsados.asMap().entries.map((entry) {
                final index = entry.key;
                final producto = entry.value;
                return Card(
                  elevation: 1,
                  margin: const EdgeInsets.only(bottom: GustaguaSpacing.sm),
                  child: ListTile(
                    title: Text(
                      producto.producto.nombre,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      'Marca: ${producto.marca.nombre} | Cantidad: ${producto.cantidad.toStringAsFixed(1)}',
                      style: theme.textTheme.bodySmall,
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                      onPressed: () => viewModel.eliminarProducto(index),
                    ),
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _showAgregarProductoDialog(
    BuildContext context,
    ReportFormViewModel viewModel,
  ) async {
    if (viewModel.productos.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No hay productos disponibles')),
      );
      return;
    }

    Item? productoSeleccionado;
    Marca? marcaSeleccionada;
    final cantidadController = TextEditingController(text: '1');

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
            left: GustaguaSpacing.md,
            right: GustaguaSpacing.md,
            top: GustaguaSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Agregar Producto',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: GustaguaSpacing.md),

              // Selector de producto
              DropdownButtonFormField<Item>(
                decoration: const InputDecoration(
                  labelText: 'Producto',
                  border: OutlineInputBorder(),
                ),
                value: productoSeleccionado,
                hint: const Text('Seleccione un producto'),
                items: viewModel.productos
                    .map(
                      (p) => DropdownMenuItem(
                        value: p,
                        child: Text(p.nombre),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  setState(() {
                    productoSeleccionado = value;
                  });
                },
              ),
              const SizedBox(height: GustaguaSpacing.md),

              // Selector de marca
              DropdownButtonFormField<Marca>(
                decoration: const InputDecoration(
                  labelText: 'Marca',
                  border: OutlineInputBorder(),
                ),
                value: marcaSeleccionada,
                hint: const Text('Seleccione una marca'),
                items: viewModel.marcas
                    .map(
                      (m) => DropdownMenuItem(
                        value: m,
                        child: Text(m.nombre),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  setState(() {
                    marcaSeleccionada = value;
                  });
                },
              ),
              const SizedBox(height: GustaguaSpacing.md),

              // Campo de cantidad
              TextFormField(
                controller: cantidadController,
                decoration: const InputDecoration(
                  labelText: 'Cantidad',
                  border: OutlineInputBorder(),
                ),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}')),
                ],
              ),
              const SizedBox(height: GustaguaSpacing.lg),

              // Botones
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: GustaguaSpacing.sm),
                  FilledButton(
                    onPressed: productoSeleccionado != null &&
                            marcaSeleccionada != null
                        ? () {
                            final cantidad =
                                double.tryParse(cantidadController.text) ?? 1;
                            if (cantidad > 0) {
                              viewModel.agregarProducto(
                                productoSeleccionado!,
                                marcaSeleccionada!,
                                cantidad,
                              );
                              Navigator.pop(context);
                            }
                          }
                        : null,
                    child: const Text('Agregar'),
                  ),
                ],
              ),
              const SizedBox(height: GustaguaSpacing.md),
            ],
          ),
        ),
      ),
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
                const Icon(Icons.camera_alt, color: GustaguaColors.primaryCyan),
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
                const Icon(Icons.note, color: GustaguaColors.primaryCyan),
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
              controller: _observacionesController,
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
          // Botón Descartar (como en legacy)
          Expanded(
            child: OutlinedButton(
              onPressed: viewModel.isSaving || viewModel.isSubmitting
                  ? null
                  : () => _confirmarDescartar(context, viewModel),
              child: const Text('Descartar'),
            ),
          ),
          const SizedBox(width: GustaguaSpacing.md),
          // Botón Guardar Reporte (enviar)
          Expanded(
            child: AdaptiveButton(
              text: 'Guardar Reporte',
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

  /// Confirma y descarta el borrador (como en legacy).
  Future<void> _confirmarDescartar(
    BuildContext context,
    ReportFormViewModel viewModel,
  ) async {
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

      if (confirmado == true && context.mounted) {
        // Eliminar el draft
        await viewModel.deleteDraft();
        if (context.mounted) {
          Navigator.of(context).pop(true); // Notificar que hubo cambios
        }
      }
    } else {
      Navigator.of(context).pop();
    }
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
      widget.onSaved?.call();
    }
  }

  /// Envía el reporte directamente (como en legacy, sin confirmación).
  Future<void> _submit(
    BuildContext context,
    ReportFormViewModel viewModel,
  ) async {
    final success = await viewModel.submit();
    
    if (!success && context.mounted) {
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
}
