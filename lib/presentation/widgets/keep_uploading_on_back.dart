// lib/presentation/widgets/keep_uploading_on_back.dart
//
// Atrás en la pantalla principal con subidas en curso (mobile#70): en vez de
// cerrar la app (y con ella el motor que sube), la deja en segundo plano y la
// subida sigue. Sin subidas en curso, Atrás se comporta como siempre.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../infra/sync/foreground/app_back_gateway.dart';

class KeepUploadingOnBack extends StatelessWidget {
  const KeepUploadingOnBack({
    super.key,
    required this.uploading,
    required this.gateway,
    required this.child,
  });

  /// true mientras el servicio de subida está encendido.
  final ValueListenable<bool> uploading;

  final AppBackGateway gateway;
  final Widget child;

  Future<void> _handleBack() async {
    final moved = await gateway.moveToBackground();
    // Si el sistema no pudo, Atrás hace lo de siempre: cerrar la app. El
    // servicio se apaga solo con ella (lo detiene `MainActivity.onDestroy`).
    if (!moved) await SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: uploading,
      child: child,
      builder: (context, isUploading, child) => PopScope(
        canPop: !isUploading,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) unawaited(_handleBack());
        },
        child: child!,
      ),
    );
  }
}
