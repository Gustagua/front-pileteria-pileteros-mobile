// lib/presentation/features/settings/widgets/background_upload_tile.dart
//
// El renglón de Configuración «Subir en segundo plano» (solo Android,
// mobile#90): un interruptor y lo que hace cada posición. Recibe la preferencia
// y los apagados automáticos: se prueba sin `sl`.

import 'package:flutter/material.dart';

import '../../../../infra/sync/foreground/background_upload_preference.dart';
import '../background_upload_texts.dart';
import '../viewmodels/background_upload_controller.dart';

class BackgroundUploadTile extends StatefulWidget {
  const BackgroundUploadTile({
    super.key,
    required this.preference,
    this.fallbacks,
  });

  final BackgroundUploadPreference preference;

  /// Se emite cuando la app apagó sola la subida en segundo plano.
  final Stream<BackgroundUploadFailure>? fallbacks;

  @override
  State<BackgroundUploadTile> createState() => _BackgroundUploadTileState();
}

class _BackgroundUploadTileState extends State<BackgroundUploadTile> {
  late final BackgroundUploadController _controller;

  @override
  void initState() {
    super.initState();
    _controller = BackgroundUploadController(
      preference: widget.preference,
      fallbacks: widget.fallbacks,
    );
    _controller.start();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _toggle(bool value) async {
    final saved = await _controller.setEnabled(value);
    if (saved || !mounted || !_controller.saveFailed) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..clearSnackBars()
      ..showSnackBar(const SnackBar(content: Text(kBackgroundUploadSaveFailed)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final c = _controller;
        final value = c.enabled;
        final String hint;
        if (c.loadFailed) {
          hint = kBackgroundUploadLoadFailed;
        } else if (value == null) {
          hint = kBackgroundUploadLoading;
        } else if (c.turnedOffByApp) {
          hint = '$kBackgroundUploadOffHint $kBackgroundUploadAutoOffHint';
        } else {
          hint = value ? kBackgroundUploadOnHint : kBackgroundUploadOffHint;
        }
        return SwitchListTile(
          secondary: const Icon(Icons.cloud_upload_outlined),
          title: const Text(kBackgroundUploadTitle),
          subtitle: Text(hint),
          value: value ?? false,
          onChanged: value == null || c.isSaving ? null : _toggle,
        );
      },
    );
  }
}
