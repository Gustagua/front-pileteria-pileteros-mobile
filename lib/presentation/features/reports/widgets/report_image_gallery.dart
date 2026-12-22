import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart' show ReporteImagen;
import 'package:sync_engine/sync_engine.dart' show JobState;

import '../../../../data/services/report_photo_loader.dart';
import '../../../../domain/entities/report_photo.dart';
import '../../sync/viewmodels/sync_status_controller.dart';
import 'report_photo_notices.dart';
import 'report_photo_view.dart';
import 'report_unsent_photos_notice.dart';

/// Galería de fotos del detalle de un reporte: imagen principal con
/// navegación, tira de miniaturas y zoom a pantalla completa.
///
/// Las fotos archivadas ([isReportPhotoArchived]) se muestran como el cuadro
/// «Foto archivada (histórico)»: no se piden a la red y no se pueden ampliar.
///
/// Una foto pendiente de envío se muestra solo si el archivo está en este
/// teléfono; las demás pendientes y las descartadas no entran en la galería y
/// se avisan debajo.
///
/// Las que se ven desde el teléfono y todavía no se enviaron también se avisan
/// ([UnsentPhotosNotice]); el aviso sigue a la cola de envío ([sync]) y
/// desaparece cuando el servidor confirma la foto.
class ReportImageGallery extends StatefulWidget {
  const ReportImageGallery({
    super.key,
    required this.imagenes,
    required this.loader,
    this.sync,
    this.onOpenSync,
    this.onPhotoRemoved,
  });

  final List<ReporteImagen> imagenes;
  final ReportPhotoLoader loader;

  /// La cola de envío del usuario, o `null` si no hay (motor sin arrancar).
  final SyncStatusController? sync;

  /// Abre «Sincronización».
  final VoidCallback? onOpenSync;

  /// Una foto sin enviar salió de la cola (se descartó o se sacó de nuevo): lo
  /// que dice el servidor del reporte puede haber cambiado.
  final VoidCallback? onPhotoRemoved;

  @override
  State<ReportImageGallery> createState() => _ReportImageGalleryState();
}

class _ReportImageGalleryState extends State<ReportImageGallery> {
  int _selectedImageIndex = 0;

  /// Las pendientes que están en el teléfono; `null` mientras se averigua.
  Set<ReporteImagen>? _localPending;
  int _check = 0;

  /// El último estado visto en la cola de cada foto pendiente que está en el
  /// teléfono (por `foto_id`).
  final Map<String, JobState> _seen = {};

  @override
  void initState() {
    super.initState();
    _listenQueue(widget.sync);
    _findLocalPending();
  }

  @override
  void didUpdateWidget(ReportImageGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    final queueChanged = oldWidget.sync != widget.sync;
    if (queueChanged) {
      oldWidget.sync?.removeListener(_onQueueChanged);
      _seen.clear();
      _listenQueue(widget.sync);
    }
    if (oldWidget.imagenes != widget.imagenes) {
      _findLocalPending();
    } else if (queueChanged) {
      _trackQueue();
    }
  }

  @override
  void dispose() {
    widget.sync?.removeListener(_onQueueChanged);
    super.dispose();
  }

  void _listenQueue(SyncStatusController? sync) {
    if (sync == null) return;
    sync.addListener(_onQueueChanged);
    unawaited(sync.refresh());
  }

  void _onQueueChanged() {
    if (!mounted) return;
    final removed = _trackQueue();
    setState(() {
      if (removed) _findLocalPending();
    });
    if (removed) widget.onPhotoRemoved?.call();
  }

  static String? _photoId(ReporteImagen photo) =>
      photo is ArchivableReportPhoto ? photo.fotoId : null;

  /// Anota cómo está en la cola cada foto pendiente que está en el teléfono.
  /// Devuelve `true` si una que faltaba enviar ya no está.
  bool _trackQueue() {
    final sync = widget.sync;
    if (sync == null || sync.status != SyncLoadStatus.ready) return false;
    var removed = false;
    for (final photo in _localPending ?? const <ReporteImagen>{}) {
      final id = _photoId(photo);
      if (id == null) continue;
      final job = sync.job(id);
      if (job != null) {
        _seen[id] = job.state;
      } else if (_seen[id] != null && _seen[id] != JobState.done) {
        // Una hecha que se purga sigue contando como enviada.
        _seen.remove(id);
        removed = true;
      }
    }
    return removed;
  }

  /// El estado en la cola de [photo]; `null` si no se sabe.
  JobState? _jobState(ReporteImagen photo) {
    final id = _photoId(photo);
    if (id == null) return null;
    return widget.sync?.job(id)?.state ?? _seen[id];
  }

  static bool _isPending(ReporteImagen photo) =>
      reportPhotoUploadState(photo) == PhotoUploadState.pendiente;

  Future<void> _findLocalPending() async {
    final check = ++_check;
    final pending = widget.imagenes.where(_isPending).toList();
    if (pending.isEmpty) {
      _localPending = const {};
      return;
    }
    _localPending = null;
    final found = <ReporteImagen>{};
    for (final photo in pending) {
      if (await widget.loader.localFile(photo) != null) found.add(photo);
    }
    if (!mounted || check != _check) return;
    setState(() {
      _localPending = found;
      _trackQueue();
    });
  }

  @override
  Widget build(BuildContext context) {
    final localPending = _localPending;
    var missing = 0;
    var discarded = 0;
    var unsent = 0;
    var needsAttention = false;
    final shown = <ReporteImagen>[];
    for (final photo in widget.imagenes) {
      switch (reportPhotoUploadState(photo)) {
        case PhotoUploadState.descartada:
          discarded++;
        case PhotoUploadState.pendiente:
          if (localPending == null) continue;
          if (!localPending.contains(photo)) {
            missing++;
            continue;
          }
          shown.add(photo);
          // Hecha en la cola = el servidor ya la confirmó.
          final state = _jobState(photo);
          if (state == JobState.done) continue;
          unsent++;
          if (state == JobState.invalid) needsAttention = true;
        case PhotoUploadState.vinculada:
          shown.add(photo);
      }
    }

    if (shown.isEmpty && localPending == null) {
      return const Card(
        child: SizedBox(
          height: 200,
          child: Center(
            child: CircularProgressIndicator(
              semanticsLabel: kPhotoLoadingLabel,
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Si todas faltan o se descartaron, «Sin imágenes» sería engañoso.
        if (shown.isNotEmpty || (missing == 0 && discarded == 0))
          _buildGallery(context, shown),
        if (unsent > 0) ...[
          const SizedBox(height: 8),
          UnsentPhotosNotice(
            count: unsent,
            needsAttention: needsAttention,
            onOpenSync: widget.onOpenSync,
          ),
        ],
        if (missing > 0) ...[
          const SizedBox(height: 8),
          PendingPhotosNotice(
            pending: missing,
            total: widget.imagenes.length - discarded,
          ),
        ],
        if (discarded > 0) ...[
          const SizedBox(height: 8),
          DiscardedPhotosNotice(count: discarded),
        ],
      ],
    );
  }

  Widget _buildGallery(BuildContext context, List<ReporteImagen> imagenes) {
    final theme = Theme.of(context);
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
                  child: ReportPhotoView(
                    photo: imagenes[selected],
                    loader: widget.loader,
                  ),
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
                              loader: widget.loader,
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
        loader: widget.loader,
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
    required this.loader,
    required this.initialIndex,
    required this.onIndexChanged,
  });

  final List<ReporteImagen> imagenes;
  final ReportPhotoLoader loader;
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
                    loader: widget.loader,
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
