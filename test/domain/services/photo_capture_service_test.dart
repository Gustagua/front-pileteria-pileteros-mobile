import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/services/photo_capture_service.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mocktail/mocktail.dart';

class _MockImagePicker extends Mock implements ImagePicker {}

void main() {
  setUpAll(() {
    registerFallbackValue(ImageSource.camera);
    registerFallbackValue(CameraDevice.rear);
  });

  late Directory tmp;
  late _MockImagePicker picker;
  late PhotoCaptureService service;

  /// Bytes arbitrarios (no son un JPEG válido a propósito): si algo los
  /// decodificara y recodificara, dejarían de ser idénticos.
  Uint8List bytesDeCamara(int n, {int seed = 7}) =>
      Uint8List.fromList(List.generate(n, (i) => (i * 31 + seed) & 0xff));

  Future<XFile> archivoDeCamara(String name, Uint8List bytes) async {
    final f = File('${tmp.path}/$name');
    await f.writeAsBytes(bytes);
    return XFile(f.path);
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('photo_capture_test');
    picker = _MockImagePicker();
    service = PhotoCaptureService(
      imagePicker: picker,
      documentsDirectory: () async =>
          Directory('${tmp.path}/docs')..createSync(),
    );
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  group('captura a calidad plena (sin recodificar)', () {
    test(
      'cámara: la foto guardada tiene los mismos bytes que entregó la cámara',
      () async {
        // 3 MB: sin tope de tamaño al capturar.
        final original = bytesDeCamara(3 * 1024 * 1024);
        final entregada = await archivoDeCamara('cam.jpg', original);
        when(
          () => picker.pickImage(
            source: any(named: 'source'),
            maxWidth: any(named: 'maxWidth'),
            maxHeight: any(named: 'maxHeight'),
            imageQuality: any(named: 'imageQuality'),
            preferredCameraDevice: any(named: 'preferredCameraDevice'),
            requestFullMetadata: any(named: 'requestFullMetadata'),
          ),
        ).thenAnswer((_) async => entregada);

        final result = await service.takePhoto(reportId: 'r1');

        expect(result, isA<PhotoCaptureSuccess>());
        final guardada = (result as PhotoCaptureSuccess).photo.file;
        expect(guardada.path, isNot(entregada.path));
        expect(await guardada.readAsBytes(), original);
      },
    );

    test(
      'cámara: no pide al selector ni calidad ni reducción de tamaño',
      () async {
        final entregada = await archivoDeCamara('cam.jpg', bytesDeCamara(100));
        when(
          () => picker.pickImage(
            source: any(named: 'source'),
            maxWidth: any(named: 'maxWidth'),
            maxHeight: any(named: 'maxHeight'),
            imageQuality: any(named: 'imageQuality'),
            preferredCameraDevice: any(named: 'preferredCameraDevice'),
            requestFullMetadata: any(named: 'requestFullMetadata'),
          ),
        ).thenAnswer((_) async => entregada);

        await service.takePhoto(reportId: 'r1');

        final captured = verify(
          () => picker.pickImage(
            source: ImageSource.camera,
            maxWidth: captureAny(named: 'maxWidth'),
            maxHeight: captureAny(named: 'maxHeight'),
            imageQuality: captureAny(named: 'imageQuality'),
            preferredCameraDevice: CameraDevice.rear,
            requestFullMetadata: any(named: 'requestFullMetadata'),
          ),
        ).captured;
        expect(captured, [null, null, null]);
      },
    );

    test('galería: mismos bytes y sin calidad ni reducción', () async {
      final original = bytesDeCamara(500 * 1024, seed: 3);
      final entregada = await archivoDeCamara('gal.heic', original);
      when(
        () => picker.pickImage(
          source: any(named: 'source'),
          maxWidth: any(named: 'maxWidth'),
          maxHeight: any(named: 'maxHeight'),
          imageQuality: any(named: 'imageQuality'),
          preferredCameraDevice: any(named: 'preferredCameraDevice'),
          requestFullMetadata: any(named: 'requestFullMetadata'),
        ),
      ).thenAnswer((_) async => entregada);

      final result = await service.pickFromGallery(reportId: 'r1');

      final guardada = (result as PhotoCaptureSuccess).photo.file;
      expect(guardada.path.endsWith('.heic'), isTrue);
      expect(await guardada.readAsBytes(), original);
      final captured = verify(
        () => picker.pickImage(
          source: ImageSource.gallery,
          maxWidth: captureAny(named: 'maxWidth'),
          maxHeight: captureAny(named: 'maxHeight'),
          imageQuality: captureAny(named: 'imageQuality'),
          preferredCameraDevice: any(named: 'preferredCameraDevice'),
          requestFullMetadata: any(named: 'requestFullMetadata'),
        ),
      ).captured;
      expect(captured, [null, null, null]);
    });

    test(
      'galería múltiple: cada foto conserva sus bytes y no hay calidad',
      () async {
        final a = bytesDeCamara(2048, seed: 1);
        final b = bytesDeCamara(4096, seed: 2);
        final fotos = [
          await archivoDeCamara('a.jpg', a),
          await archivoDeCamara('b.jpg', b),
        ];
        when(
          () => picker.pickMultiImage(
            maxWidth: any(named: 'maxWidth'),
            maxHeight: any(named: 'maxHeight'),
            imageQuality: any(named: 'imageQuality'),
            limit: any(named: 'limit'),
            requestFullMetadata: any(named: 'requestFullMetadata'),
          ),
        ).thenAnswer((_) async => fotos);

        final results = await service.pickMultipleFromGallery(reportId: 'r1');

        expect(results, hasLength(2));
        final guardadas = results
            .cast<PhotoCaptureSuccess>()
            .map((r) => r.photo.file)
            .toList();
        expect(await guardadas[0].readAsBytes(), a);
        expect(await guardadas[1].readAsBytes(), b);
        final captured = verify(
          () => picker.pickMultiImage(
            maxWidth: captureAny(named: 'maxWidth'),
            maxHeight: captureAny(named: 'maxHeight'),
            imageQuality: captureAny(named: 'imageQuality'),
            limit: any(named: 'limit'),
            requestFullMetadata: any(named: 'requestFullMetadata'),
          ),
        ).captured;
        expect(captured, [null, null, null]);
      },
    );

    test('cancelar no guarda nada', () async {
      when(
        () => picker.pickImage(
          source: any(named: 'source'),
          maxWidth: any(named: 'maxWidth'),
          maxHeight: any(named: 'maxHeight'),
          imageQuality: any(named: 'imageQuality'),
          preferredCameraDevice: any(named: 'preferredCameraDevice'),
          requestFullMetadata: any(named: 'requestFullMetadata'),
        ),
      ).thenAnswer((_) async => null);

      expect(
        await service.takePhoto(reportId: 'r1'),
        isA<PhotoCaptureCancelled>(),
      );
    });
  });
}
