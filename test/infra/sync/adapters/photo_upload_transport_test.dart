// test/infra/sync/adapters/photo_upload_transport_test.dart
//
// SYNC-23 (mobile#67): el subidor de fotos del motor nuevo. Firma con
// `sign-upload` v3, hace el PUT leyendo el archivo por partes, confirma, y no
// borra el archivo. Cubre D-04, D-06 y D-14, y T-26.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/adapters/object_put_client.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/adapters/photo_upload_transport.dart';
import 'package:gpg/infra/sync/adapters/sign_upload_client.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

class _FakeApi implements SignUploadApi {
  _FakeApi();

  /// Lo que contesta «subir», en orden (el último se repite).
  final List<Object> uploadReplies = [];

  /// Lo que contesta «confirmar», en orden (el último se repite).
  final List<Object> confirmReplies = [const _Confirmed(ConfirmedState.linked)];

  final List<({String photoId, String reportLocalId, int bytes, String mime})>
  uploadRequests = [];
  final List<String> confirmRequests = [];
  final List<String> calls = [];

  /// Se ejecuta al pedir «subir» (para tocar el archivo en medio).
  void Function()? onRequestUpload;

  Object _next(List<Object> replies, int count) =>
      replies[count < replies.length ? count : replies.length - 1];

  @override
  Future<SignUploadReply> requestUpload({
    required String photoId,
    required String reportLocalId,
    required int bytes,
    required String mimeType,
  }) async {
    calls.add('subir');
    uploadRequests.add((
      photoId: photoId,
      reportLocalId: reportLocalId,
      bytes: bytes,
      mime: mimeType,
    ));
    onRequestUpload?.call();
    final reply = _next(uploadReplies, uploadRequests.length - 1);
    if (reply is SignUploadReply) return reply;
    if (reply is Future<SignUploadReply> Function()) return reply();
    throw reply;
  }

  @override
  Future<ConfirmedState> confirm({required String photoId}) async {
    calls.add('confirmar');
    confirmRequests.add(photoId);
    final reply = _next(confirmReplies, confirmRequests.length - 1);
    if (reply is _Confirmed) return reply.state;
    throw reply;
  }

  final List<String> discardRequests = [];
  Object? discardFailure;

  /// Lo que contesta cada «reemplazar», en orden (el último se repite); sin
  /// nada, `reemplazada`.
  final List<Object> replaceReplies = [];
  final List<({String photoId, String newPhotoId, String reportLocalId})>
  replaceRequests = [];

  @override
  Future<ReplaceState> replace({
    required String photoId,
    required String newPhotoId,
    required String reportLocalId,
  }) async {
    calls.add('reemplazar');
    replaceRequests.add((
      photoId: photoId,
      newPhotoId: newPhotoId,
      reportLocalId: reportLocalId,
    ));
    if (replaceReplies.isEmpty) return ReplaceState.replaced;
    final reply = _next(replaceReplies, replaceRequests.length - 1);
    if (reply is ReplaceState) return reply;
    throw reply;
  }

  @override
  Future<void> discard({required String photoId}) async {
    calls.add('descartar');
    discardRequests.add(photoId);
    final failure = discardFailure;
    if (failure != null) throw failure;
  }
}

class _Confirmed {
  const _Confirmed(this.state);
  final ConfirmedState state;
}

SignUploadUpload _uploadReply({bool missing = false}) => SignUploadUpload(
  url: Uri.parse('https://r2.example.test/reportes/u/r/f.jpg?firma=x'),
  headers: const {
    'Content-Type': 'image/jpeg',
    'Content-Length': '999999',
    'If-None-Match': '*',
  },
  missing: missing,
);

class _FakePut implements ObjectPutClient {
  /// Estado que devuelve, o una excepción para lanzar.
  Object result = 200;

  final List<int> chunkSizes = [];
  Uri? url;
  Map<String, String>? headers;
  int? contentLength;
  int calls = 0;

  /// Se ejecuta con cada parte leída (para medir o interferir).
  void Function(int totalSoFar)? onChunk;

  @override
  Future<int> put({
    required Uri url,
    required Map<String, String> headers,
    required Stream<List<int>> body,
    required int contentLength,
  }) async {
    calls++;
    this.url = url;
    this.headers = headers;
    this.contentLength = contentLength;
    var total = 0;
    await for (final chunk in body) {
      chunkSizes.add(chunk.length);
      total += chunk.length;
      onChunk?.call(total);
    }
    final r = result;
    if (r is int) return r;
    throw r;
  }
}

SyncJob _job(
  PhotoJobPayload payload, {
  JobError? lastError,
  JobType type = JobType.photo,
  Map<String, Object?>? rawPayload,
}) => SyncJob(
  id: 'job-foto-1',
  type: type,
  lane: JobLane.photos,
  ownerId: 'user-1',
  sequence: 7,
  createdAt: DateTime.utc(2026, 12, 20),
  group: 'rep-1',
  payload: rawPayload ?? payload.toJson(),
  lastError: lastError,
);

void main() {
  late Directory docs;
  late _FakeApi api;
  late _FakePut put;
  late FakeSession session;
  late InMemorySyncProgress progress;
  late PhotoUploadTransport transport;
  late List<SignUploadException> denied;

  PhotoJobPayload payloadFor(String relative, {int? bytes, String? photoId}) =>
      PhotoJobPayload(
        photoId: photoId ?? '0192b6a0-1111-7000-8000-000000000001',
        reportLocalId: 'rep-1',
        relativePath: relative,
        bytes: bytes ?? 1000,
        mimeType: 'image/jpeg',
      );

  File photo(String relative, int length) {
    final file = File('${docs.path}/$relative')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List<int>.generate(length, (i) => i % 251));
    return file;
  }

  setUp(() {
    docs = Directory.systemTemp.createTempSync('foto_transport_');
    api = _FakeApi()..uploadReplies.add(_uploadReply());
    put = _FakePut();
    session = FakeSession('user-1');
    progress = InMemorySyncProgress();
    denied = [];
    transport = PhotoUploadTransport(
      api: api,
      putClient: put,
      paths: PhotoPaths(documentsDirectory: () async => docs.path),
      session: session,
      progress: progress,
      onPermissionDenied: denied.add,
    );
  });

  tearDown(() {
    session.dispose();
    progress.dispose();
    docs.deleteSync(recursive: true);
  });

  group('camino feliz', () {
    test('firma, sube por partes, confirma y NO borra el archivo', () async {
      final file = photo('report_photos/a.jpg', 300 * 1024);

      final result = await transport.send(
        _job(payloadFor('report_photos/a.jpg', bytes: 300 * 1024)),
      );

      expect(result, isA<JobDone>());
      expect((result as JobDone).alreadyExisted, isFalse);
      expect(result.result, {'estado': 'vinculada'});
      expect(api.calls, ['subir', 'confirmar']);
      // El trabajo de subida no borra el archivo: lo borra la limpieza.
      expect(file.existsSync(), isTrue);
      expect(file.lengthSync(), 300 * 1024);
    });

    test('el pedido «subir» lleva los datos del trabajo', () async {
      photo('report_photos/a.jpg', 2048);

      await transport.send(
        _job(payloadFor('report_photos/a.jpg', bytes: 2048)),
      );

      final request = api.uploadRequests.single;
      expect(request.photoId, '0192b6a0-1111-7000-8000-000000000001');
      expect(request.reportLocalId, 'rep-1');
      expect(request.bytes, 2048);
      expect(request.mime, 'image/jpeg');
      expect(api.confirmRequests, ['0192b6a0-1111-7000-8000-000000000001']);
    });

    test('el PUT usa la dirección y los encabezados firmados, con el tamaño '
        'del archivo', () async {
      photo('report_photos/a.jpg', 2048);

      await transport.send(
        _job(payloadFor('report_photos/a.jpg', bytes: 2048)),
      );

      expect(put.url.toString(), contains('r2.example.test'));
      expect(put.headers?['If-None-Match'], '*');
      expect(put.contentLength, 2048);
    });

    test('una subida confirmada «subida» (sin vincular) también es hecha', () async {
      photo('report_photos/a.jpg', 100);
      api.confirmReplies
        ..clear()
        ..add(const _Confirmed(ConfirmedState.uploaded));

      final result = await transport.send(
        _job(payloadFor('report_photos/a.jpg', bytes: 100)),
      );

      expect((result as JobDone).result, {'estado': 'subida'});
    });
  });

  group('sin archivo ni tamaño de captura (mobile#152)', () {
    Future<JobResult> send() => transport.send(
      _job(payloadFor('report_photos/borrada.jpg', bytes: 0)),
    );

    test('si el servidor la tiene vinculada queda hecha, sin pedir la firma',
        () async {
      final result = await send();

      expect((result as JobDone).result, {'estado': 'vinculada'});
      expect(result.alreadyExisted, isTrue);
      expect(api.calls, ['confirmar']);
      expect(put.calls, 0);
    });

    test('si no la tiene queda inválida y visible', () async {
      api.confirmReplies
        ..clear()
        ..add(const SignUploadException(status: 404, code: 'no_encontrada'));

      final result = await send();

      expect((result as JobInvalid).error.code, 'archivo_no_encontrado');
      expect(api.calls, ['confirmar']);
    });

    test('sin red se reintenta', () async {
      api.confirmReplies
        ..clear()
        ..add(
          const SignUploadException(
            status: SignUploadException.noResponseStatus,
            code: 'sin_conexion',
          ),
        );

      expect(await send(), isNot(isA<JobInvalid>()));
      expect(await send(), isNot(isA<JobDone>()));
    });
  });

  group('D-14: el archivo se lee por partes, nunca entero', () {
    test('un archivo de 3 MiB llega en partes chicas y completo', () async {
      const length = 3 * 1024 * 1024;
      photo('report_photos/grande.jpg', length);

      await transport.send(
        _job(payloadFor('report_photos/grande.jpg', bytes: length)),
      );

      expect(put.chunkSizes.fold<int>(0, (a, b) => a + b), length);
      expect(put.chunkSizes.length, greaterThan(10));
      // Ninguna parte se acerca al archivo entero.
      expect(put.chunkSizes.reduce((a, b) => a > b ? a : b), lessThan(length ~/ 10));
    });

    test('no se lee de más: la lectura va a la par del envío', () async {
      const length = 2 * 1024 * 1024;
      photo('report_photos/grande.jpg', length);
      final readWhileSending = <int>[];
      put.onChunk = readWhileSending.add;

      await transport.send(
        _job(payloadFor('report_photos/grande.jpg', bytes: length)),
      );

      // El total crece de a poco (una parte por vez), no de un salto.
      expect(readWhileSending.first, lessThan(length));
      expect(readWhileSending.last, length);
      expect(readWhileSending.length, greaterThan(1));
    });
  });

  group('progreso', () {
    test('onProgress sube hasta el total y nunca baja', () async {
      const length = 512 * 1024;
      photo('report_photos/a.jpg', length);
      final seen = <(int, int)>[];

      await transport.send(
        _job(payloadFor('report_photos/a.jpg', bytes: length)),
        onProgress: (sent, total) => seen.add((sent, total)),
      );

      expect(seen.first, (0, length));
      expect(seen.last, (length, length));
      expect(seen.every((e) => e.$2 == length), isTrue);
      for (var i = 1; i < seen.length; i++) {
        expect(seen[i].$1, greaterThanOrEqualTo(seen[i - 1].$1));
      }
    });

    test('el puerto de avisos muestra la transferencia y la baja al terminar',
        () async {
      const length = 512 * 1024;
      photo('report_photos/a.jpg', length);
      // El motor ya había avisado cómo anda la cola.
      progress.publish(
        const SyncProgress(
          phase: SyncPhase.syncing,
          pendingJobs: 3,
          pendingBytes: 1234,
        ),
      );

      await transport.send(
        _job(payloadFor('report_photos/a.jpg', bytes: length)),
      );

      final withTransfer = progress.published.where((p) => p.active != null);
      expect(withTransfer, isNotEmpty);
      final first = withTransfer.first.active!;
      expect(first.jobId, 'job-foto-1');
      expect(first.type, JobType.photo);
      expect(first.group, 'rep-1');
      expect(first.totalBytes, length);
      expect(withTransfer.last.active!.sentBytes, length);
      // No se pisa lo que dijo el motor de la cola.
      expect(withTransfer.first.pendingJobs, 3);
      expect(withTransfer.first.phase, SyncPhase.syncing);
      // Al terminar, ya no hay transferencia activa.
      expect(progress.latest!.active, isNull);
      expect(progress.latest!.pendingJobs, 3);
    });

    test('si falla, tampoco queda una transferencia colgada', () async {
      photo('report_photos/a.jpg', 100 * 1024);
      put.result = const SocketException('sin red');

      final result = await transport.send(
        _job(payloadFor('report_photos/a.jpg', bytes: 100 * 1024)),
      );

      expect(result, isA<JobRetry>());
      expect(progress.latest?.active, isNull);
    });
  });

  group('«ya estaba» y archivo ausente (T-26)', () {
    test('repetir la subida de una foto ya subida termina en «ya estaba»',
        () async {
      photo('report_photos/a.jpg', 1000);
      final job = _job(payloadFor('report_photos/a.jpg'));
      // Primera vez: se sube.
      expect(await transport.send(job), isA<JobDone>());
      // Segunda vez, el servidor ya la tiene.
      api.uploadReplies
        ..clear()
        ..add(const SignUploadAlreadyUploaded());
      put.calls = 0;

      final again = await transport.send(job);

      expect(again, isA<JobDone>());
      expect((again as JobDone).alreadyExisted, isTrue);
      expect(put.calls, 0, reason: 'no se vuelve a subir');
      expect(api.confirmRequests, hasLength(1), reason: 'ni se vuelve a confirmar');
    });

    test('archivo faltante y el servidor ya tiene la foto: hecho, no inválido',
        () async {
      api.uploadReplies
        ..clear()
        ..add(const SignUploadAlreadyUploaded());
      // El archivo no existe en el disco.

      final result = await transport.send(
        _job(payloadFor('report_photos/ya-no-esta.jpg', bytes: 4321)),
      );

      expect(result, isA<JobDone>());
      expect((result as JobDone).alreadyExisted, isTrue);
      // Se pidió con el tamaño de la captura, sin abrir el archivo.
      expect(api.uploadRequests.single.bytes, 4321);
      expect(put.calls, 0);
    });

    test('archivo faltante y el servidor pide subir: inválido, visible', () async {
      final result = await transport.send(
        _job(payloadFor('report_photos/ya-no-esta.jpg')),
      );

      expect(result, isA<JobInvalid>());
      expect((result as JobInvalid).error.code, 'archivo_no_encontrado');
      expect(result.error.message, isNotEmpty);
      expect(put.calls, 0);
      expect(api.confirmRequests, isEmpty);
    });

    test('archivo vacío y el servidor pide subir: inválido', () async {
      photo('report_photos/vacia.jpg', 0);

      final result = await transport.send(
        _job(payloadFor('report_photos/vacia.jpg', bytes: 500)),
      );

      expect(result, isA<JobInvalid>());
      expect((result as JobInvalid).error.code, 'archivo_vacio');
      expect(put.calls, 0);
    });

    test('«faltante»: el servidor perdió el objeto y se vuelve a subir', () async {
      photo('report_photos/a.jpg', 1000);
      api.uploadReplies
        ..clear()
        ..add(_uploadReply(missing: true));

      final result = await transport.send(_job(payloadFor('report_photos/a.jpg')));

      expect(result, isA<JobDone>());
      expect(put.calls, 1);
    });
  });

  group('descartar con constancia («Enviar sin esa foto»)', () {
    PhotoJobPayload discarded() => PhotoJobPayload.discarded(
      photoId: '0192b6a0-1111-7000-8000-000000000001',
      reportLocalId: 'rep-1',
      relativePath: 'report_photos/perdida.jpg',
    );

    test('avisa al servidor y queda hecho, sin firmar, subir ni abrir el '
        'archivo', () async {
      final result = await transport.send(_job(discarded()));

      expect(result, isA<JobDone>());
      expect((result as JobDone).result?['estado'], 'descartada');
      expect(api.calls, ['descartar']);
      expect(api.discardRequests, ['0192b6a0-1111-7000-8000-000000000001']);
      expect(put.calls, 0);
    });

    test('sin red se reintenta y no se da por descartada', () async {
      api.discardFailure = const SocketException('sin señal');

      final result = await transport.send(_job(discarded()));

      expect(result, isA<JobRetry>());
    });

    test('sin sesión no suma intentos', () async {
      api.discardFailure = const SignUploadException(
        status: 401,
        code: 'sin_sesion',
      );

      final result = await transport.send(_job(discarded()));

      expect(result, isA<JobNeedsSession>());
    });

    test('el payload conserva la marca al guardarse y leerse', () {
      final payload = PhotoJobPayload.fromJson(discarded().toJson());

      expect(payload.discard, isTrue);
      expect(payload.bytes, 0);
      expect(payloadFor('report_photos/a.jpg').toJson(),
          isNot(contains('descartar')));
    });
  });

  group('tamaño', () {
    test('declara el tamaño que tiene el archivo hoy, no el de la captura',
        () async {
      photo('report_photos/a.jpg', 2000);

      await transport.send(
        _job(payloadFor('report_photos/a.jpg', bytes: 1000)),
      );

      expect(api.uploadRequests.single.bytes, 2000);
      expect(put.contentLength, 2000);
    });

    test('el archivo cambia entre medir y subir: reintentar, no subir '
        'cualquier cosa', () async {
      final file = photo('report_photos/a.jpg', 200 * 1024);
      api.onRequestUpload = () => file.writeAsBytesSync(List.filled(1000, 1));

      final result = await transport.send(
        _job(payloadFor('report_photos/a.jpg', bytes: 200 * 1024)),
      );

      expect(result, isA<JobRetry>());
      expect((result as JobRetry).error.code, 'archivo_cambio');
      expect(api.confirmRequests, isEmpty);
    });

    test('tamano_no_coincide al confirmar: reintenta una vez, y la repetición '
        'es inválida', () async {
      photo('report_photos/a.jpg', 1000);
      api.confirmReplies
        ..clear()
        ..add(
          const SignUploadException(status: 409, code: 'tamano_no_coincide'),
        );
      final payload = payloadFor('report_photos/a.jpg');

      final first = await transport.send(_job(payload));
      expect(first, isA<JobRetry>());
      final stored = (first as JobRetry).error;

      // El motor guardó ese error como el último del trabajo.
      final second = await transport.send(_job(payload, lastError: stored));
      expect(second, isA<JobInvalid>());
      expect((second as JobInvalid).error.code, 'tamano_no_coincide');
    });

    test('no_encontrada al confirmar: reintentar desde «subir»', () async {
      photo('report_photos/a.jpg', 1000);
      api.confirmReplies
        ..clear()
        ..add(const SignUploadException(status: 404, code: 'no_encontrada'));

      final result = await transport.send(_job(payloadFor('report_photos/a.jpg')));

      expect(result, isA<JobRetry>());
      expect((result as JobRetry).error.code, 'no_encontrada');
    });
  });

  group('el PUT', () {
    setUp(() => photo('report_photos/a.jpg', 1000));

    test('412 («ya existe») sigue a confirmar', () async {
      put.result = 412;

      final result = await transport.send(_job(payloadFor('report_photos/a.jpg')));

      expect(result, isA<JobDone>());
      expect(api.confirmRequests, hasLength(1));
    });

    test('403 (firma vencida): reintentar, sin confirmar', () async {
      put.result = 403;

      final result = await transport.send(_job(payloadFor('report_photos/a.jpg')));

      expect(result, isA<JobRetry>());
      expect((result as JobRetry).error.code, 'firma_vencida');
      expect(api.confirmRequests, isEmpty);
    });

    test('5xx: reintentar, sin confirmar', () async {
      put.result = 503;

      final result = await transport.send(_job(payloadFor('report_photos/a.jpg')));

      expect(result, isA<JobRetry>());
      expect(api.confirmRequests, isEmpty);
    });

    test('sin red a mitad de la subida: reintentar y cortar el ciclo', () async {
      put.result = const SocketException('Connection reset');

      final result = await transport.send(_job(payloadFor('report_photos/a.jpg')));

      expect(result, isA<JobRetry>());
      expect((result as JobRetry).networkDown, isTrue);
    });

    test('sin avanzar en el tiempo máximo: reintentar y cortar el ciclo', () async {
      put.result = TimeoutException('sin avance');

      final result = await transport.send(_job(payloadFor('report_photos/a.jpg')));

      expect((result as JobRetry).networkDown, isTrue);
    });
  });

  group('errores de sign-upload', () {
    setUp(() => photo('report_photos/a.jpg', 1000));

    Future<JobResult> sendWith(Object reply) async {
      api.uploadReplies
        ..clear()
        ..add(reply);
      return transport.send(_job(payloadFor('report_photos/a.jpg')));
    }

    test('sin sesión (401)', () async {
      final r = await sendWith(
        const SignUploadException(status: 401, code: 'sin_sesion'),
      );
      expect(r, isA<JobNeedsSession>());
      expect(put.calls, 0);
    });

    test('límite (429) con lo que pidió el servidor', () async {
      final r = await sendWith(
        const SignUploadException(
          status: 429,
          code: 'limite',
          retryAfter: Duration(seconds: 42),
        ),
      );
      expect((r as JobThrottled).retryAfter, const Duration(seconds: 42));
    });

    test('tipo no permitido: inválido', () async {
      final r = await sendWith(
        const SignUploadException(status: 415, code: 'tipo_no_permitido'),
      );
      expect(r, isA<JobInvalid>());
    });

    test('almacenamiento no disponible: reintentar', () async {
      final r = await sendWith(
        const SignUploadException(
          status: 503,
          code: 'almacenamiento_no_disponible',
        ),
      );
      expect(r, isA<JobRetry>());
      expect((r as JobRetry).networkDown, isFalse);
    });

    test('403 con sesión: inválido e informado', () async {
      final r = await sendWith(const SignUploadException(status: 403));
      expect(r, isA<JobInvalid>());
      expect(denied, hasLength(1));
    });

    test('sin conexión al firmar: reintentar y cortar el ciclo', () async {
      final r = await sendWith(const SocketException('sin red'));
      expect((r as JobRetry).networkDown, isTrue);
    });

    test('un pedido que no responde en el tiempo máximo se da por perdido',
        () async {
      final slow = PhotoUploadTransport(
        api: _HangingApi(),
        putClient: put,
        paths: PhotoPaths(documentsDirectory: () async => docs.path),
        session: session,
        signTimeout: const Duration(milliseconds: 50),
      );

      final r = await slow.send(_job(payloadFor('report_photos/a.jpg')));

      expect(r, isA<JobRetry>());
      expect((r as JobRetry).networkDown, isTrue);
      expect(r.error.code, 'tiempo_agotado');
    });

    test('un bug (ni servidor ni red) llega al motor, que lo devuelve a pending',
        () async {
      api.uploadReplies
        ..clear()
        ..add(StateError('bug'));

      expect(
        transport.send(_job(payloadFor('report_photos/a.jpg'))),
        throwsStateError,
      );
    });
  });

  group('el trabajo', () {
    test('un payload dañado es inválido y visible, no traba la cola', () async {
      final result = await transport.send(
        _job(
          payloadFor('a.jpg'),
          rawPayload: const {'fotoId': 'x', 'ruta': '/absoluta/a.jpg'},
        ),
      );

      expect(result, isA<JobInvalid>());
      expect((result as JobInvalid).error.code, 'payload_invalido');
      expect(api.calls, isEmpty);
    });

    test('solo envía fotos', () {
      expect(
        () => transport.send(
          _job(payloadFor('a.jpg'), type: JobType.report),
        ),
        throwsArgumentError,
      );
    });

    test('la ruta relativa se resuelve contra la carpeta de documentos de hoy',
        () async {
      photo('report_photos/a.jpg', 100);
      final moved = Directory.systemTemp.createTempSync('foto_movida_');
      addTearDown(() => moved.deleteSync(recursive: true));
      File('${moved.path}/report_photos/a.jpg')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List.filled(700, 3));
      final other = PhotoUploadTransport(
        api: api,
        putClient: put,
        paths: PhotoPaths(documentsDirectory: () async => moved.path),
        session: session,
      );

      await other.send(_job(payloadFor('report_photos/a.jpg', bytes: 100)));

      // Encontró el archivo en la carpeta nueva (700 bytes), no en la vieja.
      expect(put.contentLength, 700);
    });
  });
}

class _HangingApi implements SignUploadApi {
  @override
  Future<SignUploadReply> requestUpload({
    required String photoId,
    required String reportLocalId,
    required int bytes,
    required String mimeType,
  }) => Completer<SignUploadReply>().future;

  @override
  Future<ConfirmedState> confirm({required String photoId}) =>
      Completer<ConfirmedState>().future;

  @override
  Future<void> discard({required String photoId}) =>
      Completer<void>().future;

  @override
  Future<ReplaceState> replace({
    required String photoId,
    required String newPhotoId,
    required String reportLocalId,
  }) => Completer<ReplaceState>().future;
}
