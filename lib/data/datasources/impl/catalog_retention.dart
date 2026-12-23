// «Dado de baja» (mobile#146): lo que se borra en la web y todavía usa un
// borrador o un envío pendiente no se borra del teléfono. Queda guardado en su
// caja de siempre, con una marca: deja de ofrecerse para trabajo nuevo y se
// borra recién cuando ya nada lo nombra.

import 'package:hive_ce/hive.dart';

/// Lo que puede quedar «dado de baja». El nombre es el de `tipo_entidad` del
/// servidor.
enum CatalogKind {
  cuentas,
  piscinas,
  tareas,
  items;

  String keyOf(String id) => '$name/$id';
}

/// Los ids que hoy nombran los borradores y la cola de envío, de todos los
/// usuarios del teléfono.
final class CatalogReferences {
  const CatalogReferences({
    this.cuentas = const {},
    this.piscinas = const {},
    this.tareas = const {},
    this.items = const {},
  });

  final Set<String> cuentas;
  final Set<String> piscinas;
  final Set<String> tareas;
  final Set<String> items;

  Set<String> of(CatalogKind kind) => switch (kind) {
    CatalogKind.cuentas => cuentas,
    CatalogKind.piscinas => piscinas,
    CatalogKind.tareas => tareas,
    CatalogKind.items => items,
  };
}

/// Lee lo que nombra algo. `null` = no se pudo saber: no se borra nada.
typedef CatalogReferencesLoader = Future<CatalogReferences?> Function();

/// Las marcas «dado de baja» y la regla de qué se borra del teléfono.
class CatalogRetention {
  CatalogRetention({
    required Box<dynamic> marks,
    required CatalogReferencesLoader references,
  }) : _marks = marks,
       _references = references;

  /// Clave `<catálogo>/<id>`.
  final Box<dynamic> _marks;
  final CatalogReferencesLoader _references;

  bool isRetired(CatalogKind kind, String id) =>
      _marks.containsKey(kind.keyOf(id));

  bool get isEmpty => _marks.isEmpty;

  /// Cambia cada vez que algo se marca o se desmarca.
  Stream<void> get changes => _marks.watch().map((_) {});

  /// Saca [keys] de [box]: lo que algo nombra queda, marcado; el resto se borra.
  Future<void> remove<T>(
    Box<T> box,
    CatalogKind kind,
    Iterable<dynamic> keys,
  ) async {
    final present = keys.where(box.containsKey).toList();
    if (present.isEmpty) return;
    final references = await _references();
    final retired = <String, bool>{};
    final deleted = <dynamic>[];
    for (final key in present) {
      if (references == null || references.of(kind).contains('$key')) {
        retired[kind.keyOf('$key')] = true;
      } else {
        deleted.add(key);
      }
    }
    // La marca va primero: si la app muere en el medio, nada que se conserva
    // vuelve a ofrecerse.
    if (retired.isNotEmpty) await _marks.putAll(retired);
    if (deleted.isNotEmpty) {
      await box.deleteAll(deleted);
      await restore(kind, deleted.map((k) => '$k'));
    }
  }

  /// Lo que el servidor vuelve a mandar ya no está dado de baja.
  Future<void> restore(CatalogKind kind, Iterable<String> ids) async {
    final keys = ids.map(kind.keyOf).where(_marks.containsKey).toList();
    if (keys.isNotEmpty) await _marks.deleteAll(keys);
  }

  /// Borra del teléfono lo dado de baja que ya nada nombra. [boxes] son las
  /// cajas donde vive cada catálogo.
  Future<void> release(Map<CatalogKind, Box<dynamic>> boxes) async {
    if (_marks.isEmpty) return;
    final references = await _references();
    if (references == null) return;
    for (final entry in boxes.entries) {
      final kind = entry.key;
      final prefix = '${kind.name}/';
      final unused = [
        for (final mark in _marks.keys.cast<String>())
          if (mark.startsWith(prefix) &&
              !references.of(kind).contains(mark.substring(prefix.length)))
            mark.substring(prefix.length),
      ];
      if (unused.isEmpty) continue;
      await entry.value.deleteAll(unused);
      await restore(kind, unused);
    }
  }
}
