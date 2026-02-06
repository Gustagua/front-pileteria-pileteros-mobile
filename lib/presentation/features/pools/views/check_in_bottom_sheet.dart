import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/visita_viewmodel.dart';

/// Bottom sheet para registrar la entrada (check-in) a un hotel.
///
/// Se muestra al seleccionar un hotel, antes de navegar a las piletas.
/// Incluye un campo opcional para observaciones y botón de confirmar.
class CheckInBottomSheet extends StatefulWidget {
  const CheckInBottomSheet({
    super.key,
    required this.cuentaNombre,
  });

  final String cuentaNombre;

  /// Muestra el bottom sheet y retorna `true` si se registró la entrada.
  static Future<bool> show(BuildContext context, String cuentaNombre) async {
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
        child: CheckInBottomSheet(cuentaNombre: cuentaNombre),
      ),
    );
    return result ?? false;
  }

  @override
  State<CheckInBottomSheet> createState() => _CheckInBottomSheetState();
}

class _CheckInBottomSheetState extends State<CheckInBottomSheet> {
  final _observacionController = TextEditingController();

  @override
  void dispose() {
    _observacionController.dispose();
    super.dispose();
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

              // Ícono y título
              const Icon(
                Icons.login_rounded,
                size: 48,
                color: GustaguaColors.primaryCyan,
              ),
              const SizedBox(height: GustaguaSpacing.md),
              Text(
                'Registrar Entrada',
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
              const SizedBox(height: GustaguaSpacing.lg),

              // Campo de observación (opcional)
              TextField(
                controller: _observacionController,
                decoration: InputDecoration(
                  labelText: 'Observación (opcional)',
                  hintText: 'Ej: Llegada con retraso por tráfico',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.note_outlined),
                  enabled: !isProcesando,
                ),
                maxLines: 2,
                textCapitalization: TextCapitalization.sentences,
              ),
              const SizedBox(height: GustaguaSpacing.lg),

              // Error message
              if (viewModel.state == VisitaUiState.error &&
                  viewModel.errorMessage != null) ...[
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

              // Botón de confirmar
              SizedBox(
                height: 52,
                child: FilledButton.icon(
                  onPressed: isProcesando ? null : _registrarEntrada,
                  icon: isProcesando
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.login_rounded),
                  label: Text(
                    isProcesando ? 'Registrando...' : 'Confirmar Entrada',
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
              ),
              const SizedBox(height: GustaguaSpacing.sm),

              // Botón cancelar
              TextButton(
                onPressed: isProcesando
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: const Text('Cancelar'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _registrarEntrada() async {
    final viewModel = context.read<VisitaViewModel>();
    final observacion = _observacionController.text.trim();

    final success = await viewModel.registrarEntrada(
      observacion: observacion.isEmpty ? null : observacion,
    );

    if (success && mounted) {
      Navigator.of(context).pop(true);
    }
  }
}
