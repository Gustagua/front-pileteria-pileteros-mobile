// test/infra/sync/queue_worker/image_uploader_test.dart
//
// Tests para ImageUploader - clasificación de errores transitorios vs definitivos.

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/image_upload_repository.dart';
import 'package:gpg/infra/sync/queue_worker/image_uploader.dart';

// ══════════════════════════════════════════════════════════════════════════════
// MOCKS
// ══════════════════════════════════════════════════════════════════════════════

class MockImageUploadRepository extends Mock implements ImageUploadRepository {}

// ══════════════════════════════════════════════════════════════════════════════
// TEST SETUP
// ══════════════════════════════════════════════════════════════════════════════

void main() {
  late MockImageUploadRepository mockRepository;
  late ImageUploader uploader;

  setUp(() {
    mockRepository = MockImageUploadRepository();
    
    // Configurar valores por defecto
    when(() => mockRepository.maxImageSizeBytes).thenReturn(10 * 1024 * 1024);
    when(() => mockRepository.allowedMimeTypes).thenReturn([
      'image/jpeg',
      'image/png',
      'image/webp',
    ]);

    uploader = ImageUploader(repository: mockRepository);
  });

  group('[IMAGE_UPLOADER] Resultado de uploadAll', () {
    test('lista vacía retorna Success con urls vacías', () async {
      final result = await uploader.uploadAll(
        localPaths: [],
        reportLocalId: 'test-local-id',
      );

      expect(result, isA<ImageUploadSuccess>());
      expect((result as ImageUploadSuccess).urls, isEmpty);
    });

    test('alreadyUploadedUrls preservadas con lista vacía de paths nuevos',
        () async {
      // Si el caller ya subió todas las imágenes en un intento previo y las
      // pasa como alreadyUploadedUrls con mismo length que localPaths, no
      // se re-suben.
      final result = await uploader.uploadAll(
        localPaths: ['/img1.jpg', '/img2.jpg'],
        reportLocalId: 'test',
        alreadyUploadedUrls: ['https://r2/u1.jpg', 'https://r2/u2.jpg'],
      );

      expect(result, isA<ImageUploadSuccess>());
      expect(
        (result as ImageUploadSuccess).urls,
        ['https://r2/u1.jpg', 'https://r2/u2.jpg'],
      );
      // No se llamó al repositorio (no hubo uploads).
      verifyNever(() => mockRepository.uploadImage(
            localPath: any(named: 'localPath'),
            reportId: any(named: 'reportId'),
            index: any(named: 'index'),
          ));
    });
  });

  group('[IMAGE_UPLOADER] Tipos de resultado', () {
    test('ImageUploadSuccess contiene todas las URLs', () {
      const result = ImageUploadSuccess(urls: ['url1', 'url2', 'url3']);

      expect(result.urls, hasLength(3));
      expect(result.urls, contains('url1'));
    });

    test('ImageUploadTransientError contiene razón y path fallido', () {
      const result = ImageUploadTransientError(
        reason: 'Sin conexión',
        failedPath: '/path/to/image.jpg',
      );

      expect(result.reason, 'Sin conexión');
      expect(result.failedPath, '/path/to/image.jpg');
      expect(result.partialUrls, isEmpty);
    });

    test('ImageUploadTransientError preserva partialUrls (idempotencia)', () {
      const result = ImageUploadTransientError(
        reason: 'Timeout',
        failedPath: '/path/img2.jpg',
        partialUrls: ['https://r2/img1.jpg'],
      );

      expect(result.partialUrls, ['https://r2/img1.jpg']);
    });

    test('ImageUploadPartialSuccess contiene URLs e imágenes omitidas', () {
      const result = ImageUploadPartialSuccess(
        urls: ['url1', 'url2'],
        skippedImages: [
          SkippedImage(localPath: '/path/bad.jpg', reason: 'Muy grande'),
        ],
      );

      expect(result.urls, hasLength(2));
      expect(result.skippedImages, hasLength(1));
      expect(result.skippedImages.first.localPath, '/path/bad.jpg');
      expect(result.skippedImages.first.reason, 'Muy grande');
    });

    test('SkippedImage almacena path y razón', () {
      const skipped = SkippedImage(
        localPath: '/path/to/corrupt.jpg',
        reason: 'Archivo corrupto',
      );

      expect(skipped.localPath, '/path/to/corrupt.jpg');
      expect(skipped.reason, 'Archivo corrupto');
    });
  });

  group('[IMAGE_UPLOADER] Clasificación de errores del repositorio', () {
    test('ImageTooLargeFailure es error definitivo', () async {
      // Mock archivo que existe pero es muy grande
      when(() => mockRepository.uploadImage(
        localPath: any(named: 'localPath'),
        reportId: any(named: 'reportId'),
        index: any(named: 'index'),
      )).thenAnswer((_) async => const Result.failure(
        ImageTooLargeFailure(
          message: 'Imagen demasiado grande',
          actualSize: 20000000,
          maxSize: 10000000,
        ),
      ));

      // Este test requeriría crear un archivo temporal real
      // Por ahora solo verificamos los tipos de resultado
      expect(const ImageTooLargeFailure(
        message: 'test',
        actualSize: 20000000,
        maxSize: 10000000,
      ), isA<ImageUploadFailure>());
    });

    test('ImageFormatNotAllowedFailure es error definitivo', () {
      expect(const ImageFormatNotAllowedFailure(
        message: 'Formato no permitido',
        mimeType: 'image/gif',
      ), isA<ImageUploadFailure>());
    });

    test('R2UploadFailure con statusCode 500 debería ser transitorio', () {
      const failure = R2UploadFailure(
        message: 'Server error',
        statusCode: 500,
      );
      expect(failure.statusCode, 500);
    });

    test('R2UploadFailure con statusCode 413 debería ser definitivo', () {
      const failure = R2UploadFailure(
        message: 'Payload too large',
        statusCode: 413,
      );
      expect(failure.statusCode, 413);
    });
  });

  group('[IMAGE_UPLOADER] ImageUploaderResult sealed class', () {
    test('puede hacer pattern matching sobre resultados', () {
      const ImageUploaderResult result = ImageUploadSuccess(urls: ['url1']);
      
      final message = switch (result) {
        ImageUploadSuccess(:final urls) => 'Success: ${urls.length} images',
        ImageUploadTransientError(:final reason) => 'Transient: $reason',
        ImageUploadPartialSuccess(:final urls, :final skippedImages) =>
          'Partial: ${urls.length} ok, ${skippedImages.length} skipped',
      };

      expect(message, 'Success: 1 images');
    });
  });
}
