import 'dart:async';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;

/// Descarga archivos con un tiempo máximo **sin avance** (no se limita la
/// duración total: las fotos son pesadas y la señal puede ser mala).
///
/// El corte va en la descarga misma y no en quien la espera:
/// `flutter_cache_manager` tiene tomada la clave (y uno de sus cupos) hasta que
/// la descarga termina. Con una conexión colgada, todo pedido posterior de la
/// misma foto se sumaría a la descarga muerta. Acá la descarga termina en
/// error, se cierra la conexión y el reintento pide de nuevo.
class StallTimeoutFileService extends FileService {
  StallTimeoutFileService({
    this.stallTimeout = const Duration(seconds: 30),
    http.Client? client,
  }) : _client = client ?? http.Client();

  final Duration stallTimeout;
  final http.Client _client;

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    final abort = Completer<void>();
    void close() {
      if (!abort.isCompleted) abort.complete();
    }

    final request = http.AbortableRequest(
      'GET',
      Uri.parse(url),
      abortTrigger: abort.future,
    );
    if (headers != null) request.headers.addAll(headers);

    final response = await _client
        .send(request)
        .timeout(
          stallTimeout,
          onTimeout: () {
            close();
            throw TimeoutException('el servidor no contestó', stallTimeout);
          },
        );
    final content = response.stream.timeout(
      stallTimeout,
      onTimeout: (sink) {
        sink
          ..addError(TimeoutException('descarga sin avance', stallTimeout))
          ..close();
        close();
      },
    );
    return HttpGetResponse(
      http.StreamedResponse(
        content,
        response.statusCode,
        contentLength: response.contentLength,
        headers: response.headers,
        request: request,
      ),
      request.url,
    );
  }
}
