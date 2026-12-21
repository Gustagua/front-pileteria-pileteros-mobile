// lib/presentation/features/sync/sync_overview.dart
//
// Lo que la pantalla y el indicador muestran, calculado a partir de la cola
// (trabajos del usuario) y del último aviso del motor. Puro: sin Flutter y sin
// acceso a nada, para probarlo con trabajos armados a mano.

import 'package:sync_engine/sync_engine.dart';

import 'sync_texts.dart';

/// Qué es un grupo de trabajos para el piletero.
enum SyncGroupKind { report, visit, product, photos, other }

/// El estado que se le muestra de un reporte o una visita (informe §5.10).
enum SyncGroupStatus {
  /// «En el teléfono».
  onPhone,

  /// «Enviando».
  sending,

  /// «Enviado, faltan 2 fotos».
  sentMissingPhotos,

  /// «Necesita atención».
  needsAttention,
}

/// Un reporte con sus fotos y productos, o una visita con su entrada y su
/// salida: lo que el piletero reconoce como una sola cosa.
final class SyncGroup {
  SyncGroup._({
    required this.key,
    required this.jobs,
    required this.kind,
    required this.status,
    required this.createdAt,
    required this.title,
    required this.photos,
    required this.photosDone,
    required this.invalidJobs,
  });

  /// El `group` de los trabajos, o el id del trabajo si no tiene grupo.
  final String key;

  /// Todos los trabajos del grupo (también los hechos), en orden de secuencia.
  final List<SyncJob> jobs;

  final SyncGroupKind kind;
  final SyncGroupStatus status;

  /// La hora (del teléfono) del primer trabajo del grupo.
  final DateTime createdAt;

  /// «Reporte del 20/12, 14:35», o lo que haya resuelto quien conoce el nombre
  /// de la pileta.
  final String title;

  /// Las fotos del grupo, en orden de secuencia.
  final List<SyncJob> photos;
  final int photosDone;
  final List<SyncJob> invalidJobs;

  int get photosTotal => photos.length;

  /// Fotos que todavía no están hechas (pendientes, en vuelo o inválidas).
  int get photosMissing => photosTotal - photosDone;

  bool get hasInvalid => invalidJobs.isNotEmpty;

  /// El texto del estado: «Enviando», «Enviado, faltan 2 fotos»…
  String get statusLabel => switch (status) {
    SyncGroupStatus.onPhone => kSyncStatusOnPhone,
    SyncGroupStatus.sending => kSyncStatusSending,
    SyncGroupStatus.sentMissingPhotos => syncSentMissingPhotosLabel(
      photosMissing,
    ),
    SyncGroupStatus.needsAttention => kSyncStatusNeedsAttention,
  };

  /// Posición (desde 1) de [job] entre las fotos del grupo, o `null` si no es
  /// una foto de este grupo.
  int? photoPosition(String jobId) {
    final index = photos.indexWhereId(jobId);
    return index < 0 ? null : index + 1;
  }
}

extension on List<SyncJob> {
  int indexWhereId(String id) => indexWhere((job) => job.id == id);
}

/// Qué muestra el indicador global.
enum SyncIndicatorKind {
  loading,

  /// La cola no se pudo leer y el motor todavía no avisó nada: no se sabe si
  /// hay algo pendiente, así que no se dice «Todo enviado».
  unknown,
  allSent,
  sending,
  offline,
  needsAttention,
  needsSession,
  waiting,
  pending,
}

/// El indicador global: un texto y un contador de reportes o visitas por
/// terminar de enviar.
final class SyncIndicatorState {
  const SyncIndicatorState({
    required this.kind,
    required this.label,
    this.count = 0,
    this.waitingUntil,
  });

  final SyncIndicatorKind kind;
  final String label;

  /// Hasta cuándo el servidor pidió esperar (un 429), sea cual sea el texto
  /// principal. Con esto el indicador dibuja una segunda línea chica,
  /// «Próximo intento en N s», que baja sola; el [label] no cambia.
  final DateTime? waitingUntil;

  /// Reportes, visitas o productos que todavía no terminaron de llegar.
  final int count;

  @override
  bool operator ==(Object other) =>
      other is SyncIndicatorState &&
      other.kind == kind &&
      other.label == label &&
      other.count == count &&
      other.waitingUntil == waitingUntil;

  @override
  int get hashCode => Object.hash(kind, label, count, waitingUntil);
}

/// Lo calculado de la cola y del último aviso del motor.
final class SyncOverview {
  SyncOverview._({
    required this.groups,
    required this.progress,
    required this.indicator,
  });

  /// Arma lo que se muestra.
  ///
  /// - [jobs]: los trabajos del usuario actual, de cualquier estado.
  /// - [progress]: el último aviso del motor.
  /// - [groupTitle]: nombre del grupo si quien llama lo conoce (por ejemplo, la
  ///   pileta del reporte); si devuelve `null` se usa «Reporte del …».
  factory SyncOverview.build({
    required List<SyncJob> jobs,
    required SyncProgress progress,
    String? Function(SyncGroupKind kind, List<SyncJob> jobs)? groupTitle,
  }) {
    final byKey = <String, List<SyncJob>>{};
    for (final job in jobs) {
      byKey.putIfAbsent(job.group ?? job.id, () => []).add(job);
    }
    final active = progress.active;
    final groups = <SyncGroup>[];
    for (final entry in byKey.entries) {
      final all = [...entry.value]
        ..sort((a, b) => a.sequence.compareTo(b.sequence));
      // Un grupo con todo hecho ya no está pendiente: no se muestra.
      if (all.every((job) => job.state == JobState.done)) continue;
      groups.add(_group(entry.key, all, active, groupTitle));
    }
    groups.sort(
      (a, b) => a.jobs.first.sequence.compareTo(b.jobs.first.sequence),
    );
    return SyncOverview._(
      groups: List.unmodifiable(groups),
      progress: progress,
      indicator: computeSyncIndicator(progress, groups),
    );
  }

  /// Los reportes, visitas y productos que no terminaron, del más viejo al más
  /// nuevo.
  final List<SyncGroup> groups;
  final SyncProgress progress;
  final SyncIndicatorState indicator;

  /// Lo que necesita que el piletero haga algo.
  List<SyncGroup> get attention => [
    for (final group in groups)
      if (group.hasInvalid) group,
  ];

  /// Lo que se está enviando o espera su turno.
  List<SyncGroup> get pending => [
    for (final group in groups)
      if (!group.hasInvalid) group,
  ];

  bool get isEmpty => groups.isEmpty;

  /// El grupo al que pertenece la transferencia en curso, si hay una.
  SyncGroup? get activeGroup {
    final active = progress.active;
    if (active == null) return null;
    for (final group in groups) {
      if (group.jobs.any((job) => job.id == active.jobId)) return group;
    }
    return null;
  }

  /// Todos los trabajos inválidos, de todos los grupos.
  List<SyncJob> get invalidJobs => [
    for (final group in groups) ...group.invalidJobs,
  ];

  /// Los trabajos que se descartan junto con [job]: todo lo que depende de él,
  /// directa o indirectamente (lo mismo que hace `JobStore.discard`).
  List<SyncJob> dependentsOf(SyncJob job) {
    final all = [for (final group in groups) ...group.jobs];
    final doomed = <String>{job.id};
    var grew = true;
    while (grew) {
      grew = false;
      for (final candidate in all) {
        if (doomed.contains(candidate.id)) continue;
        if (candidate.dependsOn.any(doomed.contains)) {
          doomed.add(candidate.id);
          grew = true;
        }
      }
    }
    doomed.remove(job.id);
    return [
      for (final candidate in all)
        if (doomed.contains(candidate.id)) candidate,
    ];
  }

  static SyncGroup _group(
    String key,
    List<SyncJob> jobs,
    ActiveTransfer? active,
    String? Function(SyncGroupKind kind, List<SyncJob> jobs)? groupTitle,
  ) {
    final types = {for (final job in jobs) job.type};
    final kind = types.contains(JobType.report)
        ? SyncGroupKind.report
        : types.contains(JobType.visitEntry) ||
              types.contains(JobType.visitExit)
        ? SyncGroupKind.visit
        : types.every((t) => t == JobType.product)
        ? SyncGroupKind.product
        : types.every((t) => t == JobType.photo)
        ? SyncGroupKind.photos
        : SyncGroupKind.other;
    final photos = [
      for (final job in jobs)
        if (job.type == JobType.photo) job,
    ];
    final photosDone = photos.where((j) => j.state == JobState.done).length;
    final invalid = [
      for (final job in jobs)
        if (job.state == JobState.invalid) job,
    ];
    final reportDone = jobs.any(
      (j) => j.type == JobType.report && j.state == JobState.done,
    );
    final isSending =
        jobs.any((j) => j.state == JobState.inFlight) ||
        (active != null && jobs.any((j) => j.id == active.jobId));
    final status = invalid.isNotEmpty
        ? SyncGroupStatus.needsAttention
        : isSending
        ? SyncGroupStatus.sending
        : reportDone && photos.length > photosDone
        ? SyncGroupStatus.sentMissingPhotos
        : SyncGroupStatus.onPhone;
    final createdAt = jobs
        .map((j) => j.createdAt)
        .reduce((a, b) => a.isBefore(b) ? a : b)
        .toLocal();
    return SyncGroup._(
      key: key,
      jobs: List.unmodifiable(jobs),
      kind: kind,
      status: status,
      createdAt: createdAt,
      title:
          groupTitle?.call(kind, jobs) ??
          defaultSyncGroupTitle(kind, createdAt),
      photos: List.unmodifiable(photos),
      photosDone: photosDone,
      invalidJobs: List.unmodifiable(invalid),
    );
  }
}

/// «Reporte del 20/12, 14:35».
String defaultSyncGroupTitle(SyncGroupKind kind, DateTime localTime) {
  final noun = switch (kind) {
    SyncGroupKind.report => 'Reporte',
    SyncGroupKind.visit => 'Visita',
    SyncGroupKind.product => 'Producto agregado',
    SyncGroupKind.photos => 'Fotos',
    SyncGroupKind.other => 'Envío',
  };
  return '$noun del ${formatSyncDateTime(localTime)}';
}

/// «20/12, 14:35».
String formatSyncDateTime(DateTime localTime) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${localTime.day}/${localTime.month}, '
      '${two(localTime.hour)}:${two(localTime.minute)}';
}

/// Qué dice el indicador global. Prioridad: sin sesión, necesita atención, sin
/// conexión, el servidor pidió esperar, enviando y, al final, lo que espera.
/// Ni el texto principal ni esa prioridad cambian cuando el servidor pidió
/// esperar: solo se le suma [SyncIndicatorState.waitingUntil] (la segunda línea
/// «Próximo intento en N s»), también con algo que necesita atención.
SyncIndicatorState computeSyncIndicator(
  SyncProgress progress,
  List<SyncGroup> groups,
) {
  final base = _computeMainIndicator(progress, groups);
  final until = progress.waitingUntil;
  if (progress.phase != SyncPhase.waiting ||
      until == null ||
      base.kind == SyncIndicatorKind.allSent) {
    return base;
  }
  return SyncIndicatorState(
    kind: base.kind,
    label: base.label,
    count: base.count,
    waitingUntil: until,
  );
}

SyncIndicatorState _computeMainIndicator(
  SyncProgress progress,
  List<SyncGroup> groups,
) {
  final attentionGroups = groups.where((g) => g.hasInvalid).length;
  final hasWork =
      groups.isNotEmpty || progress.pendingJobs > 0 || progress.invalidJobs > 0;
  if (!hasWork) {
    return const SyncIndicatorState(
      kind: SyncIndicatorKind.allSent,
      label: kSyncAllSent,
    );
  }
  final count = groups.isNotEmpty ? groups.length : progress.pendingJobs;
  final onlyReports =
      groups.isNotEmpty && groups.every((g) => g.kind == SyncGroupKind.report);
  if (progress.phase == SyncPhase.needsSession) {
    return SyncIndicatorState(
      kind: SyncIndicatorKind.needsSession,
      label: kSyncNeedsSession,
      count: count,
    );
  }
  if (attentionGroups > 0 || progress.invalidJobs > 0) {
    return SyncIndicatorState(
      kind: SyncIndicatorKind.needsAttention,
      label: kSyncNeedsAttention,
      count: attentionGroups > 0 ? attentionGroups : progress.invalidJobs,
    );
  }
  switch (progress.phase) {
    case SyncPhase.offline:
      return SyncIndicatorState(
        kind: SyncIndicatorKind.offline,
        label: syncOfflineLabel(count, onlyReports: onlyReports),
        count: count,
      );
    case SyncPhase.waiting:
      return SyncIndicatorState(
        kind: SyncIndicatorKind.waiting,
        label: kSyncWaiting,
        count: count,
      );
    case SyncPhase.syncing:
      final active = progress.active;
      if (active != null && active.type == JobType.photo) {
        final photos = groups.fold<int>(0, (n, g) => n + g.photosTotal);
        final done = groups.fold<int>(0, (n, g) => n + g.photosDone);
        if (photos > 0) {
          final position = (done + 1).clamp(1, photos);
          return SyncIndicatorState(
            kind: SyncIndicatorKind.sending,
            label: syncSendingPhotosLabel(position, photos),
            count: count,
          );
        }
      }
      return SyncIndicatorState(
        kind: SyncIndicatorKind.sending,
        label: kSyncSendingData,
        count: count,
      );
    case SyncPhase.idle:
    case SyncPhase.needsSession:
      return SyncIndicatorState(
        kind: SyncIndicatorKind.pending,
        label: syncPendingLabel(count, onlyReports: onlyReports),
        count: count,
      );
  }
}
