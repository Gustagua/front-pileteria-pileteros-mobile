// lib/infra/sync/background_grace/pending_photos_notice.dart
//
// El aviso local «quedan N fotos» que muestra el lado nativo de iOS cuando la
// prórroga vence (o se suelta) con fotos sin enviar. El texto lo arma Dart y
// se lo pasa al nativo con cada cambio de la cuenta: así, cuando la prórroga
// vence, el nativo ya tiene el texto y no necesita a Dart para avisar.

class PendingPhotosNotice {
  const PendingPhotosNotice({
    required this.remainingPhotos,
    required this.title,
    required this.body,
  });

  /// Arma el aviso para [remainingPhotos] fotos pendientes. Una cuenta
  /// negativa se toma como 0 (sin fotos, no hay aviso).
  factory PendingPhotosNotice.forRemaining(int remainingPhotos) {
    final n = remainingPhotos < 0 ? 0 : remainingPhotos;
    return PendingPhotosNotice(
      remainingPhotos: n,
      title: n == 1 ? 'Queda 1 foto por enviar' : 'Quedan $n fotos por enviar',
      body: n == 1
          ? 'Abre la app para terminar de enviarla.'
          : 'Abre la app para terminar de enviarlas.',
    );
  }

  final int remainingPhotos;
  final String title;
  final String body;

  /// Con 0 fotos pendientes no se muestra nada.
  bool get shouldShow => remainingPhotos > 0;

  @override
  bool operator ==(Object other) =>
      other is PendingPhotosNotice &&
      other.remainingPhotos == remainingPhotos &&
      other.title == title &&
      other.body == body;

  @override
  int get hashCode => Object.hash(remainingPhotos, title, body);

  @override
  String toString() => 'PendingPhotosNotice($remainingPhotos | $title)';
}
