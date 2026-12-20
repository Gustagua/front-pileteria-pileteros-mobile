import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart' show ReporteImagen;

import '../../../../domain/entities/report_photo.dart';

/// Texto del cuadro de una foto archivada.
const String kArchivedPhotoLabel = 'Foto archivada (histórico)';

/// Dónde se muestra la foto: define el tamaño de los íconos y los colores.
enum ReportPhotoVariant {
  /// Imagen principal del detalle.
  main,

  /// Miniatura de la tira (50 px): el cuadro lleva solo el ícono.
  thumbnail,

  /// Pantalla completa sobre fondo negro.
  zoom,
}

/// Una foto de un reporte del servidor.
///
/// Si está archivada (ver [isReportPhotoArchived]) muestra el cuadro
/// «Foto archivada (histórico)» y **no pide la imagen** a la red. Si no, la
/// descarga con `CachedNetworkImage`, con indicador de carga y un ícono si
/// falla.
class ReportPhotoView extends StatelessWidget {
  const ReportPhotoView({
    super.key,
    required this.photo,
    this.variant = ReportPhotoVariant.main,
    this.fit = BoxFit.cover,
  });

  final ReporteImagen photo;
  final ReportPhotoVariant variant;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    if (isReportPhotoArchived(photo)) {
      return _ArchivedPhotoBox(variant: variant);
    }
    final theme = Theme.of(context);
    return CachedNetworkImage(
      imageUrl: photo.url,
      fit: fit,
      placeholder: (_, __) => switch (variant) {
        ReportPhotoVariant.main => Container(
          color: theme.colorScheme.surfaceContainerHighest,
          child: const Center(child: CircularProgressIndicator()),
        ),
        ReportPhotoVariant.thumbnail => Container(
          color: theme.colorScheme.surfaceContainerHighest,
        ),
        ReportPhotoVariant.zoom => const Center(
          child: CircularProgressIndicator(),
        ),
      },
      errorWidget: (_, __, ___) => switch (variant) {
        ReportPhotoVariant.main => Container(
          color: theme.colorScheme.surface,
          child: Icon(
            Icons.broken_image,
            size: 48,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
          ),
        ),
        ReportPhotoVariant.thumbnail => const Icon(
          Icons.broken_image,
          size: 16,
        ),
        ReportPhotoVariant.zoom => const Icon(
          Icons.broken_image,
          size: 64,
          color: Colors.white54,
        ),
      },
    );
  }
}

class _ArchivedPhotoBox extends StatelessWidget {
  const _ArchivedPhotoBox({required this.variant});

  final ReportPhotoVariant variant;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isZoom = variant == ReportPhotoVariant.zoom;
    final color = isZoom
        ? Colors.white70
        : theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final background = switch (variant) {
      ReportPhotoVariant.main => theme.colorScheme.surfaceContainerHighest,
      ReportPhotoVariant.thumbnail => theme.colorScheme.surfaceContainerHighest,
      ReportPhotoVariant.zoom => Colors.black,
    };

    if (variant == ReportPhotoVariant.thumbnail) {
      return Semantics(
        label: kArchivedPhotoLabel,
        child: Tooltip(
          message: kArchivedPhotoLabel,
          child: ColoredBox(
            color: background,
            child: Center(
              child: Icon(Icons.inventory_2_outlined, size: 20, color: color),
            ),
          ),
        ),
      );
    }

    // En la imagen principal, los botones ‹ › (8 px de borde + 36 de ancho)
    // quedan sobre los costados: el contenido deja 52 px libres a cada lado.
    final isMain = variant == ReportPhotoVariant.main;
    final padding = isMain
        ? const EdgeInsets.symmetric(horizontal: 52, vertical: 4)
        : const EdgeInsets.all(16);

    return Semantics(
      label: kArchivedPhotoLabel,
      excludeSemantics: true,
      child: ColoredBox(
        color: background,
        child: Center(
          // Con el texto muy ampliado el cuadro puede quedar chico: que scrollee
          // en vez de desbordar.
          child: SingleChildScrollView(
            padding: padding,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.inventory_2_outlined,
                  size: isMain ? 32 : 48,
                  color: color,
                ),
                SizedBox(height: isMain ? 6 : 12),
                Text(
                  kArchivedPhotoLabel,
                  textAlign: TextAlign.center,
                  style:
                      (isMain
                              ? theme.textTheme.bodyMedium
                              : theme.textTheme.bodyLarge)
                          ?.copyWith(color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
