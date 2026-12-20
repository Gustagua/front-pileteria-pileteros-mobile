// test/infra/sync/adapters/http_object_put_client_test.dart
//
// SYNC-23 (mobile#67): el PUT real sobre `dart:io`, contra un servidor local.
// El cuerpo viaja por partes, con los encabezados firmados y el tamaño exacto, y
// una subida que no avanza se corta (D-14, T-11).

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/adapters/object_put_client.dart';

Stream<List<int>> _chunks(int count, int size) async* {
  for (var i = 0; i < count; i++) {
    yield List<int>.filled(size, i % 256);
  }
}

void main() {
  late HttpServer server;
  late Uri url;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    url = Uri.parse('http://127.0.0.1:${server.port}/reportes/u/r/f.jpg?f=1');
  });

  tearDown(() => server.close(force: true));

  test('envía el cuerpo entero con los encabezados firmados', () async {
    final received = Completer<
      ({String method, Map<String, String> headers, int bytes, int? length})
    >();
    server.listen((request) async {
      var bytes = 0;
      await for (final chunk in request) {
        bytes += chunk.length;
      }
      final headers = <String, String>{};
      request.headers.forEach((name, values) => headers[name] = values.first);
      received.complete((
        method: request.method,
        headers: headers,
        bytes: bytes,
        length: request.contentLength,
      ));
      request.response.statusCode = 200;
      await request.response.close();
    });

    final status = await HttpObjectPutClient().put(
      url: url,
      headers: const {
        'Content-Type': 'image/jpeg',
        // El servidor puede nombrarlos: el cliente los arma él mismo.
        'Content-Length': '1',
        'Host': 'otro.example.test',
        'If-None-Match': '*',
      },
      body: _chunks(32, 64 * 1024),
      contentLength: 32 * 64 * 1024,
    );

    final request = await received.future;
    expect(status, 200);
    expect(request.method, 'PUT');
    expect(request.bytes, 32 * 64 * 1024);
    expect(request.length, 32 * 64 * 1024);
    expect(request.headers['content-type'], 'image/jpeg');
    expect(request.headers['if-none-match'], '*');
    expect(request.headers['host'], '127.0.0.1:${server.port}');
  });

  test('devuelve el estado tal cual (412 «ya existe», 403 firma vencida)',
      () async {
    var next = 412;
    server.listen((request) async {
      await request.drain<void>();
      request.response.statusCode = next;
      await request.response.close();
    });
    final client = HttpObjectPutClient();

    Future<int> run() => client.put(
      url: url,
      headers: const {},
      body: _chunks(2, 1024),
      contentLength: 2048,
    );

    expect(await run(), 412);
    next = 403;
    expect(await run(), 403);
  });

  test('un error al leer el archivo llega tal cual, sin colgarse', () async {
    server.listen((request) async {
      await request.drain<void>().catchError((Object _) {});
    });
    Stream<List<int>> body() async* {
      yield List<int>.filled(1024, 1);
      throw const FileSystemException('se borró el archivo');
    }

    expect(
      HttpObjectPutClient().put(
        url: url,
        headers: const {},
        body: body(),
        contentLength: 4096,
      ),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('sin servidor: error de conexión, no una espera infinita', () async {
    await server.close(force: true);

    expect(
      HttpObjectPutClient(idleTimeout: const Duration(seconds: 2)).put(
        url: url,
        headers: const {},
        body: _chunks(1, 1024),
        contentLength: 1024,
      ),
      throwsA(isA<SocketException>()),
    );
  });

  test('si no avanza ningún byte en el tiempo máximo, se corta', () async {
    // El servidor acepta la conexión y no lee el cuerpo: cuando se llenan los
    // buffers del socket, el envío se frena y el cliente no avanza más.
    final sockets = <Socket>[];
    final raw = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      for (final s in sockets) {
        s.destroy();
      }
      await raw.close();
    });
    raw.listen((socket) {
      sockets.add(socket);
      socket.listen((_) {}).pause();
    });
    final slowUrl = Uri.parse('http://127.0.0.1:${raw.port}/f.jpg');
    // Mucho más que lo que entra en los buffers del sistema, generado a pedido.
    const parts = 4096;
    const size = 256 * 1024;
    final stopwatch = Stopwatch()..start();

    final future = HttpObjectPutClient(
      idleTimeout: const Duration(milliseconds: 400),
    ).put(
      url: slowUrl,
      headers: const {},
      body: _chunks(parts, size),
      contentLength: parts * size,
    );

    await expectLater(future, throwsA(isA<TimeoutException>()));
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 20)));
  });
}
