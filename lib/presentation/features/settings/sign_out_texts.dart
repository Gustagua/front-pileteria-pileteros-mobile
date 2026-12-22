// lib/presentation/features/settings/sign_out_texts.dart
//
// Textos del cierre de sesión (SYNC-27). Funciones puras: se prueban sin
// pantalla. Todo aviso dice qué pasa y qué hacer.

import '../../../domain/services/pending_uploads.dart';

/// Título del aviso cuando no se puede cerrar sesión.
const String signOutBlockedTitle = 'No se puede cerrar sesión';

/// Título del diálogo de confirmación.
const String signOutConfirmTitle = 'Cerrar sesión';

/// Texto del diálogo de confirmación (no queda nada sin enviar).
const String signOutConfirmBody = '¿Estás seguro de cerrar sesión?';

/// Botón del aviso que lleva a la pantalla «Sincronización».
const String signOutSeePendingLabel = 'Ver lo pendiente';

/// Cuando no se pudo saber si queda algo sin enviar.
const String signOutUnknownBody =
    'No pudimos revisar si te quedan reportes, fotos, productos o visitas '
    'sin enviar. Probá de nuevo en un momento.';

/// Cuando la sesión no se pudo cerrar y sigue abierta.
const String signOutFailedBody =
    'No se pudo cerrar la sesión. Probá de nuevo.';

/// Cuántos hay, en lenguaje llano: «2 reportes y 5 fotos» o «2 reportes, 5
/// fotos, 1 producto y 1 visita».
String describePending(PendingUploads pending) {
  final parts = <String>[
    if (pending.reports > 0)
      pending.reports == 1 ? '1 reporte' : '${pending.reports} reportes',
    if (pending.photos > 0)
      pending.photos == 1 ? '1 foto' : '${pending.photos} fotos',
    if (pending.products > 0)
      pending.products == 1 ? '1 producto' : '${pending.products} productos',
    if (pending.visits > 0)
      pending.visits == 1 ? '1 visita' : '${pending.visits} visitas',
  ];
  if (parts.length < 2) return parts.join();
  return '${parts.take(parts.length - 1).join(', ')} y ${parts.last}';
}

/// Texto del aviso cuando quedan reportes, fotos, productos o visitas sin
/// enviar: cuántos son y qué hacer. No dice que se pierdan: no se pierden, quedan esperando.
String signOutBlockedBody(PendingUploads pending) {
  final buffer = StringBuffer(
    'Tenés ${describePending(pending)} sin enviar. '
    'Conectate a internet para que se envíen y después cerrá sesión.',
  );
  if (pending.needAttention > 0) {
    buffer.write(
      pending.needAttention == 1
          ? ' 1 no se pudo enviar: abrí «Sincronización» y tocá «Reintentar».'
          : ' ${pending.needAttention} no se pudieron enviar: abrí '
              '«Sincronización» y tocá «Reintentar».',
    );
  }
  return buffer.toString();
}
