// test/infra/sync/adapters/rpc_failure_classifier_test.dart
//
// SYNC-22 (mobile#63), T-06: la tabla de clasificación de respuestas del
// contrato (docs-organizacion: docs/contrato-sync.md, secciones 1 a 6), fila
// por fila. La clase la decide el código, nunca el texto (D-07, D-09, D-10).

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/adapters/rpc_failure_classifier.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart'
    show
        AuthApiException,
        AuthRetryableFetchException,
        AuthSessionMissingException,
        PostgrestException;
import 'package:sync_engine/sync_engine.dart';

PostgrestException _pg(
  String message, {
  String? code,
  String? hint,
  String? details,
}) => PostgrestException(
  message: message,
  code: code,
  hint: hint,
  details: details,
);

Matcher _invalid(String code) =>
    isA<JobInvalid>().having((r) => r.error.code, 'código', code);

Matcher _retry(String code, {bool networkDown = false}) => isA<JobRetry>()
    .having((r) => r.error.code, 'código', code)
    .having((r) => r.networkDown, 'networkDown', networkDown);

void main() {
  JobResult classify(Object error, {bool hasSession = true}) =>
      classifyRpcError(error, hasSession: hasSession);

  group('códigos del contrato (message de la RPC, sección 2.1)', () {
    const invalidCodes = {
      'pileta_no_asignada': 'PT422',
      'producto_inexistente': 'PT422',
      'tarea_inexistente': 'PT422',
      'dato_repetido': 'PT409',
      'valor_fuera_de_rango': 'PT422',
      'hotel_no_asignado': 'PT422',
      'cuenta_desactivada': 'PT403',
    };

    for (final entry in invalidCodes.entries) {
      test(
        '${entry.key} (${entry.value}) es inválido, con el texto del hint',
        () {
          final result = classify(
            _pg(entry.key, code: entry.value, hint: 'Texto para el piletero'),
          );

          expect(result, _invalid(entry.key));
          expect(
            (result as JobInvalid).error.message,
            'Texto para el piletero',
          );
        },
      );
    }

    test('entrada_pendiente (PT409) se reintenta, sin cortar el ciclo', () {
      expect(
        classify(_pg('entrada_pendiente', code: 'PT409')),
        _retry('entrada_pendiente'),
      );
    });

    test('sin_sesion (PT401) es «sin sesión»', () {
      expect(
        classify(_pg('sin_sesion', code: 'PT401')),
        isA<JobNeedsSession>(),
      );
    });

    test('lo decide el código: el texto del hint no cambia la clase', () {
      // Un hint que dice «reintentá» no vuelve reintentable a un inválido.
      final result = classify(
        _pg('pileta_no_asignada', code: 'PT422', hint: 'probá más tarde'),
      );

      expect(result, _invalid('pileta_no_asignada'));
    });

    test('lo decide el código: un texto «parecido» no es el código', () {
      // Mismo texto que un inválido pero en otro campo: no se lee por texto.
      final result = classify(
        _pg('el piletero no tiene pileta_no_asignada', code: 'PT500'),
      );

      expect(result, isNot(isA<JobInvalid>()));
    });
  });

  group('sesión (HTTP 401), D-09', () {
    test('PGRST301 (token inválido) es «sin sesión»', () {
      expect(
        classify(_pg('JWT invalid', code: 'PGRST301')),
        isA<JobNeedsSession>(),
      );
    });

    test('PGRST303 (token vencido) es «sin sesión»', () {
      expect(
        classify(_pg('JWT expired', code: 'PGRST303')),
        isA<JobNeedsSession>(),
      );
    });

    test('un 401 de un gateway (cuerpo que no es JSON) es «sin sesión»', () {
      expect(
        classify(_pg('Unauthorized', code: '401')),
        isA<JobNeedsSession>(),
      );
    });

    test('PT401 sin el código del contrato también es «sin sesión»', () {
      expect(classify(_pg('otra cosa', code: 'PT401')), isA<JobNeedsSession>());
    });

    test('42501 SIN usuario (HTTP 401 de PostgREST) es «sin sesión»', () {
      expect(
        classify(_pg('permission denied', code: '42501'), hasSession: false),
        isA<JobNeedsSession>(),
      );
    });

    test('42501 CON la sesión válida (HTTP 403) es inválido y se informa', () {
      final reported = <PostgrestException>[];
      final error = _pg('permission denied for function', code: '42501');

      final result = classifyRpcError(
        error,
        hasSession: true,
        onPermissionDenied: reported.add,
      );

      expect(result, _invalid('permiso_denegado'));
      expect(reported, [error]);
    });

    test('un 403 de un gateway con sesión es inválido', () {
      expect(
        classify(_pg('Forbidden', code: '403')),
        _invalid('permiso_denegado'),
      );
    });

    test(
      'la sesión no se decide por 42501 solo: con usuario no pide login',
      () {
        expect(
          classify(_pg('permission denied', code: '42501')),
          isNot(isA<JobNeedsSession>()),
        );
      },
    );

    test('el SDK sin sesión (AuthSessionMissingException) es «sin sesión»', () {
      expect(classify(AuthSessionMissingException()), isA<JobNeedsSession>());
    });

    test('un refresh rechazado por el servidor es «sin sesión»', () {
      expect(
        classify(
          const AuthApiException(
            'Invalid Refresh Token',
            statusCode: '400',
            code: 'refresh_token_not_found',
          ),
        ),
        isA<JobNeedsSession>(),
      );
    });

    test('un refresh que falla por red NO es «sin sesión»: es red caída', () {
      expect(
        classify(AuthRetryableFetchException(message: 'sin red')),
        _retry(noNetworkErrorCode, networkDown: true),
      );
    });
  });

  group('frenar (HTTP 429)', () {
    test('429 frena toda la cola', () {
      expect(
        classify(_pg('Too Many Requests', code: '429')),
        isA<JobThrottled>(),
      );
    });

    test('PT429 frena toda la cola', () {
      expect(classify(_pg('limite', code: 'PT429')), isA<JobThrottled>());
    });
  });

  group('reintentar', () {
    for (final state in const ['40001', '40P01', '55P03', '57014']) {
      test('SQLSTATE $state (conflicto pasajero) se reintenta', () {
        expect(
          classify(_pg('conflicto', code: state)),
          isA<JobRetry>().having((r) => r.networkDown, 'networkDown', isFalse),
        );
      });
    }

    for (final status in const ['500', '502', '503', '504']) {
      test('HTTP $status se reintenta', () {
        expect(
          classify(_pg('<html>Bad gateway</html>', code: status)),
          _retry(status),
        );
      });
    }

    test('PT503 (almacenamiento o base no disponible) se reintenta', () {
      expect(
        classify(_pg('no_disponible', code: 'PT503')),
        _retry('no_disponible'),
      );
    });

    test('un cuerpo largo o HTML no se guarda como código del error', () {
      final result = classify(_pg('<html>${'x' * 500}</html>', code: '502'));

      expect((result as JobRetry).error.code, '502');
    });

    test('un código que el contrato no lista se reintenta, no se abandona', () {
      // PGRST202 (función no encontrada) es un despliegue incompleto: se
      // arregla solo cuando el servidor lo completa.
      expect(
        classify(_pg('Could not find the function', code: 'PGRST202')),
        _retry('Could not find the function'),
      );
    });
  });

  group('sin respuesta (red caída o tiempo agotado)', () {
    test('tiempo agotado se reintenta y corta el ciclo', () {
      expect(
        classify(TimeoutException('sin respuesta')),
        _retry(timeoutErrorCode, networkDown: true),
      );
    });

    test('SocketException se reintenta y corta el ciclo', () {
      expect(
        classify(const SocketException('Network is unreachable')),
        _retry(noNetworkErrorCode, networkDown: true),
      );
    });

    test('ClientException de http se reintenta y corta el ciclo', () {
      expect(
        classify(http.ClientException('Connection closed')),
        _retry(noNetworkErrorCode, networkDown: true),
      );
    });

    test('una falla inesperada vuelve a pendiente, sin cortar el ciclo', () {
      expect(classify(StateError('bug')), _retry('error_inesperado'));
    });
  });

  group('clave duplicada (23505), D-10', () {
    test('23505 que llega al teléfono es un dato repetido, nunca éxito', () {
      final result = classify(
        _pg('duplicate key value violates unique constraint', code: '23505'),
      );

      expect(result, _invalid('dato_repetido'));
      expect(result, isNot(isA<JobDone>()));
    });
  });

  group('httpStatusOf', () {
    test('PTnnn da nnn', () {
      expect(httpStatusOf(_pg('x', code: 'PT422')), 422);
    });

    test('un estado en texto da ese estado', () {
      expect(httpStatusOf(_pg('x', code: '503')), 503);
    });

    test('un SQLSTATE o un código de PostgREST no dan estado', () {
      expect(httpStatusOf(_pg('x', code: '23505')), isNull);
      expect(httpStatusOf(_pg('x', code: 'PGRST301')), isNull);
      expect(httpStatusOf(_pg('x')), isNull);
    });
  });

  group('submit_reporte_v2 (sección 3)', () {
    test('reporte registrado: hecho, no «ya estaba»', () {
      final result = classifySubmitReporteResponse({
        'estado': 'registrado',
        'ya_estaba': false,
        'reporte_id': 7,
      });

      expect(result, isA<JobDone>());
      expect((result as JobDone).alreadyExisted, isFalse);
      expect(result.result?['reporte_id'], 7);
    });

    test('«ya estaba» lo dice el servidor con ya_estaba: true', () {
      final result = classifySubmitReporteResponse({
        'estado': 'ya_estaba',
        'ya_estaba': true,
        'reporte_id': 7,
      });

      expect((result as JobDone).alreadyExisted, isTrue);
    });

    test('«ya estaba» también por estado', () {
      final result = classifySubmitReporteResponse({
        'estado': 'ya_estaba',
        'reporte_id': 7,
      });

      expect((result as JobDone).alreadyExisted, isTrue);
    });

    test('una respuesta sin reporte_id NO es hecho (D-10)', () {
      expect(
        classifySubmitReporteResponse({'estado': 'registrado'}),
        _retry('respuesta_invalida'),
      );
    });

    test('una respuesta que no es un objeto NO es hecho', () {
      expect(classifySubmitReporteResponse(null), _retry('respuesta_invalida'));
      expect(classifySubmitReporteResponse('ok'), _retry('respuesta_invalida'));
      expect(classifySubmitReporteResponse([1]), _retry('respuesta_invalida'));
    });
  });

  group('registrar_ingreso (sección 5)', () {
    test('registrado: hecho', () {
      final result = classifyRegistrarIngresoResponse({
        'estado': 'registrado',
        'ya_estaba': false,
        'ingreso_id': 'a1',
      });

      expect(result, isA<JobDone>());
      expect((result as JobDone).alreadyExisted, isFalse);
    });

    test('ya estaba: hecho con «ya estaba»', () {
      final result = classifyRegistrarIngresoResponse({
        'estado': 'ya_estaba',
        'ya_estaba': true,
        'ingreso_id': 'a1',
      });

      expect((result as JobDone).alreadyExisted, isTrue);
    });

    test('sin ingreso_id no es hecho', () {
      expect(
        classifyRegistrarIngresoResponse({'estado': 'registrado'}),
        _retry('respuesta_invalida'),
      );
    });
  });

  group('add_product_to_report (sección 6, success:false con HTTP 200)', () {
    test('success:true es hecho', () {
      final result = classifyAddProductResponse({
        'success': true,
        'idempotent': false,
      });

      expect(result, isA<JobDone>());
      expect((result as JobDone).alreadyExisted, isFalse);
    });

    test('idempotent:true es «ya estaba»', () {
      final result = classifyAddProductResponse({
        'success': true,
        'idempotent': true,
      });

      expect((result as JobDone).alreadyExisted, isTrue);
    });

    test('NOT_AUTHENTICATED es «sin sesión»', () {
      expect(
        classifyAddProductResponse({
          'success': false,
          'error': 'NOT_AUTHENTICATED',
        }),
        isA<JobNeedsSession>(),
      );
    });

    for (final code in const [
      'REPORT_NOT_FOUND',
      'NOT_OWNER',
      'EXPIRED',
      'INVALID_ITEM',
      'cuenta_desactivada',
    ]) {
      test('$code es inválido, con el texto del servidor', () {
        final result = classifyAddProductResponse({
          'success': false,
          'error': code,
          'message': 'Texto del servidor',
        });

        expect(result, _invalid(code));
        expect((result as JobInvalid).error.message, 'Texto del servidor');
      });
    }

    test('INTERNAL_ERROR se reintenta', () {
      expect(
        classifyAddProductResponse({
          'success': false,
          'error': 'INTERNAL_ERROR',
        }),
        _retry('INTERNAL_ERROR'),
      );
    });

    test('un código que el contrato no lista se reintenta', () {
      expect(
        classifyAddProductResponse({'success': false, 'error': 'NUEVO'}),
        _retry('NUEVO'),
      );
    });

    test('success:false sin código, o sin success, no es hecho', () {
      expect(
        classifyAddProductResponse({'success': false}),
        _retry('respuesta_invalida'),
      );
      expect(classifyAddProductResponse({}), _retry('respuesta_invalida'));
      expect(classifyAddProductResponse(null), _retry('respuesta_invalida'));
    });

    test(
      'el texto no decide: un message «Producto ya agregado» sin success no es hecho',
      () {
        expect(
          classifyAddProductResponse({'message': 'Producto ya agregado'}),
          _retry('respuesta_invalida'),
        );
      },
    );
  });
}
