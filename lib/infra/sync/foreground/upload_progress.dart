// lib/infra/sync/foreground/upload_progress.dart
//
// Lo que muestra la notificación del servicio en primer plano: reporte, foto y
// progreso. El motor de subida (otro issue) emite estos avisos; acá solo se
// convierten en el texto de la notificación.

/// Contenido listo para dibujar en la notificación.
class UploadNotificationContent {
  const UploadNotificationContent({
    required this.title,
    required this.body,
    this.percent,
  });

  final String title;
  final String body;

  /// 0 a 100, o null cuando no se puede medir (barra indeterminada).
  final int? percent;

  @override
  bool operator ==(Object other) =>
      other is UploadNotificationContent &&
      other.title == title &&
      other.body == body &&
      other.percent == percent;

  @override
  int get hashCode => Object.hash(title, body, percent);

  @override
  String toString() => 'UploadNotificationContent($title | $body | $percent)';
}

/// Avance de la subida de un reporte, tal como lo informa el motor.
class UploadProgress {
  const UploadProgress({
    this.reportLabel = '',
    this.photoNumber = 0,
    this.photoTotal = 0,
    this.photoFraction,
  });

  /// Nombre con el que el piletero reconoce el reporte (p. ej. la pileta).
  final String reportLabel;

  /// Foto en curso, contando desde 1. 0 mientras salen solo los datos.
  final int photoNumber;

  /// Cantidad de fotos del reporte. 0 si el reporte no tiene fotos.
  final int photoTotal;

  /// Avance de la foto en curso, de 0 a 1. Null si no se conoce.
  final double? photoFraction;

  /// Texto y barra de la notificación: «Enviando reporte de Pileta Norte» /
  /// «Foto 3 de 8». Los valores fuera de rango se acotan: un aviso mal
  /// armado no puede dejar una barra rota.
  UploadNotificationContent toContent() {
    final label = reportLabel.trim();
    final title = label.isEmpty
        ? 'Enviando reporte'
        : 'Enviando reporte de $label';

    final total = photoTotal < 0 ? 0 : photoTotal;
    if (total == 0) {
      return UploadNotificationContent(
        title: title,
        body: 'Enviando los datos',
      );
    }

    final number = photoNumber.clamp(1, total);
    final fraction = (photoFraction ?? 0).clamp(0.0, 1.0);
    final done = (number - 1) + fraction;
    final percent = photoFraction == null && number == 1
        ? 0
        : ((done / total) * 100).round().clamp(0, 100);
    return UploadNotificationContent(
      title: title,
      body: 'Foto $number de $total',
      percent: percent,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is UploadProgress &&
      other.reportLabel == reportLabel &&
      other.photoNumber == photoNumber &&
      other.photoTotal == photoTotal &&
      other.photoFraction == photoFraction;

  @override
  int get hashCode =>
      Object.hash(reportLabel, photoNumber, photoTotal, photoFraction);
}
