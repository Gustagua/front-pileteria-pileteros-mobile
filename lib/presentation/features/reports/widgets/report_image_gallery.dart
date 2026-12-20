import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart' show ReporteImagen;

import '../../../../domain/entities/report_photo.dart';
import 'report_photo_view.dart';

/// Galería de fotos del detalle de un reporte: imagen principal con
/// navegación, tira de miniaturas y zoom a pantalla completa.
///
/// Las fotos archivadas ([isReportPhotoArchived]) se muestran como el cuadro
/// «Foto archivada (histórico)»: no se piden a la red y no se pueden ampliar.
class ReportImageGallery extends StatefulWidget {
  const ReportImageGallery({super.key, required this.imagenes});

  final List<ReporteImagen> imagenes;

  @override
  State<ReportImageGallery> createState() => _ReportImageGalleryState();
}

class _ReportImageGalleryState extends State<ReportImageGallery> {
  int _selectedImageIndex = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final imagenes = widget.imagenes;
    // Si la lista cambió (recarga), el índice no puede quedar fuera de rango.
    final selected = _selectedImageIndex.clamp(
      0,
      imagenes.isEmpty ? 0 : imagenes.length - 1,
    );

    if (imagenes.isEmpty) {
      return Card(
        child: Container(
          height: 200,
          alignment: Alignment.center,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.image_not_supported,
                size: 48,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
              ),
              const SizedBox(height: 12),
              Text(
                'Sin imágenes',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // Imagen principal con navegación
          Stack(
            children: [
              GestureDetector(
                // Una foto archivada no tiene imagen que ampliar.
                onTap: isReportPhotoArchived(imagenes[selected])
                    ? null
                    : () => _showImageZoom(imagenes),
                child: AspectRatio(
                  aspectRatio: 16 / 10,
                  child: ReportPhotoView(photo: imagenes[selected]),
                ),
              ),
              // Indicador de zoom
              if (!isReportPhotoArchived(imagenes[selected]))
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(
                      Icons.zoom_in,
                      color: Colors.white,
                      size: 18,
                    ),
                  ),
                ),
              // Contador
              Positioned(
                top: 8,
                left: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${selected + 1} / ${imagenes.length}',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ),
              // Botones prev/next
              if (imagenes.length > 1) ...[
                Positioned(
                  left: 8,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _buildNavButton(
                      icon: Icons.chevron_left,
                      onTap: selected > 0
                          ? () => setState(
                              () => _selectedImageIndex =
                                  (_selectedImageIndex - 1).clamp(
                                    0,
                                    imagenes.length - 1,
                                  ),
                            )
                          : null,
                    ),
                  ),
                ),
                Positioned(
                  right: 8,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _buildNavButton(
                      icon: Icons.chevron_right,
                      onTap: selected < imagenes.length - 1
                          ? () => setState(
                              () => _selectedImageIndex =
                                  (_selectedImageIndex + 1).clamp(
                                    0,
                                    imagenes.length - 1,
                                  ),
                            )
                          : null,
                    ),
                  ),
                ),
              ],
            ],
          ),
          // Thumbnails
          if (imagenes.length > 1)
            Container(
              padding: const EdgeInsets.all(8),
              child: SizedBox(
                height: 50,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: imagenes.length,
                  itemBuilder: (context, index) {
                    final isSelected = index == selected;
                    return GestureDetector(
                      onTap: () => setState(() => _selectedImageIndex = index),
                      child: Container(
                        width: 50,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isSelected
                                ? theme.colorScheme.primary
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Opacity(
                            opacity: isSelected ? 1.0 : 0.6,
                            child: ReportPhotoView(
                              photo: imagenes[index],
                              variant: ReportPhotoVariant.thumbnail,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildNavButton({required IconData icon, VoidCallback? onTap}) {
    final isEnabled = onTap != null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: isEnabled ? Colors.black54 : Colors.black26,
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            color: isEnabled ? Colors.white : Colors.white38,
            size: 24,
          ),
        ),
      ),
    );
  }

  void _showImageZoom(List<ReporteImagen> imagenes) {
    showDialog(
      context: context,
      barrierColor: Colors.black87,
      builder: (context) => _ImageZoomDialog(
        imagenes: imagenes,
        initialIndex: _selectedImageIndex.clamp(0, imagenes.length - 1),
        onIndexChanged: (index) => setState(() => _selectedImageIndex = index),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// DIALOG DE ZOOM DE IMÁGENES
// ══════════════════════════════════════════════════════════════════════════════

class _ImageZoomDialog extends StatefulWidget {
  const _ImageZoomDialog({
    required this.imagenes,
    required this.initialIndex,
    required this.onIndexChanged,
  });

  final List<ReporteImagen> imagenes;
  final int initialIndex;
  final ValueChanged<int> onIndexChanged;

  @override
  State<_ImageZoomDialog> createState() => _ImageZoomDialogState();
}

class _ImageZoomDialogState extends State<_ImageZoomDialog> {
  late int _currentIndex;
  late PageController _pageController;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // PageView con imágenes
          PageView.builder(
            controller: _pageController,
            itemCount: widget.imagenes.length,
            onPageChanged: (index) {
              setState(() => _currentIndex = index);
              widget.onIndexChanged(index);
            },
            itemBuilder: (context, index) {
              return InteractiveViewer(
                minScale: 0.5,
                maxScale: 4.0,
                child: Center(
                  child: ReportPhotoView(
                    photo: widget.imagenes[index],
                    variant: ReportPhotoVariant.zoom,
                    fit: BoxFit.contain,
                  ),
                ),
              );
            },
          ),

          // Botón cerrar
          Positioned(
            top: 16,
            right: 16,
            child: IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close, color: Colors.white, size: 28),
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
            ),
          ),

          // Contador
          Positioned(
            top: 16,
            left: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                '${_currentIndex + 1} / ${widget.imagenes.length}',
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
            ),
          ),

          // Navegación
          if (widget.imagenes.length > 1) ...[
            Positioned(
              left: 16,
              top: 0,
              bottom: 0,
              child: Center(
                child: IconButton(
                  onPressed: _currentIndex > 0
                      ? () => _pageController.previousPage(
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeInOut,
                        )
                      : null,
                  icon: const Icon(Icons.chevron_left, size: 36),
                  color: Colors.white,
                  disabledColor: Colors.white38,
                ),
              ),
            ),
            Positioned(
              right: 16,
              top: 0,
              bottom: 0,
              child: Center(
                child: IconButton(
                  onPressed: _currentIndex < widget.imagenes.length - 1
                      ? () => _pageController.nextPage(
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeInOut,
                        )
                      : null,
                  icon: const Icon(Icons.chevron_right, size: 36),
                  color: Colors.white,
                  disabledColor: Colors.white38,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
