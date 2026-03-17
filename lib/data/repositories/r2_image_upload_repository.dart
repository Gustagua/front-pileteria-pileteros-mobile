import 'signed_upload_image_repository.dart';

/// Compatibilidad temporal: mantener nombre histórico del repositorio.
///
/// Internamente usa flujo provider-agnóstico basado en sign-upload.
@Deprecated('Use SignedUploadImageRepository')
class R2ImageUploadRepository extends SignedUploadImageRepository {
  R2ImageUploadRepository({
    super.edgeFunctions,
    super.httpClient,
    super.logger,
  });
}
