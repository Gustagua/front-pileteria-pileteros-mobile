import 'dart:io';

import 'package:sync_engine/sync_engine.dart';

import '../../domain/services/report_photo_files.dart';
import '../../infra/sync/adapters/photo_job_payload.dart';

/// Las fotos que siguen en el teléfono, según los trabajos de envío: el id de
/// un trabajo de foto es el `foto_id` del servidor y su payload guarda la ruta.
class JobStoreLocalPhotos implements LocalPhotoFiles {
  JobStoreLocalPhotos({
    required JobStore? Function() jobStore,
    required PhotoPaths paths,
  }) : _jobStore = jobStore,
       _paths = paths;

  /// Se lee en cada pedido: el motor puede no haber arrancado.
  final JobStore? Function() _jobStore;
  final PhotoPaths _paths;

  @override
  Future<File?> find(String photoId) async {
    final job = await _jobStore()?.get(photoId);
    if (job == null || job.type != JobType.photo) return null;
    final payload = PhotoJobPayload.fromJson(job.payload);
    if (payload.discard) return null;
    final file = File(await _paths.resolve(payload.relativePath));
    if (!await file.exists() || await file.length() == 0) return null;
    return file;
  }
}
