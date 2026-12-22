import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart' show ReporteImagen;

import '../../../../data/services/report_photo_loader.dart';
import '../../../../domain/entities/report_photo.dart';
import '../../../../domain/services/photo_url_signer.dart';

/// Texto del cuadro de una foto archivada.
const String kArchivedPhotoLabel = 'Foto archivada (histórico)';

/// Aviso de una foto que no se pudo mostrar (el mismo de la web).
const String kPhotoLoadFailedLabel = 'No se pudo cargar la foto.';

/// Texto leído mientras la foto carga (el mismo de la web).
const String kPhotoLoadingLabel = 'Cargando foto';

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
/// «Foto archivada (histórico)» y **no pide nada**. Si no, consigue el archivo
/// con [ReportPhotoLoader] (teléfono, caché o link firmado). Si no se puede,
/// avisa y, cuando volver a intentar tiene sentido, ofrece «Reintentar»; nunca
/// muestra el error crudo.
class ReportPhotoView extends StatefulWidget {
  const ReportPhotoView({
    super.key,
    required this.photo,
    required this.loader,
    this.variant = ReportPhotoVariant.main,
    this.fit = BoxFit.cover,
  });

  final ReporteImagen photo;
  final ReportPhotoLoader loader;
  final ReportPhotoVariant variant;
  final BoxFit fit;

  @override
  State<ReportPhotoView> createState() => _ReportPhotoViewState();
}

class _ReportPhotoViewState extends State<ReportPhotoView> {
  File? _file;
  bool _loading = false;
  bool _retryable = false;

  /// Falló al conseguir el archivo (no al leerlo como imagen).
  bool _loadFailed = false;
  bool _useLocal = true;
  int _attempt = 0;
  StreamSubscription<String>? _downloads;

  @override
  void initState() {
    super.initState();
    _listen();
    _load();
  }

  @override
  void didUpdateWidget(ReportPhotoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loader != widget.loader) {
      unawaited(_downloads?.cancel());
      _listen();
    }
    if (!_isSamePhoto(oldWidget.photo, widget.photo)) {
      _file = null;
      _useLocal = true;
      _load();
    }
  }

  @override
  void dispose() {
    unawaited(_downloads?.cancel());
    super.dispose();
  }

  static bool _isSamePhoto(ReporteImagen a, ReporteImagen b) =>
      a.id == b.id &&
      a.url == b.url &&
      isReportPhotoArchived(a) == isReportPhotoArchived(b);

  void _listen() {
    _downloads = widget.loader.downloaded.listen((key) {
      if (_loadFailed && key == ReportPhotoLoader.cacheKeyOf(widget.photo)) {
        _retry();
      }
    });
  }

  Future<void> _load() async {
    final attempt = ++_attempt;
    _loadFailed = false;
    if (isReportPhotoArchived(widget.photo)) {
      _loading = false;
      return;
    }
    _loading = true;
    try {
      final file = await widget.loader.load(widget.photo, useLocal: _useLocal);
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _file = file;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _file = null;
        _loading = false;
        _loadFailed = true;
        _retryable = error is! PhotoUrlException || error.retryable;
      });
    }
  }

  void _retry() {
    if (_loading || !mounted) return;
    setState(() {
      _file = null;
      _load();
    });
  }

  /// El archivo no se pudo leer como imagen: se descarta. Si era el del
  /// teléfono, se prueba con el del servidor.
  Future<void> _onDecodeError(File file) async {
    if (!mounted || _file?.path != file.path) return;
    final attempt = ++_attempt;
    final local = _useLocal
        ? await widget.loader.localFile(widget.photo)
        : null;
    if (!mounted || attempt != _attempt) return;
    if (local?.path == file.path) {
      _useLocal = false;
      setState(() {
        _file = null;
        _load();
      });
      return;
    }
    await widget.loader.discard(widget.photo);
    if (!mounted || attempt != _attempt) return;
    setState(() {
      _file = null;
      _retryable = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (isReportPhotoArchived(widget.photo)) {
      return _ArchivedPhotoBox(variant: widget.variant);
    }
    if (_loading) return _LoadingPhotoBox(variant: widget.variant);
    final file = _file;
    if (file == null) {
      return _FailedPhotoBox(
        variant: widget.variant,
        onRetry: _retryable ? _retry : null,
      );
    }
    return Image.file(
      file,
      fit: widget.fit,
      errorBuilder: (_, _, _) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => unawaited(_onDecodeError(file)),
        );
        return _LoadingPhotoBox(variant: widget.variant);
      },
    );
  }
}

class _LoadingPhotoBox extends StatelessWidget {
  const _LoadingPhotoBox({required this.variant});

  final ReportPhotoVariant variant;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const spinner = Center(
      child: CircularProgressIndicator(semanticsLabel: kPhotoLoadingLabel),
    );
    return switch (variant) {
      ReportPhotoVariant.main => ColoredBox(
        color: theme.colorScheme.surfaceContainerHighest,
        child: spinner,
      ),
      ReportPhotoVariant.thumbnail => ColoredBox(
        color: theme.colorScheme.surfaceContainerHighest,
      ),
      ReportPhotoVariant.zoom => spinner,
    };
  }
}

class _FailedPhotoBox extends StatelessWidget {
  const _FailedPhotoBox({required this.variant, this.onRetry});

  final ReportPhotoVariant variant;

  /// `null` si volver a intentar no sirve (por ejemplo, sin acceso).
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (variant == ReportPhotoVariant.thumbnail) {
      // Tocar la miniatura elige la foto: el reintento está en la grande.
      return Semantics(
        label: kPhotoLoadFailedLabel,
        child: const Icon(Icons.broken_image, size: 16),
      );
    }

    final isMain = variant == ReportPhotoVariant.main;
    final color = isMain ? theme.colorScheme.onSurface : Colors.white;
    return ColoredBox(
      color: isMain ? theme.colorScheme.surface : Colors.black,
      child: Center(
        // Con texto muy ampliado o un cuadro chico, se desplaza en vez de
        // desbordar. En la imagen principal quedan libres los costados de los
        // botones ‹ ›.
        child: SingleChildScrollView(
          padding: isMain
              ? const EdgeInsets.symmetric(horizontal: 52, vertical: 4)
              : const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.broken_image,
                size: isMain ? 32 : 64,
                color: color.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 8),
              Text(
                kPhotoLoadFailedLabel,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: color),
              ),
              if (onRetry != null) ...[
                const SizedBox(height: 4),
                TextButton(
                  onPressed: onRetry,
                  style: isMain
                      ? null
                      : TextButton.styleFrom(foregroundColor: Colors.white),
                  child: const Text('Reintentar'),
                ),
              ],
            ],
          ),
        ),
      ),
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
