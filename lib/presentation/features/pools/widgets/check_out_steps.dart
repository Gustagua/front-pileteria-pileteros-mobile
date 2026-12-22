// Pasos del aviso «Salida con pendientes» al registrar la salida de un hotel
// (HU-M-08, decisión de Cristian del 21/12/2026, mobile#90).
//
// Con borradores sin enviar el aviso ofrece dos caminos:
//  - «Seguir con los reportes»: vuelve a las piscinas;
//  - «Borrarlos»: pasa a un segundo aviso que dice cuántos son y que se pierden,
//    y pide confirmar. Nunca se borra nada sin ese aviso.
//
// Son widgets sin estado propio y sin acceso a la app (solo reciben datos y
// llamadas), para poder probarlos sin pantalla.

import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

/// «1 borrador» / «3 borradores».
String checkOutDraftsCount(int n) => '$n ${n == 1 ? 'borrador' : 'borradores'}';

const String kCheckOutPendingTitle = 'Salida con pendientes';
const String kCheckOutKeepWorking = 'Seguir con los reportes';
const String kCheckOutDeleteDrafts = 'Borrarlos';
const String kCheckOutRegisterAnyway = 'Sí, registrar salida';
const String kCheckOutBackToPools = 'Volver a las piscinas';
const String kCheckOutDeleteTitle = '¿Borrar los borradores?';
const String kCheckOutDeleteConfirm = 'Sí, borrar y registrar salida';
const String kCheckOutDeleteBack = 'No, volver';

/// Lo que dice el aviso con borradores: cuántos son y qué se puede hacer.
String checkOutDraftsQuestion(int drafts) =>
    drafts == 1
    ? 'Tenés 1 borrador sin enviar. Podés seguir con el reporte o borrarlo.'
    : 'Tenés $drafts borradores sin enviar. Podés seguir con los reportes o '
          'borrarlos.';

/// Lo que dice el segundo aviso: cuántos se borran y que se pierden.
String checkOutDeleteWarning(int drafts) =>
    'Vas a borrar ${checkOutDraftsCount(drafts)} sin enviar. '
    'Se pierden y no se pueden recuperar.';

/// Un renglón del resumen: ícono, rótulo y valor.
class CheckOutStatusRow extends StatelessWidget {
  const CheckOutStatusRow({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: GustaguaSpacing.sm),
        Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
        Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}

/// Botón grande que crece con el texto (a texto ampliado no se corta).
class _StepButton extends StatelessWidget {
  const _StepButton({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ConstrainedBox(constraints: const BoxConstraints(minHeight: 52), child: child);
}

/// El resumen de la visita: completados, borradores y sin iniciar.
class CheckOutSummary extends StatelessWidget {
  const CheckOutSummary({
    super.key,
    required this.completed,
    required this.total,
    required this.drafts,
    required this.notStarted,
  });

  final int completed;
  final int total;
  final int drafts;
  final int notStarted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(GustaguaSpacing.md),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          CheckOutStatusRow(
            icon: Icons.check_circle,
            color: GustaguaColors.success,
            label: 'Completados',
            value: '$completed/$total',
          ),
          if (drafts > 0) ...[
            const SizedBox(height: GustaguaSpacing.sm),
            CheckOutStatusRow(
              icon: Icons.edit,
              color: GustaguaColors.warning,
              label: 'Borradores sin enviar',
              value: '$drafts',
            ),
          ],
          if (notStarted > 0) ...[
            const SizedBox(height: GustaguaSpacing.sm),
            CheckOutStatusRow(
              icon: Icons.circle_outlined,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              label: 'Sin iniciar',
              value: '$notStarted',
            ),
          ],
        ],
      ),
    );
  }
}

/// Primer paso: hay piscinas sin iniciar o borradores sin enviar.
///
/// Con borradores ofrece «Seguir con los reportes» y «Borrarlos». Sin
/// borradores (solo piscinas sin iniciar) queda el aviso de siempre.
class CheckOutPendingStep extends StatelessWidget {
  const CheckOutPendingStep({
    super.key,
    required this.completed,
    required this.total,
    required this.drafts,
    required this.notStarted,
    required this.onKeepWorking,
    required this.onDeleteDrafts,
    required this.onRegisterAnyway,
  });

  final int completed;
  final int total;
  final int drafts;
  final int notStarted;

  /// «Seguir con los reportes» o «Volver a las piscinas».
  final VoidCallback onKeepWorking;

  /// «Borrarlos»: pasa al aviso de confirmación (no borra nada todavía).
  final VoidCallback onDeleteDrafts;

  /// «Sí, registrar salida» (solo cuando no hay borradores).
  final VoidCallback onRegisterAnyway;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasDrafts = drafts > 0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(
          Icons.warning_amber_rounded,
          size: 48,
          color: GustaguaColors.warning,
        ),
        const SizedBox(height: GustaguaSpacing.md),
        Text(
          kCheckOutPendingTitle,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: GustaguaSpacing.md),
        CheckOutSummary(
          completed: completed,
          total: total,
          drafts: drafts,
          notStarted: notStarted,
        ),
        const SizedBox(height: GustaguaSpacing.md),
        Text(
          hasDrafts
              ? checkOutDraftsQuestion(drafts)
              : '¿Deseas registrar la salida de todas formas?',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: GustaguaSpacing.lg),
        if (hasDrafts) ...[
          _StepButton(
            child: FilledButton(
              onPressed: onKeepWorking,
              child: const Text(
                kCheckOutKeepWorking,
                style: TextStyle(fontSize: 16),
                textAlign: TextAlign.center,
              ),
            ),
          ),
          const SizedBox(height: GustaguaSpacing.sm),
          TextButton(
            onPressed: onDeleteDrafts,
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
            child: const Text(kCheckOutDeleteDrafts),
          ),
        ] else ...[
          _StepButton(
            child: FilledButton(
              onPressed: onRegisterAnyway,
              style: FilledButton.styleFrom(
                backgroundColor: GustaguaColors.warning,
                // Blanco sobre ámbar da 1,6:1: texto oscuro.
                foregroundColor: Colors.black,
              ),
              child: const Text(
                kCheckOutRegisterAnyway,
                style: TextStyle(fontSize: 16),
                textAlign: TextAlign.center,
              ),
            ),
          ),
          const SizedBox(height: GustaguaSpacing.sm),
          TextButton(
            onPressed: onKeepWorking,
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.onSurface,
            ),
            child: const Text(kCheckOutBackToPools),
          ),
        ],
      ],
    );
  }
}

/// Segundo paso, solo con borradores: dice cuántos se borran y que se pierden.
/// Hasta que el piletero confirma acá no se borra nada.
class CheckOutDeleteStep extends StatelessWidget {
  const CheckOutDeleteStep({
    super.key,
    required this.drafts,
    required this.onConfirm,
    required this.onBack,
  });

  final int drafts;
  final VoidCallback onConfirm;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.delete_outline, size: 48, color: theme.colorScheme.error),
        const SizedBox(height: GustaguaSpacing.md),
        Text(
          kCheckOutDeleteTitle,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: GustaguaSpacing.md),
        Text(
          checkOutDeleteWarning(drafts),
          style: theme.textTheme.bodyLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: GustaguaSpacing.lg),
        _StepButton(
          child: FilledButton(
            onPressed: onConfirm,
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
            ),
            child: const Text(
              kCheckOutDeleteConfirm,
              style: TextStyle(fontSize: 16),
              textAlign: TextAlign.center,
            ),
          ),
        ),
        const SizedBox(height: GustaguaSpacing.sm),
        TextButton(
          onPressed: onBack,
          // El celeste del tema sobre el aviso da 4,1:1: texto de la superficie.
          style: TextButton.styleFrom(
            foregroundColor: theme.colorScheme.onSurface,
          ),
          child: const Text(kCheckOutDeleteBack),
        ),
      ],
    );
  }
}
