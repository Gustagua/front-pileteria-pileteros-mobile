// lib/infra/sync/adapters/supabase_job_transport.dart
//
// Transporte de comandos del motor nuevo (SYNC-22, mobile#63): envía cada
// trabajo del carril de datos a su RPC de Supabase y devuelve el resultado ya
// clasificado. El motor no conoce Supabase: habla solo con [JobTransport].
//
// Cubre D-07 (un rechazo no se reintenta para siempre), D-09 (la sesión
// vencida se clasifica bien), D-10 (un «duplicado» solo es éxito si el
// servidor lo confirma) y D-14 (toda llamada tiene tiempo máximo).
//
// Las fotos NO van por acá: las envía el subidor sobre `sign-upload` v3
// (mobile#67).

import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException, SupabaseClient;
import 'package:sync_engine/sync_engine.dart';

import 'rpc_failure_classifier.dart';

/// Tiempo máximo de una llamada a una RPC. Pasado ese tiempo, la llamada se da
/// por perdida (red colgada) y el trabajo se reintenta: nada espera para
/// siempre (D-14, T-11).
const Duration defaultRpcTimeout = Duration(seconds: 30);

/// Hace la llamada a una RPC de [schema] y devuelve su cuerpo. Es lo único que
/// toca la red: [SupabaseJobTransport.fromClient] lo arma con el cliente real,
/// y los tests, con uno falso.
typedef RpcInvoker =
    Future<Object?> Function(
      String schema,
      String function,
      Map<String, Object?> params,
    );

/// Lee un trabajo del almacén. Se usa para tomar el id del servidor de un
/// reporte que ya salió (`JobStore.get`).
typedef JobLookup = Future<SyncJob?> Function(String id);

/// [JobTransport] de los trabajos de datos sobre las RPC de Supabase.
///
/// Qué RPC usa cada tipo y cómo se arma su pedido:
///
/// | Tipo | RPC | Clave de idempotencia |
/// |---|---|---|
/// | `report` | `pileteria.submit_reporte_v2` | `p_client_local_id` = id del trabajo |
/// | `product` | `pileteria.add_product_to_report` | `p_client_local_id` = id del trabajo |
/// | `visitEntry` / `visitExit` | `pileteria.registrar_ingreso` | `(p_visita_id, p_tipo)` |
///
/// El `payload` del trabajo lleva los parámetros de la RPC con **sus nombres**
/// (`p_piscina_id`, `p_mediciones`, …). Lo que pone el transporte es lo que
/// el trabajo ya decide: la clave de idempotencia (el id del trabajo) y el
/// tipo de ingreso (`entrada` o `salida`, por [JobType]). Para un producto
/// cuyo reporte todavía estaba en la cola, el payload trae `reporteJobId` en
/// vez de `p_reporte_id` y el transporte toma el id del servidor del
/// resultado de ese trabajo (que el motor ya dio por hecho).
final class SupabaseJobTransport implements JobTransport {
  SupabaseJobTransport({
    required RpcInvoker invoke,
    required SessionPort session,
    JobLookup? lookup,
    Duration timeout = defaultRpcTimeout,
    void Function(PostgrestException error)? onPermissionDenied,
  }) : assert(
         timeout > Duration.zero,
         'el tiempo máximo tiene que ser mayor a 0',
       ),
       _invoke = invoke,
       _session = session,
       _lookup = lookup,
       _timeout = timeout,
       _onPermissionDenied = onPermissionDenied;

  /// Arma el transporte sobre el cliente real de Supabase.
  factory SupabaseJobTransport.fromClient(
    SupabaseClient client, {
    required SessionPort session,
    JobLookup? lookup,
    Duration timeout = defaultRpcTimeout,
    void Function(PostgrestException error)? onPermissionDenied,
  }) => SupabaseJobTransport(
    invoke: (schema, function, params) =>
        client.schema(schema).rpc(function, params: params),
    session: session,
    lookup: lookup,
    timeout: timeout,
    onPermissionDenied: onPermissionDenied,
  );

  final RpcInvoker _invoke;
  final SessionPort _session;
  final JobLookup? _lookup;
  final Duration _timeout;
  final void Function(PostgrestException error)? _onPermissionDenied;

  /// Clave del payload con el id del trabajo del reporte (ver la clase).
  static const String reportJobIdKey = 'reporteJobId';

  static const String _schema = 'pileteria';

  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) async {
    final call = _callFor(job);
    final Map<String, Object?> params;
    try {
      params = await _paramsFor(job);
    } on _MissingReportId catch (missing) {
      return JobRetry(
        error: JobError(
          code: 'reporte_sin_id',
          message:
              'El reporte de este producto todavía no tiene su número: '
              '${missing.reason}. Se reintenta.',
        ),
      );
    }

    final Object? response;
    try {
      // ÚNICO punto de salida a la red: siempre con tiempo máximo (T-11).
      response = await _invoke(
        _schema,
        call.function,
        params,
      ).timeout(_timeout);
    } on Object catch (error) {
      return classifyRpcError(
        error,
        hasSession: _session.currentUserId != null,
        onPermissionDenied: _onPermissionDenied,
      );
    }
    return call.classify(response);
  }

  _RpcCall _callFor(SyncJob job) => switch (job.type) {
    JobType.report => const _RpcCall(
      'submit_reporte_v2',
      classifySubmitReporteResponse,
    ),
    JobType.product => const _RpcCall(
      'add_product_to_report',
      classifyAddProductResponse,
    ),
    JobType.visitEntry || JobType.visitExit => const _RpcCall(
      'registrar_ingreso',
      classifyRegistrarIngresoResponse,
    ),
    // Un error de programación (mal cableado), no una falla del servidor: el
    // motor deja el trabajo en pendiente y propaga.
    JobType.photo => throw ArgumentError.value(
      job.type,
      'job.type',
      'las fotos las envía el subidor de sign-upload, no este transporte',
    ),
  };

  Future<Map<String, Object?>> _paramsFor(SyncJob job) async {
    final params = Map<String, Object?>.of(job.payload)..remove(reportJobIdKey);
    switch (job.type) {
      case JobType.report:
        params['p_client_local_id'] = job.id;
      case JobType.product:
        params['p_client_local_id'] = job.id;
        if (params['p_reporte_id'] == null) {
          params['p_reporte_id'] = await _serverReportId(job);
        }
      case JobType.visitEntry:
        params['p_tipo'] = 'entrada';
      case JobType.visitExit:
        params['p_tipo'] = 'salida';
      case JobType.photo:
        break;
    }
    return params;
  }

  /// El id del servidor del reporte al que pertenece un producto.
  Future<Object> _serverReportId(SyncJob job) async {
    final reportJobId = job.payload[reportJobIdKey];
    if (reportJobId is! String) {
      throw const _MissingReportId('el trabajo no dice a qué reporte va');
    }
    final lookup = _lookup;
    if (lookup == null) {
      throw const _MissingReportId('no hay forma de leer el reporte');
    }
    final report = await lookup(reportJobId);
    if (report == null || report.state != JobState.done) {
      throw const _MissingReportId('el reporte todavía no se envió');
    }
    final serverId = report.result?['reporte_id'];
    if (serverId == null) {
      throw const _MissingReportId('el reporte no guardó su número');
    }
    return serverId;
  }
}

final class _RpcCall {
  const _RpcCall(this.function, this.classify);

  final String function;
  final JobResult Function(Object? response) classify;
}

final class _MissingReportId implements Exception {
  const _MissingReportId(this.reason);

  final String reason;
}
