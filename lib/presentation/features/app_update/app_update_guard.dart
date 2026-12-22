// lib/presentation/features/app_update/app_update_guard.dart
//
// Pone la pantalla «Actualizá la app» por encima de TODA la app (se usa en el
// `builder` de `MaterialApp`) cuando la versión instalada quedó por debajo de
// la mínima. La app de abajo no se destruye: sigue montada pero oculta, sin
// recibir toques ni foco, así no se pierde nada de lo que el piletero tenía
// abierto si la mínima se baja o la lectura vuelve a decir que puede seguir.

import 'package:flutter/material.dart';

import '../../../infra/app_version/app_version_gate.dart';
import '../../../infra/app_version/store_opener.dart';
import 'update_required_screen.dart';

class AppUpdateGuard extends StatelessWidget {
  const AppUpdateGuard({
    super.key,
    required this.gate,
    required this.openStore,
    required this.child,
  });

  final AppVersionGate gate;
  final StoreOpener openStore;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: gate,
      builder: (context, _) {
        final requirement = gate.requirement;
        final blocked = requirement != null;
        return Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: blocked,
              child: ExcludeFocus(
                excluding: blocked,
                child: TickerMode(enabled: !blocked, child: child),
              ),
            ),
            if (requirement != null)
              UpdateRequiredScreen(
                requirement: requirement,
                installedVersion: gate.installedVersion,
                openStore: openStore,
              ),
          ],
        );
      },
    );
  }
}
