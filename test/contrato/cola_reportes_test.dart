// test/contrato/cola_reportes_test.dart
//
// Carril de contrato (#18): el procesador REAL de la cola de reportes
// (`ReportProcessor`) contra el backend REAL: Postgres de Supabase con las
// migraciones de backend-supabase + PostgREST (la API REST que usa
// `supabase_flutter`). Sin mocks de Supabase.
//
// Correr (desde el host): `bash bin/contrato.sh`. No forma parte de
// `bin/check.sh` ni del CI de PR; ver README, «Carril de contrato».
//
// Sin credenciales en el código: la URL y el secreto JWT llegan por entorno
// (los fija bin/contrato.sh con un secreto nuevo en cada corrida) y los
// usuarios son filas de test/contrato/fixtures.sql, no cuentas reales.
//
// Lo que se sube de verdad es el reporte (RPC `pileteria.submit_reporte`).
// El almacenamiento de fotos (R2, detrás de Supabase) se reemplaza por un
// doble que devuelve URLs: acá se prueba qué hace el servidor con ellas.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/image_upload_repository.dart';
import 'package:gpg/domain/repositories/queue_repository.dart' as domain;
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/storage/hive_config.dart';
import 'package:gpg/infra/sync/queue/models/report_queue_item.dart';
import 'package:gpg/infra/sync/queue/process_result.dart';
import 'package:gpg/infra/sync/queue/processors/report_processor.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

// Usuarios de test/contrato/fixtures.sql.
const _pileteroA =
    '00000000-0000-0000-0000-0000000000b2'; // cuenta A, piscina 9001
const _pileteroB =
    '00000000-0000-0000-0000-0000000000c3'; // cuenta B, piscina 9002
const _piscinaDeA = '9001';
const _piscinaDeB = '9002';

// Host permitido por la configuración de la base (fixtures.sql) y uno que no.
const _hostPermitido = 'https://cdn.contrato.test';
const _hostAjeno = 'https://evil.contrato.test';

late String _restUrl;
late String _jwtSecret;

/// JWT HS256 como los que valida PostgREST (mismo formato que emite Supabase Auth).
String _jwt({required String sub, String role = 'authenticated'}) {
  String b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
  final header = b64(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})));
  final exp = DateTime.now().add(const Duration(hours: 1));
  final payload = b64(
    utf8.encode(
      jsonEncode({
        'sub': sub,
        'role': role,
        'aud': 'authenticated',
        'exp': exp.millisecondsSinceEpoch ~/ 1000,
      }),
    ),
  );
  final firma = Hmac(
    sha256,
    utf8.encode(_jwtSecret),
  ).convert(utf8.encode('$header.$payload'));
  return '$header.$payload.${b64(firma.bytes)}';
}

/// PostgREST sirve en la raíz; `SupabaseClient` agrega `/rest/v1` (el prefijo
/// del gateway de Supabase). Se saca acá para usar el cliente real tal cual.
class _SinPrefijoRest extends http.BaseClient {
  _SinPrefijoRest(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bytes = await request.finalize().toBytes();
    final nueva =
        http.Request(
            request.method,
            request.url.replace(
              path: request.url.path.replaceFirst('/rest/v1', ''),
            ),
          )
          ..headers.addAll(request.headers)
          ..bodyBytes = bytes;
    return _inner.send(nueva);
  }
}

SupabaseClient _clienteDe(String sub, {String role = 'authenticated'}) =>
    SupabaseClient(
      _restUrl,
      'contrato',
      accessToken: () async => _jwt(sub: sub, role: role),
      httpClient: _SinPrefijoRest(http.Client()),
    );

/// Doble del almacenamiento de fotos: devuelve una URL del [host] dado.
class _FakeImages extends Fake implements ImageUploadRepository {
  _FakeImages(this.host);
  final String host;
  int uploads = 0;

  @override
  Future<Result<ImageUploadResult, Failure>> uploadImage({
    required String localPath,
    required String reportId,
    int? index,
  }) async {
    uploads++;
    return Result.success(
      ImageUploadResult(
        localPath: localPath,
        remoteUrl: '$host/reportes/$reportId/${localPath.split('/').last}',
        size: 3,
      ),
    );
  }
}

void main() {
  late Directory tmp;
  late SupabaseClient
  admin; // service_role: solo para mirar lo que quedó en la base
  late Box<ReportQueueItem> box;
  final procesadores = <ReportProcessor>[];
  var seq = 0;

  setUpAll(() async {
    _restUrl = Platform.environment['CONTRATO_REST_URL'] ?? '';
    _jwtSecret = Platform.environment['CONTRATO_JWT_SECRET'] ?? '';
    if (_restUrl.isEmpty || _jwtSecret.isEmpty) {
      fail(
        'Faltan CONTRATO_REST_URL y CONTRATO_JWT_SECRET: este test corre '
        'con `bash bin/contrato.sh` (ver README, «Carril de contrato»).',
      );
    }

    // PostgREST arranca después de las migraciones: esperar a que responda.
    final cliente = http.Client();
    final limite = DateTime.now().add(const Duration(seconds: 90));
    while (true) {
      try {
        await cliente.get(Uri.parse(_restUrl));
        break;
      } catch (_) {
        if (DateTime.now().isAfter(limite)) {
          fail('PostgREST no respondió en $_restUrl');
        }
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    cliente.close();

    tmp = await Directory.systemTemp.createTemp('contrato_cola_');
    Hive.init('${tmp.path}/hive');
    if (!Hive.isAdapterRegistered(64)) {
      Hive.registerAdapter(QueueStatusAdapter());
    }
    if (!Hive.isAdapterRegistered(70)) {
      Hive.registerAdapter(ReportQueueItemAdapter());
    }
    admin = _clienteDe(_pileteroA, role: 'service_role');
  });

  tearDownAll(() async {
    await Hive.close();
    await tmp.delete(recursive: true);
  });

  tearDown(() async {
    for (final p in procesadores) {
      await p.dispose();
    }
    procesadores.clear();
  });

  /// Procesador REAL de la cola para el piletero [sub], con su sesión.
  Future<ReportProcessor> procesadorDe(String sub, _FakeImages images) async {
    final p = ReportProcessor(
      supabase: _clienteDe(sub),
      imageUploadRepository: images,
      logger: const NullLogger(),
    );
    await p.initialize();
    procesadores.add(p);
    box = Hive.box<ReportQueueItem>(HiveBoxes.reportQueue);
    return p;
  }

  File foto(String nombre) =>
      File('${tmp.path}/${seq++}_$nombre')..writeAsBytesSync([1, 2, 3]);

  domain.ReportUploadPayload payload(
    String localId,
    String piscinaId,
    List<String> fotos,
  ) => domain.ReportUploadPayload(
    localId: localId,
    piscinaId: piscinaId,
    cuentaId: 'cuenta',
    fechaVisita: DateTime.utc(2026, 12, 18, 10),
    estadoPiscina: 3,
    observacionGeneral: 'Visita de contrato',
    mediciones: const [
      domain.PayloadMedicion(medicionTipoId: 1, valorNumerico: 7.2),
      domain.PayloadMedicion(medicionTipoId: 2, valorNumerico: 1.5),
    ],
    tareas: const [
      domain.PayloadTarea(
        tareaId: '1',
        completada: true,
        observacion: 'Barrido',
      ),
    ],
    productos: const [domain.PayloadProducto(productoId: '1', cantidad: 2)],
    fotosPaths: fotos,
  );

  Future<ReportQueueItem> encolar(domain.ReportUploadPayload p) async {
    final item = ReportQueueItem.fromDraft(
      reporteLocalId: p.localId,
      piscinaId: p.piscinaId,
      cuentaId: p.cuentaId,
      fechaVisita: p.fechaVisita,
      payload: p.serialize(),
      imagePaths: p.fotosPaths,
    );
    await box.put(item.clientLocalId, item);
    return item;
  }

  /// Lo que quedó en la base para un `client_local_id`, visto como service_role.
  Future<List<Map<String, dynamic>>> reportesEnBase(String localId) async {
    final filas = await admin
        .schema('pileteria')
        .from('reportes')
        .select()
        .eq('client_local_id', localId);
    return List<Map<String, dynamic>>.from(filas);
  }

  Future<int> hijos(String tabla, Object reporteId) async {
    final filas = await admin
        .schema('pileteria')
        .from(tabla)
        .select()
        .eq('reporte_id', reporteId);
    return (filas as List).length;
  }

  String nuevoLocalId(String prefijo) =>
      '$prefijo-${DateTime.now().microsecondsSinceEpoch}-${seq++}';

  group('entra', () {
    test('reporte con mediciones, tarea, ítem e imagen entra y la foto local '
        'se borra recién tras la confirmación del servidor', () async {
      final images = _FakeImages(_hostPermitido);
      final proc = await procesadorDe(_pileteroA, images);
      final f = foto('a.jpg');
      final localId = nuevoLocalId('entra');
      final item = await encolar(payload(localId, _piscinaDeA, [f.path]));

      final r = await proc.processItem(item);

      expect(r, isA<ProcessSuccess>());
      expect((r as ProcessSuccess).alreadyExisted, isFalse);
      final filas = await reportesEnBase(localId);
      expect(filas, hasLength(1));
      expect(filas.single['piletero_id'], _pileteroA);
      expect(filas.single['piscina_id'], int.parse(_piscinaDeA));
      expect('${filas.single['id']}', r.remoteId);
      final id = filas.single['id'] as Object;
      expect(await hijos('reporte_mediciones', id), 2);
      expect(await hijos('reporte_tareas', id), 1);
      expect(await hijos('reporte_items', id), 1);
      final imagenes = await admin
          .schema('pileteria')
          .from('reporte_imagenes')
          .select()
          .eq('reporte_id', id);
      expect(imagenes, hasLength(1));
      expect((imagenes as List).single['url'], startsWith('$_hostPermitido/'));
      // La cola terminó con el ítem y recién ahora sale la foto del teléfono.
      expect(box.get(item.clientLocalId), isNull);
      expect(f.existsSync(), isFalse);
    });

    test('reenvío con el mismo client_local_id es idempotente', () async {
      final images = _FakeImages(_hostPermitido);
      final proc = await procesadorDe(_pileteroA, images);
      final localId = nuevoLocalId('reenvio');
      final p = payload(localId, _piscinaDeA, [foto('b.jpg').path]);

      final primero = await proc.processItem(await encolar(p));
      // Lo que pasa si la app murió después de que el servidor aceptó y antes
      // de borrar el ítem: el mismo reporte vuelve a salir (otro ítem de cola,
      // mismo id local del borrador).
      final segundo = await proc.processItem(
        await encolar(payload(localId, _piscinaDeA, [foto('b2.jpg').path])),
      );

      expect((primero as ProcessSuccess).alreadyExisted, isFalse);
      expect((segundo as ProcessSuccess).alreadyExisted, isTrue);
      expect(segundo.remoteId, primero.remoteId);
      final filas = await reportesEnBase(localId);
      expect(filas, hasLength(1));
      final id = filas.single['id'] as Object;
      expect(await hijos('reporte_mediciones', id), 2);
      expect(await hijos('reporte_tareas', id), 1);
      expect(await hijos('reporte_items', id), 1);
      expect(
        await hijos('reporte_imagenes', id),
        1,
        reason: 'el reenvío no duplica las imágenes del reporte',
      );
    });

    test('el mismo client_local_id de otro piletero no devuelve su reporte: '
        'cada uno tiene el suyo', () async {
      final localId = nuevoLocalId('compartido');
      final procA = await procesadorDe(_pileteroA, _FakeImages(_hostPermitido));
      final procB = await procesadorDe(_pileteroB, _FakeImages(_hostPermitido));

      final deA = await procA.processItem(
        await encolar(payload(localId, _piscinaDeA, const [])),
      );
      final deB = await procB.processItem(
        await encolar(payload(localId, _piscinaDeB, const [])),
      );

      expect((deA as ProcessSuccess).alreadyExisted, isFalse);
      expect((deB as ProcessSuccess).alreadyExisted, isFalse);
      expect(deB.remoteId, isNot(deA.remoteId));
      final filas = await reportesEnBase(localId);
      expect(filas.map((f) => f['piletero_id']).toSet(), {
        _pileteroA,
        _pileteroB,
      });
    });
  });

  // ── Rechazos del servidor (success=false) ──────────────────────────────────
  // SYNC-03 (#21, D-07): un rechazo definitivo (SQLSTATE de las clases 22 y 23,
  // o 42501) deja el ítem en `failed`, sin más reintentos ni subidas de fotos,
  // con el motivo en lenguaje llano y sin borrar nada del teléfono. Antes de
  // #21 estos mismos casos quedaban `retrying` para siempre (ver #18).
  group('rechazo del servidor (success=false): definitivo', () {
    test('foto de un host no permitido (22023): failed de una vez, con las '
        'fotos intactas, y la cola no lo vuelve a tomar', () async {
      final images = _FakeImages(_hostAjeno);
      final proc = await procesadorDe(_pileteroA, images);
      final f = foto('c.jpg');
      final localId = nuevoLocalId('host');
      final item = await encolar(payload(localId, _piscinaDeA, [f.path]));

      final r = await proc.processItem(item);

      expect(r, isA<ProcessFailure>());
      expect((r as ProcessFailure).shouldNotify, isTrue);
      final guardado = box.get(item.clientLocalId)!;
      expect(guardado.status, QueueStatus.failed);
      expect(guardado.attemptCount, 1);
      expect(guardado.lastError, contains('Avisale a tu supervisor'));
      expect(guardado.lastError, contains('22023'));
      expect(images.uploads, 1);
      // Nada se pierde ni se borra del teléfono; las URLs quedan guardadas.
      expect(f.existsSync(), isTrue);
      expect(guardado.imageUrls, hasLength(1));
      expect(await reportesEnBase(localId), isEmpty);

      // La cola ya no lo toma: ni RPC ni subidas de nuevo (D-07).
      for (var i = 0; i < 5; i++) {
        expect(await proc.processNext(), isA<ProcessEmpty>());
      }
      expect(images.uploads, 1);
      expect(box.get(item.clientLocalId)!.attemptCount, 1);
    });

    test('piscina de otra cuenta (42501): failed, el aviso dice qué hacer y '
        'no revela si la piscina existe', () async {
      final images = _FakeImages(_hostPermitido);
      final proc = await procesadorDe(_pileteroA, images);
      final localId = nuevoLocalId('ajena');
      final item = await encolar(payload(localId, _piscinaDeB, const []));

      final r = await proc.processItem(item);

      expect(r, isA<ProcessFailure>());
      final guardado = box.get(item.clientLocalId)!;
      expect(guardado.status, QueueStatus.failed);
      expect(
        guardado.lastError,
        'El servidor rechazó este reporte: la pileta no está asignada a tu '
        'cuenta. Avisale a tu supervisor; el reporte queda guardado en el '
        'teléfono.',
      );
      expect(await proc.processNext(), isA<ProcessEmpty>());
      expect(await reportesEnBase(localId), isEmpty);
    });

    test('piscina inexistente: responde igual que una ajena', () async {
      final proc = await procesadorDe(_pileteroA, _FakeImages(_hostPermitido));
      final ajena = await encolar(
        payload(nuevoLocalId('ajena2'), _piscinaDeB, const []),
      );
      final inexistente = await encolar(
        payload(nuevoLocalId('inexistente'), '987654', const []),
      );

      await proc.processItem(ajena);
      final r = await proc.processItem(inexistente);

      expect(r, isA<ProcessFailure>());
      final guardado = box.get(inexistente.clientLocalId)!;
      expect(guardado.status, QueueStatus.failed);
      expect(guardado.lastError, box.get(ajena.clientLocalId)!.lastError);
    });

    test('«Reintentar» después de arreglar la causa: el reporte entra y no '
        'sube las fotos de nuevo', () async {
      // Primero con una foto cuya URL el servidor rechaza...
      final images = _FakeImages(_hostAjeno);
      final proc = await procesadorDe(_pileteroA, images);
      final f = foto('d.jpg');
      final localId = nuevoLocalId('reintentar');
      final item = await encolar(payload(localId, _piscinaDeA, [f.path]));
      await proc.processItem(item);
      expect(box.get(item.clientLocalId)!.status, QueueStatus.failed);
      expect(images.uploads, 1);

      // ...y la persona quita las URLs malas desde Ajustes (acá, borrándolas) y
      // toca «Reintentar»: vuelve a pending con el contador en cero.
      await box.put(
        item.clientLocalId,
        box.get(item.clientLocalId)!.copyWith(
          status: QueueStatus.pending,
          attemptCount: 0,
          imageUrls: ['$_hostPermitido/reportes/$localId/d.jpg'],
        ),
      );
      final r = await proc.processNext();

      expect(r, isA<ProcessSuccess>());
      expect(images.uploads, 1, reason: 'la foto no se subió de nuevo');
      expect(await reportesEnBase(localId), hasLength(1));
      expect(box.get(item.clientLocalId), isNull);
      expect(f.existsSync(), isFalse);
    });
  });
}
