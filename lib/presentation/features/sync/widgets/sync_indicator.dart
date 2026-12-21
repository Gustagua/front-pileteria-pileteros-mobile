// lib/presentation/features/sync/widgets/sync_indicator.dart
//
// Indicador global de sincronización (SYNC-32, informe §5.10): una nube con
// contador y un texto: «Todo enviado», «Enviando 3 de 8 fotos», «Sin conexión:
// 2 reportes esperan», «Necesita atención». Se pone fijo en la pantalla
// principal; al tocarlo se abre la pantalla «Sincronización».

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../sync_overview.dart';
import '../sync_texts.dart';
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
///
/// Cuando el servidor pidió esperar ([SyncIndicatorState.waitingUntil]), sea
/// cual sea el texto principal (también «Necesita atención»), suma debajo una
/// segunda línea chica, «Próximo intento en N s», que baja cada segundo
/// mientras esté a la vista y desaparece al llegar a cero. [now] es la hora
/// con la que se cuenta (para probarla).
class SyncIndicatorBar extends StatefulWidget {
  const SyncIndicatorBar({
    super.key,
    required this.state,
    this.onTap,
    this.now = DateTime.now,
  });

  final SyncIndicatorState state;
  final VoidCallback? onTap;
  final DateTime Function() now;

  @override
  State<SyncIndicatorBar> createState() => _SyncIndicatorBarState();
}

class _SyncIndicatorBarState extends State<SyncIndicatorBar> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(SyncIndicatorBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  /// Segundos que faltan para el próximo intento, o `0` si no hay espera.
  int get _secondsLeft {
    final until = widget.state.waitingUntil;
    return until == null ? 0 : syncSecondsLeft(until, widget.now());
  }

  bool get _counting => _secondsLeft > 0;

  /// El segundero corre solo mientras hay una cuenta que mostrar.
  void _syncTicker() {
    if (_counting) {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (!_counting) {
          _ticker?.cancel();
          _ticker = null;
        }
        setState(() {});
      });
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final onTap = widget.onTap;
    final label = state.label;
    final seconds = _secondsLeft;
    final nextAttempt = seconds > 0 ? syncNextAttemptLabel(seconds) : null;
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
      label: [
        label,
        ?nextAttempt,
        if (counter != null) '$counter',
      ].join('. '),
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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          label,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: foreground,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (nextAttempt != null)
                          Text(
                            nextAttempt,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: foreground,
                            ),
                          ),
                      ],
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
