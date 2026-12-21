// lib/presentation/widgets/keep_screen_on.dart
//
// Mantiene la pantalla encendida mientras este widget está en pantalla (M-38b).
// La usa «Sincronización»: el piletero la mira esperando que suba lo pendiente
// y el bloqueo automático frenaría la subida en iOS.

import 'package:flutter/widgets.dart';

import '../../infra/screen/screen_awake.dart';

class KeepScreenOn extends StatefulWidget {
  const KeepScreenOn({super.key, this.awake, required this.child});

  /// Para pruebas; por defecto, la instancia de la app.
  final ScreenAwake? awake;
  final Widget child;

  @override
  State<KeepScreenOn> createState() => _KeepScreenOnState();
}

class _KeepScreenOnState extends State<KeepScreenOn> {
  ScreenAwakeLease? _lease;

  @override
  void initState() {
    super.initState();
    _lease = (widget.awake ?? ScreenAwake.instance()).acquire();
  }

  @override
  void dispose() {
    _lease?.release();
    _lease = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
