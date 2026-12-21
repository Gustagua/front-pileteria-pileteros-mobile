import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/visita_viewmodel.dart';

/// Bottom sheet para registrar la salida (check-out) de un hotel.
///
/// Si hay piletas pendientes o borradores, pide confirmación primero.
/// Permite seleccionar la hora de salida.
class CheckOutBottomSheet extends StatefulWidget {
  const CheckOutBottomSheet({
    super.key,
    required this.cuentaNombre,
    required this.pendingPools,
    required this.draftsCount,
    required this.completedCount,
    required this.totalPools,
  });

  final String cuentaNombre;
  final int pendingPools;
  final int draftsCount;
  final int completedCount;
  final int totalPools;

  /// Muestra el bottom sheet y retorna `true` si se registró la salida.
  static Future<bool> show(
    BuildContext context, {
    required String cuentaNombre,
    required int pendingPools,
    required int draftsCount,
    required int completedCount,
    required int totalPools,
  }) async {
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      isDismissible: true,
      enableDrag: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => ChangeNotifierProvider.value(
        value: context.read<VisitaViewModel>(),
        child: CheckOutBottomSheet(
          cuentaNombre: cuentaNombre,
          pendingPools: pendingPools,
          draftsCount: draftsCount,
          completedCount: completedCount,
          totalPools: totalPools,
        ),
      ),
    );
    return result ?? false;
  }

  @override
  State<CheckOutBottomSheet> createState() => _CheckOutBottomSheetState();
}

class _CheckOutBottomSheetState extends State<CheckOutBottomSheet> {
  late TimeOfDay _selectedTime;
  bool _confirmed = false;

  bool get _needsConfirmation =>
      widget.pendingPools > 0 || widget.draftsCount > 0;

  @override
  void initState() {
    super.initState();
    _selectedTime = TimeOfDay.now();
    // Si no necesita confirmación extra, ir directo al formulario de salida
    _confirmed = !_needsConfirmation;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<VisitaViewModel>();
    final isProcesando = viewModel.state == VisitaUiState.procesando;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(GustaguaSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Indicador de arrastre
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: GustaguaSpacing.lg),

              if (!_confirmed)
                _buildConfirmationView(context, theme)
              else
                _buildCheckOutForm(context, theme, viewModel, isProcesando),
            ],
          ),
        ),
      ),
    );
  }

  /// Vista de confirmación cuando hay piletas pendientes o borradores.
  Widget _buildConfirmationView(BuildContext context, ThemeData theme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Ícono de advertencia
        const Icon(
          Icons.warning_amber_rounded,
          size: 48,
          color: GustaguaColors.warning,
        ),
        const SizedBox(height: GustaguaSpacing.md),
        Text(
          'Salida con pendientes',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: GustaguaSpacing.md),

        // Resumen de estado
        Container(
          padding: const EdgeInsets.all(GustaguaSpacing.md),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              _buildStatusRow(
                context,
                icon: Icons.check_circle,
                color: GustaguaColors.success,
                label: 'Completados',
                value: '${widget.completedCount}/${widget.totalPools}',
              ),
              if (widget.draftsCount > 0) ...[
                const SizedBox(height: GustaguaSpacing.sm),
                _buildStatusRow(
                  context,
                  icon: Icons.edit,
                  color: GustaguaColors.warning,
                  label: 'Borradores sin enviar',
                  value: '${widget.draftsCount}',
                ),
              ],
              if (widget.pendingPools > 0) ...[
                const SizedBox(height: GustaguaSpacing.sm),
                _buildStatusRow(
                  context,
                  icon: Icons.circle_outlined,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                  label: 'Sin iniciar',
                  value: '${widget.pendingPools}',
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: GustaguaSpacing.md),

        Text(
          '¿Deseas registrar la salida de todas formas?',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: GustaguaSpacing.lg),

        // Botones de confirmación
        SizedBox(
          height: 52,
          child: FilledButton(
            onPressed: () {
              setState(() => _confirmed = true);
            },
            style: FilledButton.styleFrom(
              backgroundColor: GustaguaColors.warning,
            ),
            child: const Text(
              'Sí, registrar salida',
              style: TextStyle(fontSize: 16),
            ),
          ),
        ),
        const SizedBox(height: GustaguaSpacing.sm),
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Volver a las piscinas'),
        ),
      ],
    );
  }

  /// Formulario de salida (después de confirmar si era necesario).
  Widget _buildCheckOutForm(
    BuildContext context,
    ThemeData theme,
    VisitaViewModel viewModel,
    bool isProcesando,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Ícono y título
        const Icon(
          Icons.logout_rounded,
          size: 48,
          color: GustaguaColors.primaryCyan,
        ),
        const SizedBox(height: GustaguaSpacing.md),
        Text(
          'Registrar Salida',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: GustaguaSpacing.sm),
        Text(
          widget.cuentaNombre,
          style: theme.textTheme.titleMedium?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: GustaguaSpacing.sm),

        // Tiempo transcurrido
        if (viewModel.entradaTimestamp != null)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: GustaguaSpacing.md,
              vertical: GustaguaSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: GustaguaColors.primaryCyan.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.timer_outlined,
                  size: 18,
                  color: GustaguaColors.primaryCyan,
                ),
                const SizedBox(width: GustaguaSpacing.xs),
                Text(
                  'Tiempo en el hotel: ${viewModel.duracionFormateada}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: GustaguaColors.primaryCyan,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: GustaguaSpacing.lg),

        // Resumen de trabajo
        Container(
          padding: const EdgeInsets.all(GustaguaSpacing.md),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: _buildStatusRow(
            context,
            icon: Icons.check_circle,
            color: GustaguaColors.success,
            label: 'Reportes completados',
            value: '${widget.completedCount}/${widget.totalPools}',
          ),
        ),
        const SizedBox(height: GustaguaSpacing.md),

        // Selector de hora de salida
        _buildTimePicker(context, theme, isProcesando),
        const SizedBox(height: GustaguaSpacing.lg),

        // Error
        if (viewModel.errorMessage != null &&
            (viewModel.state == VisitaUiState.error ||
                viewModel.hasVisitaActiva)) ...[
          Container(
            padding: const EdgeInsets.all(GustaguaSpacing.sm),
            decoration: BoxDecoration(
              color: theme.colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.error_outline,
                  color: theme.colorScheme.error,
                  size: 20,
                ),
                const SizedBox(width: GustaguaSpacing.sm),
                Expanded(
                  child: Text(
                    viewModel.errorMessage!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: GustaguaSpacing.md),
        ],

        // Botón de confirmar salida
        SizedBox(
          height: 52,
          child: FilledButton.icon(
            onPressed: isProcesando ? null : _registrarSalida,
            icon: isProcesando
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.logout_rounded),
            label: Text(
              isProcesando ? 'Registrando...' : 'Confirmar Salida',
              style: const TextStyle(fontSize: 16),
            ),
          ),
        ),
        const SizedBox(height: GustaguaSpacing.sm),
        TextButton(
          onPressed: isProcesando
              ? null
              : () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
      ],
    );
  }

  Widget _buildTimePicker(
    BuildContext context,
    ThemeData theme,
    bool isDisabled,
  ) {
    final formattedTime = _selectedTime.format(context);

    return InkWell(
      onTap: isDisabled ? null : () => _pickTime(context),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: GustaguaSpacing.md,
          vertical: GustaguaSpacing.md,
        ),
        decoration: BoxDecoration(
          border: Border.all(
            color: theme.colorScheme.outline.withValues(alpha: 0.5),
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            const Icon(Icons.schedule, color: GustaguaColors.primaryCyan),
            const SizedBox(width: GustaguaSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Hora de salida',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color:
                          theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    formattedTime,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.edit_outlined,
              size: 20,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickTime(BuildContext context) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _selectedTime,
      helpText: 'Hora de salida',
    );
    if (picked != null) {
      setState(() => _selectedTime = picked);
    }
  }

  DateTime _buildTimestamp() {
    final now = DateTime.now();
    return DateTime(
      now.year,
      now.month,
      now.day,
      _selectedTime.hour,
      _selectedTime.minute,
    );
  }

  /// Valida que la hora de salida no sea anterior a la entrada ni futura.
  /// Retorna mensaje de error o `null` si todo está OK.
  String? _validateSalidaTimestamp(DateTime salida, DateTime? entrada) {
    if (entrada == null) return null;

    // La hora de salida no puede ser anterior a la entrada
    if (salida.isBefore(entrada)) {
      return 'La hora de salida no puede ser anterior a la entrada '
          '(${entrada.hour.toString().padLeft(2, '0')}:${entrada.minute.toString().padLeft(2, '0')}).';
    }

    // La hora de salida no puede ser futura (más de 5 minutos en el futuro para tolerar desfase de reloj)
    final now = DateTime.now();
    final maxAllowedFuture = now.add(const Duration(minutes: 5));
    if (salida.isAfter(maxAllowedFuture)) {
      return 'La hora de salida no puede ser futura. '
          'Hora actual: ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}.';
    }

    return null;
  }

  Widget _buildStatusRow(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String label,
    required String value,
  }) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: GustaguaSpacing.sm),
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium,
          ),
        ),
        Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }

  Future<void> _registrarSalida() async {
    final viewModel = context.read<VisitaViewModel>();
    final timestamp = _buildTimestamp();

    // Validar que la hora elegida no sea anterior a la entrada.
    final error = _validateSalidaTimestamp(timestamp, viewModel.entradaTimestamp);
    if (error != null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), backgroundColor: GustaguaColors.warning),
      );
      return;
    }

    final success = await viewModel.registrarSalida(timestamp: timestamp);

    if (!mounted) return;

    if (viewModel.state == VisitaUiState.sessionExpired) {
      Navigator.of(context).pop(false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text(
            'Tu sesión expiró. Por favor, iniciá sesión nuevamente.',
          ),
          duration: Duration(seconds: 5),
        ),
      );
      return;
    }

    if (success) Navigator.of(context).pop(true);
  }
}
