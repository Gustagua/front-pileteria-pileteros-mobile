import 'package:gustagua_core/gustagua_core.dart';

/// Una página de la lectura de cambios de catálogos con cursor del servidor
/// (`pileteria.get_catalog_changes`, SYNC-14; contrato en
/// `backend-supabase:docs/sync-catalogos.md`).
///
/// El [cursor] es texto opaco: el teléfono lo guarda y lo devuelve tal cual,
/// y solo después de aplicar todos los [cambios] de la página.
class CatalogChangesPage {
  const CatalogChangesPage({
    required this.bajarTodo,
    required this.cambios,
    required this.hayMas,
    required this.cursor,
    this.motivo,
  });

  /// Lee la respuesta de la función. Lanza [FormatException] si no tiene la
  /// forma del contrato: una respuesta ilegible nunca avanza el cursor.
  factory CatalogChangesPage.fromJson(Object? json) {
    if (json is! Map) {
      throw const FormatException(
        'get_catalog_changes: la respuesta no es un objeto',
      );
    }
    final cursor = json['cursor'];
    if (cursor is! String || cursor.isEmpty) {
      throw const FormatException('get_catalog_changes: falta el cursor');
    }
    final rawChanges = json['cambios'];
    if (rawChanges != null && rawChanges is! List) {
      throw const FormatException('get_catalog_changes: cambios ilegibles');
    }
    return CatalogChangesPage(
      bajarTodo: json['bajar_todo'] == true,
      motivo: json['motivo'] as String?,
      hayMas: json['hay_mas'] == true,
      cursor: cursor,
      cambios: [
        for (final raw in (rawChanges as List?) ?? const [])
          SyncChange.fromJson(Map<String, dynamic>.from(raw as Map)),
      ],
    );
  }

  /// El teléfono no puede seguir por cambios: baja los catálogos completos.
  final bool bajarTodo;

  /// Por qué (`sin_cursor`, `cursor_antiguo`, `cursor_invalido`), si [bajarTodo].
  final String? motivo;

  /// Los cambios de la página, en el orden del cursor.
  final List<SyncChange> cambios;

  /// Hay otra página: pedirla con [cursor], sin esperar.
  final bool hayMas;

  /// Desde dónde seguir.
  final String cursor;
}
