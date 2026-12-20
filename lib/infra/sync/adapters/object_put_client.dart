// lib/infra/sync/adapters/object_put_client.dart
//
// El `PUT` de una foto a la dirección prefirmada que devolvió `sign-upload`
// (SYNC-23, mobile#67). El cuerpo viaja como un `Stream`: el archivo se lee del
// disco por partes y nunca entero en memoria (D-14). Si no avanza ni un byte
// durante [idleTimeout], se corta (D-14, T-11): nada espera para siempre.

import 'dart:async';
import 'dart:io';

/// Hace el `PUT` y devuelve el estado HTTP. No interpreta la respuesta del
/// almacenamiento: quien decide si la foto está es el servidor (contrato §4).
abstract interface class ObjectPutClient {
  /// Envía [body] (exactamente [contentLength] bytes) con [headers] tal cual.
  ///
  /// Lanza [TimeoutException] si el envío se queda sin avanzar, y las
  /// excepciones de red de `dart:io` si no hay conexión. Cualquier error del
  /// [body] se propaga tal cual.
  Future<int> put({
    required Uri url,
    required Map<String, String> headers,
    required Stream<List<int>> body,
    required int contentLength,
  });
}

/// Tiempo sin avanzar a partir del cual se corta una subida.
const Duration defaultPutIdleTimeout = Duration(seconds: 30);

/// [ObjectPutClient] sobre `dart:io`, con contrapresión: el archivo se lee a
/// medida que el socket lo acepta.
final class HttpObjectPutClient implements ObjectPutClient {
  HttpObjectPutClient({
    this.idleTimeout = defaultPutIdleTimeout,
    HttpClient Function()? clientFactory,
  }) : assert(
         idleTimeout > Duration.zero,
         'el tiempo máximo tiene que ser mayor a 0',
       ),
       _clientFactory = clientFactory ?? HttpClient.new;

  /// Cuánto puede pasar sin que avance ningún byte (ni de conexión, ni de
  /// envío, ni de espera de la respuesta).
  final Duration idleTimeout;

  final HttpClient Function() _clientFactory;

  /// Encabezados que `dart:io` arma solo a partir de la URL y del tamaño.
  static const Set<String> _managedHeaders = {'host', 'content-length'};

  @override
  Future<int> put({
    required Uri url,
    required Map<String, String> headers,
    required Stream<List<int>> body,
    required int contentLength,
  }) async {
    final client = _clientFactory()..connectionTimeout = idleTimeout;
    var stalled = false;
    final watchdog = _IdleWatchdog(idleTimeout);
    try {
      final request = await client.openUrl('PUT', url).timeout(idleTimeout);
      request.contentLength = contentLength;
      for (final entry in headers.entries) {
        if (_managedHeaders.contains(entry.key.toLowerCase())) continue;
        request.headers.set(entry.key, entry.value);
      }

      watchdog.start(() {
        stalled = true;
        request.abort();
      });
      try {
        await request.addStream(
          body.map((chunk) {
            watchdog.touch();
            return chunk;
          }),
        );
        watchdog.stop();
        final response = await request.close().timeout(idleTimeout);
        // Se vacía el cuerpo de la respuesta para poder devolver la conexión.
        await response.drain<void>().timeout(idleTimeout);
        return response.statusCode;
      } on Object {
        if (stalled) {
          throw TimeoutException(
            'La subida no avanzó en ${idleTimeout.inSeconds} segundos',
            idleTimeout,
          );
        }
        rethrow;
      }
    } finally {
      watchdog.stop();
      client.close(force: true);
    }
  }
}

/// Avisa si pasa [timeout] sin que alguien llame a [touch].
final class _IdleWatchdog {
  _IdleWatchdog(this.timeout);

  final Duration timeout;
  Timer? _timer;
  void Function()? _onStall;

  void start(void Function() onStall) {
    _onStall = onStall;
    touch();
  }

  void touch() {
    final onStall = _onStall;
    if (onStall == null) return;
    _timer?.cancel();
    _timer = Timer(timeout, onStall);
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _onStall = null;
  }
}
