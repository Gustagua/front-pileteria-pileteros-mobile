import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/crash_reporting/crash_scrubber.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  group('isSensitiveKey', () {
    test('marca correo, nombre, ubicación y secretos', () {
      for (final key in [
        'email',
        'user_email',
        'correo',
        'nombre',
        'nombre_completo',
        'userName',
        'phone',
        'telefono',
        'direccion',
        'ubicacion',
        'location',
        'latitude',
        'lat',
        'lng',
        'access_token',
        'password',
        'Authorization',
        'api-key',
      ]) {
        expect(CrashScrubber.isSensitiveKey(key), isTrue, reason: key);
      }
    });

    test('deja pasar claves técnicas', () {
      for (final key in [
        'event',
        'report_id',
        'local_id',
        'retry_count',
        'duration_ms',
        'platform',
        'relation',
        'queue',
        'status_code',
      ]) {
        expect(CrashScrubber.isSensitiveKey(key), isFalse, reason: key);
      }
    });
  });

  group('scrubText', () {
    test('reemplaza correos, JWT y Bearer', () {
      const jwt = 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.firma_123';
      final out = CrashScrubber.scrubText(
        'Falló juan.perez+x@gustagua.com.ar con Bearer abc.def y $jwt',
      );
      expect(out, isNot(contains('@')));
      expect(out, contains('<email>'));
      expect(out, contains('Bearer <token>'));
      expect(out, contains('<jwt>'));
      expect(out, isNot(contains('firma_123')));
    });

    test('reemplaza correos con letras fuera de ASCII', () {
      for (final email in [
        'josé@gmail.com',
        'ana@ñandú.com.ar',
        'andrés.pérez@gmail.com',
        'müller-núñez@correo.de',
      ]) {
        final out = CrashScrubber.scrubText('Falló $email al enviar');
        expect(out, 'Falló <email> al enviar', reason: email);
      }
    });

    test('no toca un texto sin datos personales', () {
      expect(
        CrashScrubber.scrubText('Bad state: la cola está vacía'),
        'Bad state: la cola está vacía',
      );
    });
  });

  group('scrubMap', () {
    test('redacta claves sensibles y limpia por dentro', () {
      final out = CrashScrubber.scrubMap({
        'report_id': 'r-1',
        'email': 'a@b.com',
        'nombre': 'Ana',
        'detalle': {
          'lat': -34.6,
          'lng': -58.4,
          'nota': 'escribió a x@y.com',
          'intentos': 3,
        },
        'lista': ['ok', 'z@w.com'],
      });
      expect(out['report_id'], 'r-1');
      expect(out['email'], CrashScrubber.redacted);
      expect(out['nombre'], CrashScrubber.redacted);
      final detalle = out['detalle'] as Map<String, dynamic>;
      expect(detalle['lat'], CrashScrubber.redacted);
      expect(detalle['lng'], CrashScrubber.redacted);
      expect(detalle['nota'], 'escribió a <email>');
      expect(detalle['intentos'], 3);
      expect(out['lista'], ['ok', '<email>']);
    });
  });

  group('scrubEvent', () {
    test('deja del usuario solo el ID de la cuenta', () {
      final event = SentryEvent(
        user: SentryUser(
          id: 'uid-1',
          email: 'ana@gustagua.com',
          username: 'ana',
          name: 'Ana Pérez',
          ipAddress: '10.0.0.1',
          geo: SentryGeo(city: 'Rosario', countryCode: 'AR'),
        ),
      );
      final user = CrashScrubber.scrubEvent(event).user!;
      expect(user.id, 'uid-1');
      expect(user.email, isNull);
      expect(user.username, isNull);
      expect(user.name, isNull);
      expect(user.ipAddress, isNull);
      expect(user.geo, isNull);
    });

    test('un usuario sin ID no deja pasar otros datos', () {
      final event = SentryEvent(user: SentryUser(email: 'ana@gustagua.com'));
      final user = CrashScrubber.scrubEvent(event).user!;
      expect(user.email, isNull);
      expect(user.id, 'sin-id');
    });

    test('limpia mensaje, excepciones y breadcrumbs', () {
      final event = SentryEvent(
        message: const SentryMessage('Error de ana@gustagua.com'),
        exceptions: const [
          SentryException(type: 'StateError', value: 'sin permiso: b@c.com'),
          SentryException(type: 'Otra', value: null),
        ],
        breadcrumbs: [
          Breadcrumb(
            message: 'login c@d.com',
            data: const {'email': 'c@d.com', 'paso': 2},
          ),
        ],
      );
      final out = CrashScrubber.scrubEvent(event);
      expect(out.message!.formatted, 'Error de <email>');
      expect(out.exceptions![0].value, 'sin permiso: <email>');
      expect(out.exceptions![1].value, isNull);
      expect(out.breadcrumbs!.single.message, 'login <email>');
      expect(out.breadcrumbs!.single.data!['email'], CrashScrubber.redacted);
      expect(out.breadcrumbs!.single.data!['paso'], 2);
    });

    test('un evento sin datos personales queda igual', () {
      final out = CrashScrubber.scrubEvent(SentryEvent(release: 'gpg@1.0.0+1'));
      expect(out.release, 'gpg@1.0.0+1');
      expect(out.user, isNull);
    });
  });
}
