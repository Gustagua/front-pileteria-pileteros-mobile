// lib/presentation/features/settings/widgets/photo_wifi_only_tile.dart
//
// El renglón de Configuración «Subir fotos solo con Wi-Fi» (SYNC-33,
// mobile#40): un interruptor, lo que hace cada posición y, cuando hay fotos
// esperando el Wi-Fi, cuántos MB quedan y qué hacer.

import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';

import '../../../../infra/sync/photo_policy/photo_upload_preference.dart';
import '../../sync/sync_texts.dart';
import '../viewmodels/photo_wifi_only_controller.dart';

class PhotoWifiOnlyTile extends StatefulWidget {
  const PhotoWifiOnlyTile({
    super.key,
    required this.preference,
    required this.onChanged,
    this.progress,
  });

  final PhotoUploadPreference preference;

  /// Se llama cuando el cambio quedó guardado (avisa al motor).
  final VoidCallback onChanged;

  /// Los avisos de avance del motor; sin ellos no hay aviso de MB.
  final SyncProgressPort? progress;

  @override
  State<PhotoWifiOnlyTile> createState() => _PhotoWifiOnlyTileState();
}

class _PhotoWifiOnlyTileState extends State<PhotoWifiOnlyTile> {
  late final PhotoWifiOnlyController _controller;

  @override
  void initState() {
    super.initState();
    _controller = PhotoWifiOnlyController(
      preference: widget.preference,
      onChanged: widget.onChanged,
      progress: widget.progress,
    );
    _controller.start();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _toggle(bool value) async {
    final saved = await _controller.setWifiOnly(value);
    if (saved || !mounted || !_controller.saveFailed) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..clearSnackBars()
      ..showSnackBar(const SnackBar(content: Text(kPhotosWifiOnlySaveFailed)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final c = _controller;
        final value = c.wifiOnly;
        final theme = Theme.of(context);
        final String hint;
        if (c.loadFailed) {
          hint = kPhotosWifiOnlyLoadFailed;
        } else if (value == null) {
          hint = kPhotosWifiOnlyLoading;
        } else {
          hint = value ? kPhotosWifiOnlyOnHint : kPhotosWifiOnlyOffHint;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.wifi),
              title: const Text(kPhotosWifiOnlyTitle),
              subtitle: Text(hint),
              value: value ?? false,
              onChanged: value == null || c.isSaving ? null : _toggle,
            ),
            if (c.photosWaiting)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  GustaguaSpacing.md,
                  0,
                  GustaguaSpacing.md,
                  GustaguaSpacing.md,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, color: theme.colorScheme.primary),
                    const SizedBox(width: GustaguaSpacing.sm),
                    Expanded(
                      child: Text(
                        syncPhotosWaitForWifiText(c.waitingBytes, inSettings: true),
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
