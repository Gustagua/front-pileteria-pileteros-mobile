// lib/infra/sync/adapters/routing_job_transport.dart
//
// El motor habla con UN transporte (`JobTransport`), pero hay dos formas de
// enviar: las llamadas chicas a las RPC de Supabase (carril de datos) y la
// subida de archivos sobre `sign-upload` v3 (carril de fotos). Este transporte
// elige por el tipo del trabajo (SYNC-22, mobile#65).

import 'package:sync_engine/sync_engine.dart';

/// [JobTransport] que manda las fotos al [photos] y todo lo demás al [data].
///
/// No traduce ni clasifica nada: devuelve tal cual lo que contesta el
/// transporte elegido.
final class RoutingJobTransport implements JobTransport {
  const RoutingJobTransport({required this.data, required this.photos});

  /// Reportes, productos y visitas (RPC de Supabase).
  final JobTransport data;

  /// Fotos (`sign-upload` v3 y `PUT` del archivo).
  final JobTransport photos;

  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) {
    final transport = job.type == JobType.photo ? photos : data;
    return transport.send(job, onProgress: onProgress);
  }
}
