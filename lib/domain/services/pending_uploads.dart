/// Los reportes, fotos, productos y visitas que el piletero todavía no logró
/// enviar al servidor.
///
/// Sale de las dos colas que conviven hasta el cambio de vía (la vieja y el
/// motor nuevo). Sirve para decidir si se puede cerrar sesión: no se puede
/// mientras quede algo (decisión de Cristian, 18/12/2026, P-06; los productos
/// cuentan desde que salen por el motor nuevo, decisión del orquestador del
/// 21/12/2026; las visitas, igual, desde mobile#34).
final class PendingUploads {
  const PendingUploads({
    this.reports = 0,
    this.photos = 0,
    this.products = 0,
    this.visits = 0,
    this.needAttention = 0,
  });

  /// Reportes sin confirmar por el servidor.
  final int reports;

  /// Fotos que todavía no subieron.
  final int photos;

  /// Productos agregados a un reporte que todavía no confirmó el servidor.
  final int products;

  /// Visitas (entrada, salida o ambas) que todavía no confirmó el servidor.
  /// Una visita cuenta una sola vez aunque tenga entrada y salida pendientes.
  final int visits;

  /// Cuántos elementos **no se van a enviar solos**: el servidor los rechazó o
  /// se agotaron los intentos, y hay que reintentarlos a mano. Ya están
  /// contados en [reports], [photos], [products] y [visits].
  final int needAttention;

  /// Cuántos elementos faltan en total.
  int get total => reports + photos + products + visits;

  bool get isEmpty => total == 0;

  bool get isNotEmpty => !isEmpty;

  PendingUploads operator +(PendingUploads other) => PendingUploads(
        reports: reports + other.reports,
        photos: photos + other.photos,
        products: products + other.products,
        visits: visits + other.visits,
        needAttention: needAttention + other.needAttention,
      );

  @override
  bool operator ==(Object other) =>
      other is PendingUploads &&
      other.reports == reports &&
      other.photos == photos &&
      other.products == products &&
      other.visits == visits &&
      other.needAttention == needAttention;

  @override
  int get hashCode => Object.hash(reports, photos, products, visits, needAttention);

  @override
  String toString() =>
      'PendingUploads(reports: $reports, photos: $photos, '
      'products: $products, visits: $visits, needAttention: $needAttention)';
}

/// Lee lo que falta enviar del usuario actual.
abstract interface class PendingUploadsReader {
  /// Cuenta lo que falta enviar. Lanza si no puede leer alguna de las colas:
  /// quien decide no debe tomar una cola ilegible por vacía.
  Future<PendingUploads> read();
}
