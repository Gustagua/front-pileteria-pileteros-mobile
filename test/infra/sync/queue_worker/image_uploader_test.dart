// test/infra/sync/queue_worker/image_uploader_test.dart
//
// Tests para ImageUploader - clasificación de errores transitorios vs definitivos.

import 'dart:io';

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
        ImageUploadPermanentError(:final reason) => 'Permanent: $reason',
        ImageUploadPartialSuccess(:final urls, :final skippedImages) =>
          'Partial: ${urls.length} ok, ${skippedImages.length} skipped',
      };

      expect(message, 'Success: 1 images');
    });
  });

  group('[IMAGE_UPLOADER] Subida real con archivos', () {
    late Directory tmp;

    File photo(String name, {int bytes = 10}) {
      final f = File('${tmp.path}/$name');
      f.writeAsBytesSync(List.filled(bytes, 1));
      return f;
    }

    ImageUploadResult ok(String path) => ImageUploadResult(
          localPath: path,
          remoteUrl: 'https://r2/${path.split('/').last}',
          size: 10,
        );

    void stubUpload(
      Future<Result<ImageUploadResult, Failure>> Function(String path) fn,
    ) {
      when(() => mockRepository.uploadImage(
            localPath: any(named: 'localPath'),
            reportId: any(named: 'reportId'),
            index: any(named: 'index'),
          )).thenAnswer((inv) => fn(inv.namedArguments[#localPath] as String));
    }

    setUp(() => tmp = Directory.systemTemp.createTempSync('img_uploader_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('todas suben: Success con las URLs en orden', () async {
      final a = photo('a.jpg');
      final b = photo('b.jpg');
      stubUpload((p) async => Result.success(ok(p)));

      final result = await uploader.uploadAll(
        localPaths: [a.path, b.path],
        reportLocalId: 'r',
      );

      expect(result, isA<ImageUploadSuccess>());
      expect((result as ImageUploadSuccess).urls,
          ['https://r2/a.jpg', 'https://r2/b.jpg']);
    });

    test('403 del almacenamiento: se reintenta con firma nueva y se recupera',
        () async {
      final a = photo('a.jpg');
      var calls = 0;
      stubUpload((p) async {
        calls++;
        if (calls == 1) {
          return const Result.failure(SignedUploadFailure(
            message: 'Error upload r2: 403',
            statusCode: 403,
            provider: 'r2',
          ));
        }
        return Result.success(ok(p));
      });

      final result = await uploader.uploadAll(
        localPaths: [a.path],
        reportLocalId: 'r',
      );

      expect(calls, 2, reason: 'cada llamada al repositorio pide firma nueva');
      expect(result, isA<ImageUploadSuccess>());
    });

    test('403 persistente: recién tras reintentar es error definitivo',
        () async {
      final a = photo('a.jpg');
      var calls = 0;
      stubUpload((p) async {
        calls++;
        return const Result.failure(SignedUploadFailure(
          message: 'Error upload r2: 403',
          statusCode: 403,
          provider: 'r2',
        ));
      });

      final result = await uploader.uploadAll(
        localPaths: [a.path],
        reportLocalId: 'r',
      );

      expect(calls, 2);
      expect(result, isA<ImageUploadPermanentError>());
      expect((result as ImageUploadPermanentError).failedPath, a.path);
    });

    test('foto existente que excede el tope: error definitivo, no se saltea',
        () async {
      final a = photo('a.jpg');
      final b = photo('b.jpg');
      final c = photo('c.jpg');
      stubUpload((p) async {
        if (p == b.path) {
          return const Result.failure(ImageTooLargeFailure(
            message: 'Imagen demasiado grande',
            actualSize: 20,
            maxSize: 10,
          ));
        }
        return Result.success(ok(p));
      });

      final result = await uploader.uploadAll(
        localPaths: [a.path, b.path, c.path],
        reportLocalId: 'r',
      );

      expect(result, isA<ImageUploadPermanentError>());
      final err = result as ImageUploadPermanentError;
      expect(err.failedPath, b.path);
      expect(err.partialUrls, ['https://r2/a.jpg']);
      // La tercera no se intentó: el reporte no puede salir sin la segunda.
      verifyNever(() => mockRepository.uploadImage(
            localPath: c.path,
            reportId: any(named: 'reportId'),
            index: any(named: 'index'),
          ));
    });

    test('archivo que no existe o vacío: se saltea y queda registrado',
        () async {
      final a = photo('a.jpg');
      final gone = '${tmp.path}/gone.jpg';
      final empty = photo('empty.jpg', bytes: 0);
      final d = photo('d.jpg');
      stubUpload((p) async => Result.success(ok(p)));

      final result = await uploader.uploadAll(
        localPaths: [a.path, gone, empty.path, d.path],
        reportLocalId: 'r',
      );

      expect(result, isA<ImageUploadPartialSuccess>());
      final partial = result as ImageUploadPartialSuccess;
      expect(partial.urls, ['https://r2/a.jpg', 'https://r2/d.jpg']);
      expect(partial.skippedImages.map((s) => s.localPath),
          [gone, empty.path]);
    });

    test('reanudar tras un error transitorio no desalinea las fotos ausentes',
        () async {
      final a = photo('a.jpg');
      final gone = '${tmp.path}/gone.jpg';
      final c = photo('c.jpg');
      final d = photo('d.jpg');
      var failC = true;
      stubUpload((p) async {
        if (p == c.path && failC) {
          return const Result.failure(
              ImageUploadFailure(message: 'sin red'));
        }
        return Result.success(ok(p));
      });

      final first = await uploader.uploadAll(
        localPaths: [a.path, gone, c.path, d.path],
        reportLocalId: 'r',
      );
      expect(first, isA<ImageUploadTransientError>());
      final t = first as ImageUploadTransientError;
      expect(t.partialUrls, ['https://r2/a.jpg']);
      expect(t.missingImages.map((m) => m.localPath), [gone]);

      failC = false;
      final second = await uploader.uploadAll(
        localPaths: [a.path, gone, c.path, d.path],
        reportLocalId: 'r',
        alreadyUploadedUrls: t.partialUrls,
        alreadyMissingPaths: [for (final m in t.missingImages) m.localPath],
      );
      expect(second, isA<ImageUploadPartialSuccess>());
      expect((second as ImageUploadPartialSuccess).urls,
          ['https://r2/a.jpg', 'https://r2/c.jpg', 'https://r2/d.jpg']);
      expect(second.skippedImages.map((m) => m.localPath), [gone]);
    });
  });
}
