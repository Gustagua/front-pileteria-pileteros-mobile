// lib/presentation/features/settings/widgets/sign_out_dialogs.dart
//
// Diálogos del cierre de sesión (SYNC-27).

import 'package:flutter/material.dart';

import '../../../../application/usecases/auth/request_sign_out_use_case.dart';
import '../sign_out_texts.dart';

/// Avisa que no se puede cerrar sesión: cuántos reportes, fotos, productos o visitas
/// quedan y qué hacer. Un solo botón, sin forma de saltearlo.
Future<void> showSignOutBlockedDialog(
  BuildContext context,
  SignOutOutcome outcome,
) {
  final body = switch (outcome) {
    SignOutBlockedByPending(:final pending) => signOutBlockedBody(pending),
    SignOutFailed() => signOutFailedBody,
    _ => signOutUnknownBody,
  };
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        outcome is SignOutFailed ? signOutConfirmTitle : signOutBlockedTitle,
      ),
      content: SingleChildScrollView(child: Text(body)),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Entendido'),
        ),
      ],
    ),
  );
}

/// Pide confirmar el cierre de sesión (ya se sabe que no queda nada sin enviar).
Future<bool> confirmSignOutDialog(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text(signOutConfirmTitle),
      content: const Text(signOutConfirmBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          // El color primario del tema claro da 3,68:1 sobre el diálogo (se
          // pide 4,5:1): se usa el color del texto de la superficie.
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurface,
          ),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
          child: const Text('Cerrar Sesión'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// El flujo completo del botón «Cerrar sesión»: primero se mira que no quede
/// nada sin enviar (si queda, aviso y nada más), después se confirma y recién
/// ahí se cierra. Devuelve `true` si la sesión se cerró.
///
/// [check] y [signOut] devuelven `null` si ya hay un pedido en curso: en ese
/// caso no se muestra nada (un doble toque no abre dos avisos).
Future<bool> runSignOutFlow(
  BuildContext context, {
  required Future<SignOutOutcome?> Function() check,
  required Future<SignOutOutcome?> Function() signOut,
}) async {
  final checked = await check();
  if (checked == null || !context.mounted) return false;
  if (checked is! SignOutAllowed) {
    await showSignOutBlockedDialog(context, checked);
    return false;
  }

  if (!await confirmSignOutDialog(context) || !context.mounted) return false;

  // Se vuelve a mirar al cerrar: pudo entrar algo mientras se confirmaba.
  final outcome = await signOut();
  if (outcome == null) return false;
  // La sesión cerrada puede haber desmontado esta pantalla (la app vuelve al
  // login sola): el resultado vale igual.
  if (outcome is SignedOut) return true;
  if (!context.mounted) return false;
  await showSignOutBlockedDialog(context, outcome);
  return false;
}
