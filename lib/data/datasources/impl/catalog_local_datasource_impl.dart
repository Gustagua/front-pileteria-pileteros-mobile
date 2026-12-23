import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';
import '../../../infra/storage/adapters/adapters.dart';
import '../catalog_datasource.dart';
import 'catalog_retention.dart';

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
    required Box<MedicionTipoModel> medicionTiposBox,
    required Box<PropiedadMedicionModel> propiedadMedicionesBox,
    required Box<AccountModel> accountsBox,
    required Box<SyncStateModel> syncStateBox,
    CatalogRetention? retention,
  })  : _retention = retention,
        _piscinasBox = piscinasBox,
        _propiedadesBox = propiedadesBox,
        _tareasBox = tareasBox,
        _productosBox = productosBox,
        _marcasBox = marcasBox,
        _categoriasBox = categoriasBox,
        _unidadesBox = unidadesBox,
        _propiedadesPiscinaBox = propiedadesPiscinaBox,
        _tareasPiscinaBox = tareasPiscinaBox,
        _medicionTiposBox = medicionTiposBox,
        _propiedadMedicionesBox = propiedadMedicionesBox,
        _accountsBox = accountsBox,
        _syncStateBox = syncStateBox;

  final _logger = ConsoleLogger(tag: 'CatalogDS');

  /// Lo dado de baja (mobile#146). Sin él, un borrado se borra.
  final CatalogRetention? _retention;
  final Box<PiscinaModel> _piscinasBox;
  final Box<PropiedadModel> _propiedadesBox;
  final Box<TareaModel> _tareasBox;
  final Box<ProductoModel> _productosBox;
  final Box<MarcaModel> _marcasBox;
  final Box<CategoriaModel> _categoriasBox;
  final Box<UnidadMedidaModel> _unidadesBox;
  final Box<PropiedadPiscinaModel> _propiedadesPiscinaBox;
  final Box<TareaPiscinaModel> _tareasPiscinaBox;
  final Box<MedicionTipoModel> _medicionTiposBox;
  final Box<PropiedadMedicionModel> _propiedadMedicionesBox;
  final Box<AccountModel> _accountsBox;
  final Box<SyncStateModel> _syncStateBox;

  // ══════════════════════════════════════════════════════════════════════════
  // CUENTAS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> saveCuentas(List<Cuenta> cuentas) async {
    final models = <String, AccountModel>{};
    for (final c in cuentas) {
      models[c.id] = AccountModel.fromEntity(c);
    }
    await _accountsBox.putAll(models);
    await _retention?.restore(CatalogKind.cuentas, models.keys);
  }

  @override
  Future<List<Cuenta>> getCuentas() async {
    return _offered(_accountsBox, CatalogKind.cuentas)
        .map((m) => m.toEntity())
        .toList();
  }

  @override
  Future<Cuenta?> getCuentaById(String id) async {
    final model = _accountsBox.get(id);
    return model?.toEntity();
  }

  @override
  Future<void> deleteCuenta(String id) async {
    await _remove(_accountsBox, CatalogKind.cuentas, id);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // PISCINAS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> deletePiscina(int id) async {
    await _remove(_piscinasBox, CatalogKind.piscinas, id.toString());
    // Sus relaciones no tienen sentido sin ella.
    await _propiedadesPiscinaBox.deleteAll(_propiedadesPiscinaBox.keys
        .where((k) => _propiedadesPiscinaBox.get(k)?.piscinaId == id)
        .toList());
    await _tareasPiscinaBox.deleteAll(_tareasPiscinaBox.keys
        .where((k) => _tareasPiscinaBox.get(k)?.piscinaId == id)
        .toList());
  }

  @override
  Future<void> savePiscinas(List<Piscina> piscinas) async {
    final models = <String, PiscinaModel>{};
    for (final p in piscinas) {
      models[p.id.toString()] = PiscinaModel.fromEntity(p);
    }
    await _piscinasBox.putAll(models);
    await _retention?.restore(CatalogKind.piscinas, models.keys);
  }

  @override
  Future<List<Piscina>> getPiscinas() async {
    return _offered(_piscinasBox, CatalogKind.piscinas)
        .map((m) => m.toEntity())
        .toList();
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
  Future<void> deletePropiedad(int id) async {
    await _propiedadesBox.delete(id.toString());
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

  @override
  Future<void> deletePropiedadPiscina({
    required int piscinaId,
    required int propiedadId,
  }) async {
    final key = '${piscinaId}_$propiedadId';
    await _propiedadesPiscinaBox.delete(key);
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
    await _retention?.restore(CatalogKind.tareas, models.keys);
  }

  @override
  Future<void> deleteTarea(int id) async {
    await _remove(_tareasBox, CatalogKind.tareas, id.toString());
  }

  @override
  Future<List<Tarea>> getTareas() async {
    return _offered(_tareasBox, CatalogKind.tareas).map((m) => m.toEntity()).toList();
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

  @override
  Future<void> deleteTareaPiscina({
    required int piscinaId,
    required int tareaId,
  }) async {
    final key = '${piscinaId}_$tareaId';
    await _tareasPiscinaBox.delete(key);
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
    await _retention?.restore(CatalogKind.items, models.keys);
  }

  @override
  Future<List<Item>> getItems() async {
    return _offered(_productosBox, CatalogKind.items).map((m) => m.toEntity()).toList();
  }

  @override
  Future<void> saveUnidades(List<UnidadMedida> unidades) async {
    final models = <String, UnidadMedidaModel>{};
    for (final u in unidades) {
      models[u.id.toString()] = UnidadMedidaModel.fromEntity(u);
    }
    await _unidadesBox.putAll(models);
  }

  @override
  Future<List<UnidadMedida>> getUnidades() async {
    return _unidadesBox.values.map((m) => m.toEntity()).toList();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MEDICIONES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> saveMedicionTipos(List<MedicionTipo> tipos) async {
    final models = <String, MedicionTipoModel>{};
    for (final t in tipos) {
      models[t.id.toString()] = _medicionTipoToModel(t);
    }
    await _medicionTiposBox.putAll(models);
  }

  @override
  Future<List<MedicionTipo>> getMedicionTipos() async {
    return _medicionTiposBox.values.map(_medicionTipoFromModel).toList();
  }

  @override
  Future<MedicionTipo?> getMedicionTipoById(int id) async {
    final model = _medicionTiposBox.get(id.toString());
    return model != null ? _medicionTipoFromModel(model) : null;
  }

  @override
  Future<void> deleteMedicionTipo(int id) async {
    await _medicionTiposBox.delete(id.toString());
  }

  @override
  Future<void> savePropiedadMediciones(List<PropiedadMedicion> items) async {
    final models = <String, PropiedadMedicionModel>{};
    for (final pm in items) {
      // Usamos compositeKey: propiedadId_medicionTipoId
      final key = '${pm.propiedadId}_${pm.medicionTipoId}';
      models[key] = _propiedadMedicionToModel(pm);
    }
    await _propiedadMedicionesBox.putAll(models);
  }

  PropiedadMedicionModel _propiedadMedicionToModel(PropiedadMedicion pm) {
    return PropiedadMedicionModel(
      propiedadId: pm.propiedadId,
      medicionTipoId: pm.medicionTipoId,
      obligatoria: pm.obligatoria,
      orden: pm.orden,
      rangosOverrideJson:
          pm.rangosOverride != null ? _rangosToJson(pm.rangosOverride!) : null,
      updatedAt: DateTime.now(),
    );
  }

  @override
  Future<List<PropiedadMedicion>> getPropiedadMediciones() async {
    return _propiedadMedicionesBox.values.map((m) {
      return PropiedadMedicion(
        propiedadId: m.propiedadId,
        medicionTipoId: m.medicionTipoId,
        obligatoria: m.obligatoria,
        orden: m.orden,
        rangosOverride: m.rangosOverrideJson != null
            ? _rangosFromJson(m.rangosOverrideJson!)
            : null,
      );
    }).toList();
  }

  @override
  Future<void> deletePropiedadMedicion({
    required int propiedadId,
    required int medicionTipoId,
  }) async {
    final key = '${propiedadId}_$medicionTipoId';
    await _propiedadMedicionesBox.delete(key);
  }

  @override
  Future<void> deleteMarca(int id) async {
    await _marcasBox.delete(id.toString());
  }

  @override
  Future<void> deleteItem(int id) async {
    await _remove(_productosBox, CatalogKind.items, id.toString());
  }

  @override
  Future<void> deleteUnidad(int id) async {
    await _unidadesBox.delete(id.toString());
  }

  @override
  Future<List<MedicionTipo>> getMedicionesByPiscina(String piscinaId) async {
    final piscinaIdInt = int.tryParse(piscinaId);
    if (piscinaIdInt == null) return [];

    _logger.debug('getMedicionesByPiscina', ctx: {
      'piscinaId': piscinaId,
      'propiedadesPiscinaBox': _propiedadesPiscinaBox.length,
      'propiedadMedicionesBox': _propiedadMedicionesBox.length,
      'medicionTiposBox': _medicionTiposBox.length,
    });

    // 1. Obtener propiedades asignadas a esta piscina
    final propiedadesIds = _propiedadesPiscinaBox.values
        .where((m) => m.piscinaId == piscinaIdInt)
        .map((m) => m.propiedadId)
        .toSet();
    
    _logger.debug('Propiedades de piscina', ctx: {
      'piscinaId': piscinaIdInt,
      'propiedadesIds': propiedadesIds.toList(),
    });

    // 2. Si no hay propiedades asignadas, no hay mediciones habilitadas.
    // Evita habilitar pH/cloro por defecto en piscinas decorativas.
    if (propiedadesIds.isEmpty) {
      _logger.debug('Sin propiedades asignadas para piscina', ctx: {
        'piscinaId': piscinaIdInt,
      });
      return [];
    }

    // 3. Obtener mediciones habilitadas por esas propiedades
    final medicionTipoIds = <int>{};
    for (final propId in propiedadesIds) {
      _propiedadMedicionesBox.values
          .where((pm) => pm.propiedadId == propId)
          .forEach((pm) => medicionTipoIds.add(pm.medicionTipoId));
    }
    
    _logger.debug('Mediciones habilitadas', ctx: {
      'medicionTipoIds': medicionTipoIds.toList(),
    });

    // 4. Recuperar modelos de medición ordenados
    final mediciones = medicionTipoIds
        .map((id) => _medicionTiposBox.get(id.toString()))
        .whereType<MedicionTipoModel>()
        .where((m) => m.activo)
        .map(_medicionTipoFromModel)
        .toList()
      ..sort((a, b) => a.orden.compareTo(b.orden));
    
    _logger.debug('Resultado', ctx: {'count': mediciones.length});

    return mediciones;
  }

  // ── Helpers para conversión de MedicionTipo ─────────────────────────────

  MedicionTipoModel _medicionTipoToModel(MedicionTipo t) {
    return MedicionTipoModel(
      id: t.id,
      codigo: t.codigo,
      nombre: t.nombre,
      unidad: t.unidad,
      tipoValor: t.tipoValor,
      enumValores: t.enumValores,
      valorMin: t.valorMin,
      valorMax: t.valorMax,
      rangoCriticoBajo: t.rangos?.rangoCriticoBajo,
      rangoWarningBajo: t.rangos?.rangoWarningBajo,
      rangoIdealMin: t.rangos?.rangoIdealMin,
      rangoIdealMax: t.rangos?.rangoIdealMax,
      rangoWarningAlto: t.rangos?.rangoWarningAlto,
      rangoCriticoAlto: t.rangos?.rangoCriticoAlto,
      icono: t.icono,
      orden: t.orden,
      activo: t.activo,
      updatedAt: DateTime.now(),
      createdAt: DateTime.now(),
    );
  }

  MedicionTipo _medicionTipoFromModel(MedicionTipoModel m) {
    return MedicionTipo(
      id: m.id,
      codigo: m.codigo,
      nombre: m.nombre,
      unidad: m.unidad,
      tipoValor: m.tipoValor,
      enumValores: m.enumValores,
      valorMin: m.valorMin,
      valorMax: m.valorMax,
      rangos: m.hasRangos ? m.toRangos() : null,
      icono: m.icono,
      orden: m.orden,
      activo: m.activo,
      createdAt: m.createdAt,
      updatedAt: m.updatedAt,
    );
  }

  String _rangosToJson(MedicionRangos r) {
    return '{"cb":${r.rangoCriticoBajo},"wb":${r.rangoWarningBajo},'
        '"imin":${r.rangoIdealMin},"imax":${r.rangoIdealMax},'
        '"wa":${r.rangoWarningAlto},"ca":${r.rangoCriticoAlto}}';
  }

  MedicionRangos? _rangosFromJson(String json) {
    // Parsing simple - en producción usar json.decode
    try {
      final clean = json.replaceAll('{', '').replaceAll('}', '');
      final parts = clean.split(',');
      final map = <String, double?>{};
      for (final part in parts) {
        final kv = part.split(':');
        if (kv.length == 2) {
          map[kv[0].replaceAll('"', '')] =
              kv[1] == 'null' ? null : double.tryParse(kv[1]);
        }
      }
      return MedicionRangos(
        rangoCriticoBajo: map['cb'],
        rangoWarningBajo: map['wb'],
        rangoIdealMin: map['imin'],
        rangoIdealMax: map['imax'],
        rangoWarningAlto: map['wa'],
        rangoCriticoAlto: map['ca'],
      );
    } catch (e) {
      // Rangos ilegibles: se trata la medición como sin rangos definidos.
      _logger.warn('Could not parse medicion rangos', ctx: {
        'error': e.toString(),
      });
      return null;
    }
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
      localVersion: existing?.localVersion ?? 0,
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
  Future<void> setLocalVersion(String catalog, int version) async {
    final existing = _syncStateBox.get(catalog);
    final model = (existing ?? SyncStateModel(
      catalogName: catalog,
      updatedAt: DateTime.now(),
    )).copyWith(
      localVersion: version,
      updatedAt: DateTime.now(),
    );
    await _syncStateBox.put(catalog, model);
  }

  @override
  Future<int> getLocalVersion(String catalog) async {
    final model = _syncStateBox.get(catalog);
    return model?.localVersion ?? 0;
  }

  @override
  Future<void> clearCatalog(String catalog) async {
    switch (catalog) {
      case 'cuentas':
        await _empty(_accountsBox, CatalogKind.cuentas);
        break;
      case 'piscinas':
        await _empty(_piscinasBox, CatalogKind.piscinas);
        // También limpiar relaciones piscina-propiedad y piscina-tarea
        await _propiedadesPiscinaBox.clear();
        await _tareasPiscinaBox.clear();
        // Invalidar metadata de catálogos dependientes para forzar fullSync
        await _syncStateBox.delete('propiedades_piscina');
        await _syncStateBox.delete('tareas_piscina');
        break;
      case 'propiedades_piscina':
        await _propiedadesPiscinaBox.clear();
        break;
      case 'propiedades':
        await _propiedadesBox.clear();
        await _propiedadesPiscinaBox.clear();
        // Invalidar metadata de catálogo dependiente para forzar fullSync
        await _syncStateBox.delete('propiedades_piscina');
        break;
      case 'tareas':
        await _empty(_tareasBox, CatalogKind.tareas);
        await _tareasPiscinaBox.clear();
        // Invalidar metadata de catálogo dependiente para forzar fullSync
        await _syncStateBox.delete('tareas_piscina');
        break;
      case 'tareas_piscina':
        await _tareasPiscinaBox.clear();
        break;
      case 'items':
        await _empty(_productosBox, CatalogKind.items);
        await _marcasBox.clear();
        await _categoriasBox.clear();
        await _unidadesBox.clear();
        // Invalidar metadata de catálogo dependiente para forzar fullSync
        await _syncStateBox.delete('marcas');
        await _syncStateBox.delete('unidades_medida');
        break;
      case 'unidades_medida':
        await _unidadesBox.clear();
        break;
      case 'marcas':
        await _marcasBox.clear();
        break;
      case 'mediciones':
        await _medicionTiposBox.clear();
        await _propiedadMedicionesBox.clear();
        // Invalidar metadata de catálogos dependientes para forzar fullSync
        await _syncStateBox.delete('medicion_tipos');
        await _syncStateBox.delete('propiedad_mediciones');
        break;
      case 'medicion_tipos':
        await _medicionTiposBox.clear();
        break;
      case 'propiedad_mediciones':
        await _propiedadMedicionesBox.clear();
        break;
      default:
        break;
    }
    await _syncStateBox.delete(catalog);
  }

  @override
  Future<void> clearAll() async {
    await _empty(_accountsBox, CatalogKind.cuentas);
    await _empty(_piscinasBox, CatalogKind.piscinas);
    await _propiedadesBox.clear();
    await _empty(_tareasBox, CatalogKind.tareas);
    await _empty(_productosBox, CatalogKind.items);
    await _marcasBox.clear();
    await _categoriasBox.clear();
    await _unidadesBox.clear();
    await _propiedadesPiscinaBox.clear();
    await _tareasPiscinaBox.clear();
    await _medicionTiposBox.clear();
    await _propiedadMedicionesBox.clear();
    // También el cursor y el dueño: sin catálogo no hay desde dónde seguir.
    await _syncStateBox.clear();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // BAJADA CON CURSOR DEL SERVIDOR (SYNC-28)
  // ══════════════════════════════════════════════════════════════════════════

  /// Clave de la fila de `sync_state` que guarda el cursor y el dueño. No es un
  /// catálogo: ninguna lista de catálogos la nombra.
  static const _metaKey = '__bajada_de_catalogos__';

  @override
  Future<CatalogSyncMeta> getSyncMeta() async {
    final model = _syncStateBox.get(_metaKey);
    return CatalogSyncMeta(
      cursor: model?.serverCursor,
      ownerId: model?.ownerId,
    );
  }

  @override
  Future<void> setSyncMeta({String? cursor, String? ownerId}) async {
    await _syncStateBox.put(
      _metaKey,
      SyncStateModel(
        catalogName: _metaKey,
        updatedAt: DateTime.now(),
        serverCursor: cursor,
        ownerId: ownerId,
      ),
    );
  }

  @override
  Future<void> replaceCatalogs(CatalogSnapshot snapshot) async {
    final cuentas = snapshot.cuentas;
    if (cuentas != null) {
      await _replace(_accountsBox, kind: CatalogKind.cuentas, {
        for (final c in cuentas) c.id: AccountModel.fromEntity(c),
      });
    }
    final piscinas = snapshot.piscinas;
    if (piscinas != null) {
      await _replace(_piscinasBox, kind: CatalogKind.piscinas, {
        for (final p in piscinas) p.id.toString(): PiscinaModel.fromEntity(p),
      });
    }
    final propiedades = snapshot.propiedades;
    if (propiedades != null) {
      await _replace(_propiedadesBox, {
        for (final p in propiedades)
          p.id.toString(): PropiedadModel.fromEntity(p),
      });
    }
    final propiedadesPiscina = snapshot.propiedadesPiscina;
    if (propiedadesPiscina != null) {
      await _replace(_propiedadesPiscinaBox, {
        for (final p in propiedadesPiscina)
          '${p.piscinaId}_${p.propiedadId}': PropiedadPiscinaModel.fromEntity(p),
      });
    }
    final tareas = snapshot.tareas;
    if (tareas != null) {
      await _replace(_tareasBox, kind: CatalogKind.tareas, {
        for (final t in tareas) t.id.toString(): TareaModel.fromEntity(t),
      });
    }
    final tareasPiscina = snapshot.tareasPiscina;
    if (tareasPiscina != null) {
      await _replace(_tareasPiscinaBox, {
        for (final t in tareasPiscina)
          '${t.piscinaId}_${t.tareaId}': TareaPiscinaModel.fromEntity(t),
      });
    }
    final marcas = snapshot.marcas;
    if (marcas != null) {
      await _replace(_marcasBox, {
        for (final m in marcas) m.id.toString(): MarcaModel.fromEntity(m),
      });
    }
    final items = snapshot.items;
    if (items != null) {
      await _replace(_productosBox, kind: CatalogKind.items, {
        for (final i in items) i.id.toString(): ProductoModel.fromEntity(i),
      });
    }
    final unidades = snapshot.unidades;
    if (unidades != null) {
      await _replace(_unidadesBox, {
        for (final u in unidades)
          u.id.toString(): UnidadMedidaModel.fromEntity(u),
      });
    }
    final medicionTipos = snapshot.medicionTipos;
    if (medicionTipos != null) {
      await _replace(_medicionTiposBox, {
        for (final t in medicionTipos) t.id.toString(): _medicionTipoToModel(t),
      });
    }
    final propiedadMediciones = snapshot.propiedadMediciones;
    if (propiedadMediciones != null) {
      await _replace(_propiedadMedicionesBox, {
        for (final pm in propiedadMediciones)
          '${pm.propiedadId}_${pm.medicionTipoId}':
              _propiedadMedicionToModel(pm),
      });
    }
  }

  /// Guarda [models] y recién después borra lo que sobra: la caja nunca queda
  /// vacía en el medio.
  Future<void> _replace<T>(
    Box<T> box,
    Map<String, T> models, {
    CatalogKind? kind,
  }) async {
    await box.putAll(models);
    final stale = box.keys.where((k) => !models.containsKey(k)).toList();
    if (kind != null) await _retention?.restore(kind, models.keys);
    if (stale.isEmpty) return;
    final retention = _retention;
    if (kind == null || retention == null) {
      await box.deleteAll(stale);
    } else {
      await retention.remove(box, kind, stale);
    }
  }

  Future<void> _remove<T>(Box<T> box, CatalogKind kind, String id) async {
    final retention = _retention;
    if (retention == null) {
      await box.delete(id);
    } else {
      await retention.remove(box, kind, [id]);
    }
  }

  /// Vacía [box] salvo lo que todavía nombra un borrador o un envío.
  Future<void> _empty<T>(Box<T> box, CatalogKind kind) async {
    final retention = _retention;
    if (retention == null) {
      await box.clear();
    } else {
      await retention.remove(box, kind, box.keys.toList());
    }
  }

  /// Lo que se ofrece para trabajo nuevo: todo menos lo dado de baja.
  Iterable<T> _offered<T>(Box<T> box, CatalogKind kind) {
    final retention = _retention;
    if (retention == null || retention.isEmpty) return box.values;
    return box.keys
        .where((k) => !retention.isRetired(kind, '$k'))
        .map((k) => box.get(k))
        .whereType<T>();
  }

  /// Borra lo dado de baja que ya nada nombra.
  Future<void> releaseRetired() async {
    await _retention?.release({
      CatalogKind.cuentas: _accountsBox,
      CatalogKind.piscinas: _piscinasBox,
      CatalogKind.tareas: _tareasBox,
      CatalogKind.items: _productosBox,
    });
  }

  bool isRetired(CatalogKind kind, String id) =>
      _retention?.isRetired(kind, id) ?? false;

  /// El nombre guardado, esté o no dado de baja.
  String? nameOf(CatalogKind kind, String id) => switch (kind) {
    CatalogKind.cuentas => _accountsBox.get(id)?.nombre,
    CatalogKind.piscinas => _piscinasBox.get(id)?.nombre,
    CatalogKind.tareas => _tareasBox.get(id)?.nombre,
    CatalogKind.items => _productosBox.get(id)?.nombre,
  };

  /// El hotel de una pileta guardada (también de una dada de baja).
  String? cuentaIdOfPiscina(String piscinaId) =>
      _piscinasBox.get(piscinaId)?.toEntity().cuentaId;

  @override
  Future<bool> hasMinimalCatalog() async =>
      _offered(_accountsBox, CatalogKind.cuentas).isNotEmpty &&
      _offered(_piscinasBox, CatalogKind.piscinas).isNotEmpty;
}
