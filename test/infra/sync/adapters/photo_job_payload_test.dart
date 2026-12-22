// test/infra/sync/adapters/photo_job_payload_test.dart
//
// SYNC-23 (mobile#67): el payload de un trabajo de foto y las rutas relativas
// (D-27).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';

void main() {
  group('PhotoJobPayload', () {
    test('ida y vuelta por JSON', () {
      final payload = PhotoJobPayload(
        photoId: '0192b6a0-1111-7000-8000-000000000001',
        reportLocalId: 'rep-1',
        relativePath: 'report_photos/rep-1_1.jpg',
        bytes: 4_500_000,
        mimeType: 'image/jpeg',
      );

      final back = PhotoJobPayload.fromJson(payload.toJson());

      expect(back.photoId, payload.photoId);
      expect(back.reportLocalId, 'rep-1');
      expect(back.relativePath, 'report_photos/rep-1_1.jpg');
      expect(back.bytes, 4_500_000);
      expect(back.mimeType, 'image/jpeg');
    });

    test('la hora de captura va y vuelve en UTC y es opcional (SYNC-34)', () {
      final at = DateTime.utc(2026, 12, 21, 14, 5, 30);
      final payload = PhotoJobPayload.forCapturedFile(
        photoId: 'f',
        reportLocalId: 'r',
        relativePath: 'report_photos/r_1.jpg',
        bytes: 10,
        capturedAt: at,
      );

      expect(payload.toJson()['capturadaEn'], '2026-12-21T14:05:30.000Z');
      expect(PhotoJobPayload.fromJson(payload.toJson()).capturedAt, at);

      // Un trabajo viejo no la trae; una hora ilegible no impide leer la foto.
      final legacy = payload.toJson()..remove('capturadaEn');
      expect(PhotoJobPayload.fromJson(legacy).capturedAt, isNull);
      expect(legacy.containsKey('capturadaEn'), isFalse);
      final broken = payload.toJson()..['capturadaEn'] = 'ayer a la tarde';
      expect(PhotoJobPayload.fromJson(broken).capturedAt, isNull);
    });

    test('forCapturedFile toma el tipo de la extensión', () {
      PhotoJobPayload forPath(String path) => PhotoJobPayload.forCapturedFile(
        photoId: 'f',
        reportLocalId: 'r',
        relativePath: path,
        bytes: 1,
      );

      expect(forPath('a/b.jpg').mimeType, 'image/jpeg');
      expect(forPath('a/b.JPEG').mimeType, 'image/jpeg');
      expect(forPath('a/b.png').mimeType, 'image/png');
      expect(forPath('a/b.webp').mimeType, 'image/webp');
      expect(forPath('a/b.heic').mimeType, 'image/heic');
      expect(forPath('a/b.heif').mimeType, 'image/heif');
      // Lo desconocido lo rechaza el servidor (inválido y visible), no el
      // teléfono.
      expect(forPath('a/b.bmp').mimeType, 'application/octet-stream');
    });

    test('rechaza una ruta absoluta o que sale de la carpeta', () {
      for (final bad in [
        '/data/user/0/app/photo.jpg',
        '../afuera.jpg',
        'a/../../b.jpg',
        'a//b.jpg',
        r'a\b.jpg',
        '',
        './b.jpg',
      ]) {
        expect(
          () => PhotoJobPayload(
            photoId: 'f',
            reportLocalId: 'r',
            relativePath: bad,
            bytes: 1,
            mimeType: 'image/jpeg',
          ),
          throwsFormatException,
          reason: bad,
        );
      }
    });

    test('fromJson sin un campo falla con FormatException', () {
      final json = PhotoJobPayload(
        photoId: 'f',
        reportLocalId: 'r',
        relativePath: 'a/b.jpg',
        bytes: 1,
        mimeType: 'image/jpeg',
      ).toJson();

      for (final key in json.keys) {
        expect(
          () => PhotoJobPayload.fromJson({...json}..remove(key)),
          throwsFormatException,
          reason: key,
        );
      }
    });
  });

  group('PhotoPaths', () {
    final paths = PhotoPaths(
      documentsDirectory: () async => '/var/mobile/Containers/Data/ABC/Documents',
    );

    test('toRelative guarda lo que sigue a la carpeta de documentos', () async {
      expect(
        await paths.toRelative(
          '/var/mobile/Containers/Data/ABC/Documents/report_photos/r_1.jpg',
        ),
        'report_photos/r_1.jpg',
      );
    });

    test('resolve usa la carpeta de documentos de ahora, no la de antes', () async {
      final before = PhotoPaths(
        documentsDirectory: () async => '/var/mobile/Containers/Data/ABC/Documents',
      );
      final after = PhotoPaths(
        documentsDirectory: () async => '/var/mobile/Containers/Data/XYZ/Documents',
      );

      final relative = await before.toRelative(
        '/var/mobile/Containers/Data/ABC/Documents/report_photos/r_1.jpg',
      );

      expect(
        await after.resolve(relative),
        '/var/mobile/Containers/Data/XYZ/Documents/report_photos/r_1.jpg',
      );
    });

    test('toRelative rechaza un archivo de afuera', () {
      expect(
        paths.toRelative('/tmp/foto.jpg'),
        throwsArgumentError,
      );
      expect(
        paths.toRelative('/var/mobile/Containers/Data/ABC/Documents/../x.jpg'),
        throwsArgumentError,
      );
    });

    test('resolve rechaza una ruta que no es relativa', () {
      expect(paths.resolve('/etc/passwd'), throwsFormatException);
      expect(paths.resolve('../x.jpg'), throwsFormatException);
    });
  });

  group('photoCapturedAtFromPath (SYNC-34)', () {
    final now = DateTime.utc(2026, 12, 21, 15);

    test('lee la hora del nombre que le pone PhotoCaptureService', () {
      final at = DateTime.utc(2026, 12, 21, 14, 5, 30, 123, 456);
      final name = 'rep_7_${at.microsecondsSinceEpoch}_3.jpg';

      expect(photoCapturedAtFromPath('report_photos/$name', now: now), at);
      expect(
        photoCapturedAtFromPath('/docs/report_photos/$name', now: now),
        at,
      );
      expect(photoCapturedAtFromPath(r'C:\docs\report_photos\' + name, now: now), at);
    });

    test('un nombre sin esa forma no tiene hora', () {
      for (final name in [
        'a.jpg',
        'rep_1.jpg',
        'rep_1766325930123456.jpg',
        'rep_17663259301234_1.jpg',
        'rep_1766325930123456_1',
        '',
      ]) {
        expect(photoCapturedAtFromPath('report_photos/$name', now: now), isNull,
            reason: name);
      }
    });

    test('una hora imposible (muy vieja o del futuro) se descarta', () {
      final old = DateTime.utc(2019, 6).microsecondsSinceEpoch;
      final future = DateTime.utc(2027, 3).microsecondsSinceEpoch;

      expect(photoCapturedAtFromPath('r_${old}_1.jpg', now: now), isNull);
      expect(photoCapturedAtFromPath('r_${future}_1.jpg', now: now), isNull);
    });
  });
}
