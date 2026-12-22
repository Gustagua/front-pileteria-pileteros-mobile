// lib/presentation/features/settings/background_upload_texts.dart
//
// Textos del ajuste «Subir en segundo plano» (solo Android) y del aviso de que
// la app lo apagó sola (decisión de Cristian, 21/12/2026, mobile#90).
//
// Regla de la org: todo aviso dice qué pasa y qué hacer, sin términos técnicos.

import '../../../infra/sync/foreground/background_upload_preference.dart';

const String kBackgroundUploadTitle = 'Subir en segundo plano';
const String kBackgroundUploadOnHint =
    'Los reportes y las fotos siguen subiendo aunque cambies de app. '
    'Mientras sube se ve una notificación.';
const String kBackgroundUploadOffHint =
    'Se sube solo con la app abierta. Si salís de la app, la subida espera '
    'hasta que vuelvas.';
const String kBackgroundUploadLoading = 'Leyendo el ajuste…';
const String kBackgroundUploadLoadFailed =
    'No pudimos leer este ajuste. Cerrá esta pantalla y volvé a abrirla.';
const String kBackgroundUploadSaveFailed =
    'No se pudo guardar el cambio. Probá de nuevo.';

/// Lo que se ve en el ajuste cuando la app lo apagó sola hace un momento.
const String kBackgroundUploadAutoOffHint =
    'La app lo apagó porque no andaba bien en este teléfono. Podés volver a '
    'probarlo.';

const String kBackgroundUploadNoticeTitle =
    'Dejamos de subir en segundo plano';
const String kBackgroundUploadNoticeButton = 'Entendido';

/// Qué pasó y qué hacer, según por qué se apagó.
String backgroundUploadNoticeMessage(BackgroundUploadFailure reason) {
  final what = switch (reason) {
    BackgroundUploadFailure.startRefused =>
      'El teléfono no nos dejó seguir subiendo en segundo plano.',
    BackgroundUploadFailure.cutOff =>
      'La subida en segundo plano se cortó varias veces seguidas.',
  };
  return '$what Pasamos a subir solo con la app abierta. Tus reportes y '
      'fotos están guardados y se envían mientras tengas la app a la vista. '
      'Si querés volver a probar, encendé «$kBackgroundUploadTitle» en '
      'Configuración.';
}
