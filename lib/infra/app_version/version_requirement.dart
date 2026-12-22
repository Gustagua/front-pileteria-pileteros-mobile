// lib/infra/app_version/version_requirement.dart
//
// Lo que el servidor exige a esta app (fila de `public.app_versions`).

import '../../domain/services/app_version.dart';

/// Versión mínima que el servidor acepta y a dónde ir a actualizar.
class VersionRequirement {
  const VersionRequirement({required this.minVersion, this.updateUrl});

  /// Texto original de `min_version` (se muestra tal cual al piletero).
  final String minVersion;

  /// Enlace a la tienda (`update_url`). `null` si no hay uno válido.
  final Uri? updateUrl;

  /// Arma el requisito desde una fila de `app_versions`. Devuelve `null` si
  /// no hay fila o si `min_version` no se puede leer: sin una mínima clara no
  /// se bloquea a nadie.
  ///
  /// `update_url` solo se acepta si es `https` con host: un enlace raro de la
  /// base no debe poder abrir otra cosa que una página web.
  static VersionRequirement? fromRow(Map<String, dynamic>? row) {
    if (row == null) return null;
    final min = row['min_version'];
    if (min is! String || AppVersion.tryParse(min) == null) return null;

    Uri? url;
    final rawUrl = row['update_url'];
    if (rawUrl is String && rawUrl.trim().isNotEmpty) {
      final parsed = Uri.tryParse(rawUrl.trim());
      if (parsed != null &&
          parsed.scheme == 'https' &&
          parsed.host.isNotEmpty) {
        url = parsed;
      }
    }
    return VersionRequirement(minVersion: min.trim(), updateUrl: url);
  }
}
