import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../entities/photo_item.dart';

/// Resultado de captura de foto.
sealed class PhotoCaptureResult {
  const PhotoCaptureResult();
}

class PhotoCaptureSuccess extends PhotoCaptureResult {
  const PhotoCaptureSuccess(this.photo);
  final PhotoItem photo;
}

class PhotoCaptureCancelled extends PhotoCaptureResult {
  const PhotoCaptureCancelled();
}

class PhotoCaptureError extends PhotoCaptureResult {
  const PhotoCaptureError(this.message);
  final String message;
}

/// Servicio para captura de fotos con cámara o galería.
///
/// Encapsula la lógica de ImagePicker para mantener el ViewModel limpio.
class PhotoCaptureService {
  PhotoCaptureService({
    ImagePicker? imagePicker,
    this.imageQuality = 85,
  }) : _imagePicker = imagePicker ?? ImagePicker();

  final ImagePicker _imagePicker;
  
  /// Calidad de compresión de imagen (0-100).
  final int imageQuality;

  /// Copia una foto temporal a almacenamiento persistente.
  Future<File> _persistPhoto(File tempFile, String reportId) async {
    final appDir = await getApplicationDocumentsDirectory();
    final photosDir = Directory('${appDir.path}/report_photos');

    // Usar API async en lugar de sync
    if (!await photosDir.exists()) {
      await photosDir.create(recursive: true);
    }

    final timestamp = DateTime.now().millisecondsSinceEpoch;

    // Extraer extensión de forma segura usando package:path
    final ext = path.extension(tempFile.path).toLowerCase();
    final extWithoutDot = ext.isNotEmpty ? ext.substring(1) : 'jpg';

    final destPath = '${photosDir.path}/${reportId}_$timestamp.$extWithoutDot';
    return tempFile.copy(destPath);
  }

  /// Toma una foto con la cámara.
  Future<PhotoCaptureResult> takePhoto({required String reportId}) async {
    try {
      final XFile? photo = await _imagePicker.pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.rear,
        imageQuality: imageQuality,
      );

      if (photo == null) {
        return const PhotoCaptureCancelled();
      }

      final persistedFile = await _persistPhoto(File(photo.path), reportId);
      final photoItem = PhotoItem.create(
        file: persistedFile,
        reportId: reportId,
      );
      return PhotoCaptureSuccess(photoItem);
    } catch (e) {
      return PhotoCaptureError('Error al tomar foto: $e');
    }
  }

  /// Selecciona una foto de la galería.
  Future<PhotoCaptureResult> pickFromGallery({required String reportId}) async {
    try {
      final XFile? photo = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        imageQuality: imageQuality,
      );

      if (photo == null) {
        return const PhotoCaptureCancelled();
      }

      final persistedFile = await _persistPhoto(File(photo.path), reportId);
      final photoItem = PhotoItem.create(
        file: persistedFile,
        reportId: reportId,
      );
      return PhotoCaptureSuccess(photoItem);
    } catch (e) {
      return PhotoCaptureError('Error al seleccionar foto: $e');
    }
  }

  /// Selecciona múltiples fotos de la galería.
  Future<List<PhotoCaptureResult>> pickMultipleFromGallery({
    required String reportId,
    int? limit,
  }) async {
    try {
      final List<XFile> photos = await _imagePicker.pickMultiImage(
        imageQuality: imageQuality,
        limit: limit,
      );

      if (photos.isEmpty) {
        return [const PhotoCaptureCancelled()];
      }

      final results = <PhotoCaptureResult>[];
      for (final photo in photos) {
        final persistedFile = await _persistPhoto(File(photo.path), reportId);
        results.add(PhotoCaptureSuccess(PhotoItem.create(
          file: persistedFile,
          reportId: reportId,
        )));
      }
      return results;
    } catch (e) {
      return [PhotoCaptureError('Error al seleccionar fotos: $e')];
    }
  }
}
