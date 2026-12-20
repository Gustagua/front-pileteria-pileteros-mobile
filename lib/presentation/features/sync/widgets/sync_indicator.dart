// lib/presentation/features/sync/widgets/sync_indicator.dart
//
// Indicador global de sincronización (SYNC-32, informe §5.10): una nube con
// contador y un texto: «Todo enviado», «Enviando 3 de 8 fotos», «Sin conexión:
// 2 reportes esperan», «Necesita atención». Se pone fijo en la pantalla
// principal; al tocarlo se abre la pantalla «Sincronización».

import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../sync_overview.dart';
import '../viewmodels/sync_status_controller.dart';

/// El indicador. Se actualiza solo con cada aviso del motor.
class SyncIndicator extends StatelessWidget {
  const SyncIndicator({super.key, required this.controller, this.onTap});

  final SyncStatusController controller;

  /// Qué hacer al tocarlo (abrir la pantalla «Sincronización»).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) =>
          SyncIndicatorBar(state: controller.indicator, onTap: onTap),
    );
  }
}

/// La barra del indicador para un estado dado (sin controlador, para probarla
/// o mostrarla en otros lugares).
class SyncIndicatorBar extends StatelessWidget {
  const SyncIndicatorBar({super.key, required this.state, this.onTap});

  final SyncIndicatorState state;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final attention =
        state.kind == SyncIndicatorKind.needsAttention ||
        state.kind == SyncIndicatorKind.needsSession;
    final background = attention
        ? scheme.errorContainer
        : scheme.surfaceContainerHighest;
    final foreground = attention ? scheme.onErrorContainer : scheme.onSurface;
    final counter =
        state.count > 0 &&
            state.kind != SyncIndicatorKind.allSent &&
            state.kind != SyncIndicatorKind.loading &&
            state.kind != SyncIndicatorKind.unknown
        ? state.count
        : null;

    return Semantics(
      container: true,
      button: onTap != null,
      label: counter == null ? state.label : '${state.label}. $counter',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(GustaguaRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(GustaguaRadius.md),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: GustaguaSpacing.md,
                vertical: GustaguaSpacing.sm,
              ),
              child: Row(
                children: [
                  _IndicatorIcon(kind: state.kind, color: foreground),
                  const SizedBox(width: GustaguaSpacing.sm),
                  Expanded(
                    child: Text(
                      state.label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: foreground,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (counter != null) ...[
                    const SizedBox(width: GustaguaSpacing.sm),
                    _CounterBadge(
                      count: counter,
                      background: foreground,
                      foreground: background,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IndicatorIcon extends StatelessWidget {
  const _IndicatorIcon({required this.kind, required this.color});

  final SyncIndicatorKind kind;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (kind == SyncIndicatorKind.loading) {
      return SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2, color: color),
      );
    }
    return Icon(switch (kind) {
      SyncIndicatorKind.allSent => Icons.cloud_done_outlined,
      SyncIndicatorKind.sending => Icons.cloud_upload_outlined,
      SyncIndicatorKind.offline => Icons.cloud_off_outlined,
      SyncIndicatorKind.needsAttention => Icons.error_outline,
      SyncIndicatorKind.needsSession => Icons.lock_outline,
      SyncIndicatorKind.waiting => Icons.hourglass_empty,
      SyncIndicatorKind.pending => Icons.cloud_queue,
      SyncIndicatorKind.loading => Icons.cloud_queue,
      SyncIndicatorKind.unknown => Icons.sync_problem,
    }, color: color);
  }
}

class _CounterBadge extends StatelessWidget {
  const _CounterBadge({
    required this.count,
    required this.background,
    required this.foreground,
  });

  final int count;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: Text(
        '$count',
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: foreground,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
