# GPG Mobile - Pipeline de Reportes

El ciclo de vida de un reporte: borrador → encolado → envío por el motor → confirmación → limpieza. La subida la hace el motor de sincronización con la app abierta ([`upload-system.md`](./upload-system.md)); acá se cuenta el recorrido del reporte y lo que lo rodea. El detalle del encolado, la reconciliación y la limpieza está en [`cambio-de-via-reportes.md`](./cambio-de-via-reportes.md).

---

## 1. Dónde vive un reporte en cada etapa

| Etapa | Qué es | Dónde | Quién lo toca |
|---|---|---|---|
| Borrador | `ReportDraftModel`: mediciones, tareas, productos, observación y rutas de las fotos | box `report_drafts_box` (Hive) | el formulario, con autoguardado a los 800 ms de cada cambio |
| Trabajos | un `SyncJob` `report` y uno `photo` por foto | box `sync_jobs_box` (`HiveJobStore`) | el encolado y el motor |
| Marcas | `report_enqueued_<id>`, `report_<id>`, `report_discarded_<id>` | box `mappings` | encolado, limpieza del ciclo y descarte |
| Servidor | el reporte y sus fotos | Postgres (`pileteria`) y el almacenamiento de fotos, detrás de Supabase | `submit_reporte_v2` y `sign-upload` |
| Listados | los reportes ya enviados se leen siempre del servidor (RF5, sin caché persistente) | remoto | `ReportsListViewModel` |

Los boxes de Hive **no están cifrados**: ver [`offline-storage.md`](./offline-storage.md). Los reportes que todavía solo están en el teléfono aparecen arriba de los del servidor, armados desde su trabajo, con su estado real ([`pantalla-sincronizacion.md`](./pantalla-sincronizacion.md)).

---

## 2. Flujo

```
Formulario ──► borrador (report_drafts_box, con dueño)
                  │  «Enviar»
                  ▼
        ReportRepositoryImpl.submitReporte
                  │  enqueueThenMarkComplete
                  ▼
   JobQueueRepository.enqueue ── ReportJobEnqueuer ──► 1 trabajo report + N trabajos photo
                  │              (una sola escritura, ids derivados del borrador)    │
                  │                                                                  ▼
                  │                                                    sync_jobs_box (JobStore)
                  ▼                                                                  │
   marca report_enqueued_<id>                                                        │ disparo: jobEnqueued
   borrador ► status = complete                                                      ▼
                                                                          SyncEngine (un ciclo a la vez)
                                                                                     │
                       carril de datos: submit_reporte_v2 ◄──────────────────────────┤
                       carril de fotos: sign-upload v3 (firmar, PUT, confirmar) ◄────┘
                                                                                     │
                   reporte y todas sus fotos `done` ──► limpieza del ciclo ──► marca report_<id>
```

1. **Borrador.** El piletero completa el reporte de a poco. `DraftStatus`: `empty` (recién creado), `inProgress` (con datos) y `complete` (enviado a la cola). Cada borrador tiene **dueño** (`ownerId`): solo ese usuario lo ve, lo edita y lo envía ([`borradores-con-dueno.md`](./borradores-con-dueno.md)). Si el box de borradores no abre, nunca se borra: se aparta una copia y Home avisa (`openBoxPreservingCorrupt`, `drafts_recovery_notice.dart`).
2. **Enviar.** `enqueueThenMarkComplete` (`lib/data/services/report_submission.dart`) **primero guarda los trabajos y recién después marca el borrador** como `complete`. Si encolar falla, el borrador queda como estaba y el formulario dice «No se pudo preparar el envío del reporte. Tu borrador sigue guardado: intentá enviarlo de nuevo.». Si la app muere entre los dos pasos, reintentar es seguro: los ids salen del borrador y encolar dos veces deja los mismos trabajos.
3. **Fotos sin archivo.** Si una foto del borrador ya no está (o está vacía), el envío se frena y se le pregunta al piletero: «Volver a sacarla» o «Enviar sin esa foto» (esta última la descarta con constancia: el supervisor ve «1 foto no se pudo enviar»).
4. **Envío.** El motor saca primero el reporte (carril de datos) y después sus fotos (cada foto espera a su reporte con `dependsOn`). Si el reporte es rechazado, sus fotos esperan; una foto rechazada no frena al reporte.
5. **Confirmación.** Cuando el reporte y todas sus fotos están `done`, la limpieza del ciclo deja la marca `report_<id>` con el id del servidor.

---

## 3. Los trabajos de un reporte

| | Reporte | Foto |
|---|---|---|
| `id` | la clave local del borrador (`<piscina>_<ms>`): es el `client_local_id` | UUID v5 de `<id del reporte>/<ruta relativa>` |
| Carril | datos | fotos |
| `group` | el id del reporte | el id del reporte |
| `dependsOn` | nada | el reporte |
| `ownerId` | el usuario de la sesión | ídem |
| `payload` | los parámetros `p_*` de `pileteria.submit_reporte_v2`; la hora (`p_realizado_en`) en UTC con zona; `p_fotos` = ids de sus fotos | `PhotoJobPayload`: `fotoId`, `reporteLocalId`, `ruta` relativa a la carpeta de documentos, `bytes`, `tipo` |

Estados de un trabajo (`JobState`): `pending`, `inFlight`, `done` e `invalid`. «Esperar a otro» es un `pending` con dependencias sin cumplir. El estado de un reporte que ve el piletero combina el de sus trabajos: «En el teléfono», «Enviando», «Enviado, faltan 2 fotos», «Necesita atención». Detalle del modelo: [`queue-architecture.md`](./queue-architecture.md).

El reporte **no espera a que las fotos estén subidas**: declara sus ids y el servidor responde el estado de cada una (`vinculada`, `pendiente`, `faltante`, `descartada`). La web de supervisores muestra «faltan N fotos» mientras haya pendientes. El orden «primero el reporte» es ADR-006.

---

## 4. Idempotencia y fallas

- **Idempotencia** por `client_local_id` (por piletero): repetir el envío devuelve el mismo reporte. Las fotos tienen su propia clave (`foto_id`) y el servidor arma siempre la misma clave de objeto. Ver [`retry-system.md`](./retry-system.md).
- **Sin red, 5xx, tiempo agotado, conflicto de la base**: el reporte queda pendiente y reintenta con espera creciente, sin límite de intentos.
- **Rechazo definitivo** (`pileta_no_asignada`, `producto_inexistente`, `tarea_inexistente`, `dato_repetido`, `valor_fuera_de_rango`): queda `invalid`, visible, con «Reintentar» y «Descartar».
- **Sesión vencida o de otro usuario**: nada se envía a nombre de otro. Cerrar sesión se bloquea mientras haya algo sin enviar ([`cierre-de-sesion.md`](./cierre-de-sesion.md)).
- **Reconciliación** (`ReportReconciler`, al arrancar con sesión y al iniciarla): si hay trabajo y el borrador no está marcado, completa la marca; si el borrador está marcado y falta el trabajo (el box del almacén se apartó), lo vuelve a encolar, solo si **este usuario lo encoló**, no está confirmado y no fue descartado.

### Las tres marcas (box `mappings`)

| Marca | La escribe | Significa |
|---|---|---|
| `report_enqueued_<id>` | `JobQueueRepository.enqueue`, después de guardar los trabajos | este usuario lo encoló con el motor |
| `report_<id>` | la limpieza del ciclo | el servidor lo confirmó, con todas sus fotos |
| `report_discarded_<id>` | el almacén, al descartar el trabajo del reporte | el piletero lo descartó: no se vuelve a encolar |

---

## 5. Limpieza (`ReportHousekeepingTask`)

Corre dentro del ciclo del motor, después de subir bien, a lo sumo cada 15 min (o ya, si el piletero pide sincronizar o inicia sesión). En este orden:

1. Deja la marca `report_<id>` de los reportes confirmados con todas sus fotos.
2. **Barre las fotos** del teléfono: solo las que el servidor informó `vinculada` hace **más de 72 h** y que ningún borrador ni trabajo nombra ([`limpieza-de-fotos.md`](./limpieza-de-fotos.md)). No corre si el almacén se abrió dañado.
3. **Purga** los trabajos hechos hace más de **7 días**.
4. **Limpia los borradores** de más de 7 días: los `empty` siempre, y los `complete` solo si su reporte está confirmado (`report_<id>`) o el piletero lo descartó. Un borrador `complete` sin confirmación se conserva.

Un paso que falla no impide los demás ni corta el ciclo. Lo que antes hacía una tarea de fondo en otro proceso ahora corre en el proceso principal.

---

## 6. Métricas

El motor mide cuánto tarda en salir un reporte y cuánto en subir cada foto (`SyncMeasurementRecorder`, agrupado y enviado al reporte de errores): ver [`observabilidad.md`](./observabilidad.md), sección 9.

---

## 7. Referencias

- [`upload-system.md`](./upload-system.md), [`retry-system.md`](./retry-system.md), [`queue-architecture.md`](./queue-architecture.md)
- [`cambio-de-via-reportes.md`](./cambio-de-via-reportes.md), [`subidor-de-fotos.md`](./subidor-de-fotos.md), [`almacen-hive.md`](./almacen-hive.md)
- Contrato de sincronización y ADR-005, ADR-006 y ADR-007 en `docs-organizacion`; `docs/submit-reporte-v2.md` y `docs/sign-upload-v3.md` en `backend-supabase`.
