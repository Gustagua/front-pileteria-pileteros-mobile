import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/visita_viewmodel.dart';
import '../widgets/check_out_steps.dart';

/// Cómo terminó el bottom sheet de salida.
enum CheckOutResult {
  /// Se registró la salida.
  registered,

  /// El piletero eligió seguir con los reportes (vuelve a las piscinas).
  keepWorking,

  /// Cerró el aviso sin elegir nada: no pasa ni se borra nada.
  cancelled,
}

/// El aviso de que la salida quedó registrada.
void showExitRegistered(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text('Salida registrada correctamente'),
      backgroundColor: GustaguaColors.success,
      duration: Duration(seconds: 2),
    ),
  );
}

/// Paso del bottom sheet.
enum _CheckOutStep { pending, confirmDelete, form }

/// Bottom sheet para registrar la salida (check-out) de un hotel.
///
/// Si hay piletas pendientes o borradores, pide confirmación primero. Con
/// borradores sin enviar ofrece «Seguir con los reportes» o «Borrarlos» (este
/// último con un segundo aviso que dice cuántos son y que se pierden: nunca se
/// borra nada sin él). Permite seleccionar la hora de salida.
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

  /// Muestra el bottom sheet y dice cómo terminó. Sin [visitaViewModel] se usa
  /// el que provee [context].
  static Future<CheckOutResult> show(
    BuildContext context, {
    VisitaViewModel? visitaViewModel,
    required String cuentaNombre,
    required int pendingPools,
    required int draftsCount,
    required int completedCount,
    required int totalPools,
  }) async {
    final result = await showModalBottomSheet<CheckOutResult>(
      context: context,
      isScrollControlled: true,
      isDismissible: true,
      // Sin arrastre: un arrastre cerraría el aviso mientras registra la salida
      // y la lista lo tomaría por cancelado. Se cierra con «Cancelar», tocando
      // afuera o con Atrás (los tres quedan bloqueados mientras registra).
      enableDrag: false,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => ChangeNotifierProvider.value(
        value: visitaViewModel ?? context.read<VisitaViewModel>(),
        child: CheckOutBottomSheet(
          cuentaNombre: cuentaNombre,
          pendingPools: pendingPools,
          draftsCount: draftsCount,
          completedCount: completedCount,
          totalPools: totalPools,
        ),
      ),
    );
    return result ?? CheckOutResult.cancelled;
  }

  @override
  State<CheckOutBottomSheet> createState() => _CheckOutBottomSheetState();
}

class _CheckOutBottomSheetState extends State<CheckOutBottomSheet> {
  late TimeOfDay _selectedTime;
  late _CheckOutStep _step;

  /// Hay un registro de salida en curso: un segundo toque no lo repite.
  bool _registering = false;

  /// Por qué no se puede registrar con la hora elegida (anterior a la entrada
  /// o futura). Se muestra dentro del aviso: un SnackBar quedaría detrás.
  String? _timeError;

  bool get _needsConfirmation =>
      widget.pendingPools > 0 || widget.draftsCount > 0;

  @override
  void initState() {
    super.initState();
    _selectedTime = TimeOfDay.now();
    // Si no necesita confirmación extra, ir directo al formulario de salida
    _step = _needsConfirmation ? _CheckOutStep.pending : _CheckOutStep.form;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<VisitaViewModel>();
    final isProcesando = viewModel.state == VisitaUiState.procesando;

    // Mientras registra la salida no se puede cerrar el aviso (tocar afuera o
    // Atrás): la salida quedaría registrada y la lista lo tomaría por cancelado.
    return PopScope(
      canPop: !isProcesando,
      child: Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        // Con texto ampliado el contenido scrollea: ningún botón queda fuera.
        child: SingleChildScrollView(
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

              switch (_step) {
                _CheckOutStep.pending => _buildPendingStep(),
                _CheckOutStep.confirmDelete => CheckOutDeleteStep(
                  drafts: widget.draftsCount,
                  onConfirm: () => _goTo(_CheckOutStep.form),
                  onBack: () => _goTo(_CheckOutStep.pending),
                ),
                _CheckOutStep.form => _buildCheckOutForm(
                  context,
                  theme,
                  viewModel,
                  isProcesando,
                ),
              },
            ],
          ),
        ),
      ),
    ),
    );
  }

  void _goTo(_CheckOutStep step) {
    if (_step == step) return;
    setState(() => _step = step);
  }

  /// Aviso cuando hay piletas pendientes o borradores.
  Widget _buildPendingStep() {
    return CheckOutPendingStep(
      completed: widget.completedCount,
      total: widget.totalPools,
      drafts: widget.draftsCount,
      notStarted: widget.pendingPools,
      onKeepWorking: () =>
          Navigator.of(context).pop(CheckOutResult.keepWorking),
      onDeleteDrafts: () => _goTo(_CheckOutStep.confirmDelete),
      onRegisterAnyway: () => _goTo(_CheckOutStep.form),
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
                Icon(
                  Icons.timer_outlined,
                  size: 18,
                  color: theme.colorScheme.onSurface,
                ),
                const SizedBox(width: GustaguaSpacing.xs),
                // Flexible: con texto ampliado el renglón baja de línea.
                Flexible(
                  child: Text(
                    'Tiempo en el hotel: ${viewModel.duracionFormateada}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      // El celeste sobre su propio fondo no llega a 4,5:1.
                      color: theme.colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: GustaguaSpacing.lg),

        // Resumen de trabajo (no hay qué resumir sin piscinas: el hotel de la
        // visita ya no está disponible, mobile#149).
        if (widget.totalPools > 0) ...[
          Container(
            padding: const EdgeInsets.all(GustaguaSpacing.md),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: CheckOutStatusRow(
              icon: Icons.check_circle,
              color: GustaguaColors.success,
              label: 'Reportes completados',
              value: '${widget.completedCount}/${widget.totalPools}',
            ),
          ),
          const SizedBox(height: GustaguaSpacing.md),
        ],

        // Selector de hora de salida
        _buildTimePicker(context, theme, isProcesando),
        const SizedBox(height: GustaguaSpacing.lg),

        // Error (la hora no válida o el que dejó el registro)
        if (_timeError != null ||
            (viewModel.errorMessage != null &&
                (viewModel.state == VisitaUiState.error ||
                    viewModel.hasVisitaActiva))) ...[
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
                    _timeError ?? viewModel.errorMessage!,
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
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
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
          style: TextButton.styleFrom(
            foregroundColor: theme.colorScheme.onSurface,
          ),
          onPressed: isProcesando
              ? null
              : () => Navigator.of(context).pop(CheckOutResult.cancelled),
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
      setState(() {
        _selectedTime = picked;
        _timeError = null;
      });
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

  Future<void> _registrarSalida() async {
    // Doble toque: mientras hay un registro en curso no se lanza otro.
    if (_registering) return;
    final viewModel = context.read<VisitaViewModel>();
    final timestamp = _buildTimestamp();

    // Validar que la hora elegida no sea anterior a la entrada.
    final error = _validateSalidaTimestamp(timestamp, viewModel.entradaTimestamp);
    if (error != null) {
      if (!mounted) return;
      setState(() => _timeError = error);
      return;
    }

    if (_timeError != null) setState(() => _timeError = null);
    _registering = true;
    final bool success;
    try {
      success = await viewModel.registrarSalida(timestamp: timestamp);
    } finally {
      // Si falla a mitad, el botón vuelve a estar disponible.
      _registering = false;
    }

    if (!mounted) return;

    if (viewModel.state == VisitaUiState.sessionExpired) {
      Navigator.of(context).pop(CheckOutResult.cancelled);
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

    if (success) Navigator.of(context).pop(CheckOutResult.registered);
  }
}
