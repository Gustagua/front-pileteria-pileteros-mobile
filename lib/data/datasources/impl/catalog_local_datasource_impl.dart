import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive/hive.dart';

import '../../../infra/storage/adapters/adapters.dart';
import '../catalog_datasource.dart';

/// Implementación de CatalogLocalDataSource usando Hive.
class CatalogLocalDataSourceImpl implements CatalogLocalDataSource {
  CatalogLocalDataSourceImpl({
    required Box<PiscinaModel> piscinasBox,
    required Box<PropiedadModel> propiedadesBox,
    required Box<TareaModel> tareasBox,
    required Box<ProductoModel> productosBox,
    required Box<MarcaModel> marcasBox,
    required Box<CategoriaModel> categoriasBox,
    required Box<UnidadMedidaModel> unidadesBox,
    required Box<PropiedadPiscinaModel> propiedadesPiscinaBox,
    required Box<TareaPiscinaModel> tareasPiscinaBox,
    required Box<TaskConfigModel> taskConfigsBox,
    required Box<SyncStateModel> syncStateBox,
  })  : _piscinasBox = piscinasBox,
        _propiedadesBox = propiedadesBox,
        _tareasBox = tareasBox,
        _productosBox = productosBox,
        _marcasBox = marcasBox,
        _categoriasBox = categoriasBox,
        _unidadesBox = unidadesBox,
        _propiedadesPiscinaBox = propiedadesPiscinaBox,
        _tareasPiscinaBox = tareasPiscinaBox,
        _taskConfigsBox = taskConfigsBox,
        _syncStateBox = syncStateBox;

  final Box<PiscinaModel> _piscinasBox;
  final Box<PropiedadModel> _propiedadesBox;
  final Box<TareaModel> _tareasBox;
  final Box<ProductoModel> _productosBox;
  final Box<MarcaModel> _marcasBox;
  final Box<CategoriaModel> _categoriasBox;
  final Box<UnidadMedidaModel> _unidadesBox;
  final Box<PropiedadPiscinaModel> _propiedadesPiscinaBox;
  final Box<TareaPiscinaModel> _tareasPiscinaBox;
  final Box<TaskConfigModel> _taskConfigsBox;
  final Box<SyncStateModel> _syncStateBox;

  // ══════════════════════════════════════════════════════════════════════════
  // PISCINAS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> savePiscinas(List<Piscina> piscinas) async {
    final models = <String, PiscinaModel>{};
    for (final p in piscinas) {
      models[p.id.toString()] = PiscinaModel.fromEntity(p);
    }
    await _piscinasBox.putAll(models);
  }

  @override
  Future<List<Piscina>> getPiscinas() async {
    return _piscinasBox.values.map((m) => m.toEntity()).toList();
  }

  @override
  Future<Piscina?> getPiscinaById(String id) async {
    final model = _piscinasBox.get(id);
    return model?.toEntity();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // PROPIEDADES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> savePropiedades(List<Propiedad> propiedades) async {
    final models = <String, PropiedadModel>{};
    for (final p in propiedades) {
      models[p.id.toString()] = PropiedadModel.fromEntity(p);
    }
    await _propiedadesBox.putAll(models);
  }

  @override
  Future<List<Propiedad>> getPropiedades() async {
    return _propiedadesBox.values.map((m) => m.toEntity()).toList();
  }

  @override
  Future<void> savePropiedadesPiscina(List<PropiedadPiscina> items) async {
    final models = <String, PropiedadPiscinaModel>{};
    for (final p in items) {
      // Usamos compositeKey: piscinaId_propiedadId
      final key = '${p.piscinaId}_${p.propiedadId}';
      models[key] = PropiedadPiscinaModel.fromEntity(p);
    }
    await _propiedadesPiscinaBox.putAll(models);
  }

  @override
  Future<List<PropiedadPiscina>> getPropiedadesByPiscina(
      String piscinaId) async {
    final piscinaIdInt = int.tryParse(piscinaId);
    if (piscinaIdInt == null) return [];

    return _propiedadesPiscinaBox.values
        .where((m) => m.piscinaId == piscinaIdInt)
        .map((m) => m.toEntity())
        .toList();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // TAREAS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> saveTareas(List<Tarea> tareas) async {
    final models = <String, TareaModel>{};
    for (final t in tareas) {
      models[t.id.toString()] = TareaModel.fromEntity(t);
    }
    await _tareasBox.putAll(models);
  }

  @override
  Future<List<Tarea>> getTareas() async {
    return _tareasBox.values.map((m) => m.toEntity()).toList();
  }

  @override
  Future<void> saveTareasPiscina(List<TareaPiscina> items) async {
    final models = <String, TareaPiscinaModel>{};
    for (final t in items) {
      // Usamos compositeKey: piscinaId_tareaId
      final key = '${t.piscinaId}_${t.tareaId}';
      models[key] = TareaPiscinaModel.fromEntity(t);
    }
    await _tareasPiscinaBox.putAll(models);
  }

  @override
  Future<List<TareaPiscina>> getTareasByPiscina(String piscinaId) async {
    final piscinaIdInt = int.tryParse(piscinaId);
    if (piscinaIdInt == null) return [];

    return _tareasPiscinaBox.values
        .where((m) => m.piscinaId == piscinaIdInt)
        .map((m) => m.toEntity())
        .toList();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // TASK CONFIGS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> saveTaskConfigs(List<TaskConfig> configs) async {
    final models = <String, TaskConfigModel>{};
    for (final c in configs) {
      models[c.id.toString()] = TaskConfigModel.fromEntity(c);
    }
    await _taskConfigsBox.putAll(models);
  }

  @override
  Future<List<TaskConfig>> getTaskConfigs(String piscinaId) async {
    final piscinaIdInt = int.tryParse(piscinaId);

    // Retornar configs que aplican a esta piscina o a todas (piscinaId null)
    return _taskConfigsBox.values
        .where((m) => m.piscinaId == null || m.piscinaId == piscinaIdInt)
        .map((m) => m.toEntity())
        .toList();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MARCAS E ITEMS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> saveMarcas(List<Marca> marcas) async {
    final models = <String, MarcaModel>{};
    for (final m in marcas) {
      models[m.id.toString()] = MarcaModel.fromEntity(m);
    }
    await _marcasBox.putAll(models);
  }

  @override
  Future<List<Marca>> getMarcas() async {
    return _marcasBox.values.map((m) => m.toEntity()).toList();
  }

  @override
  Future<void> saveItems(List<Item> items) async {
    final models = <String, ProductoModel>{};
    for (final i in items) {
      models[i.id.toString()] = ProductoModel.fromEntity(i);
    }
    await _productosBox.putAll(models);
  }

  @override
  Future<List<Item>> getItems() async {
    return _productosBox.values.map((m) => m.toEntity()).toList();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // SYNC STATE
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> setLastSyncDate(String catalog, DateTime date) async {
    final existing = _syncStateBox.get(catalog);
    final model = SyncStateModel(
      catalogName: catalog,
      lastSyncAt: date,
      status: SyncStatus.success,
      syncCount: (existing?.syncCount ?? 0) + 1,
      updatedAt: DateTime.now(),
    );
    await _syncStateBox.put(catalog, model);
  }

  @override
  Future<DateTime?> getLastSyncDate(String catalog) async {
    final model = _syncStateBox.get(catalog);
    return model?.lastSyncAt;
  }

  @override
  Future<void> clearCatalog(String catalog) async {
    switch (catalog) {
      case 'piscinas':
        await _piscinasBox.clear();
      case 'propiedades':
        await _propiedadesBox.clear();
        await _propiedadesPiscinaBox.clear();
      case 'tareas':
        await _tareasBox.clear();
        await _tareasPiscinaBox.clear();
        await _taskConfigsBox.clear();
      case 'items':
        await _productosBox.clear();
        await _marcasBox.clear();
        await _categoriasBox.clear();
        await _unidadesBox.clear();
    }
    await _syncStateBox.delete(catalog);
  }

  @override
  Future<void> clearAll() async {
    await _piscinasBox.clear();
    await _propiedadesBox.clear();
    await _tareasBox.clear();
    await _productosBox.clear();
    await _marcasBox.clear();
    await _categoriasBox.clear();
    await _unidadesBox.clear();
    await _propiedadesPiscinaBox.clear();
    await _tareasPiscinaBox.clear();
    await _taskConfigsBox.clear();
    await _syncStateBox.clear();
  }
}
