import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart';

import '../../../../domain/entities/photo_item.dart';
import '../../../../infra/storage/adapters/report_draft_model.dart';

/// Lo que el piletero cargó en el formulario de reporte.
///
/// Es un contenedor sin notificaciones ni E/S: el `ReportFormViewModel` decide
/// cuándo avisar a la UI y cuándo guardar. Las mediciones y tareas se indexan
/// por ID en texto (`medicionTipoId`, `tareaId`), igual que en el borrador.
class ReportFormValues {
  /// Valor de cada medición (`null` = sin medir).
  final Map<String, double?> medicionValues = {};
  final Map<String, String?> medicionObservaciones = {};
  final Map<String, bool> tareaCompletada = {};
  final Map<String, String?> tareaObservaciones = {};
  final List<ProductoUsado> productosUsados = [];
  final List<PhotoItem> fotos = [];

  String? observacionGeneral;

  /// 0=Muy malo, 1=Malo, 2=Regular, 3=Bueno, 4=Excelente.
  int? estadoPiscina;

  /// Si hay al menos una medición cargada.
  bool get hasAnyMedicion => medicionValues.values.any((v) => v != null);

  /// Si hay al menos una tarea marcada como completada.
  bool get hasAnyTareaCompletada => tareaCompletada.values.any((v) => v);

  /// Si el formulario tiene algún dato ingresado (sirve para confirmar al salir).
  bool get hasData =>
      hasAnyMedicion ||
      hasAnyTareaCompletada ||
      (observacionGeneral?.isNotEmpty ?? false) ||
      productosUsados.isNotEmpty ||
      fotos.isNotEmpty ||
      estadoPiscina != null;

  /// Agrega un producto; si ya está el mismo producto y marca, suma la cantidad.
  void addProducto(Item producto, Marca marca, double cantidad) {
    final existingIndex = productosUsados.indexWhere(
      (p) => p.producto.id == producto.id && p.marca.id == marca.id,
    );

    if (existingIndex >= 0) {
      final existing = productosUsados[existingIndex];
      productosUsados[existingIndex] = existing.copyWith(
        cantidad: existing.cantidad + cantidad,
      );
    } else {
      productosUsados.add(
        ProductoUsado(producto: producto, marca: marca, cantidad: cantidad),
      );
    }
  }

  /// Quita el producto de [index]. `false` si el índice no existe.
  bool removeProductoAt(int index) {
    if (index < 0 || index >= productosUsados.length) return false;
    productosUsados.removeAt(index);
    return true;
  }

  /// Quita la foto de [index]. `false` si el índice no existe.
  bool removeFotoAt(int index) {
    if (index < 0 || index >= fotos.length) return false;
    fotos.removeAt(index);
    return true;
  }

  /// Quita las fotos cuya ruta está en [paths]. Devuelve cuántas quitó.
  int removeFotosByPath(Set<String> paths) {
    final before = fotos.length;
    fotos.removeWhere((f) => paths.contains(f.path));
    return before - fotos.length;
  }

  /// Reemplaza el archivo de la foto de [index] (p. ej. al rotarla) y sube su
  /// versión. `false` si el índice no existe.
  bool replaceFoto(int index, File newFile) {
    if (index < 0 || index >= fotos.length) return false;
    final current = fotos[index];
    fotos[index] = current.copyWith(
      file: newFile,
      version: current.version + 1,
    );
    return true;
  }

  /// Restaura lo guardado en un borrador.
  ///
  /// Los productos se rearman con los catálogos [productos] y [marcas]; los que
  /// ya no estén en el catálogo se omiten.
  void restoreFromDraft(
    ReportDraftModel draft, {
    required List<Item> productos,
    required List<Marca> marcas,
  }) {
    // Mediciones (sistema v2: usa medicionTipoId)
    for (final medicion in draft.mediciones) {
      final key = medicion.medicionTipoId.toString();
      medicionValues[key] = medicion.valorNumerico;
      if (medicion.observacion != null) {
        medicionObservaciones[key] = medicion.observacion;
      }
    }

    for (final tarea in draft.tareas) {
      tareaCompletada[tarea.tareaId] = tarea.completada;
      if (tarea.observacion != null) {
        tareaObservaciones[tarea.tareaId] = tarea.observacion;
      }
    }

    observacionGeneral = draft.observacionGeneral;
    estadoPiscina = draft.estadoPiscina;

    // Fotos: solo las que todavía existen en el teléfono.
    for (final path in draft.fotosPaths) {
      final file = File(path);
      if (file.existsSync()) {
        fotos.add(PhotoItem.create(file: file, reportId: draft.localId));
      }
    }

    // Productos usados. El borrador guarda ID y cantidad: se busca el Item en
    // el catálogo y, como no se guardó la marca, se usa la primera disponible.
    for (final producto in draft.productos) {
      final item = productos
          .where((p) => p.id.toString() == producto.productoId)
          .firstOrNull;
      final marca = marcas.isNotEmpty ? marcas.first : null;
      if (item != null && marca != null) {
        productosUsados.add(
          ProductoUsado(
            producto: item,
            marca: marca,
            cantidad: producto.cantidad,
          ),
        );
      }
    }
  }

  /// Mediciones con valor, en el formato del borrador.
  List<DraftMedicionItem> toDraftMediciones({DateTime? now}) {
    final medidoAt = now ?? DateTime.now();
    return medicionValues.entries
        .where((e) => e.value != null)
        .map(
          (e) => DraftMedicionItem(
            medicionTipoId: int.tryParse(e.key) ?? 0,
            valorNumerico: e.value,
            observacion: medicionObservaciones[e.key],
            medidoAt: medidoAt,
          ),
        )
        .toList();
  }

  /// Tareas tocadas (completadas o no), en el formato del borrador.
  List<DraftTareaItem> toDraftTareas({DateTime? now}) {
    final realizadaAt = now ?? DateTime.now();
    return tareaCompletada.entries
        .map(
          (e) => DraftTareaItem(
            tareaId: e.key,
            completada: e.value,
            observacion: tareaObservaciones[e.key],
            realizadaAt: e.value ? realizadaAt : null,
          ),
        )
        .toList();
  }

  /// Productos usados, en el formato del borrador.
  List<DraftProductoItem> toDraftProductos() => productosUsados
      .map(
        (p) => DraftProductoItem(
          productoId: p.producto.id.toString(),
          cantidad: p.cantidad,
        ),
      )
      .toList();

  /// Rutas de las fotos adjuntas.
  List<String> get fotosPaths => fotos.map((f) => f.path).toList();
}
