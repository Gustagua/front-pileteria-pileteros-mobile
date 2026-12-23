// lib/presentation/features/sync/sync_texts.dart
//
// Textos de la pantalla «Sincronización» y del indicador global (SYNC-32,
// informe de sincronización §5.10). Funciones puras, para probarlas sin pantalla.
//
// Regla: ningún mensaje muestra un error crudo. Un error de la cola trae un
// código (`JobError.code`); lo que se le muestra al piletero sale de la tabla de
// [syncErrorText] y el código acompaña al mensaje, solo para soporte. El
// `message` del error no se muestra nunca: puede traer texto del servidor o de
// una excepción.

import 'package:sync_engine/sync_engine.dart' show JobType, SyncJob;

/// Texto de una cantidad con su sustantivo en singular o plural.
String syncCount(int n, String singular, String plural) =>
    '$n ${n == 1 ? singular : plural}';

// ---------------------------------------------------------------------------
// Indicador global y encabezado
// ---------------------------------------------------------------------------

const String kSyncAllSent = 'Todo enviado';
const String kSyncNeedsAttention = 'Necesita atención';
const String kSyncNeedsSession = 'Iniciá sesión para terminar de enviar';
const String kSyncLoading = 'Revisando lo pendiente';
const String kSyncSendingData = 'Enviando lo pendiente';
const String kSyncWaiting = 'El servidor pidió esperar. Se reintenta solo';

/// «Próximo intento en 12 s». Un 429 no se saltea con «Sincronizar ahora»: la
/// segunda línea del indicador dice cuánto falta, sea cual sea el texto
/// principal (también con algo que necesita atención), así el botón no parece
/// muerto.
String syncNextAttemptLabel(int seconds) => 'Próximo intento en $seconds s';

/// Segundos que faltan para [until], redondeados hacia arriba (nunca «0 s»
/// mientras falte algo). `0` si ya venció.
int syncSecondsLeft(DateTime until, DateTime now) {
  final ms = until.difference(now).inMilliseconds;
  return ms <= 0 ? 0 : (ms + 999) ~/ 1000;
}

/// «Sin conexión: 2 reportes esperan».
String syncOfflineLabel(int groups, {required bool onlyReports}) {
  final noun = onlyReports
      ? (groups == 1 ? 'reporte espera' : 'reportes esperan')
      : (groups == 1 ? 'envío espera' : 'envíos esperan');
  return 'Sin conexión: $groups $noun';
}

/// «En el teléfono: 2 reportes por enviar».
String syncPendingLabel(int groups, {required bool onlyReports}) {
  final noun = onlyReports
      ? syncCount(groups, 'reporte', 'reportes')
      : syncCount(groups, 'envío', 'envíos');
  return 'En el teléfono: $noun por enviar';
}

/// «Enviando 3 de 8 fotos».
String syncSendingPhotosLabel(int position, int total) =>
    'Enviando $position de $total fotos';

// ---------------------------------------------------------------------------
// Estado de cada reporte o visita
// ---------------------------------------------------------------------------

const String kSyncStatusOnPhone = 'En el teléfono';
const String kSyncStatusSending = 'Enviando';
const String kSyncStatusSent = 'Enviado';
const String kSyncStatusNeedsAttention = kSyncNeedsAttention;

/// «Enviado, faltan 2 fotos» / «Enviado, falta 1 foto».
String syncSentMissingPhotosLabel(int missing) =>
    missing == 1 ? 'Enviado, falta 1 foto' : 'Enviado, faltan $missing fotos';

// ---------------------------------------------------------------------------
// Detalle de un reporte (mobile#140)
// ---------------------------------------------------------------------------

/// «1 foto todavía no se envió» / «3 fotos todavía no se enviaron».
String syncUnsentPhotosLabel(int count) => count == 1
    ? '1 foto todavía no se envió'
    : '$count fotos todavía no se enviaron';

// ---------------------------------------------------------------------------
// Pantalla
// ---------------------------------------------------------------------------

const String kSyncScreenTitle = 'Sincronización';

/// Cuando se toca «Sincronización» y el motor todavía no arrancó (o no hay
/// sesión).
const String kSyncUnavailable =
    'Todavía no se puede ver lo pendiente. Probá de nuevo en un momento.';
const String kSyncNow = 'Sincronizar ahora';
const String kSyncNowRunning = 'Sincronizando…';
const String kSyncAttentionSection = 'Necesita atención';
const String kSyncPendingSection = 'Pendiente de enviar';
const String kSyncEmptyTitle = 'No hay nada pendiente';
const String kSyncEmptyBody =
    'Todo lo que guardaste en este teléfono ya llegó al servidor.';
const String kSyncLoadErrorTitle = 'No pudimos leer lo pendiente';
const String kSyncLoadErrorBody =
    'Tus reportes siguen guardados en el teléfono. Probá de nuevo.';
const String kSyncStaleBanner =
    'No se pudo actualizar la lista. Mostramos lo último que se leyó.';
const String kSyncRetry = 'Reintentar';
const String kSyncExport = 'Exportar';
const String kSyncDiscard = 'Descartar';
const String kSyncRetakePhoto = 'Sacar de nuevo';
const String kSyncNeverSynced =
    'Última sincronización completa: todavía ninguna';

String syncLastFullSyncLabel(String formattedDate) =>
    'Última sincronización completa: $formattedDate';

String syncPendingBytesLabel(int bytes) =>
    'Por subir: ${formatSyncBytes(bytes)}';

/// «Foto 3 de 8 · 1,2 MB de 4,5 MB» (sin los bytes si no se conoce el total).
String syncActivePhotoLabel({
  required int position,
  required int total,
  required int sentBytes,
  required int totalBytes,
}) {
  final base = 'Subiendo foto $position de $total';
  if (totalBytes <= 0) return base;
  return '$base · ${formatSyncBytes(sentBytes)} de ${formatSyncBytes(totalBytes)}';
}

/// «3 de 8 fotos enviadas».
String syncPhotosProgressLabel(int done, int total) =>
    '$done de $total ${total == 1 ? 'foto enviada' : 'fotos enviadas'}';

/// Tamaño en lenguaje llano: «512 B», «40 KB», «1,2 MB», «2,5 GB».
String formatSyncBytes(int bytes) {
  if (bytes < 0) bytes = 0;
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  const mb = 1024 * 1024;
  if (bytes < 1024 * mb) return '${_oneDecimal(bytes / mb)} MB';
  return '${_oneDecimal(bytes / (1024 * mb))} GB';
}

String _oneDecimal(double value) =>
    value.toStringAsFixed(1).replaceAll('.', ',');

// ---------------------------------------------------------------------------
// «Subir fotos solo con Wi-Fi» (SYNC-33, mobile#40)
// ---------------------------------------------------------------------------

const String kPhotosWifiOnlyTitle = 'Subir fotos solo con Wi-Fi';
const String kPhotosWifiOnlyOffHint =
    'Las fotos se envían con cualquier red, también con datos móviles.';
const String kPhotosWifiOnlyOnHint =
    'Con datos móviles se envían los reportes y las visitas, pero las fotos '
    'esperan a tener Wi-Fi.';
const String kPhotosWifiOnlyLoading = 'Leyendo el ajuste…';
const String kPhotosWifiOnlyLoadFailed =
    'No pudimos leer este ajuste. Cerrá esta pantalla y volvé a abrirla.';
const String kPhotosWifiOnlySaveFailed =
    'No se pudo guardar el cambio. Probá de nuevo.';

/// El aviso de lo que espera el Wi-Fi: dice qué pasa, cuánto falta y qué hacer.
/// Sin el peso de las fotos (no se conoce), no inventa una cifra.
///
/// En la pantalla «Sincronización» ([inSettings] en `false`) dice dónde se
/// apaga la preferencia; en el propio ajuste ya se está ahí.
String syncPhotosWaitForWifiText(int bytes, {bool inSettings = false}) {
  final left = bytes > 0
      ? 'Quedan ${formatSyncBytes(bytes)} de fotos esperando Wi-Fi.'
      : 'Hay fotos esperando Wi-Fi.';
  final what = inSettings
      ? 'Conectate a una red Wi-Fi o apagá esta opción para enviarlas.'
      : 'Conectate a una red Wi-Fi o apagá «$kPhotosWifiOnlyTitle» en '
            'Configuración para enviarlas.';
  return '$left $what';
}

// ---------------------------------------------------------------------------
// Confirmación de «Descartar»
// ---------------------------------------------------------------------------

const String kSyncDiscardTitle = '¿Descartar?';
const String kSyncDiscardExportFirst = 'Exportar antes';
const String kSyncDiscardCancel = 'Cancelar';
const String kSyncDiscardConfirm = 'Descartar';
const String kSyncDiscardIrreversible =
    'No se puede deshacer: lo descartado no se envía. Si lo necesitás, '
    'exportalo antes.';
const String kSyncDiscardPhotoNote =
    'Queda anotado en el reporte: el supervisor va a ver «1 foto no se pudo '
    'enviar». Si todavía estás en el lugar, podés sacarla de nuevo en vez de '
    'descartarla.';

/// «Vas a descartar: Foto 2 de 3 del Reporte del 20/12, 15:00.» Para un trabajo
/// que es el grupo entero (o sin nombre propio), [jobTitle] es `null` y va el
/// título del grupo.
String syncDiscardBody({String? jobTitle, required String groupTitle}) =>
    jobTitle == null
    ? 'Vas a descartar: $groupTitle.'
    : 'Vas a descartar: $jobTitle del $groupTitle.';

String syncDiscardAlsoBody(String summary) =>
    'También se descarta lo que depende de eso: $summary.';

// ---------------------------------------------------------------------------
// Resultados de las acciones
// ---------------------------------------------------------------------------

const String kSyncRetryDone = 'Listo. Se va a reintentar el envío.';
const String kSyncRetryFailed = 'No se pudo reintentar. Probá de nuevo.';
const String kSyncExportFailed = 'No se pudo exportar. Probá de nuevo.';
const String kSyncDiscardFailed =
    'No se pudo descartar. Probá de nuevo en unos segundos.';
const String kSyncNowFailed = 'No se pudo sincronizar ahora. Probá de nuevo.';
const String kSyncRetakeDone = 'Foto nueva guardada. Se envía con el reporte.';
const String kSyncRetakeFailed = 'No se pudo sacar la foto. Probá de nuevo.';

String syncExportDone(String title) => 'Listo: se exportó $title.';
/// Al descartar una foto sacada de nuevo cuando la original ya había llegado
/// (decisión del orquestador del 23/12/2026, mobile#147).
const String kSyncDiscardOriginalStays =
    'Se descartó la foto nueva. La original ya había llegado y sigue en el '
    'reporte.';

/// «Se descartó Foto 2 de 3.» o «Se descartó Reporte del 20/12, 15:00.»
String syncDiscardDone({String? jobTitle, required String groupTitle}) =>
    'Se descartó ${jobTitle ?? groupTitle}.';

// ---------------------------------------------------------------------------
// Motivos de error en lenguaje llano
// ---------------------------------------------------------------------------

/// Motivos de los trabajos que el servidor nunca va a aceptar así, por código.
const Map<String, String> _invalidReasons = {
  // Foto (archivo local)
  'archivo_no_encontrado':
      'El archivo de esta foto ya no está en el teléfono. Sacala de nuevo o '
      'descartala.',
  'archivo_vacio':
      'El archivo de esta foto está vacío. Sacala de nuevo o descartala.',
  'archivo_ilegible':
      'No se pudo leer el archivo de esta foto. Sacala de nuevo o descartala.',
  'archivo_cambio':
      'El archivo de la foto cambió mientras se subía. Reintentá el envío.',
  'payload_invalido':
      'Los datos de este envío están dañados. Exportalo y avisá a soporte.',
  // Foto (servidor)
  'tipo_no_permitido':
      'Este tipo de archivo no se puede subir. Sacá la foto de nuevo.',
  'valor_fuera_de_rango':
      'Alguno de los datos está fuera de lo permitido. Revisalo, o descartalo '
      'y volvé a cargarlo.',
  'dato_repetido':
      'El servidor ya tiene este dato y no lo acepta repetido. Descartalo o '
      'avisá a soporte.',
  discardedPhotoCode:
      'El reporte ya quedó sin esta foto, porque antes se descartó. Si hace '
      'falta, avisá a tu supervisor.',
  tamanoNoCoincideCode:
      'La foto no terminó de subirse bien dos veces seguidas. Sacala de nuevo '
      'o descartala.',
  'sin_permiso': 'No tenés permiso para enviar esto. Avisá a soporte.',
  'sin_acceso': 'No tenés permiso para enviar esto. Avisá a soporte.',
  'permiso_denegado': 'No tenés permiso para enviar esto. Avisá a soporte.',
  // Reporte, visita y producto
  'cuenta_desactivada':
      'Tu cuenta está desactivada, así que no se puede enviar. Lo que cargaste '
      'sigue en este teléfono. Avisá a tu supervisor.',
  'pileta_no_asignada':
      'Esta pileta ya no está asignada a tu usuario. Descartalo o avisá a tu '
      'supervisor.',
  'hotel_no_asignado':
      'Este hotel ya no está asignado a tu usuario. Descartalo o avisá a tu '
      'supervisor.',
  'producto_inexistente':
      'Uno de los productos ya no existe en el catálogo. Descartalo o avisá a '
      'soporte.',
  'tarea_inexistente':
      'Una de las tareas ya no existe en el catálogo. Descartalo o avisá a '
      'soporte.',
  'REPORT_NOT_FOUND':
      'El reporte de este producto no se encontró en el servidor. Descartalo o '
      'avisá a soporte.',
  'NOT_OWNER':
      'Este reporte es de otro usuario y no se puede modificar. Descartalo.',
  'EXPIRED':
      'Ya pasó el tiempo para agregar productos a este reporte. Descartalo.',
  'INVALID_ITEM':
      'Este producto no se puede agregar al reporte. Descartalo o avisá a '
      'soporte.',
  'reporte_sin_id':
      'Falta el reporte al que pertenece este producto. Descartalo o avisá a '
      'soporte.',
};

/// Código del servidor para una foto que ya se descartó con constancia: no hay
/// nada que reintentar ni que sacar de nuevo, solo se saca de la cola (decisión
/// del orquestador del 23/12/2026, mobile#147).
const String discardedPhotoCode = 'foto_descartada';

/// Código del servidor cuando el tamaño declarado de la foto no coincide.
const String tamanoNoCoincideCode = 'tamano_no_coincide';

/// Motivos de los reintentos (el trabajo sigue pendiente y sale solo).
const Map<String, String> _retryReasons = {
  'sin_red': 'Sin conexión. Se reintenta cuando vuelva la señal.',
  'sin_conexion': 'Sin conexión. Se reintenta cuando vuelva la señal.',
  'tiempo_agotado':
      'El servidor tardó demasiado en responder. Se reintenta solo.',
  'error_inesperado': 'Algo falló al enviar. Se reintenta solo.',
  'respuesta_invalida':
      'El servidor respondió algo que no se entiende. Se reintenta solo.',
  tamanoNoCoincideCode: 'La foto no llegó completa. Se vuelve a intentar.',
  'no_encontrada': 'La foto no llegó al servidor. Se vuelve a subir.',
  'firma_vencida': 'La autorización para subir venció. Se pide una nueva.',
  'almacenamiento_no_disponible':
      'El servidor no está disponible. Se reintenta solo.',
  'error_interno': 'El servidor no está disponible. Se reintenta solo.',
  'entrada_pendiente':
      'Falta que llegue la entrada de esta visita. Se reintenta solo.',
};

const String kSyncGenericInvalidReason =
    'El servidor no pudo aceptar este envío y reintentar no lo arregla. '
    'Exportalo y avisá a soporte con el código.';
const String kSyncGenericRetryReason =
    'No se pudo enviar todavía. Se reintenta solo.';

/// El motivo, para el piletero, de un error de la cola. Nunca devuelve el texto
/// crudo del error: un código que no está en la tabla da el motivo genérico.
String syncErrorText(String? code, {required bool isInvalid}) {
  if (code != null) {
    final known = isInvalid ? _invalidReasons[code] : _retryReasons[code];
    if (known != null) return known;
  }
  return isInvalid ? kSyncGenericInvalidReason : kSyncGenericRetryReason;
}

/// «Código para soporte: pileta_no_asignada».
String syncSupportCodeLabel(String code) => 'Código para soporte: $code';

// ---------------------------------------------------------------------------
// Nombres de los trabajos
// ---------------------------------------------------------------------------

/// «3 fotos y 1 producto»: lo que se descarta junto con un trabajo.
String syncDescribeJobs(Iterable<SyncJob> jobs) {
  final counts = <JobType, int>{};
  for (final job in jobs) {
    counts.update(job.type, (n) => n + 1, ifAbsent: () => 1);
  }
  final parts = [
    for (final type in JobType.values)
      if (counts[type] != null) _jobTypeCount(type, counts[type]!),
  ];
  if (parts.isEmpty) return '';
  if (parts.length == 1) return parts.single;
  return '${parts.sublist(0, parts.length - 1).join(', ')} y ${parts.last}';
}

String _jobTypeCount(JobType type, int n) => switch (type) {
  JobType.report => syncCount(n, 'reporte', 'reportes'),
  JobType.photo => syncCount(n, 'foto', 'fotos'),
  JobType.product => syncCount(n, 'producto', 'productos'),
  JobType.visitEntry => syncCount(n, 'entrada de visita', 'entradas de visita'),
  JobType.visitExit => syncCount(n, 'salida de visita', 'salidas de visita'),
};
