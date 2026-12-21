# GPG Mobile - Schema Local (Hive)

Definición del schema de almacenamiento local con Hive para funcionamiento offline.

---

## 1. Visión General

```
┌─────────────────────────────────────────────────────────────────────────┐
│                         HIVE BOXES                                       │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  ┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐          │
│  │  catalogs_box   │  │ relations_box   │  │  settings_box   │          │
│  │  (sin cifrar)   │  │  (sin cifrar)   │  │  (sin cifrar)   │          │
│  └─────────────────┘  └─────────────────┘  └─────────────────┘          │
│                                                                          │
│  ┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐          │
│  │  drafts_box     │  │   queue_box     │  │  session_box    │          │
│  │  (CIFRADA)      │  │  (CIFRADA)      │  │  (CIFRADA)      │          │
│  └─────────────────┘  └─────────────────┘  └─────────────────┘          │
│                                                                          │
│  ┌─────────────────┐                                                     │
│  │ detail_cache_box│                                                     │
│  │  (sin cifrar)   │                                                     │
│  └─────────────────┘                                                     │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## 2. Boxes y Propósito

| Box | Nombre Técnico | Cifrado | TTL | Propósito |
|-----|----------------|---------|-----|-----------|
| Catálogos | `catalogs_box` | No | Indefinido | Cuentas, piscinas, productos, tareas, pileteros, categorías, marcas, unidades |
| Relaciones | `catalog_relations_box` | No | Indefinido | Asignaciones M:N (tareas_piscina, propiedades, user_cuentas) |
| Drafts | `report_drafts_box` | **Sí** | 30 días | Borradores de reportes en progreso |
| Cola | `report_queue_box` | **Sí** | Hasta sync | Reportes finalizados pendientes de envío |
| Cache Detalle | `report_detail_cache_box` | No | 6h | LRU de detalles de reportes consultados |
| Settings | `settings_box` | No | Indefinido | Preferencias, timestamps de sync |
| Sesión | `session_box` | **Sí** | Session | Tokens JWT de Supabase Auth |

---

## 3. Type Adapters

Cada modelo Hive requiere un `typeId` único y estable.

### Rangos de TypeId

| Rango | Dominio |
|-------|---------|
| 0-9 | Catálogos principales (cuentas, piscinas, tareas, workers, propiedades) |
| 10-19 | Reportes y drafts |
| 20-29 | Relaciones M:N (tarea_piscina, propiedad_piscina, user_cuenta, propiedad_medicion) |
| 30-39 | Configuración y sesión |
| 40-49 | Cache |
| 50-59 | Catálogos de Stock y Mediciones (items, categorías, marcas, unidades, medicion_tipos) |

---

## 4. Modelos de Catálogos

### AccountModel (typeId: 0)

Representa una cuenta de cliente (antes "hotel").

```dart
@HiveType(typeId: 0)
class AccountModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final String nombre;
  
  @HiveField(2)
  final String? direccion;
  
  @HiveField(3)
  final String? telefono;
  
  @HiveField(4)
  final bool activo;
  
  @HiveField(5)
  final DateTime updatedAt;
  
  @HiveField(6)
  final int schemaVersion;
}
```

**Key en box**: `account:{id}` → `account:5`

---

### PiscinaModel (typeId: 1)

Representa una piscina de una cuenta.

```dart
@HiveType(typeId: 1)
class PiscinaModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final int cuentaId;
  
  @HiveField(2)
  final String nombre;
  
  @HiveField(3)
  final String? ubicacion;
  
  @HiveField(4)
  final double? volumenM3;
  
  @HiveField(5)
  final bool activo;
  
  @HiveField(6)
  final DateTime updatedAt;
  
  @HiveField(7)
  final int schemaVersion;
}
```

**Key en box**: `piscina:{id}` → `piscina:123`

---

### ProductoModel (typeId: 50)

Representa un producto del catálogo de stock (stock.items).

```dart
@HiveType(typeId: 50)
class ProductoModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final String nombre;
  
  @HiveField(2)
  final String? descripcion;
  
  @HiveField(3)
  final String? codigo;
  
  @HiveField(4)
  final int? categoriaId;
  
  @HiveField(5)
  final int? marcaId;
  
  @HiveField(6)
  final int? unidadMedidaId;
  
  @HiveField(7)
  final double? concentracion;
  
  @HiveField(8)
  final bool activo;
  
  @HiveField(9)
  final DateTime updatedAt;
  
  @HiveField(10)
  final int schemaVersion;
  
  // Campos desnormalizados para offline (se actualizan en sync)
  @HiveField(11)
  final String? categoriaNombre;
  
  @HiveField(12)
  final String? marcaNombre;
  
  @HiveField(13)
  final String? unidadAbreviatura;
}
```

**Key en box**: `producto:{id}` → `producto:45`

---

### CategoriaModel (typeId: 51)

Categoría de productos de stock.

```dart
@HiveType(typeId: 51)
class CategoriaModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final String nombre;
  
  @HiveField(2)
  final String? descripcion;
  
  @HiveField(3)
  final int? categoriaPadreId;  // Para jerarquía
  
  @HiveField(4)
  final int orden;
  
  @HiveField(5)
  final bool activo;
  
  @HiveField(6)
  final DateTime updatedAt;
  
  @HiveField(7)
  final int schemaVersion;
}
```

**Key en box**: `categoria:{id}` → `categoria:3`

---

### MarcaModel (typeId: 52)

Marca de productos de stock.

```dart
@HiveType(typeId: 52)
class MarcaModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final String nombre;
  
  @HiveField(2)
  final String? descripcion;
  
  @HiveField(3)
  final String? logoUrl;
  
  @HiveField(4)
  final bool activo;
  
  @HiveField(5)
  final DateTime updatedAt;
  
  @HiveField(6)
  final int schemaVersion;
}
```

**Key en box**: `marca:{id}` → `marca:7`

---

### UnidadMedidaModel (typeId: 53)

Unidad de medida para productos.

```dart
@HiveType(typeId: 53)
class UnidadMedidaModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final String nombre;
  
  @HiveField(2)
  final String abreviatura;
  
  @HiveField(3)
  final String? tipo;  // 'volumen', 'peso', 'unidad', etc
  
  @HiveField(4)
  final bool activo;
  
  @HiveField(5)
  final DateTime updatedAt;
  
  @HiveField(6)
  final int schemaVersion;
}
```

**Key en box**: `unidad:{id}` → `unidad:1`

---

### TareaModel (typeId: 3)

Representa una tarea del catálogo de tareas de mantenimiento.

```dart
@HiveType(typeId: 3)
class TareaModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final String nombre;
  
  @HiveField(2)
  final String? descripcion;
  
  @HiveField(3)
  final String? instrucciones;
  
  @HiveField(4)
  final bool requiereFoto;
  
  @HiveField(5)
  final bool activo;
  
  @HiveField(6)
  final DateTime updatedAt;
  
  @HiveField(7)
  final int schemaVersion;
}
```

**Key en box**: `tarea:{id}` → `tarea:12`

---

### WorkerProfileModel (typeId: 4)

Representa un trabajador (piletero, supervisor, etc.) del schema worker.profiles.

```dart
@HiveType(typeId: 4)
class WorkerProfileModel extends HiveObject {
  @HiveField(0)
  final String odooUserId;  // UUID de auth.users (PK)
  
  @HiveField(1)
  final String nombre;
  
  @HiveField(2)
  final String? apellido;
  
  @HiveField(3)
  final String? email;
  
  @HiveField(4)
  final String? telefono;
  
  @HiveField(5)
  final List<String> roles;  // ['piletero', 'supervisor']
  
  @HiveField(6)
  final bool activo;
  
  @HiveField(7)
  final DateTime updatedAt;
  
  @HiveField(8)
  final int schemaVersion;
}
```

**Key en box**: `worker:{odooUserId}` → `worker:550e8400-e29b-41d4-a716-446655440000`

> **Nota**: Se usa el UUID de auth.users como key, no un ID numérico.

---

### PropiedadModel (typeId: 5)

Representa una propiedad de piscina (salina, climatizada, etc).

```dart
@HiveType(typeId: 5)
class PropiedadModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final String codigo;  // 'pileta', 'cloracion_salina', 'climatizada'
  
  @HiveField(2)
  final String nombre;
  
  @HiveField(3)
  final String? descripcion;
  
  @HiveField(4)
  final String? icono;
  
  @HiveField(5)
  final bool activo;
  
  @HiveField(6)
  final DateTime updatedAt;
  
  @HiveField(7)
  final int schemaVersion;
}
```

**Key en box**: `propiedad:{id}` → `propiedad:3`

**Propiedades del catálogo:**
| Código | Nombre | Mediciones que habilita |
|--------|--------|------------------------|
| `pileta` | Pileta (base) | pH, cloro_libre, estado_piscina |
| `cloracion_salina` | Cloración salina | sal_ppm, produccion_cloro |
| `climatizada` | Climatizada | temperatura |
| `cubierta` | Cubierta | - |
| `exterior` | Exterior | - |
| `jacuzzi` | Jacuzzi/Spa | - |

---

### MedicionTipoModel (typeId: 54)

Tipo de medición con rangos configurables para visualización por colores.

```dart
@HiveType(typeId: 54)
class MedicionTipoModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final String codigo;  // 'ph', 'cloro_libre', 'estado_piscina'
  
  @HiveField(2)
  final String nombre;
  
  @HiveField(3)
  final String? unidad;  // 'ppm', '°C', '%', null para enums
  
  @HiveField(4)
  final String tipoValor;  // 'decimal' | 'integer' | 'enum'
  
  @HiveField(5)
  final List<String>? enumValores;  // ['muy_malo', 'malo', 'regular', 'bueno', 'excelente']
  
  @HiveField(6)
  final double? valorMin;
  
  @HiveField(7)
  final double? valorMax;
  
  // Rangos para cálculo de estado (6 niveles de color)
  @HiveField(8)
  final double? rangoCriticoBajo;   // < este = ROJO
  
  @HiveField(9)
  final double? rangoWarningBajo;   // < este = NARANJA
  
  @HiveField(10)
  final double? rangoIdealMin;      // >= este Y <= idealMax = VERDE
  
  @HiveField(11)
  final double? rangoIdealMax;
  
  @HiveField(12)
  final double? rangoWarningAlto;   // > este = NARANJA
  
  @HiveField(13)
  final double? rangoCriticoAlto;   // > este = ROJO
  
  @HiveField(14)
  final String? icono;              // 'science', 'water_drop', 'thermostat'
  
  @HiveField(15)
  final int orden;
  
  @HiveField(16)
  final bool activo;
  
  @HiveField(17)
  final DateTime updatedAt;
  
  @HiveField(18)
  final DateTime createdAt;
  
  @HiveField(19)
  final int schemaVersion;
  
  /// Helper para verificar si tiene rangos configurados
  bool get hasRangos => rangoCriticoBajo != null || 
      rangoWarningBajo != null || 
      rangoIdealMin != null;
  
  /// Convierte a MedicionRangos de gustagua_core
  MedicionRangos toRangos() => MedicionRangos(
    rangoCriticoBajo: rangoCriticoBajo,
    rangoWarningBajo: rangoWarningBajo,
    rangoIdealMin: rangoIdealMin,
    rangoIdealMax: rangoIdealMax,
    rangoWarningAlto: rangoWarningAlto,
    rangoCriticoAlto: rangoCriticoAlto,
  );
}
```

**Key en box**: `medicion_tipo:{id}` → `medicion_tipo:1`

**Tipos de medición del catálogo:**
| ID | Código | Nombre | Tipo | Unidad | Rango Ideal |
|----|--------|--------|------|--------|-------------|
| 1 | `ph` | pH | decimal | - | 7.2 - 7.6 |
| 2 | `cloro_libre` | Cloro libre | decimal | ppm | 1.0 - 3.0 |
| 3 | `sal_ppm` | Sal | decimal | ppm | 3000 - 3500 |
| 4 | `produccion_cloro` | Producción cloro | integer | % | - |
| 5 | `temperatura` | Temperatura | decimal | °C | 26 - 30 |
| 6 | `estado_piscina` | Estado piscina | enum | - | - |

**Uso con gustagua_core:**
```dart
import 'package:gustagua_core/gustagua_core.dart';

// Calcular estado desde modelo local
final rangos = model.toRangos();
final estado = MedicionEstadoUtils.calcularEstado(7.3, rangos);
final color = MedicionEstadoUtils.colorFromEstado(estado);

// También se puede usar el helper de la entidad de dominio
final medicionTipo = MedicionTipo.fromModel(model);
final estado2 = medicionTipo.calcularEstado(7.3);
```

---

## 5. Modelos de Relaciones

### TareaPiscinaModel (typeId: 20)

Asignación de tarea a piscina con configuración de frecuencia.

```dart
@HiveType(typeId: 20)
class TareaPiscinaModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final int tareaId;
  
  @HiveField(2)
  final int piscinaId;
  
  @HiveField(3)
  final bool activo;
  
  @HiveField(4)
  final DateTime updatedAt;
  
  @HiveField(5)
  final int schemaVersion;
}
```

**Key en box**: `tarea_piscina:{tareaId}:{piscinaId}` → `tarea_piscina:12:123`

---

### TaskConfigModel (typeId: 21)

Configuración de frecuencia para una asignación tarea-piscina.

```dart
@HiveType(typeId: 21)
class TaskConfigModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final int tareaPiscinaId;
  
  @HiveField(2)
  final String tipoFrecuencia;  // 'diaria', 'semanal', 'bisemanal', 'mensual'
  
  @HiveField(3)
  final List<int> diasSemana;   // [1,3,5] = Lun, Mié, Vie (ISO: 1=Lun, 7=Dom)
  
  @HiveField(4)
  final int intervalo;          // Cada N días/semanas/meses
  
  @HiveField(5)
  final bool alertaHabilitada;
  
  @HiveField(6)
  final int? alertaHoraInicio;  // Minutos desde medianoche (ej: 480 = 08:00)
  
  @HiveField(7)
  final int? alertaHoraFin;
  
  @HiveField(8)
  final bool activo;
  
  @HiveField(9)
  final DateTime updatedAt;
  
  @HiveField(10)
  final int schemaVersion;
}
```

**Key en box**: `task_config:{id}` → `task_config:45`

---

### PropiedadPiscinaModel (typeId: 22)

Asignación de propiedad a piscina.

```dart
@HiveType(typeId: 22)
class PropiedadPiscinaModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final int propiedadId;
  
  @HiveField(2)
  final int piscinaId;
  
  @HiveField(3)
  final String? valor;  // Para propiedades con valor (ej: temperatura objetivo)
  
  @HiveField(4)
  final bool activo;
  
  @HiveField(5)
  final DateTime updatedAt;
  
  @HiveField(6)
  final int schemaVersion;
}
```

**Key en box**: `propiedad_piscina:{propiedadId}:{piscinaId}` → `propiedad_piscina:3:123`

---

### PropiedadMedicionModel (typeId: 24)

Qué mediciones habilita cada propiedad.

```dart
@HiveType(typeId: 24)
class PropiedadMedicionModel extends HiveObject {
  @HiveField(0)
  final int propiedadId;
  
  @HiveField(1)
  final int medicionTipoId;
  
  @HiveField(2)
  final bool obligatoria;  // Si es obligatorio completarla en reportes
  
  @HiveField(3)
  final int orden;
  
  // Override de rangos para esta combinación (JSON serializado)
  @HiveField(4)
  final String? rangosOverrideJson;
  
  @HiveField(5)
  final DateTime updatedAt;
  
  @HiveField(6)
  final int schemaVersion;
}
```

**Key en box**: `propiedad_medicion:{propiedadId}:{medicionTipoId}` → `propiedad_medicion:1:2`

**Relaciones propiedad → mediciones:**
| Propiedad | Mediciones habilitadas | Obligatorias |
|-----------|----------------------|---------------|
| `pileta` (base) | pH, cloro_libre, estado_piscina | Sí |
| `cloracion_salina` | sal_ppm, produccion_cloro | Sí |
| `climatizada` | temperatura | Sí |

**Query helper para obtener mediciones de una piscina:**
```dart
/// Obtiene los tipos de medición habilitados para una piscina.
/// Considera: propiedad "pileta" (base) + propiedades asignadas.
List<MedicionTipoModel> getMedicionesParaPiscina(int piscinaId) {
  // 1. Obtener propiedad "pileta" (base, siempre incluida si existe)
  final propiedadPileta = propiedadesBox.values
      .firstWhereOrNull((p) => p.codigo == 'pileta');
  
  // 2. Obtener propiedades asignadas a esta piscina
  final propiedadesIds = propiedadesPiscinaBox.values
      .where((pp) => pp.piscinaId == piscinaId)
      .map((pp) => pp.propiedadId)
      .toSet();
  
  // Añadir propiedad pileta si existe
  if (propiedadPileta != null) {
    propiedadesIds.add(propiedadPileta.id);
  }
  
  // 3. Obtener mediciones habilitadas por esas propiedades
  final medicionTipoIds = <int>{};
  for (final propId in propiedadesIds) {
    propiedadMedicionesBox.values
        .where((pm) => pm.propiedadId == propId)
        .forEach((pm) => medicionTipoIds.add(pm.medicionTipoId));
  }
  
  // 4. Recuperar modelos de medición ordenados
  return medicionTipoIds
      .map((id) => medicionTiposBox.get(id.toString()))
      .whereType<MedicionTipoModel>()
      .where((m) => m.activo)
      .toList()
    ..sort((a, b) => a.orden.compareTo(b.orden));
}
```

> **Nota importante**: Una piscina SIN la propiedad "pileta" asignada NO mostrará
> las mediciones base (pH, cloro, estado). Esto es útil para espejos de agua 
> decorativos o piletas de ornato que no requieren tratamiento químico.

---

### UserCuentaModel (typeId: 23)

Asignación de trabajador a cuenta (worker.user_cuentas).

```dart
@HiveType(typeId: 23)
class UserCuentaModel extends HiveObject {
  @HiveField(0)
  final String odooUserId;   // UUID del worker
  
  @HiveField(1)
  final int cuentaId;
  
  @HiveField(2)
  final bool esPrincipal;    // Si es la cuenta principal del worker
  
  @HiveField(3)
  final DateTime updatedAt;
  
  @HiveField(4)
  final int schemaVersion;
}
```

**Key en box**: `user_cuenta:{odooUserId}:{cuentaId}` → `user_cuenta:550e8400-...:5`

> **Uso crítico**: Determina qué piscinas ve el piletero en la app.

---

## 6. Modelos de Reportes

### ReportDraftModel (typeId: 10)

Borrador de reporte en progreso.

```dart
@HiveType(typeId: 10)
class ReportDraftModel extends HiveObject {
  @HiveField(0)
  final String localId;           // UUID generado localmente
  
  @HiveField(1)
  final int status;               // DraftStatus enum index
  
  @HiveField(2)
  final int? piscinaId;
  
  @HiveField(3)
  final int? pileteroId;
  
  @HiveField(4)
  final List<String> localImagePaths;
  
  @HiveField(5)
  final List<int> productoIds;    // Productos usados (stock.items)
  
  @HiveField(6)
  final List<int> tareaIds;       // Tareas completadas
  
  @HiveField(7)
  final String? observaciones;
  
  @HiveField(8)
  final DateTime createdAt;
  
  @HiveField(9)
  final DateTime updatedAt;
  
  @HiveField(10)
  final String? errorMessage;
  
  @HiveField(11)
  final int schemaVersion;
  
  // ══════════════════════════════════════════════════════════
  // MEDICIONES FLEXIBLES (v2)
  // Reemplaza los campos hardcodeados phValor, cloroValor, etc.
  // ══════════════════════════════════════════════════════════
  
  /// Mediciones del reporte: Map<medicionTipoId, valor>
  /// Para numéricos: valor es double serializado como String
  /// Para enums: valor es el string del enum (ej: 'bueno')
  @HiveField(12)
  final Map<int, String> mediciones;
}
```

**Key en box**: `{localId}` → `550e8400-e29b-41d4-a716-446655440000`

**Ejemplo de uso con mediciones flexibles:**
```dart
// Guardar medición de pH
draft.mediciones[1] = '7.4';  // medicion_tipo_id: 1 (pH)

// Guardar estado piscina
draft.mediciones[6] = 'bueno';  // medicion_tipo_id: 6 (estado_piscina)

// Leer y calcular estado visual
final phTipo = catalogsBox.get('medicion_tipo:1') as MedicionTipoModel;
final phValor = double.tryParse(draft.mediciones[1] ?? '');
final rangos = MedicionRangos(
  rangoCriticoBajo: phTipo.rangoCriticoBajo,
  rangoWarningBajo: phTipo.rangoWarningBajo,
  rangoIdealMin: phTipo.rangoIdealMin,
  rangoIdealMax: phTipo.rangoIdealMax,
  rangoWarningAlto: phTipo.rangoWarningAlto,
  rangoCriticoAlto: phTipo.rangoCriticoAlto,
);
final estado = MedicionEstadoUtils.calcularEstado(phValor, rangos);
final color = MedicionEstadoUtils.colorFromEstado(estado);
```

**Migración desde modelo legacy:**
```dart
// Convertir draft legacy a nuevo formato
Map<int, String> migrateFromLegacy(ReportDraftModelLegacy old) {
  final mediciones = <int, String>{};
  if (old.phValor != null) mediciones[1] = old.phValor.toString();
  if (old.cloroValor != null) mediciones[2] = old.cloroValor.toString();
  if (old.temperaturaValor != null) mediciones[4] = old.temperaturaValor.toString();
  if (old.estadoAgua != null) mediciones[6] = old.estadoAgua;
  return mediciones;
}
```

### DraftStatus Enum

```dart
enum DraftStatus {
  notStarted,   // 0 - Recién creado
  inProgress,   // 1 - Editando
  finalized,    // 2 - Validado, en cola
  uploading,    // 3 - Subiendo (worker activo)
  submitted,    // 4 - Enviado exitosamente
  error,        // 5 - Error permanente
}
```

---

### ReportQueueItem (typeId: 70)

Item en cola de subida.

```dart
@HiveType(typeId: 70)
class ReportQueueItem extends HiveObject {
  @HiveField(0)
  final String localId;           // Mismo que draft.localId
  
  @HiveField(1)
  final String payloadJson;       // Payload serializado
  
  @HiveField(2)
  final List<String> imagePaths;  // Rutas locales de imágenes
  
  @HiveField(3)
  final List<String> imageUrls;   // URLs de R2 (se llenan al subir)
  
  @HiveField(4)
  final int retryCount;
  
  @HiveField(5)
  final DateTime? lastAttempt;
  
  @HiveField(6)
  final String? lastError;
  
  @HiveField(7)
  final DateTime enqueuedAt;
  
  @HiveField(8)
  final int schemaVersion;
}
```

**Key en box**: `{localId}` → `550e8400-e29b-41d4-a716-446655440000`

---

### ReportDetailCacheModel (typeId: 40)

Cache de detalle de reporte consultado.

```dart
@HiveType(typeId: 40)
class ReportDetailCacheModel extends HiveObject {
  @HiveField(0)
  final int reportId;             // ID del servidor
  
  @HiveField(1)
  final String detailJson;        // Detalle completo serializado
  
  @HiveField(2)
  final DateTime cachedAt;
  
  @HiveField(3)
  final int schemaVersion;
}
```

**Key en box**: `detail:{reportId}` → `detail:1234`

---

## 7. Modelos de Configuración

### SyncStateModel (typeId: 30)

Estado de sincronización por catálogo.

```dart
@HiveType(typeId: 30)
class SyncStateModel extends HiveObject {
  @HiveField(0)
  final String catalogName;       // 'accounts', 'piscinas', 'tareas', etc.
  
  @HiveField(1)
  final int lastSyncVersion;      // Última versión aplicada
  
  @HiveField(2)
  final DateTime lastSyncAt;
  
  @HiveField(3)
  final DateTime? lastFullRefreshAt;
  
  @HiveField(4)
  final int schemaVersion;
}
```

**Key en box**: `sync:{catalogName}` → `sync:piscinas`

---

### SessionModel (typeId: 31)

Sesión de usuario (cifrada).

```dart
@HiveType(typeId: 31)
class SessionModel extends HiveObject {
  @HiveField(0)
  final String accessToken;
  
  @HiveField(1)
  final String refreshToken;
  
  @HiveField(2)
  final DateTime expiresAt;
  
  @HiveField(3)
  final String userId;            // UUID de auth.users
  
  @HiveField(4)
  final int? pileteroId;          // ID en worker.profiles
  
  @HiveField(5)
  final String? userEmail;
  
  @HiveField(6)
  final String? userName;
  
  @HiveField(7)
  final List<String> roles;       // ['piletero', 'supervisor']
  
  @HiveField(8)
  final DateTime createdAt;
  
  @HiveField(9)
  final int schemaVersion;
}
```

**Key en box**: `current_session`

---

### UserPreferencesModel (typeId: 34)

Preferencias de usuario. No hay preferencia de calidad ni de compresión de fotos: las fotos se guardan a calidad plena, sin recodificar (ADR-006 y ADR-009 de `docs-organizacion`).

```dart
@HiveType(typeId: 34)
class UserPreferencesModel extends HiveObject {
  @HiveField(0)
  final String id;

  @HiveField(1)
  final AppThemeMode themeMode;   // system, light, dark, highContrastLight, highContrastDark

  @HiveField(2)
  final bool notificationsEnabled;

  @HiveField(3)
  final bool autoSyncEnabled;

  @HiveField(4)
  final int autoSyncIntervalMinutes;

  @HiveField(5)
  final bool wifiOnlySync;

  @HiveField(6)
  final String? defaultCuentaId;  // Cuenta preferida del piletero

  @HiveField(7)
  final bool showCompletedTasks;

  @HiveField(8)
  final bool vibrationEnabled;

  @HiveField(9)
  final String locale;

  @HiveField(10)
  final DateTime updatedAt;

  @HiveField(11)
  final int schemaVersion;
}
```

**Key en box**: `preferences`

---

## 8. Índices y Consultas

### Patrones de Key

| Patrón | Ejemplo | Uso |
|--------|---------|-----|
| `{tipo}:{id}` | `piscina:123` | Entidad única por ID numérico |
| `{tipo}:{uuid}` | `worker:550e8400-...` | Entidad única por UUID |
| `{tipo}:{fk1}:{fk2}` | `tarea_piscina:12:123` | Relación M:N |
| `sync:{catalog}` | `sync:piscinas` | Estado de sync |
| `detail:{id}` | `detail:1234` | Cache de detalle |

### Consultas Frecuentes

```dart
// Obtener cuentas asignadas al worker actual
List<AccountModel> getMyCuentas(String workerId) {
  final cuentaIds = relationsBox.keys
      .where((k) => k.toString().startsWith('user_cuenta:$workerId:'))
      .map((k) => int.parse(k.toString().split(':').last))
      .toSet();
  
  return catalogsBox.values
      .whereType<AccountModel>()
      .where((a) => cuentaIds.contains(a.id) && a.activo)
      .toList();
}

// Obtener todas las piscinas de una cuenta
List<PiscinaModel> getPiscinasByCuenta(int cuentaId) {
  return catalogsBox.values
      .whereType<PiscinaModel>()
      .where((p) => p.cuentaId == cuentaId && p.activo)
      .toList();
}

// Obtener piscinas visibles para el worker actual
List<PiscinaModel> getMyPiscinas(String workerId) {
  final cuentaIds = relationsBox.keys
      .where((k) => k.toString().startsWith('user_cuenta:$workerId:'))
      .map((k) => int.parse(k.toString().split(':').last))
      .toSet();
  
  return catalogsBox.values
      .whereType<PiscinaModel>()
      .where((p) => cuentaIds.contains(p.cuentaId) && p.activo)
      .toList();
}

// Obtener tareas asignadas a una piscina
List<TareaModel> getTareasByPiscina(int piscinaId) {
  final tareaIds = relationsBox.keys
      .where((k) => k.toString().startsWith('tarea_piscina:'))
      .where((k) => k.toString().endsWith(':$piscinaId'))
      .map((k) => int.parse(k.toString().split(':')[1]))
      .toSet();
  
  return catalogsBox.values
      .whereType<TareaModel>()
      .where((t) => tareaIds.contains(t.id) && t.activo)
      .toList();
}

// Obtener productos con su categoría y marca
List<ProductoModel> getProductosConDetalles() {
  return catalogsBox.values
      .whereType<ProductoModel>()
      .where((p) => p.activo)
      .toList()
    ..sort((a, b) => (a.categoriaNombre ?? '').compareTo(b.categoriaNombre ?? ''));
}

// Obtener productos por categoría
List<ProductoModel> getProductosByCategoria(int categoriaId) {
  return catalogsBox.values
      .whereType<ProductoModel>()
      .where((p) => p.categoriaId == categoriaId && p.activo)
      .toList();
}

// Obtener configuración de frecuencia para tarea-piscina
TaskConfigModel? getTaskConfig(int tareaId, int piscinaId) {
  final relation = relationsBox.get('tarea_piscina:$tareaId:$piscinaId');
  if (relation == null) return null;
  
  return relationsBox.values
      .whereType<TaskConfigModel>()
      .firstWhereOrNull((c) => c.tareaPiscinaId == relation.id);
}

// Drafts pendientes ordenados por fecha
List<ReportDraftModel> getPendingDrafts() {
  return draftsBox.values
      .where((d) => d.status < DraftStatus.submitted.index)
      .toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
}
```

---

## 9. Migraciones

### Versionado

```dart
class HiveSchemaVersion {
  static const current = 3;
  
  // Historial:
  // v1 - Schema inicial
  // v2 - Añadido TaskConfigModel, campos de medición en draft
  // v3 - Cambio hotel→account, checklist→tarea
}
```

### Proceso de Migración

```dart
class HiveMigrator {
  Future<void> migrate() async {
    final settings = Hive.box('settings_box');
    final storedVersion = settings.get('schema_version', defaultValue: 1);
    
    if (storedVersion < 2) {
      await _migrateV1toV2();
    }
    
    if (storedVersion < 3) {
      await _migrateV2toV3();
    }
    
    await settings.put('schema_version', HiveSchemaVersion.current);
  }
  
  Future<void> _migrateV2toV3() async {
    // Renombrar keys hotel:* → account:*
    final catalogs = Hive.box('catalogs_box');
    final keysToMigrate = catalogs.keys
        .where((k) => k.toString().startsWith('hotel:'))
        .toList();
    
    for (final oldKey in keysToMigrate) {
      final value = catalogs.get(oldKey);
      final newKey = oldKey.toString().replaceFirst('hotel:', 'account:');
      await catalogs.put(newKey, value);
      await catalogs.delete(oldKey);
    }
    
    // Similar para relaciones checklist → tarea
    // ...
  }
}
```

---

## 10. Ciclo de Vida de Datos

### Catálogos

```
Login → Fetch inicial completo → Guardar en Hive
         ↓
Uso normal → Realtime events → Aplicar deltas
         ↓
Fallback (6h) → Fetch incremental → Aplicar cambios
         ↓
Logout → Limpiar datos sensibles (mantener catálogos)
```

### Drafts

```
Crear borrador → status: notStarted
       ↓
Editar → status: inProgress
       ↓
Finalizar (validar) → status: finalized → Encolar
       ↓
Worker procesa → status: uploading
       ↓
Éxito → status: submitted → Cleanup posterior
   o
Error temporal → markRetry → Backoff
   o
Error permanente → status: error → Cleanup 30 días
```

### Cola de Upload

```
Encolar payload → ReportQueueItem con imagePaths
       ↓
Worker: subir imágenes a R2 → Actualizar imageUrls
       ↓
Worker: submit a Supabase → Éxito
       ↓
markDone → Eliminar de cola + marcar draft submitted
```

---

## 11. Cifrado

### Configuración

```dart
class HiveEncryption {
  static const _keyStorageKey = 'hive_encryption_key';
  
  static Future<Uint8List> getOrCreateKey() async {
    final secureStorage = FlutterSecureStorage();
    
    var keyString = await secureStorage.read(key: _keyStorageKey);
    if (keyString == null) {
      final key = Hive.generateSecureKey();  // 256 bits
      keyString = base64Encode(key);
      await secureStorage.write(key: _keyStorageKey, value: keyString);
    }
    
    return base64Decode(keyString);
  }
}
```

### Boxes Cifradas

```dart
// Abrir boxes con cifrado
Future<void> openEncryptedBoxes(Uint8List key) async {
  final cipher = HiveAesCipher(key);
  
  await Hive.openBox<ReportDraftModel>(
    'report_drafts_box',
    encryptionCipher: cipher,
  );
  
  await Hive.openBox<ReportQueueItem>(
    'report_queue_modular_box',
    encryptionCipher: cipher,
  );
  
  await Hive.openBox<SessionModel>(
    'session_box',
    encryptionCipher: cipher,
  );
}
```

---

## 12. Limpieza y Mantenimiento

### Cleanup Automático

| Datos | Condición | Acción |
|-------|-----------|--------|
| Drafts submitted | `status == submitted` | Eliminar inmediatamente |
| Drafts notStarted | `createdAt > 7 días` | Eliminar |
| Drafts error | `updatedAt > 30 días` | Eliminar |
| Cache detalle | `cachedAt > 6h` | Invalidar en lectura |
| Imágenes locales | Sin referencia en draft/queue | Eliminar |

### Worker de Limpieza

```dart
class CleanupWorker {
  Future<void> execute() async {
    await _cleanDrafts();
    await _cleanOrphanImages();
    await _compactBoxes();
  }
  
  Future<void> _compactBoxes() async {
    // Compactar boxes si fragmentación > 50%
    for (final box in [draftsBox, queueBox, catalogsBox]) {
      if (box.length > 0 && box.deletedEntries / box.length > 0.5) {
        await box.compact();
      }
    }
  }
}
```

---

## 13. Testing

### Setup para Tests

```dart
setUpAll(() async {
  final tempDir = await Directory.systemTemp.createTemp('hive_test_');
  Hive.init(tempDir.path);
  
  // Registrar todos los adapters
  Hive.registerAdapter(AccountModelAdapter());
  Hive.registerAdapter(PiscinaModelAdapter());
  Hive.registerAdapter(TareaModelAdapter());
  // ...
});

tearDown(() async {
  await Hive.deleteFromDisk();
});
```

### Test de Modelo

```dart
test('[HIVE] AccountModel serialization roundtrip', () async {
  final box = await Hive.openBox<AccountModel>('test_accounts');
  
  final account = AccountModel(
    id: 1,
    nombre: 'Test Account',
    activo: true,
    updatedAt: DateTime.now(),
    schemaVersion: HiveSchemaVersion.current,
  );
  
  await box.put('account:1', account);
  final retrieved = box.get('account:1');
  
  expect(retrieved?.id, equals(1));
  expect(retrieved?.nombre, equals('Test Account'));
});
```
