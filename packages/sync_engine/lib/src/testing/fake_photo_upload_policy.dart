import '../ports/photo_upload_policy.dart';

/// [PhotoUploadPolicy] de tests: el test decide qué contesta, y puede hacer
/// que reviente.
final class FakePhotoUploadPolicy implements PhotoUploadPolicy {
  FakePhotoUploadPolicy([this.verdict = PhotoUploadVerdict.allowed]);

  PhotoUploadVerdict verdict;

  /// Si no es `null`, [check] lanza esto.
  Object? failWith;

  /// Cuántas veces se consultó.
  int checks = 0;

  @override
  Future<PhotoUploadVerdict> check() async {
    checks++;
    final error = failWith;
    if (error != null) throw error;
    return verdict;
  }
}
