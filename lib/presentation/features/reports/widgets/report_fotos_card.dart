import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../../../domain/entities/photo_item.dart';
import '../viewmodels/report_form_viewmodel.dart';

/// Card de fotos para el formulario de reporte.
///
/// Incluye:
/// - Botones para capturar foto y seleccionar de galería
/// - Vista previa de fotos seleccionadas con opción de eliminar
class ReportFotosCard extends StatelessWidget {
  const ReportFotosCard({
    super.key,
    required this.viewModel,
  });

  final ReportFormViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.camera_alt, color: GustaguaColors.primaryCyan),
                const SizedBox(width: GustaguaSpacing.sm),
                Text(
                  'Fotos',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: GustaguaSpacing.md),

            // Botones de cámara y galería
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: viewModel.takePhoto,
                    icon: const Icon(Icons.camera_alt),
                    label: const Text('Cámara'),
                  ),
                ),
                const SizedBox(width: GustaguaSpacing.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: viewModel.pickPhoto,
                    icon: const Icon(Icons.photo_library),
                    label: const Text('Galería'),
                  ),
                ),
              ],
            ),

            // Vista previa de fotos
            if (viewModel.fotos.isNotEmpty) ...[
              const SizedBox(height: GustaguaSpacing.md),
              Text(
                'Fotos seleccionadas: ${viewModel.fotos.length}',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: GustaguaSpacing.sm),
              SizedBox(
                height: 100,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: viewModel.fotos.length,
                  itemBuilder: (context, index) {
                    final foto = viewModel.fotos[index];
                    return _FotoPreview(
                      foto: foto,
                      onRemove: () => viewModel.removePhoto(index),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FotoPreview extends StatelessWidget {
  const _FotoPreview({
    required this.foto,
    required this.onRemove,
  });

  final PhotoItem foto;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(right: GustaguaSpacing.sm),
      child: Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(GustaguaRadius.sm),
            child: Image.file(
              foto.file,
              width: 100,
              height: 100,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                width: 100,
                height: 100,
                color: theme.colorScheme.surfaceContainerHighest,
                child: const Icon(Icons.broken_image),
              ),
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: GestureDetector(
              onTap: onRemove,
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.red,
                  shape: BoxShape.circle,
                ),
                padding: const EdgeInsets.all(4),
                child: const Icon(
                  Icons.close,
                  color: Colors.white,
                  size: 16,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
