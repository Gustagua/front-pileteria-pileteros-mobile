// lib/presentation/features/app_update/update_required_screen.dart
//
// Pantalla «Actualizá la app» (SYNC-42): la versión instalada quedó por debajo
// de la mínima del servidor. No ofrece otra salida que actualizar.

import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../../infra/app_version/store_opener.dart';
import '../../../infra/app_version/version_requirement.dart';

const String kUpdateRequiredTitle = 'Actualizá la app';
const String kUpdateRequiredMessage =
    'Esta versión de la app ya no se puede usar. Instalá la última versión '
    'para seguir trabajando.';
const String kUpdateRequiredButton = 'Actualizar';
const String kUpdateRequiredNoLink =
    'Buscá GPGustagua en la tienda de aplicaciones de tu teléfono y '
    'actualizala.';
const String kUpdateRequiredOpenFailed =
    'No pudimos abrir la tienda. Buscá GPGustagua en la tienda de '
    'aplicaciones de tu teléfono y actualizala.';

class UpdateRequiredScreen extends StatefulWidget {
  const UpdateRequiredScreen({
    super.key,
    required this.requirement,
    required this.installedVersion,
    required this.openStore,
  });

  final VersionRequirement requirement;

  /// Versión instalada, para mostrarla junto a la mínima (puede faltar).
  final String? installedVersion;

  final StoreOpener openStore;

  @override
  State<UpdateRequiredScreen> createState() => _UpdateRequiredScreenState();
}

class _UpdateRequiredScreenState extends State<UpdateRequiredScreen> {
  bool _isOpening = false;
  bool _hasOpenFailed = false;

  Future<void> _open() async {
    final url = widget.requirement.updateUrl;
    // Un segundo toque mientras se abre no lanza otra apertura.
    if (url == null || _isOpening) return;
    setState(() {
      _isOpening = true;
      _hasOpenFailed = false;
    });
    var opened = false;
    try {
      opened = await widget.openStore(url);
    } catch (_) {
      opened = false;
    }
    if (!mounted) return;
    setState(() {
      _isOpening = false;
      _hasOpenFailed = !opened;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasLink = widget.requirement.updateUrl != null;
    final installed = widget.installedVersion;
    final versions = installed == null
        ? 'Versión mínima: ${widget.requirement.minVersion}'
        : 'Tu versión: $installed · Mínima: ${widget.requirement.minVersion}';

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.all(GustaguaSpacing.xl),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: constraints.maxHeight - GustaguaSpacing.xl * 2,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: GustaguaLogo.mark(size: 96)),
                  const SizedBox(height: GustaguaSpacing.xl),
                  Text(
                    kUpdateRequiredTitle,
                    style: theme.textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: GustaguaSpacing.md),
                  Text(
                    kUpdateRequiredMessage,
                    style: theme.textTheme.bodyLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: GustaguaSpacing.sm),
                  Text(
                    versions,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: GustaguaSpacing.xl),
                  if (hasLink)
                    AdaptiveButton(
                      text: kUpdateRequiredButton,
                      onPressed: _isOpening ? null : _open,
                    )
                  else
                    Text(
                      kUpdateRequiredNoLink,
                      style: theme.textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                  if (_hasOpenFailed) ...[
                    const SizedBox(height: GustaguaSpacing.md),
                    Text(
                      kUpdateRequiredOpenFailed,
                      key: const Key('update_required_open_failed'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                      textAlign: TextAlign.center,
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
