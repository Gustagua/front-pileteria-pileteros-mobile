import 'package:flutter/material.dart';

import '../../../data/datasources/impl/catalog_retention.dart';
import 'retired_texts.dart';

/// El botón que lleva a registrar la salida (mobile#149).
const String kRegisterExit = 'Registrar salida';

/// El hotel de la visita abierta cuando ya no se ofrece (borrado, desasignado o
/// inactivo): dice que no está disponible y lo único que ofrece es registrar la
/// salida (mobile#149).
class UnavailableHotelCard extends StatelessWidget {
  const UnavailableHotelCard({
    super.key,
    required this.nombre,
    this.onRegisterExit,
  });

  final String nombre;

  /// `null` si ya no hay visita abierta: no hay salida que registrar.
  final VoidCallback? onRegisterExit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onErrorContainer;
    return Card(
      color: theme.colorScheme.errorContainer,
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.hotel, color: color),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    nombre,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: color,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline, color: color),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    retiredTitle(CatalogKind.cuentas),
                    style: theme.textTheme.bodyLarge?.copyWith(color: color),
                  ),
                ),
              ],
            ),
            if (onRegisterExit != null) ...[
              const SizedBox(height: 16),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: FilledButton.icon(
                  onPressed: onRegisterExit,
                  icon: const Icon(Icons.logout_rounded),
                  label: const Text(kRegisterExit, textAlign: TextAlign.center),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
