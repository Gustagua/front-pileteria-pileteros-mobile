// lib/presentation/features/sync/queued_reports.dart
//
// Los reportes de la cola, para las listas de piletas y de reportes (SYNC-32,
// M-39b, mobile#73). Puro: sin Flutter y sin acceso a nada, para probarlo con
// trabajos armados a mano.
//
// El estado de un reporte sale del grupo de la cola ([SyncGroup]): «En el
// teléfono», «Enviando», «Enviado, faltan 2 fotos» o «Necesita atención». Un
// reporte cuyos trabajos ya están todos hechos no figura en la cola: ese ya lo
// trae el servidor y se muestra como «Enviado».

import 'package:gustagua_core/gustagua_core.dart';
import 'package:sync_engine/sync_engine.dart';

import 'sync_overview.dart';

/// El estado que se muestra de un reporte que ya llegó y ya no está en la cola.
const String kQueuedReportSent = 'Enviado';

/// Los reportes de la cola del dueño actual, por id (el `client_local_id` que
/// el servidor guarda). Del más viejo al más nuevo.
Map<String, SyncGroup> queuedReportGroups(SyncOverview? overview) {
  if (overview == null) return const {};
  return {
    for (final group in overview.groups)
      if (group.kind == SyncGroupKind.report) group.key: group,
  };
}

/// El reporte de hoy de la piscina [poolId] en la cola (el más nuevo), o `null`
/// si ya llegó completo o no se mandó nada. «Hoy» es la fecha local de [now].
SyncGroup? queuedReportOfPoolToday(
  SyncOverview? overview,
  int poolId,
  DateTime now,
) {
  SyncGroup? found;
  for (final group in queuedReportGroups(overview).values) {
    final job = reportJobOf(group);
    if (job == null || job.payload['p_piscina_id'] != poolId) continue;
    final at = group.createdAt;
    if (at.year != now.year || at.month != now.month || at.day != now.day) {
      continue;
    }
    found = group; // el último de la cola es el más nuevo
  }
  return found;
}

/// Cuántas de las piscinas [poolIds] tienen hoy un reporte cuyo envío
/// «Necesita atención». Lo usa la tarjeta del hotel para no decir «todo
/// completado» (mobile#125).
int poolsNeedingAttentionToday(
  SyncOverview? overview,
  Iterable<int> poolIds,
  DateTime now,
) {
  var count = 0;
  for (final id in poolIds) {
    if (queuedReportOfPoolToday(overview, id, now)?.status ==
        SyncGroupStatus.needsAttention) {
      count++;
    }
  }
  return count;
}

/// El trabajo de datos de un grupo de reporte, o `null` si ya no está (una
/// foto suelta cuyo reporte se purgó).
SyncJob? reportJobOf(SyncGroup group) {
  for (final job in group.jobs) {
    if (job.type == JobType.report) return job;
  }
  return null;
}

/// El reporte que se manda, armado desde el comando que viaja (`p_*` de
/// `submit_reporte_v2`), para mostrarlo en la lista junto con los del servidor.
/// El `id` es 0: todavía no tiene el del servidor. Nunca lanza por un dato
/// raro: lo que no se entiende queda con un valor por defecto.
Reporte reporteFromQueuedJob(SyncJob job) {
  final payload = job.payload;
  final piscina = payload['p_piscina_id'];
  final estado = payload['p_estado'];
  final realizado = payload['p_realizado_en'];
  final observaciones = payload['p_observaciones'];
  return Reporte(
    id: 0,
    piscinaId: piscina is int ? piscina : 0,
    pileteroId: job.ownerId,
    estado: EstadoReporte.values.firstWhere(
      (e) => e.value == estado,
      orElse: () => EstadoReporte.regular,
    ),
    observaciones: observaciones is String ? observaciones : null,
    realizadoEn: (realizado is String ? DateTime.tryParse(realizado) : null)
            ?.toLocal() ??
        job.createdAt.toLocal(),
    clientLocalId: job.id,
    createdAt: job.createdAt.toLocal(),
    updatedAt: job.createdAt.toLocal(),
  );
}

/// «Reporte de Pileta Norte, 20/12, 14:35».
String syncReportTitle(String poolName, DateTime localTime) =>
    'Reporte de $poolName, ${formatSyncDateTime(localTime)}';

/// El nombre que lleva cada grupo en la pantalla «Sincronización»: el reporte
/// dice de qué pileta es si [poolName] la conoce; lo demás usa el nombre por
/// defecto.
String? Function(SyncGroupKind kind, List<SyncJob> jobs) syncGroupTitles(
  String? Function(int poolId) poolName,
) {
  return (kind, jobs) {
    if (kind != SyncGroupKind.report) return null;
    final report = jobs.where((j) => j.type == JobType.report).firstOrNull;
    if (report == null) return null;
    final id = report.payload['p_piscina_id'];
    final name = id is int ? poolName(id) : null;
    if (name == null || name.isEmpty) return null;
    return syncReportTitle(name, report.createdAt.toLocal());
  };
}
