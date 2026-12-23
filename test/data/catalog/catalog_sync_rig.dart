// Armado de los tests de la bajada de catálogos (SYNC-28): un «servidor»
// falso con tablas y registro de cambios, y el almacén local REAL (Hive en un
// directorio temporal) debajo del repositorio.

import 'dart:io';

import 'package:gpg/core/di/hive_adapters.dart';
import 'package:gpg/data/datasources/catalog_changes_page.dart';
import 'package:gpg/data/datasources/catalog_datasource.dart';
import 'package:gpg/data/datasources/impl/catalog_local_datasource_impl.dart';
import 'package:gpg/data/repositories/catalog_repository_impl.dart';
import 'package:gpg/infra/storage/adapters/adapters.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';
import 'package:gpg/data/datasources/impl/catalog_retention.dart';

bool _adaptersRegistered = false;

const kUserA = 'user-a';
const kUserB = 'user-b';

const _ts = '2026-01-01T00:00:00Z';

Map<String, dynamic> cuentaJson(
  String id, {
  String nombre = 'Hotel',
  bool activo = true,
}) => {
  'id': id,
  'nombre': nombre,
  'tipo': 'empresa',
  'activo': activo,
  'created_at': _ts,
  'updated_at': _ts,
};

Map<String, dynamic> piscinaJson(
  int id,
  String cuentaId, {
  String? nombre,
  bool activo = true,
}) => {
  'id': id,
  'cuenta_id': cuentaId,
  'nombre': nombre ?? 'Piscina $id',
  'activo': activo,
  'created_at': _ts,
  'updated_at': _ts,
};

Map<String, dynamic> propiedadJson(int id, {bool activo = true}) => {
  'id': id,
  'codigo': 'p$id',
  'nombre': 'Propiedad $id',
  'activo': activo,
  'created_at': _ts,
  'updated_at': _ts,
};

Map<String, dynamic> tareaJson(int id, {bool activo = true}) => {
  'id': id,
  'nombre': 'Tarea $id',
  'orden': id,
  'activo': activo,
  'created_at': _ts,
  'updated_at': _ts,
};

Map<String, dynamic> propiedadPiscinaJson(int piscinaId, int propiedadId) => {
  'piscina_id': piscinaId,
  'propiedad_id': propiedadId,
};

Map<String, dynamic> tareaPiscinaJson(int piscinaId, int tareaId) => {
  'piscina_id': piscinaId,
  'tarea_id': tareaId,
};

Map<String, dynamic> marcaJson(int id, {bool activo = true}) => {
  'id': id,
  'nombre': 'Marca $id',
  'activo': activo,
  'created_at': _ts,
  'updated_at': _ts,
};

Map<String, dynamic> unidadJson(int id) => {
  'id': id,
  'nombre': 'Unidad $id',
  'abreviatura': 'u$id',
  'activo': true,
  'created_at': _ts,
  'updated_at': _ts,
};

/// El servidor: tablas, quién tiene asignado qué hotel y el registro de
/// cambios que se lee con el cursor. El cursor es `<posición>:0`.
class FakeCatalogServer {
  /// Tablas por `tipo_entidad`.
  final Map<String, List<Map<String, dynamic>>> tables = {
    for (final t in const [
      'cuentas',
      'piscinas',
      'propiedades',
      'tareas',
      'propiedades_piscina',
      'tareas_piscina',
      'marcas',
      'unidades_medida',
      'items',
      'medicion_tipos',
      'propiedad_mediciones',
    ])
      t: [],
  };

  /// Hoteles asignados a cada usuario.
  final Map<String, Set<String>> assignments = {};

  final List<SyncChange> log = [];

  /// Si está, la próxima lectura de cambios lanza esto.
  Object? pageError;

  /// Si está, TODA llamada lanza esto (sin red).
  Object? offline;

  /// Nombres de lecturas completas que fallan (`fetchItems`, `fetchPiscinas`…).
  final Set<String> failingFetches = {};

  /// Cada cursor recibido, en orden (`null` = sin cursor).
  final List<String?> receivedCursors = [];

  /// Fuerza que la próxima respuesta sea una página de «bajá todo».
  bool forceFullNext = false;

  /// Cuántas lecturas de cambios se hicieron.
  int pageCalls = 0;

  /// Si está, la lectura de cambios número [failAtCall] (desde 1) lanza esto.
  int? failAtCall;

  /// Se llama antes de cada lectura completa (`fetchPiscinas`…), para simular
  /// que algo pasa a mitad de la descarga.
  void Function(String name)? beforeFetch;

  int _nextLogId = 1;

  // ── escribir (lo que hace la web y los triggers) ───────────────────────────

  void upsert(String tipo, Map<String, dynamic> row, {bool log = true}) {
    final table = tables[tipo]!;
    final index = table.indexWhere((r) => _sameRow(tipo, r, row));
    final isNew = index < 0;
    if (isNew) {
      table.add(row);
    } else {
      table[index] = row;
    }
    if (log) _record(tipo, isNew ? 'I' : 'U', row);
  }

  void remove(String tipo, Map<String, dynamic> key, {bool log = true}) {
    final table = tables[tipo]!;
    final index = table.indexWhere((r) => _sameRow(tipo, r, key));
    if (index < 0) return;
    final old = table.removeAt(index);
    if (log) _record(tipo, 'D', old);
  }

  void assign(String userId, String cuentaId, {bool log = true}) {
    assignments.putIfAbsent(userId, () => {}).add(cuentaId);
    if (log) {
      _record('user_cuentas', 'I', {
        'user_id': userId,
        'cuenta_id': cuentaId,
      }, entidadId: '$userId:$cuentaId');
    }
  }

  void unassign(String userId, String cuentaId) {
    assignments[userId]?.remove(cuentaId);
    _record('user_cuentas', 'D', {
      'user_id': userId,
      'cuenta_id': cuentaId,
    }, entidadId: '$userId:$cuentaId');
  }

  /// Un cambio con datos que el teléfono no puede leer.
  void recordBroken(String tipo) => _record(tipo, 'I', {'id': 'no-numero'});

  bool _sameRow(String tipo, Map<String, dynamic> a, Map<String, dynamic> b) {
    switch (tipo) {
      case 'propiedades_piscina':
        return a['piscina_id'] == b['piscina_id'] &&
            a['propiedad_id'] == b['propiedad_id'];
      case 'tareas_piscina':
        return a['piscina_id'] == b['piscina_id'] &&
            a['tarea_id'] == b['tarea_id'];
      default:
        return a['id'] == b['id'];
    }
  }

  void _record(
    String tipo,
    String accion,
    Map<String, dynamic> datos, {
    String? entidadId,
  }) {
    log.add(
      SyncChange(
        id: _nextLogId++,
        tipoEntidad: tipo,
        entidadId: entidadId ?? '${datos['id']}',
        accion: accion,
        datos: Map<String, dynamic>.from(datos),
        createdAt: DateTime.utc(2026, 1, 1),
      ),
    );
  }

  // ── leer (lo que ve el teléfono) ───────────────────────────────────────────

  String get currentCursor => '${log.length}:0';

  CatalogChangesPage page(String? cursor, int limit) {
    receivedCursors.add(cursor);
    pageCalls++;
    if (failAtCall == pageCalls) {
      throw const SocketException('se cortó entre páginas');
    }
    final offline = this.offline;
    if (offline != null) throw offline;
    final error = pageError;
    if (error != null) {
      pageError = null;
      throw error;
    }
    if (cursor == null || forceFullNext) {
      forceFullNext = false;
      return CatalogChangesPage(
        bajarTodo: true,
        motivo: cursor == null ? 'sin_cursor' : 'cursor_antiguo',
        cambios: const [],
        hayMas: false,
        cursor: currentCursor,
      );
    }
    final from = int.parse(cursor.split(':').first);
    final to = (from + limit).clamp(0, log.length);
    final hayMas = to < log.length;
    return CatalogChangesPage(
      bajarTodo: false,
      cambios: log.sublist(from, to),
      hayMas: hayMas,
      cursor: hayMas ? '$to:0' : currentCursor,
    );
  }

  Set<String> cuentasOf(String userId) => assignments[userId] ?? {};
}

/// La parte remota del repositorio, leyendo del [FakeCatalogServer].
class FakeCatalogRemote implements CatalogRemoteDataSource {
  FakeCatalogRemote(this.server);

  final FakeCatalogServer server;

  /// Cuántas veces se llamó a cada lectura completa.
  final Map<String, int> fetchCalls = {};

  T _read<T>(String name, T Function() read) {
    fetchCalls[name] = (fetchCalls[name] ?? 0) + 1;
    server.beforeFetch?.call(name);
    final offline = server.offline;
    if (offline != null) throw offline;
    if (server.failingFetches.contains(name)) {
      throw const SocketException('se cortó la red a mitad de la bajada');
    }
    return read();
  }

  Iterable<Map<String, dynamic>> _rows(String tipo) => server.tables[tipo]!;

  @override
  Future<CatalogChangesPage> fetchCatalogChangesPage({
    String? cursor,
    int limit = 500,
  }) async => server.page(cursor, limit);

  @override
  Future<List<Cuenta>> fetchCuentas(String userId) async =>
      _read('fetchCuentas', () {
        final mine = server.cuentasOf(userId);
        return [
          for (final r in _rows('cuentas'))
            if (mine.contains(r['id'])) Cuenta.fromJson(r),
        ];
      });

  @override
  Future<List<Piscina>> fetchPiscinas(String userId) async =>
      _read('fetchPiscinas', () {
        final mine = server.cuentasOf(userId);
        return [
          for (final r in _rows('piscinas'))
            if (mine.contains(r['cuenta_id']) && r['activo'] == true)
              Piscina.fromJson(r),
        ];
      });

  @override
  Future<List<Propiedad>> fetchPropiedades() async => _read(
    'fetchPropiedades',
    () => [
      for (final r in _rows('propiedades'))
        if (r['activo'] == true) Propiedad.fromJson(r),
    ],
  );

  @override
  Future<List<PropiedadPiscina>> fetchAllPropiedadesPiscina() async => _read(
    'fetchAllPropiedadesPiscina',
    () => [
      for (final r in _rows('propiedades_piscina'))
        PropiedadPiscina.fromJson(r),
    ],
  );

  @override
  Future<List<Tarea>> fetchTareas() async => _read(
    'fetchTareas',
    () => [
      for (final r in _rows('tareas'))
        if (r['activo'] == true) Tarea.fromJson(r),
    ],
  );

  @override
  Future<List<TareaPiscina>> fetchAllTareasPiscina() async => _read(
    'fetchAllTareasPiscina',
    () => [for (final r in _rows('tareas_piscina')) TareaPiscina.fromJson(r)],
  );

  @override
  Future<List<Marca>> fetchMarcas() async => _read(
    'fetchMarcas',
    () => [
      for (final r in _rows('marcas'))
        if (r['activo'] == true) Marca.fromJson(r),
    ],
  );

  @override
  Future<List<Item>> fetchItems() async => _read('fetchItems', () => const []);

  @override
  Future<List<UnidadMedida>> fetchUnidades() async => _read(
    'fetchUnidades',
    () => [for (final r in _rows('unidades_medida')) UnidadMedida.fromJson(r)],
  );

  @override
  Future<List<MedicionTipo>> fetchMedicionTipos() async =>
      _read('fetchMedicionTipos', () => const []);

  @override
  Future<List<PropiedadMedicion>> fetchPropiedadMediciones() async =>
      _read('fetchPropiedadMediciones', () => const []);

  @override
  Future<Piscina?> fetchPiscinaById(String id) async => null;

  @override
  Future<List<PropiedadPiscina>> fetchPropiedadesByPiscina(
    String piscinaId,
  ) async => const [];

  @override
  Future<List<TareaPiscina>> fetchTareasByPiscina(String piscinaId) async =>
      const [];
}

/// Todo armado: el servidor, el almacén Hive real y el repositorio.
class CatalogSyncRig {
  CatalogSyncRig._(
    this.dir,
    this.server,
    this.remote,
    this.local,
    this.userRef,
    this.repository,
  );

  final Directory dir;
  final FakeCatalogServer server;
  final FakeCatalogRemote remote;
  final CatalogLocalDataSourceImpl local;

  /// El usuario con sesión (`[0]`): se cambia para simular otro login.
  final List<String?> userRef;
  final CatalogRepositoryImpl repository;

  String? get user => userRef[0];
  set user(String? value) => userRef[0] = value;

  static Future<CatalogSyncRig> open({
    String? user = kUserA,
    CatalogReferencesLoader? references,
  }) async {
    final dir = await Directory.systemTemp.createTemp('catalog_sync_');
    Hive.init(dir.path);
    // `registerHiveAdapters` no es idempotente con PropiedadMedicion (pregunta
    // por el typeId 24 y registra el 54): una sola vez por proceso de tests.
    if (!_adaptersRegistered) {
      registerHiveAdapters();
      _adaptersRegistered = true;
    }

    final local = CatalogLocalDataSourceImpl(
      retention: references == null
          ? null
          : CatalogRetention(
              marks: await Hive.openBox<dynamic>('catalog_retired_box'),
              references: references,
            ),
      piscinasBox: await Hive.openBox<PiscinaModel>('piscinas'),
      propiedadesBox: await Hive.openBox<PropiedadModel>('propiedades'),
      tareasBox: await Hive.openBox<TareaModel>('tareas'),
      productosBox: await Hive.openBox<ProductoModel>('productos'),
      marcasBox: await Hive.openBox<MarcaModel>('marcas'),
      categoriasBox: await Hive.openBox<CategoriaModel>('categorias'),
      unidadesBox: await Hive.openBox<UnidadMedidaModel>('unidades'),
      propiedadesPiscinaBox: await Hive.openBox<PropiedadPiscinaModel>(
        'propiedades_piscina',
      ),
      tareasPiscinaBox: await Hive.openBox<TareaPiscinaModel>('tareas_piscina'),
      medicionTiposBox: await Hive.openBox<MedicionTipoModel>('medicion_tipos'),
      propiedadMedicionesBox: await Hive.openBox<PropiedadMedicionModel>(
        'propiedad_mediciones',
      ),
      accountsBox: await Hive.openBox<AccountModel>('accounts'),
      syncStateBox: await Hive.openBox<SyncStateModel>('sync_state'),
    );
    final server = FakeCatalogServer();
    final remote = FakeCatalogRemote(server);
    final userRef = <String?>[user];
    final repository = CatalogRepositoryImpl(
      localDataSource: local,
      remoteDataSource: remote,
      currentUserId: () => userRef[0],
    );
    return CatalogSyncRig._(dir, server, remote, local, userRef, repository);
  }

  Future<void> close() async {
    await Hive.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  }

  // ── lo que hay en el teléfono ──────────────────────────────────────────────

  Future<List<String>> hoteles() async =>
      ((await local.getCuentas()).map((c) => c.id).toList()..sort());

  Future<List<int>> piscinas() async =>
      ((await local.getPiscinas()).map((p) => p.id).toList()..sort());

  Future<String?> get cursor async => (await local.getSyncMeta()).cursor;
  Future<String?> get owner async => (await local.getSyncMeta()).ownerId;
}
