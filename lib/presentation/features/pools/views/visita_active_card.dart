import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/visita_viewmodel.dart';

/// Tarjeta que muestra el estado de la visita activa (entrada/salida).
///
/// Se muestra como primer elemento en la lista de piscinas.
/// Actualiza el tiempo transcurrido cada minuto.
class VisitaActiveCard extends StatefulWidget {
  const VisitaActiveCard({super.key});

  @override
  State<VisitaActiveCard> createState() => _VisitaActiveCardState();
}

class _VisitaActiveCardState extends State<VisitaActiveCard> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Actualizar el tiempo cada minuto
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<VisitaViewModel>();

    if (!viewModel.hasVisitaActiva) return const SizedBox.shrink();

    return AdaptiveCard(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.md),
      child: Container(
        decoration: const BoxDecoration(
          border: Border(
            left: BorderSide(
              color: GustaguaColors.primaryCyan,
              width: 4,
            ),
          ),
        ),
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Encabezado con ícono de visita
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: GustaguaColors.primaryCyan.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.login_rounded,
                    color: GustaguaColors.primaryCyan,
                    size: 20,
                  ),
                ),
                const SizedBox(width: GustaguaSpacing.sm),
                Expanded(
                  child: Text(
                    'Visita en curso',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: GustaguaColors.primaryCyan,
                    ),
                  ),
                ),

                // Badge de tiempo
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: GustaguaSpacing.sm,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: GustaguaColors.primaryCyan.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color:
                          GustaguaColors.primaryCyan.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.timer_outlined,
                        size: 14,
                        color: GustaguaColors.primaryCyan,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        viewModel.duracionFormateada,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: GustaguaColors.primaryCyan,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: GustaguaSpacing.sm),

            // Info de entrada
            // Wrap: con texto ampliado el indicador baja de línea en vez de
            // desbordar.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 4,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.access_time,
                      size: 14,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'Entrada: ${_formatTime(viewModel.entradaTimestamp)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface
                              .withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  ],
                ),
                // Indicador de salida pendiente
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: GustaguaColors.warning.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: GustaguaColors.warning.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.logout_rounded,
                        size: 12,
                        color: GustaguaColors.warning,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          'Salida pendiente',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: GustaguaColors.warning,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatTime(DateTime? timestamp) {
    if (timestamp == null) return '--:--';
    final h = timestamp.hour.toString().padLeft(2, '0');
    final m = timestamp.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}
