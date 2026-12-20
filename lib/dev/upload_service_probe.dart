// lib/dev/upload_service_probe.dart
//
// Prueba corta del servicio en primer plano de Android en teléfonos reales
// (M-37a, SYNC-30). NO es parte de la app: es un punto de entrada aparte que
// simula una subida (un aviso de avance cada 30 s) sin motor, sin sesión y sin
// red, para responder: ¿sigue corriendo con la pantalla apagada y el servicio
// activo? Procedimiento y tabla de resultados: docs/servicio-primer-plano-android.md.
//
//   flutter build apk --debug -t lib/dev/upload_service_probe.dart
//   flutter run -t lib/dev/upload_service_probe.dart

import 'dart:async';

import 'package:flutter/material.dart';

import '../infra/notifications/notification_permission_adapters.dart';
import '../infra/notifications/notification_service.dart';
import '../infra/sync/foreground/app_upload_foreground_service.dart';
import '../infra/sync/foreground/upload_progress.dart';

const int _photos = 40;
const Duration _tick = Duration(seconds: 30);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationService.instance.initialize();
  await AppUploadForegroundService.instance().stopLeftover();
  runApp(const MaterialApp(home: _ProbePage()));
}

class _ProbePage extends StatefulWidget {
  const _ProbePage();

  @override
  State<_ProbePage> createState() => _ProbePageState();
}

class _ProbePageState extends State<_ProbePage> {
  final _service = AppUploadForegroundService.instance();
  Timer? _timer;
  int _ticks = 0;
  DateTime? _startedAt;
  DateTime? _lastTickAt;
  bool _serviceStarted = false;

  Future<void> _start() async {
    await const PermissionHandlerNotificationGateway().request();
    _ticks = 0;
    _startedAt = DateTime.now();
    _lastTickAt = _startedAt;
    _serviceStarted = await _service.start(_progress(1));
    _timer?.cancel();
    _timer = Timer.periodic(_tick, (_) async {
      _ticks++;
      _lastTickAt = DateTime.now();
      if (mounted) setState(() {});
      if (_ticks >= _photos) return _stop();
      await _service.update(_progress(_ticks + 1));
    });
    setState(() {});
  }

  UploadProgress _progress(int photo) => UploadProgress(
    reportLabel: 'Prueba',
    photoNumber: photo,
    photoTotal: _photos,
    photoFraction: 0.5,
  );

  Future<void> _stop() async {
    _timer?.cancel();
    _timer = null;
    await _service.stop();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _ago(DateTime? t) =>
      t == null ? '-' : '${DateTime.now().difference(t).inSeconds} s atrás';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Prueba del servicio de envío')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Servicio iniciado: ${_serviceStarted ? 'sí' : 'no'}'),
            Text('Avisos emitidos: $_ticks de $_photos (uno cada 30 s)'),
            Text('Inicio: ${_ago(_startedAt)}'),
            Text('Último aviso: ${_ago(_lastTickAt)}'),
            const SizedBox(height: 16),
            const Text(
              'Tocá «Iniciar», apagá la pantalla 10 minutos y volvé: los '
              'avisos emitidos tienen que ser ~20 y la notificación seguir ahí.',
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _start, child: const Text('Iniciar')),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: _stop, child: const Text('Detener')),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => setState(() {}),
              child: const Text('Actualizar pantalla'),
            ),
          ],
        ),
      ),
    );
  }
}
